using System.Runtime.InteropServices;

namespace CloudLitePlayer.Services;

/// <summary>
/// Check the very same render endpoint that BASS will open. Exclusive preemption
/// invalidates an existing stream in the other process, which we cannot recreate.
/// Query only when acquiring an endpoint, never on the audio callback or a timer.
/// </summary>
internal static class AudioSessionGuard
{
    internal static bool CanAcquire(string? endpointId, out string reason)
    {
        reason = "无法确认音频设备是否空闲，暂不申请独占";
        if (string.IsNullOrWhiteSpace(endpointId)) return false;

        IMMDeviceEnumerator? devices = null;
        IMMDevice? endpoint = null;
        IAudioSessionManager2? manager = null;
        IAudioSessionEnumerator? sessions = null;
        try
        {
            devices = (IMMDeviceEnumerator)new MMDeviceEnumerator();
            devices.GetDevice(endpointId, out endpoint);
            var iid = typeof(IAudioSessionManager2).GUID;
            endpoint.Activate(ref iid, 23 /* CLSCTX_ALL */, 0, out manager);
            manager.GetSessionEnumerator(out sessions);
            sessions.GetCount(out int count);
            for (int i = 0; i < count; i++)
            {
                sessions.GetSession(i, out var session);
                try
                {
                    var control = (IAudioSessionControl2)session;
                    control.GetState(out int state);
                    if (state != 1 /* AudioSessionStateActive */) continue;
                    // Only S_OK with our PID is unambiguously our own stream.
                    // Multi-process and system sound sessions also get protection.
                    if (control.GetProcessId(out uint pid) == 0 && pid == Environment.ProcessId) continue;
                    reason = "其他应用正在使用此设备，已保留共享播放。请停止其他声音后再开启独占";
                    return false;
                }
                finally { Marshal.ReleaseComObject(session); }
            }
            reason = "";
            return true;
        }
        catch (Exception ex) when (ex is COMException or InvalidCastException or TypeLoadException)
        {
            return false;
        }
        finally
        {
            if (sessions != null) Marshal.ReleaseComObject(sessions);
            if (manager != null) Marshal.ReleaseComObject(manager);
            if (endpoint != null) Marshal.ReleaseComObject(endpoint);
            if (devices != null) Marshal.ReleaseComObject(devices);
        }
    }

    // Windows SDK mmdeviceapi.h and audiopolicy.h. Gaps skip the unused inherited slots.
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumerator { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator
    {
        void _VtblGap1_2();
        void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice
    {
        void Activate(ref Guid id, uint context, nint activationParams, out IAudioSessionManager2 manager);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionManager2
    {
        void _VtblGap1_2();
        void GetSessionEnumerator(out IAudioSessionEnumerator sessions);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionEnumerator
    {
        void GetCount(out int count);
        void GetSession(int index, [MarshalAs(UnmanagedType.IUnknown)] out object session);
    }

    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionControl2
    {
        void GetState(out int state);
        void _VtblGap1_10();
        [PreserveSig] int GetProcessId(out uint processId);
    }
}

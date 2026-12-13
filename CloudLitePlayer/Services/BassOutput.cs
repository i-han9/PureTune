using System.Runtime.InteropServices;
using ManagedBass;

namespace CloudLitePlayer.Services;

// The BASS mixer is consumed by exactly one output at a time. Device calls
// run on the output worker, never on the rendering or mix-time callback.
internal sealed class BassOutput
{
    private volatile int _exclusiveDevice = -1;
    private int _generation;
    private readonly DeviceNotify _notify;
    internal event Action<int>? DeviceChanged;
    internal int Generation => Volatile.Read(ref _generation);

    internal BassOutput() => _notify = OnDeviceNotification;

    private void OnDeviceNotification(int notification, int device, nint user)
    {
        const int disabled = 1, defaultOutput = 2, failed = 0x100;
        int current = _exclusiveDevice;
        if (current < 0 || !((device == current && notification is disabled or failed)
            || (device != current && notification == defaultOutput))) return;
        int generation = (int)user;
        ThreadPool.QueueUserWorkItem(_ => DeviceChanged?.Invoke(generation));
    }
    internal bool IsExclusive => _exclusiveDevice >= 0;

    internal static int FindAvailableDevice(string? endpointId, out string error)
    {
        const uint enabled = 1, isDefault = 2, input = 16;
        error = "找不到所选的 WASAPI 播放设备，已保留共享播放";
        for (int device = 0; BASS_WASAPI_GetDeviceInfo(device, out var info); device++)
        {
            if ((info.Flags & (enabled | input)) != enabled) continue;
            string? id = Marshal.PtrToStringUTF8(info.Id);
            if (string.IsNullOrEmpty(endpointId) ? (info.Flags & isDefault) == 0 :
                !string.Equals(endpointId, id, StringComparison.OrdinalIgnoreCase)) continue;
            if (!AudioSessionGuard.CanAcquire(id, out error)) return -1;
            if (BASS_WASAPI_CheckFormat(device, BassGaplessEngine.OutputSampleRate, BassGaplessEngine.OutputChannels, 1) >= 0)
                return device;
            error = "此设备不支持 48 kHz 双声道独占，已保留共享播放";
            break;
        }
        return -1;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DeviceInfo
    {
        internal nint Name, Id;
        internal uint Type, Flags;
        internal float MinimumPeriod, DefaultPeriod;
        internal uint Rate, Channels;
    }

    internal bool Start(int device, int mixer)
    {
        const uint exclusive = 1, buffered = 4, eventDriven = 16;
        if (!BASS_WASAPI_Init(device, 0, 0, exclusive | buffered | eventDriven, 0.03f, 0, -1, mixer)
            && !BASS_WASAPI_Init(device, 0, 0, exclusive | buffered, 0.06f, 0, -1, mixer))
            return false;
        _exclusiveDevice = BASS_WASAPI_GetDevice();
        if (!BASS_WASAPI_GetInfo(out var info) || (info.Flags & exclusive) == 0 ||
            info.Rate != BassGaplessEngine.OutputSampleRate || info.Channels != BassGaplessEngine.OutputChannels)
            return false;
        float latency = (float)info.BufferBytes / (info.Rate * info.Channels * sizeof(float));
        Bass.ChannelSetAttribute(mixer, ChannelAttribute.MixerLatency, latency);
        BASS_WASAPI_SetNotify(_notify, Generation);
        return BASS_WASAPI_Start();
    }

    internal bool ReadSpectrum(float[] data) =>
        IsExclusive && BASS_WASAPI_SetDevice(_exclusiveDevice) && BASS_WASAPI_GetData(data, (int)DataFlags.FFT256) > 0;

    internal bool Close()
    {
        if (!IsExclusive) return true;
        if (BASS_WASAPI_SetDevice(_exclusiveDevice))
        {
            BASS_WASAPI_Stop(true);
            if (!BASS_WASAPI_Free() && Bass.LastError != Errors.Init) return false;
        }
        else if (Bass.LastError != Errors.Init && Bass.LastError != Errors.Device) return false;
        _exclusiveDevice = -1;
        BASS_WASAPI_SetNotify(null, 0);
        Interlocked.Increment(ref _generation);
        return true;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct EndpointInfo
    {
        internal uint Flags, Rate, Channels, Format, BufferBytes;
        internal float MaxVolume, MinVolume, VolumeStep;
    }

    private delegate void DeviceNotify(int notification, int device, nint user);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_SetNotify(DeviceNotify? notify, nint user);
    [DllImport("basswasapi")] private static extern int BASS_WASAPI_CheckFormat(int device, int freq, int chans, uint flags);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_Init(int device, int freq, int chans, uint flags, float buffer, float period, nint proc, nint user);
    [DllImport("basswasapi")] private static extern int BASS_WASAPI_GetDevice();
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_SetDevice(int device);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_GetInfo(out EndpointInfo info);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_Start();
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_GetDeviceInfo(int device, out DeviceInfo info);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_Stop(bool reset);
    [DllImport("basswasapi")] private static extern bool BASS_WASAPI_Free();
    [DllImport("basswasapi")] private static extern int BASS_WASAPI_GetData([Out] float[] buffer, int length);
}

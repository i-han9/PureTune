using System.IO;
using System.Runtime.InteropServices;
using System.Windows;

namespace CloudLitePlayer.Services;

/// <summary>
/// Windows 任务栏通知区域图标与右键菜单。
/// </summary>
public sealed class TrayIconService : IDisposable
{
    private const uint NIM_ADD = 0x00000000;
    private const uint NIM_MODIFY = 0x00000001;
    private const uint NIM_DELETE = 0x00000002;
    private const uint NIF_MESSAGE = 0x00000001;
    private const uint NIF_ICON = 0x00000002;
    private const uint NIF_TIP = 0x00000004;

    private const uint WM_NULL = 0x0000;
    private const uint WM_LBUTTONDOWN = 0x0201;
    private const uint WM_LBUTTONDBLCLK = 0x0203;
    private const uint WM_RBUTTONUP = 0x0205;
    private const uint WM_APP = 0x8000;
    private const uint TrayCallbackMessage = WM_APP + 1;

    private const uint MF_STRING = 0x00000000;
    private const uint MF_SEPARATOR = 0x00000800;
    private const uint TPM_LEFTALIGN = 0x0040;
    private const uint TPM_TOPALIGN = 0x0000;
    private const uint TPM_RIGHTBUTTON = 0x0002;
    private const uint TPM_RETURNCMD = 0x0100;

    private const uint LR_DEFAULTCOLOR = 0x0001;
    private const uint IconResourceVersion = 0x00030000;
    private const uint TrayIconId = 1;
    private const int SM_CXSMICON = 49;
    private const int SM_CYSMICON = 50;

    private const uint CommandShow = 0x1001;
    private const uint CommandTogglePlayPause = 0x1002;
    private const uint CommandPrevious = 0x1003;
    private const uint CommandNext = 0x1004;
    private const uint CommandExit = 0x1005;

    private static readonly uint NotifyIconDataSize = (uint)Marshal.SizeOf<NOTIFYICONDATAW>();

    /// <summary>
    /// 静态注册一次，任务栏重建后由系统广播该消息。
    /// </summary>
    public static uint TaskbarCreatedMessage { get; } = RegisterTaskbarCreatedMessage();

    public event Action? ShowRequested;
    public event Action? TogglePlayPauseRequested;
    public event Action? PreviousTrackRequested;
    public event Action? NextTrackRequested;
    public event Action? ExitRequested;

    private readonly IntPtr _hwnd;
    private IntPtr _icon;
    private string _tooltip = "PureTune";
    private bool _isPlaying;
    private bool _disposed;

    public TrayIconService(IntPtr hwnd)
    {
        _hwnd = hwnd;

        try
        {
            _icon = CreateTrayIcon();
            AddIcon();
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "Tray icon initialization failed", ex);
        }
    }

    public void SetPlaybackState(bool isPlaying)
    {
        _isPlaying = isPlaying;
    }

    public void UpdateTooltip(string text)
    {
        if (_disposed)
            return;

        _tooltip = TruncateTooltip(text);

        try
        {
            var data = CreateNotifyIconData();
            data.uFlags = NIF_TIP;
            if (!Shell_NotifyIconW(NIM_MODIFY, ref data))
                DiagnosticLogger.Warn("TrayIconService", "NIM_MODIFY failed");
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "Tooltip update failed", ex);
        }
    }

    public bool ProcessWndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam)
    {
        if (_disposed)
            return false;

        uint message = unchecked((uint)msg);

        if (TaskbarCreatedMessage != 0 && message == TaskbarCreatedMessage)
        {
            DeleteIcon();
            AddIcon();
            return true;
        }

        if (message == TrayCallbackMessage)
        {
            uint mouseMessage = (uint)(((long)lParam) & 0xFFFF);
            switch (mouseMessage)
            {
                case WM_RBUTTONUP:
                    ShowContextMenu();
                    break;
                case WM_LBUTTONDOWN:
                case WM_LBUTTONDBLCLK:
                    Invoke(ShowRequested);
                    break;
            }

            return true;
        }

        return false;
    }

    public void Dispose()
    {
        if (_disposed)
            return;

        _disposed = true;

        DeleteIcon();

        if (_icon != IntPtr.Zero)
        {
            try
            {
                DestroyIcon(_icon);
            }
            catch (Exception ex)
            {
                DiagnosticLogger.Error("TrayIconService", "DestroyIcon failed", ex);
            }

            _icon = IntPtr.Zero;
        }
    }

    private static uint RegisterTaskbarCreatedMessage()
    {
        try
        {
            return RegisterWindowMessageW("TaskbarCreated");
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "RegisterWindowMessageW failed", ex);
            return 0;
        }
    }

    private static void Invoke(Action? handler)
    {
        if (handler == null)
            return;

        try
        {
            handler();
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "Event handler failed", ex);
        }
    }

    private static string TruncateTooltip(string? text)
    {
        if (string.IsNullOrEmpty(text))
            return string.Empty;

        const int maxChars = 127;
        if (text.Length <= maxChars)
            return text;

        // 避免把 UTF-16 代理对拆成两个孤立字符。
        if (char.IsHighSurrogate(text[maxChars - 1]) && char.IsLowSurrogate(text[maxChars]))
            return text.Substring(0, maxChars - 1);

        return text.Substring(0, maxChars);
    }

    private void AddIcon()
    {
        if (_disposed || _hwnd == IntPtr.Zero || _icon == IntPtr.Zero)
            return;

        try
        {
            var data = CreateNotifyIconData();
            if (!Shell_NotifyIconW(NIM_ADD, ref data))
                DiagnosticLogger.Warn("TrayIconService", "NIM_ADD failed");
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "NIM_ADD failed", ex);
        }
    }

    private void DeleteIcon()
    {
        if (_hwnd == IntPtr.Zero)
            return;

        try
        {
            var data = CreateNotifyIconData();
            data.uFlags = 0;
            Shell_NotifyIconW(NIM_DELETE, ref data);
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "NIM_DELETE failed", ex);
        }
    }

    private NOTIFYICONDATAW CreateNotifyIconData()
    {
        return new NOTIFYICONDATAW
        {
            cbSize = NotifyIconDataSize,
            hwnd = _hwnd,
            uID = TrayIconId,
            uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
            uCallbackMessage = TrayCallbackMessage,
            hIcon = _icon,
            szTip = _tooltip,
            szInfo = string.Empty,
            szInfoTitle = string.Empty,
        };
    }

    private void ShowContextMenu()
    {
        IntPtr menu = IntPtr.Zero;
        uint command = 0;

        try
        {
            menu = CreatePopupMenu();
            if (menu == IntPtr.Zero)
                return;

            AppendMenuW(menu, MF_STRING, (nuint)CommandShow, "显示主窗口");
            AppendMenuW(menu, MF_STRING, (nuint)CommandTogglePlayPause, _isPlaying ? "暂停" : "播放");
            AppendMenuW(menu, MF_STRING, (nuint)CommandPrevious, "上一首");
            AppendMenuW(menu, MF_STRING, (nuint)CommandNext, "下一首");
            AppendMenuW(menu, MF_SEPARATOR, (nuint)0, null);
            AppendMenuW(menu, MF_STRING, (nuint)CommandExit, "退出 PureTune");

            if (!GetCursorPos(out POINT point))
                return;

            SetForegroundWindow(_hwnd);
            try
            {
                // TPM_RETURNCMD 直接取回命令号，避免占用窗口的 WM_COMMAND 消息通道。
                command = (uint)TrackPopupMenuEx(
                    menu,
                    TPM_LEFTALIGN | TPM_TOPALIGN | TPM_RIGHTBUTTON | TPM_RETURNCMD,
                    point.X,
                    point.Y,
                    _hwnd,
                    IntPtr.Zero);
            }
            finally
            {
                // 让菜单在外部点击或 Esc 时正常关闭。
                PostMessageW(_hwnd, WM_NULL, IntPtr.Zero, IntPtr.Zero);
            }
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "Context menu failed", ex);
            command = 0;
        }
        finally
        {
            if (menu != IntPtr.Zero)
                DestroyMenu(menu);
        }

        // 菜单句柄释放之后再分发，避免事件处理里再次进入托盘消息循环。
        switch (command)
        {
            case CommandShow:
                Invoke(ShowRequested);
                break;
            case CommandTogglePlayPause:
                Invoke(TogglePlayPauseRequested);
                break;
            case CommandPrevious:
                Invoke(PreviousTrackRequested);
                break;
            case CommandNext:
                Invoke(NextTrackRequested);
                break;
            case CommandExit:
                Invoke(ExitRequested);
                break;
        }
    }

    private static (int Width, int Height) GetTargetIconSize()
    {
        try
        {
            int width = GetSystemMetrics(SM_CXSMICON);
            int height = GetSystemMetrics(SM_CYSMICON);
            return (width > 0 ? width : 16, height > 0 ? height : 16);
        }
        catch
        {
            return (16, 16);
        }
    }

    internal static int SelectBestIconFrameIndex(byte[] iconFile, int targetWidth, int targetHeight)
    {
        int[] ranked = RankIconFrameIndices(iconFile, targetWidth, targetHeight);
        return ranked.Length > 0 ? ranked[0] : -1;
    }

    internal static int[] RankIconFrameIndices(byte[] iconFile, int targetWidth, int targetHeight)
    {
        if (iconFile == null || iconFile.Length < 6)
            return [];

        int normalizedWidth = targetWidth > 0 ? targetWidth : 16;
        int normalizedHeight = targetHeight > 0 ? targetHeight : 16;
        int frameCount = ReadUInt16LE(iconFile, 4);
        if (frameCount <= 0)
            return [];

        var candidates = new List<(int Index, int Tier, int Area, int Distance, uint ImageSize)>();
        for (int i = 0; i < frameCount; i++)
        {
            int entryOffset = 6 + (i * 16);
            if (entryOffset + 16 > iconFile.Length)
                break;

            uint imageSize = ReadUInt32LE(iconFile, entryOffset + 8);
            uint imageOffset = ReadUInt32LE(iconFile, entryOffset + 12);
            if (imageSize == 0 || imageSize > int.MaxValue)
                continue;
            if (imageOffset > (uint)iconFile.Length || imageOffset + imageSize > (uint)iconFile.Length)
                continue;

            int width = iconFile[entryOffset] == 0 ? 256 : iconFile[entryOffset];
            int height = iconFile[entryOffset + 1] == 0 ? 256 : iconFile[entryOffset + 1];

            int tier;
            if (width == normalizedWidth && height == normalizedHeight)
                tier = 0;
            else if (width >= normalizedWidth && height >= normalizedHeight)
                tier = 1;
            else
                tier = 2;

            int distance = Math.Abs(width - normalizedWidth) + Math.Abs(height - normalizedHeight);
            candidates.Add((i, tier, width * height, distance, imageSize));
        }

        candidates.Sort((a, b) =>
        {
            int cmp = a.Tier.CompareTo(b.Tier);
            if (cmp != 0)
                return cmp;

            if (a.Tier == 1)
            {
                cmp = a.Area.CompareTo(b.Area);
                if (cmp != 0)
                    return cmp;
                cmp = a.Distance.CompareTo(b.Distance);
                if (cmp != 0)
                    return cmp;
            }
            else if (a.Tier == 2)
            {
                cmp = b.Area.CompareTo(a.Area);
                if (cmp != 0)
                    return cmp;
                cmp = a.Distance.CompareTo(b.Distance);
                if (cmp != 0)
                    return cmp;
            }

            cmp = b.ImageSize.CompareTo(a.ImageSize);
            return cmp != 0 ? cmp : a.Index.CompareTo(b.Index);
        });

        var result = new int[candidates.Count];
        for (int i = 0; i < candidates.Count; i++)
            result[i] = candidates[i].Index;
        return result;
    }

    private static IntPtr CreateTrayIcon()
    {
        try
        {
            var uri = new Uri("pack://application:,,,/Assets/app.ico");
            using Stream? stream = Application.GetResourceStream(uri)?.Stream;
            if (stream == null)
                return IntPtr.Zero;

            using var buffer = new MemoryStream();
            stream.CopyTo(buffer);
            byte[] iconFile = buffer.ToArray();

            (int targetWidth, int targetHeight) = GetTargetIconSize();
            foreach (int frameIndex in RankIconFrameIndices(iconFile, targetWidth, targetHeight))
            {
                int entryOffset = 6 + (frameIndex * 16);
                int frameWidth = iconFile[entryOffset] == 0 ? 256 : iconFile[entryOffset];
                int frameHeight = iconFile[entryOffset + 1] == 0 ? 256 : iconFile[entryOffset + 1];
                uint imageSize = ReadUInt32LE(iconFile, entryOffset + 8);
                uint imageOffset = ReadUInt32LE(iconFile, entryOffset + 12);

                IntPtr bits = Marshal.AllocHGlobal((int)imageSize);
                try
                {
                    Marshal.Copy(iconFile, (int)imageOffset, bits, (int)imageSize);
                    IntPtr icon = CreateIconFromResourceEx(
                        bits,
                        imageSize,
                        true,
                        IconResourceVersion,
                        frameWidth,
                        frameHeight,
                        LR_DEFAULTCOLOR);

                    if (icon != IntPtr.Zero)
                        return icon;
                }
                finally
                {
                    Marshal.FreeHGlobal(bits);
                }
            }

            return IntPtr.Zero;
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("TrayIconService", "Icon load failed", ex);
            return IntPtr.Zero;
        }
    }

    private static ushort ReadUInt16LE(byte[] data, int offset)
    {
        return (ushort)((uint)data[offset] | ((uint)data[offset + 1] << 8));
    }

    private static uint ReadUInt32LE(byte[] data, int offset)
    {
        return (uint)data[offset]
            | ((uint)data[offset + 1] << 8)
            | ((uint)data[offset + 2] << 16)
            | ((uint)data[offset + 3] << 24);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATAW
    {
        public uint cbSize;
        public IntPtr hwnd;
        public uint uID;
        public uint uFlags;
        public uint uCallbackMessage;
        public IntPtr hIcon;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szTip;

        public uint dwState;
        public uint dwStateMask;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
        public string szInfo;

        public uint uTimeoutOrVersion;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
        public string szInfoTitle;

        public uint dwInfoFlags;
        public Guid guidItem;
        public IntPtr hBalloonIcon;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("shell32.dll", EntryPoint = "Shell_NotifyIconW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool Shell_NotifyIconW(uint dwMessage, ref NOTIFYICONDATAW lpData);

    [DllImport("user32.dll", EntryPoint = "GetSystemMetrics", SetLastError = true)]
    private static extern int GetSystemMetrics(int nIndex);

    [DllImport("user32.dll", EntryPoint = "RegisterWindowMessageW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint RegisterWindowMessageW(string lpString);

    [DllImport("user32.dll", EntryPoint = "CreateIconFromResourceEx", SetLastError = true)]
    private static extern IntPtr CreateIconFromResourceEx(
        IntPtr pbBits,
        uint cb,
        [MarshalAs(UnmanagedType.Bool)] bool fIcon,
        uint dwVersion,
        int cxDesired,
        int cyDesired,
        uint uFlags);

    [DllImport("user32.dll", EntryPoint = "DestroyIcon", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    [DllImport("user32.dll", EntryPoint = "CreatePopupMenu", SetLastError = true)]
    private static extern IntPtr CreatePopupMenu();

    [DllImport("user32.dll", EntryPoint = "AppendMenuW", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AppendMenuW(IntPtr hMenu, uint uFlags, nuint uIDNewItem, string? lpNewItem);

    [DllImport("user32.dll", EntryPoint = "GetCursorPos", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll", EntryPoint = "SetForegroundWindow", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll", EntryPoint = "TrackPopupMenuEx", SetLastError = true)]
    private static extern int TrackPopupMenuEx(
        IntPtr hMenu,
        uint uFlags,
        int x,
        int y,
        IntPtr hwnd,
        IntPtr lptpm);

    [DllImport("user32.dll", EntryPoint = "PostMessageW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", EntryPoint = "DestroyMenu", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyMenu(IntPtr hMenu);
}

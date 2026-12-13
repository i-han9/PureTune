using System.IO;
using Microsoft.Win32;

namespace CloudLitePlayer.Services;

public sealed record StartupRegistrationStatus(bool IsEnabled, bool IsKnown, bool CanChange, string? Error = null);

public sealed record StartupRegistrationResult(bool Succeeded, StartupRegistrationStatus Status, string? Error = null);

/// <summary>
/// An opt-in, current-user Run entry. Reading settings never creates or repairs it;
/// only the explicit preference click calls SetEnabled. The stored command must
/// match this deployed executable before we may replace or remove our value.
/// </summary>
public sealed class StartupRegistrationService
{
    public const string BackgroundArgument = "--background";
    internal const string RunValueName = "PureTune.BackgroundStartup";
    private readonly IStartupRegistrationStore _store;
    private readonly Func<string?> _executablePath;
    private readonly Func<string, bool> _fileExists;

    public StartupRegistrationService()
        : this(new CurrentUserRunStore(), () => AppPaths.ExecutablePath, File.Exists) { }

    internal StartupRegistrationService(IStartupRegistrationStore store, Func<string?> executablePath,
        Func<string, bool> fileExists)
    {
        _store = store;
        _executablePath = executablePath;
        _fileExists = fileExists;
    }

    public static bool IsBackgroundLaunch(IEnumerable<string> arguments)
        => arguments.Any(a => a.Equals(BackgroundArgument, StringComparison.OrdinalIgnoreCase));

    public static bool IsInstallerLaunch(string? executablePath, IEnumerable<string> arguments)
    {
        string name = Path.GetFileNameWithoutExtension(executablePath ?? string.Empty);
        return arguments.Any(a => a.Equals("--install", StringComparison.OrdinalIgnoreCase)) ||
            name.Contains("安装包", StringComparison.OrdinalIgnoreCase) ||
            name.Contains("Setup", StringComparison.OrdinalIgnoreCase);
    }

    internal static string BuildCommand(string? executablePath)
    {
        if (string.IsNullOrWhiteSpace(executablePath) || !Path.IsPathFullyQualified(executablePath) ||
            executablePath.Any(c => c == '"' || char.IsControl(c)) ||
            !Path.GetExtension(executablePath).Equals(".exe", StringComparison.OrdinalIgnoreCase) ||
            Path.GetFileNameWithoutExtension(executablePath).Equals("dotnet", StringComparison.OrdinalIgnoreCase) ||
            IsInstallerLaunch(executablePath, []))
            throw new InvalidOperationException("请从已部署的 PureTune.exe 启用开机启动，不能注册安装器或 dotnet 主机。");

        string command = $"\"{Path.GetFullPath(executablePath)}\" {BackgroundArgument}";
        // Windows documents a 260-character limit for a Run value command line.
        if (command.Length > 260)
            throw new PathTooLongException("程序路径过长，Windows 启动项最多支持 260 个字符。请将 PureTune 放到较短的路径后再启用。");
        return command;
    }

    public StartupRegistrationStatus ReadStatus()
    {
        try
        {
            string command = BuildCommand(_executablePath());
            object? current = _store.ReadValue();
            if (current == null)
                return new(false, true, true);
            if (current is string value && string.Equals(value, command, StringComparison.OrdinalIgnoreCase))
                return new(true, true, true);
            return new(false, true, false, "同名启动项指向其他位置或命令，未改动它。请先在原 PureTune 副本中关闭开机启动。");
        }
        catch (Exception ex)
        {
            return new(false, false, false, $"无法读取开机启动状态：{ex.Message}");
        }
    }

    public StartupRegistrationResult SetEnabled(bool enabled)
    {
        var before = ReadStatus();
        if (!before.IsKnown || !before.CanChange)
            return new(false, before, before.Error);
        if (before.IsEnabled == enabled)
            return new(true, before);

        try
        {
            string? executablePath = _executablePath();
            string command = BuildCommand(executablePath);
            if (enabled && !_fileExists(executablePath!))
                throw new FileNotFoundException("当前程序路径不存在，无法创建启动项。");

            // Re-read immediately before mutation; never overwrite or delete an
            // unrelated command that happens to use our dedicated value name.
            object? current = _store.ReadValue();
            if (current != null && (current is not string value ||
                !string.Equals(value, command, StringComparison.OrdinalIgnoreCase)))
                throw new InvalidOperationException("启动项已被其他程序或副本更改，未覆盖或删除它。");

            if (enabled)
                _store.WriteValue(command);
            else if (current != null)
                _store.DeleteValue();

            var actual = ReadStatus();
            if (!actual.IsKnown || actual.IsEnabled != enabled)
                return new(false, actual, actual.Error ?? "Windows 未保留所请求的启动项，请检查启动应用设置或权限后重试。");
            return new(true, actual);
        }
        catch (Exception ex)
        {
            return new(false, ReadStatus(), $"无法更改开机启动：{ex.Message}");
        }
    }
}

internal interface IStartupRegistrationStore
{
    object? ReadValue();
    void WriteValue(string command);
    void DeleteValue();
}

internal sealed class CurrentUserRunStore : IStartupRegistrationStore
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public object? ReadValue()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
        return key?.GetValue(StartupRegistrationService.RunValueName, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
    }

    public void WriteValue(string command)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKeyPath, writable: true)
            ?? throw new IOException("无法打开当前用户的 Windows 启动项。");
        key.SetValue(StartupRegistrationService.RunValueName, command, RegistryValueKind.String);
    }

    public void DeleteValue()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
        key?.DeleteValue(StartupRegistrationService.RunValueName, throwOnMissingValue: false);
    }
}

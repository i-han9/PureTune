using System.Net.NetworkInformation;
using System.Windows;
using System.Windows.Threading;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;
using Microsoft.Win32;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private readonly DispatcherTimer _sessionTimer = new(DispatcherPriority.Background)
        { Interval = TimeSpan.FromHours(6) };
    private SessionCheckQueue? _sessionChecks;

    private void RecheckLoginSwitch_Click(object sender, RoutedEventArgs e)
    {
        _settings.RecheckLogin = RecheckLoginSwitch.IsChecked == true;
        AppSettingsService.SaveAsync(_settings);
        if (!_settings.RecheckLogin)
        {
            StopSessionChecks();
            return;
        }
        StartSessionChecks();
        QueueSessionCheck();
    }

    private void StartSessionChecks()
    {
        if (_sessionChecks != null || _isReallyExiting) return;
        _sessionChecks = new(CheckSessionsAsync, TimeSpan.FromSeconds(2));
        _sessionTimer.Tick += SessionTimer_Tick;
        _sessionTimer.Start();
        NetworkChange.NetworkAvailabilityChanged += SessionNetworkChanged;
        SystemEvents.PowerModeChanged += SessionPowerChanged;
    }

    private void StopSessionChecks()
    {
        if (_sessionChecks == null) return;
        _sessionTimer.Stop();
        _sessionTimer.Tick -= SessionTimer_Tick;
        NetworkChange.NetworkAvailabilityChanged -= SessionNetworkChanged;
        SystemEvents.PowerModeChanged -= SessionPowerChanged;
        _sessionChecks.Dispose();
        _sessionChecks = null;
    }

    private void SessionTimer_Tick(object? sender, EventArgs e) => QueueSessionCheck();
    private void SessionNetworkChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        if (e.IsAvailable && !Dispatcher.HasShutdownStarted) Dispatcher.InvokeAsync(QueueSessionCheck);
    }

    private void SessionPowerChanged(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Resume && !Dispatcher.HasShutdownStarted) Dispatcher.InvokeAsync(QueueSessionCheck);
    }

    private void QueueSessionCheck()
    {
        if (!_isReallyExiting && _sessionChecks != null) _ = _sessionChecks.RequestAsync();
    }

    private async Task CheckSessionsAsync(CancellationToken ct)
    {
        try
        {
            if (_isReallyExiting || !_qq.HasCookie && !_api.HasSavedLoginTicket) return;
            await Task.WhenAll(CheckQqSessionAsync(ct), CheckNeteaseSessionAsync(ct));
            if (_isReallyExiting || ct.IsCancellationRequested) return;
            UpdateSourceVisuals();
            if (SettingsOverlay.Visibility == Visibility.Visible) RefreshSettingsDynamicInfo();
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception ex) { DiagnosticLogger.Warn("Login", $"Session check: {ex.GetType().Name}"); }
    }

    private async Task CheckQqSessionAsync(CancellationToken ct)
    {
        if (!_qq.HasCookie) return;
        long generation = _qq.LoginGeneration;
        bool missing = string.IsNullOrEmpty(_qq.Nickname);
        if (!await _qq.CheckSavedProfileAsync(ct) || _isReallyExiting || ct.IsCancellationRequested ||
            generation != _qq.LoginGeneration || !_qq.HasCookie || _activeSource != MusicSource.QQ) return;
        RenderQqHeader(true);
        if (missing) await LoadQQLibraryAsync(quiet: true);
    }

    private async Task CheckNeteaseSessionAsync(CancellationToken ct)
    {
        if (!_api.HasSavedLoginTicket || _profileRetryScheduled) return;
        long previous = _api.CurrentUser.UserId;
        bool restoring = _api.LastProfileRefreshTransientError;
        var profile = await _api.RefreshUserProfileAsync(ct);
        if (_isReallyExiting || ct.IsCancellationRequested || _api.LastProfileRefreshTransientError ||
            !_api.HasSavedLoginTicket || !ReferenceEquals(_api.CurrentUser, profile) ||
            _activeSource != MusicSource.Netease) return;
        if (previous != profile.UserId || restoring) await ApplyUserProfileAsync(profile);
        else if (profile.IsLoggedIn) RenderUserHeader(profile);
    }
}

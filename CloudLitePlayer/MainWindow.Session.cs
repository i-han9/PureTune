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
            long qqLogin = _qq.LoginGeneration;
            long neteaseLogin = _api.SessionRevision;
            TimeSpan[] delays = [TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(20)];
            await Task.WhenAll(
                SessionCheckQueue.RetryTransientAsync(() => CheckQqSessionAsync(qqLogin, ct), ct, delays),
                SessionCheckQueue.RetryTransientAsync(() => CheckNeteaseSessionAsync(neteaseLogin, ct), ct, delays));
            if (_isReallyExiting || ct.IsCancellationRequested) return;
            UpdateSourceVisuals();
            if (SettingsOverlay.Visibility == Visibility.Visible) RefreshSettingsDynamicInfo();
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception ex) { DiagnosticLogger.Warn("Login", $"Session check: {ex.GetType().Name}"); }
    }

    private async Task<bool> CheckQqSessionAsync(long generation, CancellationToken ct)
    {
        if (_isReallyExiting || !_qq.IsCurrentLogin(generation)) return false;
        bool missing = string.IsNullOrEmpty(_qq.Nickname);
        var result = await _qq.CheckSavedProfileStatusAsync(ct);
        if (_isReallyExiting || ct.IsCancellationRequested || !_qq.IsCurrentLogin(generation)) return false;
        if (result == QQMusicApiClient.ProfileCheck.TransientFailure) return true;
        if (result != QQMusicApiClient.ProfileCheck.Updated) return false;
        UpdateSourceVisuals();
        if (_activeSource != MusicSource.QQ) return false;
        RenderQqHeader(true);
        _ = LoadUserAvatarAsync(_qq.AvatarUrl);
        if (missing) await LoadQQLibraryAsync(quiet: true);
        return false;
    }

    private async Task<bool> CheckNeteaseSessionAsync(long revision, CancellationToken ct)
    {
        if (_isReallyExiting || !_api.HasSavedLoginTicket || revision != _api.SessionRevision) return false;
        if (_profileRetryScheduled) return true;
        long previous = _api.CurrentUser.UserId;
        bool restoring = _api.LastProfileRefreshTransientError;
        var profile = await _api.RefreshUserProfileAsync(ct);
        if (_isReallyExiting || ct.IsCancellationRequested || !_api.HasSavedLoginTicket ||
            !ReferenceEquals(_api.CurrentUser, profile)) return false;
        if (_api.LastProfileRefreshTransientError) return true;
        UpdateSourceVisuals();
        if (_activeSource != MusicSource.Netease) return false;
        if (previous != profile.UserId || restoring) await ApplyUserProfileAsync(profile);
        else if (profile.IsLoggedIn)
        {
            RenderUserHeader(profile);
            _ = LoadUserAvatarAsync(profile.AvatarUrl);
        }
        return false;
    }
}

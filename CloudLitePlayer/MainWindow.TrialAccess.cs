using System.Windows;
using System.Windows.Controls;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private readonly Dictionary<MusicSource, TrialSnapshot> _trialSnapshots = new();
    private CancellationTokenSource? _trialChecks;
    private TrackItem? _trialTarget;
    private bool _trialObserved;
    private bool _checkingAccess;
    private long _trialObservation;
    private long _trialLoginStamp;
    private Task<UserProfile>? _neteaseProfile;
    private long _neteaseProfileStamp;
    private Task<bool>? _qqProfile;

    // 启动、切换平台和首曲受限时共享尚未完成的资料请求。退出或换号后不复用。
    private Task<UserProfile> LoadNeteaseProfileAsync()
    {
        long stamp = _api.LoginStamp;
        if (_neteaseProfile is { IsCompleted: false } && _neteaseProfileStamp == stamp) return _neteaseProfile;
        _neteaseProfileStamp = stamp;
        return _neteaseProfile = _api.RefreshUserProfileAsync();
    }

    private Task<bool> LoadQqProfileAsync() => _qqProfile is { IsCompleted: false }
        ? _qqProfile : _qqProfile = _qq.LoadProfileAsync();

    private void QqLoginChanged()
    {
        _qqProfile = null;
        _playbackRevisions.Advance(MusicSource.QQ);
        InvalidatePlaybackArtifacts(MusicSource.QQ);
    }

    private int TrialMode(MusicSource source) =>
        source == MusicSource.QQ ? _settings.QqTrialReminder : _settings.NeteaseTrialReminder;

    private string? TrialAccount(MusicSource source)
    {
        if (source == MusicSource.QQ)
        {
            if (!TrialSnapshot.MayNotify(TrialMode(source), source, _activeSource,
                _qq.IsVip, _qq.HasCookie && _qq.HasCheckedMembership)) return null;
            return _qq.AccountCacheKey is { } key && key != "anon" ? key : null;
        }
        var user = _api.CurrentUser;
        return TrialSnapshot.MayNotify(TrialMode(source), source, _activeSource,
            user.IsSvip || user.VipType > 0, user.IsLoggedIn && user.TrialMembershipKnown)
            ? user.UserId.ToString() : null;
    }

    private TrialSnapshot? RecentTrial(MusicSource source)
    {
        if (!_trialSnapshots.TryGetValue(source, out var item)) return null;
        if (item.IsValid(TrialAccount(source), IsPlaybackCurrent(item.Key), DateTimeOffset.UtcNow))
            return item;
        _trialSnapshots.Remove(source);
        return null;
    }

    private void BeginTrialObservation(TrackItem track)
    {
        StopTrialChecks();
        ++_trialObservation;
        _trialLoginStamp = track.Source == MusicSource.Netease ? _api.LoginStamp : 0;
        _trialTarget = track;
        _trialObserved = false;
        if (CurrentTrial() is { } previous) ScheduleTrialChecks(previous);
        RefreshTrialIndicators();
    }

    private void ObserveTrialDuration(TimeSpan pos, TimeSpan duration)
    {
        // 不在 50ms 的播放回调内反复查询账号、分配对象或发送请求。
        if (_trialObserved || pos.TotalSeconds < 0.5 || duration.TotalSeconds <= 0 ||
            _player.CurrentTrack is not { } track || !ReferenceEquals(track, _trialTarget)) return;
        _trialObserved = true;
        if (TrialMode(track.Source) == 0 || track.Source == MusicSource.Local || track.CloudSongId > 0) return;
        if (TrialSnapshot.IsPreview(track.DurationMs, duration.TotalSeconds))
            NoteRestriction(track, CapturePlaybackKey(track));
        else if (TrialSnapshot.IsFull(track.DurationMs, duration.TotalSeconds) && CurrentTrial() is { Playable: false } item)
            NotePlayable(item);
    }

    private TrialSnapshot? CurrentTrial() =>
        _trialTarget is { } target && RecentTrial(target.Source) is { } entry &&
        entry.Key.IsTrack(target) && entry.Track.ExternalId == target.ExternalId ? entry : null;

    private bool NoteRestriction(TrackItem track, PlaybackCacheKey key, bool allowProfileCheck = true)
    {
        if (!ReferenceEquals(_trialTarget, track) || !IsPlaybackCurrent(key) || _isReallyExiting ||
            (track.Source == MusicSource.Netease && _trialLoginStamp != _api.LoginStamp) ||
            !TrialSnapshot.InScope(TrialMode(track.Source), track.Source, _activeSource)) return false;
        if (TrialAccount(track.Source) is not { } account)
        {
            // 资料未到之前保留普通错误，不以缓存资料推断用户是否为会员。
            if (allowProfileCheck) _ = ReevaluateRestrictionAsync(track, key, _trialObservation);
            return false;
        }
        var previous = CurrentTrial();
        var item = new TrialSnapshot(key, account, track, DateTimeOffset.UtcNow);
        _trialSnapshots[track.Source] = item;
        RefreshTrialIndicators();
        if (previous is not { Playable: false })
            ShowToast("本曲播放受限，可在官方 App 查看免费听活动。领取后点右上角检查");
        ScheduleTrialChecks(item);
        return true;
    }

    private async Task ReevaluateRestrictionAsync(TrackItem track, PlaybackCacheKey key, long observation)
    {
        try
        {
            if (track.Source == MusicSource.QQ && _qq.HasCookie && !_qq.HasCheckedMembership)
                await LoadQqProfileAsync();
            else if (track.Source == MusicSource.Netease && _api.HasSavedLoginTicket &&
                !_api.CurrentUser.TrialMembershipKnown && !_api.CurrentUser.IsSvip && _api.CurrentUser.VipType <= 0)
                await LoadNeteaseProfileAsync();
            else return;

            await Task.Yield();
            if (_isReallyExiting || observation != _trialObservation || !ReferenceEquals(_trialTarget, track)) return;
            // 同一保存票据首次拿到用户 ID 会使播放地址缓存失效。仅允许同一次登录的观察继续。
            if (track.Source == MusicSource.Netease)
            {
                if (_trialLoginStamp != _api.LoginStamp) return;
                key = key with { NeteaseSessionRevision = _api.SessionRevision };
            }
            NoteRestriction(track, key, allowProfileCheck: false);
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            // 用户资料暂不可用时保持静默。
        }
    }

    private void NotePlayable(TrialSnapshot item)
    {
        if (!ReferenceEquals(CurrentTrial(), item)) return;
        var updated = item with { Playable = true, At = DateTimeOffset.UtcNow };
        _trialSnapshots[item.Key.Source] = updated;
        RefreshTrialIndicators();
        ShowToast("本曲已可播放，其他歌曲和剩余时长请以官方 App 为准");
        ScheduleTrialChecks(updated);
    }

    private void StopTrialChecks()
    {
        _trialChecks?.Cancel();
        _trialChecks = null;
        _checkingAccess = false;
    }

    private void ScheduleTrialChecks(TrialSnapshot item)
    {
        StopTrialChecks();
        _trialChecks = new CancellationTokenSource();
        _ = RunTrialChecksAsync(item, _trialChecks);
    }

    private async Task RunTrialChecksAsync(TrialSnapshot item, CancellationTokenSource scope)
    {
        using (scope)
        {
            try
            {
                if (!item.Playable && _settings.RecheckTrialAccess)
                {
                    foreach (int seconds in new[] { 15, 30, 60 })
                    {
                        await Task.Delay(TimeSpan.FromSeconds(seconds), scope.Token);
                        if (!ReferenceEquals(CurrentTrial(), item) || _isReallyExiting) break;
                        await CheckTrialAsync(item, scope.Token, manual: false);
                    }
                }
                TimeSpan remaining = item.At.AddMinutes(5) - DateTimeOffset.UtcNow;
                if (remaining > TimeSpan.Zero) await Task.Delay(remaining, scope.Token);
                RefreshTrialIndicators();
            }
            catch (OperationCanceledException) when (scope.IsCancellationRequested) { }
            finally { if (ReferenceEquals(_trialChecks, scope)) _trialChecks = null; }
        }
    }

    private async Task CheckTrialAsync(TrialSnapshot item, CancellationToken token, bool manual)
    {
        if (_checkingAccess || !ReferenceEquals(CurrentTrial(), item) || _isReallyExiting) return;
        _checkingAccess = true;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(10));
        try
        {
            // 仅复用正常的标准音质解析，不打开音频，也不改变用户首选音质。
            var result = await ResolvePlayUrlAsync(item.Track, item.Key with { Quality = AudioQuality.Standard },
                timeout.Token, forceRefresh: true);
            if (timeout.IsCancellationRequested || !ReferenceEquals(CurrentTrial(), item)) { RefreshTrialIndicators(); return; }
            if (!string.IsNullOrWhiteSpace(result.Url))
            {
                if (_prefetchedUrl?.Resolution.Key.IsTrack(item.Track) == true) _prefetchedUrl = null;
                NotePlayable(item);
            }
            else if (manual) ShowToast(result.Error ?? "尚未确认本曲可播放");
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            if (manual && !token.IsCancellationRequested && ReferenceEquals(CurrentTrial(), item))
                ShowToast("暂时无法确认播放状态，请稍后再试");
        }
        finally { if (!token.IsCancellationRequested) _checkingAccess = false; }
    }

    private async void TrialBadge_Click(object sender, RoutedEventArgs e)
    {
        if (CurrentTrial() is not { } item) { RefreshTrialIndicators(); return; }
        if (item.Playable) { ShowToast("请重新播放本曲。此结果不代表其他歌曲或剩余时长"); return; }
        if (_trialChecks == null) ScheduleTrialChecks(item);
        if (_trialChecks is { } scope) await CheckTrialAsync(item, scope.Token, manual: true);
    }

    private void ClearTrialState(MusicSource source)
    {
        if (_trialTarget?.Source == source)
        {
            ++_trialObservation;
            StopTrialChecks();
            _trialTarget = null;
        }
        _trialSnapshots.Remove(source);
        RefreshTrialIndicators();
    }

    private void RefreshTrialIndicators()
    {
        if (TrialBadge == null || _isReallyExiting) return;
        if (CurrentTrial() is { } item)
        {
            TrialBadge.Content = (item.Key.Source == MusicSource.QQ ? "QQ · " : "网易云 · ") +
                (item.Playable ? "本曲可播" : "检查免费听");
            TrialBadge.ToolTip = $"《{item.Track.Name}》 · " + (item.Playable
                ? "最近一次检查已返回播放地址" : "在官方 App 领取免费听后点击重新检查");
            TrialBadge.Visibility = Visibility.Visible;
        }
        else
        {
            TrialBadge.Visibility = Visibility.Collapsed;
            TrialBadge.ToolTip = null;
        }
        if (_isSettingsOpen) LoadTrialSettings();
    }

    private void LoadTrialSettings()
    {
        void Fill(MusicSource source, Button mode, TextBlock info)
        {
            mode.Content = TrialMode(source) switch { 1 => "仅本平台", 2 => "全局提醒", _ => "关闭" };
            info.Text = RecentTrial(source) is { } item
                ? $"{item.At.LocalDateTime:HH:mm:ss} · 《{item.Track.Name}》 · " + (item.Playable ? "已取得播放地址" : "播放受限")
                : "暂无本次登录的近期状态";
        }
        Fill(MusicSource.Netease, NeteaseTrialMode, NeteaseTrialInfo);
        Fill(MusicSource.QQ, QqTrialMode, QqTrialInfo);
        TrialAuto.IsChecked = _settings.RecheckTrialAccess;
    }

    private static MusicSource TrialSource(object sender) =>
        ((Button)sender).Tag as string == "Qq" ? MusicSource.QQ : MusicSource.Netease;

    private void TrialMode_Click(object sender, RoutedEventArgs e)
    {
        var source = TrialSource(sender);
        int next = TrialMode(source) switch { 0 => 1, 1 => 2, _ => 0 };
        if (source == MusicSource.QQ) _settings.QqTrialReminder = next;
        else _settings.NeteaseTrialReminder = next;
        if (next == 0) ClearTrialState(source);
        RefreshTrialIndicators();
        ScheduleDebouncedSettingsSave();
    }

    private void TrialClear_Click(object sender, RoutedEventArgs e) => ClearTrialState(TrialSource(sender));

    private void TrialAuto_Click(object sender, RoutedEventArgs e)
    {
        _settings.RecheckTrialAccess = TrialAuto.IsChecked == true;
        if (CurrentTrial() is { } item) ScheduleTrialChecks(item);
        else StopTrialChecks();
        ScheduleDebouncedSettingsSave();
    }
}

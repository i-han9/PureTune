using System.Net.Http.Json;
using CloudLitePlayer.Services;

internal static class Program
{
    private sealed class Fake(Func<CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
            => send(ct);
    }

    private static Task<HttpResponseMessage> Json(object value)
        => Task.FromResult(new HttpResponseMessage { Content = JsonContent.Create(value, options: System.Text.Json.JsonSerializerOptions.Default) });

    private static int _count;
    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
        _count++;
    }

    private static async Task CheckQueueAsync()
    {
        int calls = 0;
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var released = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var queue = new SessionCheckQueue(async ct =>
        {
            calls++;
            entered.TrySetResult();
            await released.Task.WaitAsync(ct);
        }, TimeSpan.FromMilliseconds(30));
        var first = queue.RequestAsync();
        Check(first == queue.RequestAsync(), "唤醒和联网合并");
        await entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
        Check(first == queue.RequestAsync() && first == queue.RequestAsync() && calls == 1, "单次执行");
        released.SetResult();
        await first;
        Check(calls == 2, "执行时再次联网只补一次");

        var stopped = new SessionCheckQueue(_ => throw new InvalidOperationException(), TimeSpan.FromSeconds(1));
        var pending = stopped.RequestAsync();
        stopped.Dispose();
        await pending;
        Check(stopped.RequestAsync().IsCompletedSuccessfully, "关停后拒绝重启");
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var active = new SessionCheckQueue(async ct =>
        {
            started.SetResult();
            await Task.Delay(Timeout.Infinite, ct);
        }, TimeSpan.FromMilliseconds(1));
        var running = active.RequestAsync();
        await started.Task.WaitAsync(TimeSpan.FromSeconds(3));
        active.Dispose();
        await running.WaitAsync(TimeSpan.FromSeconds(3));
        Check(running.IsCompletedSuccessfully, "关停时取消正在执行的任务");
    }

    private static async Task CheckQqAsync()
    {
        bool offline = false;
        using var qq = new QQMusicApiClient(new Fake(_ => offline ? throw new HttpRequestException()
            : Json(new { req_1 = new { code = 0, data = new { Info = new { BaseInfo = new { Name = "mock", Avatar = "https://example.invalid/a" } } } } })));
        Check(!await qq.CheckSavedProfileAsync(default), "未登录跳过 QQ");
        qq.SaveCookieString("qm_keyst=fake;uin=112233");
        Check(await qq.CheckSavedProfileAsync(default) && qq.Nickname == "mock", "QQ 恢复资料");
        offline = true;
        Check(!await qq.CheckSavedProfileAsync(default) && qq.HasCookie && qq.Nickname == "mock", "QQ 弱网保留资料");

        using var renewal = new QQMusicApiClient(new Fake(_ =>
            Json(new { req_1 = new { code = 0, data = new { musickey = "updated" } } })));
        renewal.SaveCookieString("qm_keyst=fake;refresh_key=fake");
        Check(await renewal.TryRefreshSessionAsync() && renewal.HasCookie, "原有续期路径");

        var response = new TaskCompletionSource<HttpResponseMessage>();
        using var late = new QQMusicApiClient(new Fake(_ => response.Task));
        late.SaveCookieString("qm_keyst=first");
        var check = late.CheckSavedProfileAsync(default);
        late.SaveCookieString("qm_keyst=second");
        response.SetResult(await Json(new { req_1 = new { code = 0, data = new { Info = new { BaseInfo = new { Name = "old" } } } } }));
        Check(!await check && late.Nickname.Length == 0 && late.HasCookie, "旧账号回复不得覆盖新账户");

        var pending = new TaskCompletionSource<HttpResponseMessage>();
        int calls = 0;
        using var auth = new QQMusicApiClient(new Fake(_ => { calls++; return pending.Task; }));
        auth.SaveCookieString("qm_keyst=fake;refresh_key=fake");
        var refresh = auth.TryRefreshSessionAsync(force: true);
        var concurrent = auth.TryRefreshSessionAsync(force: true);
        Check(calls == 1, "QQ 续期串行");
        auth.ClearCookie();
        pending.SetResult(await Json(new { req_1 = new { code = 0, data = new { musickey = "old" } } }));
        Check(!await refresh && !await concurrent && !auth.HasCookie && calls == 1, "退出后不恢复旧会话");
    }

    private static async Task CheckQqAccountChangesAsync()
    {
        var info = new Dictionary<string, object>
        {
            ["BaseInfo"] = new { Name = "alpha", Avatar = "https://example.invalid/a", EncryptedUin = "A" },
            ["Icons"] = new[] { new { IconURL = "https://example.invalid/svip.png" } }
        };
        using var qq = new QQMusicApiClient(new Fake(_ =>
            Json(new { req_1 = new { code = 0, data = new { Info = info } } })));
        qq.SaveCookieString("qm_keyst=first;uin=123456");
        Check(await qq.LoadProfileAsync() && qq.IsVip && qq.Nickname == "alpha", "会员资料加载");
        var key = qq.AccountCacheKey;
        Check(!qq.SaveCookieString("uin=999999") && qq.AccountCacheKey == key && qq.IsVip, "无效输入不污染旧账号");
        info.Remove("Icons");
        Check(await qq.LoadProfileAsync() && qq.IsVip, "缺失图标列表不撤销已知身份");
        info["Icons"] = Array.Empty<object>();
        Check(await qq.LoadProfileAsync() && !qq.IsVip && qq.VipLabel.Length == 0, "明确空列表撤销旧会员");
        info.Remove("Icons");
        info["NewIconInfo"] = new { iconlist = new[] { new { Helptxt = "绿钻" } } };
        Check(await qq.CheckSavedProfileAsync(default) && qq.IsVip, "新图标恢复会员");
        Check(qq.SaveCookieString("qqmusic_key=second;uin=234567") && qq.HasCookie, "直接切号");
        Check(!qq.IsVip && qq.VipLabel.Length == 0 && qq.Nickname.Length == 0 &&
              qq.AvatarUrl.Length == 0 && !qq.ProfileSyncedThisSession && qq.AccountCacheKey != key, "清理前账号身份");
        info["BaseInfo"] = new { Name = "beta", Avatar = "https://example.invalid/b", EncryptedUin = "B" };
        info["NewIconInfo"] = new { iconlist = Array.Empty<object>() };
        Check(await qq.LoadProfileAsync() && !qq.IsVip && qq.Nickname == "beta", "新账号非会员");
        info["NewIconInfo"] = new { iconlist = new[] { new { Helptxt = "绿钻" } } };
        Check(await qq.LoadProfileAsync() && qq.IsVip, "同一账号重新成为会员");
        info["NewIconInfo"] = new { iconlist = Array.Empty<object>() };
        Check(await qq.LoadProfileAsync() && !qq.IsVip && qq.VipLabel.Length == 0, "新格式空列表撤销会员");
    }

    private static async Task CheckNeteaseAsync()
    {
        bool offline = false;
        using var ne = new NeteaseApiClient(new Fake(_ => offline ? throw new HttpRequestException()
            : Json(new { code = 200, profile = new { userId = 11, nickname = "sample" } })));
        Check((await ne.LoginWithCookieAsync("MUSIC_U=fake")).Ok, "网易云测试账号");
        offline = true;
        var user = await ne.RefreshUserProfileAsync();
        Check(ne.LastProfileRefreshTransientError && ne.HasSavedLoginTicket && user.UserId == 11, "网易云弱网保留资料");
        offline = false;
        user = await ne.RefreshUserProfileAsync();
        Check(!ne.LastProfileRefreshTransientError && user.UserId == 11, "网易云恢复");
        ne.Logout();
        Check(!ne.HasSavedLoginTicket && !ne.CurrentUser.IsLoggedIn, "网易云退出");
    }

    private static async Task Main()
    {
        AppContext.SetSwitch("CloudLitePlayer.DisableDiagnosticLog", true);
        await CheckQueueAsync();
        await CheckQqAsync();
        await CheckQqAccountChangesAsync();
        await CheckNeteaseAsync();
        Console.WriteLine($"SessionChecks passed: {_count}");
    }
}

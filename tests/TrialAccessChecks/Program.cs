using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

int count = 0;
void Check(bool ok, string name)
{
    if (!ok) throw new Exception(name);
    count++;
}

var defaults = new AppSettings();
Check(defaults.NeteaseTrialReminder == 0 && defaults.QqTrialReminder == 0 && !defaults.RecheckTrialAccess, "默认关闭");
foreach (var source in new[] { MusicSource.QQ, MusicSource.Netease })
{
    var other = source == MusicSource.QQ ? MusicSource.Netease : MusicSource.QQ;
    bool Allowed(int mode, MusicSource active, bool paid = false, bool verified = true) =>
        TrialSnapshot.MayNotify(mode, source, active, paid, verified);
    Check(!Allowed(0, source), "关闭");
    Check(Allowed(1, source) && !Allowed(1, other), "本平台");
    Check(Allowed(2, other), "全局");
    Check(!Allowed(2, source, paid: true), "会员静默");
    Check(!Allowed(2, source, verified: false), "未知静默");
    Check(!Allowed(99, source), "未知设置");
    var now = DateTimeOffset.UtcNow;
    var key = new PlaybackCacheKey(source, 42, AudioQuality.Standard, 1);
    var snap = new TrialSnapshot(key, "user1", new TrackItem { Id = 42, Source = source }, now);
    Check(snap.IsValid("user1", true, now), "当前账号");
    Check(!snap.IsValid("user2", true, now), "切号");
    Check(!snap.IsValid(null, true, now), "退出");
    Check(!snap.IsValid("user1", false, now), "旧请求");
    Check(!snap.IsValid("user1", true, now.AddMinutes(5)), "过期");
    Check(!snap.IsValid("user1", true, now.AddSeconds(-1)), "时间倒退");
    Check(!key.IsTrack(new TrackItem { Id = 42, Source = other }), "同 ID 跨平台");
}
Check(!TrialSnapshot.MayNotify(2, MusicSource.Local, MusicSource.Local, false, true), "本地文件");
Check(TrialSnapshot.IsPreview(240000, 30), "试听");
Check(!TrialSnapshot.IsPreview(30000, 30), "短曲");
Check(!TrialSnapshot.IsPreview(180000, 0), "未知长度");
Check(!TrialSnapshot.IsFull(180000, 30), "不得误报试听");
Check(TrialSnapshot.IsFull(180000, 179.5), "完整时长");
Console.WriteLine($"通过 {count} 项权限提醒和快照检查");

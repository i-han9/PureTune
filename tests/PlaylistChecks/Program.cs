using System.IO;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

static void Check(bool pass, string title)
{
    if (!pass) throw new Exception("FAILED: " + title);
}

var ne = new TrackItem { Id = 11, Name = "第一首" };
var qq = new TrackItem { Id = -11, Source = MusicSource.QQ, Name = "第二首", ExternalId = "mid" };
var source = new PlaylistItem { Id = 101, Name = "source", IsMine = true, IsLikedPlaylist = false };
var target = new PlaylistItem { Id = 102, Name = "target", IsMine = true, IsLikedPlaylist = false };
var qqList = new PlaylistItem { Id = -11, IsMine = true, Source = MusicSource.QQ, ExternalKind = 8, ExternalId = "11" };
var files = Path.Combine(Path.GetTempPath(), "PlaylistChecks-" + Guid.NewGuid().ToString("N"));
var local = new TrackItem { Source = MusicSource.Local, Id = 11, ExternalId = Path.Combine(files, "demo.wav") };
try
{
    var store = new DevicePlaylistStore(files);
    var item = store.Create("混合清单");
    foreach (var t in new[] { ne, qq, local })
        Check(store.Change(item.Key, t, true) && !store.Change(item.Key, t, true), "identity / dedup");
    var loaded = new DevicePlaylistStore(files).Lists().Single();
    Check(loaded.Tracks.Count == 3 && loaded.Tracks[1].ExternalId == "mid" &&
        loaded.Tracks[2].ExternalId == local.ExternalId, "restart / source IDs / paths");
    Check(store.Change(item.Key, ne, false), "remove reference");
    var remaining = store.Read(item.Key).Tracks;
    Check(remaining.Count == 2 && remaining[0].Source == MusicSource.QQ && remaining[0].ExternalId == "mid" &&
        remaining[1].Source == MusicSource.Local && remaining[1].ExternalId == local.ExternalId,
        "only the selected NetEase reference is removed");
    await Task.WhenAll(Enumerable.Range(100, 24).Select(id => Task.Run(() =>
        new DevicePlaylistStore(files).Change(item.Key, new TrackItem { Id = id }, true))));
    Check(store.Read(item.Key).Tracks.Skip(2).Select(t => t.Id).Order()
        .SequenceEqual(Enumerable.Range(100, 24).Select(x => (long)x)), "concurrent store instances");
    var key = DevicePlaylistStore.Overlay(qqList, "abc");
    Check(store.Change(key, ne, true) && store.Read(DevicePlaylistStore.Overlay(qqList, "def")).Tracks.Count == 0, "account scope");
    Check(store.Change(DevicePlaylistStore.Overlay(source, "101"), qq, true), "QQ on NetEase");
    try { store.Change(key, qq, true); throw new Exception("same platform overlaid"); }
    catch (InvalidOperationException) { }
    try { store.Read("../elsewhere"); throw new Exception("unsafe key"); }
    catch (InvalidDataException) { }
    store.Delete(item.Key);
    Check(!store.Lists().Any() && store.Read(key).Tracks.Count == 1, "local delete scope");
    var path = Path.Combine(files, key + ".json");
    File.WriteAllText(path, "{");
    try { store.Change(key, ne, false); throw new Exception("corrupt overlay overwritten"); }
    catch (System.Text.Json.JsonException) { }
    Check(File.ReadAllText(path) == "{", "damaged data preserved");
}
finally { if (Directory.Exists(files)) Directory.Delete(files, recursive: true); }

foreach (string mode in new[] { "copy", "lost", "duplicate", "stale", "relogin", "partial", "no-ack", "timeout", "remove-lost", "delete-fail", "read-only", "cross", "synthetic", "local", "add", "remove" })
{
    bool loggedIn = true;
    Dictionary<long, List<TrackItem>> data = new() { [source.Id] = [ne], [target.Id] = mode == "duplicate" ? [ne] : [] };
    List<string> writes = [];
    int reads = 0;
    var editor = new PlaylistSongEditor(() => loggedIn,
        () => Task.FromResult(new List<PlaylistItem>(mode == "stale" ? [source] : [source, target, qqList])),
        p =>
        {
            reads++;
            if (mode == "partial" && reads == 3) throw new InvalidDataException();
                return Task.FromResult(data[p.Id].ToList());
        },
        (p, song, add) =>
        {
            writes.Add(add ? "+" : "-");
            if (mode == "timeout") throw new TimeoutException();
            if (mode == "relogin") loggedIn = false;
            if (add) data[p.Id].Add(song);
            else if (mode == "delete-fail") throw new IOException();
            else if (mode == "remove-lost") { data[p.Id].Remove(song); throw new TimeoutException(); }
            else data[p.Id].Remove(song);
            if (mode == "lost") throw new TimeoutException();
            return Task.FromResult(mode != "no-ack");
        },
        (_, _) => { });
    var track = mode switch
    {
        "cross" => qq, "local" => local,
        "synthetic" => new TrackItem { Source = MusicSource.QQ, Id = -11, IsSyntheticQqId = true },
        _ => ne
    };
    var from = mode switch
    {
        "add" or "synthetic" => null, "read-only" => new PlaylistItem { Id = 101 }, _ => source
    };
    var result = await editor.EditAsync(track, from, mode switch { "remove" or "remove-lost" or "delete-fail" => null, "synthetic" => qqList, _ => target });
    string expected = mode switch
    {
        "remove" or "remove-lost" or "delete-fail" => "-",
        "relogin" or "partial" or "no-ack" or "timeout" or "copy" or "lost" or "add" => "+", _ => ""
    };
    Check(string.Concat(writes) == expected, mode + " write order");
    Check((data[source.Id].Count == 0) == (mode is "remove-lost" or "remove"), mode + " source retention");
    if (mode is "no-ack" or "lost" or "copy") Check(result.StartsWith("已复制"), mode + " verified copy");
    if (mode is "remove-lost" or "remove") Check(result.StartsWith("已从"), mode + " verified removal");
    if (mode is "relogin" or "partial" or "timeout" or "delete-fail") Check(!result.StartsWith("已"), mode + " unconfirmed");
}
Check(!PlaylistSongEditor.CanEdit(new() { Id = 1, IsMine = true, IsLikedPlaylist = true }) &&
    !PlaylistSongEditor.CanEdit(new() { Id = -1, Source = MusicSource.QQ, IsMine = true, ExternalKind = 201, ExternalId = "1" }),
    "both liked lists are read-only");

static async Task Reject(Func<Task<List<TrackItem>>> read)
{
    try { await read(); throw new Exception("incomplete data accepted"); }
    catch (InvalidDataException) { }
}

// The same gate is used for authenticated edits, QR completion, logout and background renewal.
var gate = new PlaylistSessionGate();
var identity = "A";
async Task Switch()
{
    using var lease = await gate.EnterAsync();
    identity = "B";
}
Task change;
using (await gate.EnterAsync())
{
    change = Switch();
    await Task.Yield();
    Check(identity == "A" && !change.IsCompleted, "switch cannot change account during write");
}
await change;
Check(identity == "B", "account change resumes after mutation");

int lookups = 0, mutations = 0;
var reused = new PlaylistItem { Id = -12, IsMine = true, Source = MusicSource.QQ, ExternalKind = 8, ExternalId = "12" };
var guarded = new PlaylistSongEditor(() => true,
    () => Task.FromResult(new List<PlaylistItem> { ++lookups == 1 ? qqList : reused }),
    _ => Task.FromResult(new List<TrackItem>()),
    (_, _, _) => { mutations++; return Task.FromResult(true); }, (_, _) => { });
await guarded.EditAsync(qq, null, qqList);
Check(lookups == 2 && mutations == 0, "QQ directory reused after initial read");

var version = new PlaylistCacheRevision();
long stale = version.Version;
long fresh = version.Advance();
int stored = 0;
version.Write(fresh, () => stored = 42);
version.Write(stale, () => stored = 11);
Check(stored == 42, "delayed prewarm or queued save cannot undo edit");
using (var started = new ManualResetEventSlim())
using (var finish = new ManualResetEventSlim())
{
    var oldSave = Task.Run(() => version.Write(fresh, () =>
    {
        started.Set();
        if (!finish.Wait(TimeSpan.FromSeconds(5))) throw new TimeoutException();
        stored = 20;
    }));
    Check(started.Wait(TimeSpan.FromSeconds(5)), "old save started");
    var next = version.Advance();
    var newSave = Task.Run(() => version.Write(next, () => stored = 30));
    finish.Set();
    await Task.WhenAll(oldSave, newSave);
    Check(stored == 30, "in-flight writer finishes before newest snapshot");
}
foreach (var provider in new[] { MusicSource.QQ, MusicSource.Netease })
{
    string KeyFor(string owner) => PlaylistCacheRevision.Key(provider, owner, 1, "123", 8);
    Check(KeyFor("A") != KeyFor("B") && KeyFor("A") == KeyFor("A"), "account cache scope " + provider);
}

var creation = new PlaylistCreation();
var owned = new List<PlaylistItem>();
int creates = 0;
Task<string> Create() => creation.CreateAsync(MusicSource.Netease, "user", "target", () => true,
    () => Task.FromResult(owned), () => { creates++; throw new TimeoutException(); }, _ => { });
Check((await Create()).StartsWith("未确认") && (await Create()).StartsWith("未确认") && creates == 1,
    "retry only reads back after lost create response");
owned.Add(target);
Check((await Create()).StartsWith("已有") && creates == 1, "visible duplicate blocks another write");
owned.Clear();
var created = await creation.CreateAsync(MusicSource.Netease, "user", "target", () => true,
    () => Task.FromResult(owned), () => { owned.Add(target); throw new TimeoutException(); }, _ => { });
Check(created.StartsWith("已在"), "lost create reply with verified outcome");

// Only in-memory handlers are used. Session file loading and saving are disabled.
var neMock = new Stub();
using var neClient = new NeteaseApiClient(neMock);
neClient.CurrentUser.UserId = 77;
neMock.Json = """{"code":200,"more":true,"playlist":[{"id":101,"name":"old","creator":{"userId":77}}]}""";
try { await neClient.GetUserPlaylistsAsync(77, requireComplete: true); throw new Exception("repeated library page"); }
catch (InvalidDataException) { }
Check(neMock.Calls == 2, "repeated playlist page stopped");
neMock.Json = """{"code":200,"playlist":{"id":101,"userId":77,"trackCount":1,"trackIds":[{"id":11}],"tracks":[{"id":11,"name":"test"}]}}""";
Check((await neClient.GetPlaylistTracksAsync(101, requireComplete: true)).Single().Id == 11, "NetEase read");
await Reject(() => neClient.GetPlaylistTracksAsync(102, requireComplete: true));
neMock.Json = """{"code":200,"playlist":{"id":101,"userId":77,"trackCount":1,"trackIds":[],"tracks":[]}}""";
await Reject(() => neClient.GetPlaylistTracksAsync(101, requireComplete: true));
Check((await neClient.GetPlaylistTracksAsync(101)).Count == 0, "browsing still tolerant");

var qqMock = new Stub();
const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
using var qqClient = (QQMusicApiClient)typeof(QQMusicApiClient).GetConstructor(flags, null, [typeof(HttpMessageHandler)], null)!.Invoke([qqMock]);
var cookies = (CookieContainer)typeof(QQMusicApiClient).GetField("_cookies", flags)!.GetValue(qqClient)!;
cookies.Add(new Uri("https://u.y.qq.com"), new Cookie("qm_keyst", "test"));
qqMock.Json = """{"req_1":{"code":0,"data":{"total_song_num":1,"songlist":[{"id":11,"mid":"mid","name":"test"}]}}}""";
Check((await qqClient.GetPlaylistSongsAsync("11", 8, requireComplete: true)).Single().Id == -11, "QQ read");
qqMock.Json = """{"req_1":{"code":0,"data":{"total_song_num":2,"songlist":[{"id":11,"mid":"mid","name":"test"}]}}}""";
await Reject(() => qqClient.GetPlaylistSongsAsync("11", 8, requireComplete: true));
qqMock.Json = """{"req_1":{"code":0,"data":{"total_song_num":1,"songlist":[{"mid":"no-id"}]}}}""";
await Reject(() => qqClient.GetPlaylistSongsAsync("11", 8, requireComplete: true));
// Exercise the real write request builders against the same offline stubs.
static Task<T> Call<T>(object api, string method, params object[] args) =>
    (Task<T>)api.GetType().GetMethod(method, BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(api, args)!;
JsonElement payload = default;
typeof(NeteaseApiClient).GetProperty("RequestPayloadObserver", flags)!.SetValue(neClient,
    new Action<string, JsonElement>((_, data) => payload = data));
neMock.Json = """{"code":200,"playlist":{"id":123}}""";
Check(await Call<long>(neClient, "CreatePlaylistAsync", "new", CancellationToken.None) == 123 &&
    neMock.Path == "/weapi/playlist/create" && payload.GetProperty("name").GetString() == "new" &&
    payload.GetProperty("privacy").GetInt32() == 10 && neMock.NoReplay, "private playlist creation");
neMock.Json = """{"code":200}""";
var removed = await Call<(bool Ok, bool AlreadyExists)>(neClient, "ChangePlaylistSongAsync", 101L, 11L, false, CancellationToken.None);
Check(removed.Ok && payload.GetProperty("op").GetString() == "del" &&
    payload.GetProperty("pid").GetInt64() == 101 && neMock.NoReplay, "NetEase scoped removal");
qqMock.Json = """{"req_1":{"code":0,"data":{"retCode":0,"result":{"dirId":8}}}}""";
Check(await Call<int>(qqClient, "CreatePlaylistAsync", "new", CancellationToken.None) == 8 &&
    qqMock.NoReplay, "QQ create");
using (var create = JsonDocument.Parse(qqMock.Body))
{
    var request = create.RootElement.GetProperty("req_1");
    Check(request.GetProperty("module").GetString() == "music.musicasset.PlaylistBaseWrite" &&
          request.GetProperty("method").GetString() == "AddPlaylist" &&
          request.GetProperty("param").GetProperty("dirName").GetString() == "new", "QQ create operation");
}
Check(await Call<bool>(qqClient, "ChangePlaylistSongAsync", qqList, qq, true, CancellationToken.None) &&
    qqMock.NoReplay, "QQ add");
using var sent = JsonDocument.Parse(qqMock.Body);
var req = sent.RootElement.GetProperty("req_1");
var param = req.GetProperty("param");
Check(req.GetProperty("method").GetString() == "AddSonglist" &&
    param.GetProperty("dirId").GetInt32() == 8 && param.GetProperty("tid").GetInt64() == 11 &&
    param.GetProperty("v_songInfo")[0].GetProperty("songId").GetInt64() == 11, "QQ write IDs");

var primary = new Stub { Fail = true };
var direct = new Stub { Json = """{"code":200}""" };
var handlerType = typeof(NeteaseApiClient).Assembly.GetType("CloudLitePlayer.Services.ProxyFallbackHttpHandler")!;
var fallback = (HttpMessageHandler)Activator.CreateInstance(handlerType, primary, direct)!;
using var client = new NeteaseApiClient(fallback);
client.CurrentUser.UserId = 77;
Check(!(await client.AddTrackToPlaylistAsync(101, 11)).Ok && primary.Calls == 1 && direct.Calls == 0,
    "proxy write must not replay");
await client.GetPlaylistTracksAsync(101);
Check(primary.Calls == 2 && direct.Calls == 1, "existing read fallback");
Console.WriteLine("PASS: device/cross-platform persistence, 16 edit flows, QQ/NetEase mocked reads and writes, no write replay");

sealed class Stub : HttpMessageHandler
{
    public string Json { get; set; } = "";
    public bool Fail { get; init; }
    public string? Path { get; private set; }
    public bool NoReplay { get; private set; }
    public string Body { get; private set; } = "";
    public int Calls { get; private set; }
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        Calls++;
        if (Fail) throw new HttpRequestException("simulated transport failure");
        Path = request.RequestUri?.AbsolutePath;
        NoReplay = request.Options.TryGetValue(new HttpRequestOptionsKey<bool>("PureTune.NoReplay"), out var value) && value;
        Body = request.Content == null ? "" : await request.Content.ReadAsStringAsync(cancellationToken);
        return new HttpResponseMessage(HttpStatusCode.OK)
            { Content = new StringContent(Json, Encoding.UTF8, "application/json") };
    }
}

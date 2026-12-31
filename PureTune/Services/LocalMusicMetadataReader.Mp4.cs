using System.Buffers.Binary;
using System.IO;
using System.Text;

namespace CloudLitePlayer.Services;

internal static partial class LocalMusicMetadataReader
{
    private readonly record struct Box(string Type, long Start, long End);

    // Walk bounded atom ranges, seeking over mdat instead of reading the audio.
    private static IEnumerable<Box> Children(FileStream file, long start, long end)
    {
        int count = 0;
        while (end - start >= 8)
        {
            Require(++count <= 4096);
            var header = ReadAt(file, start, 8);
            long size = Be32(header, 0);
            int headerSize = 8;
            if (size == 1)
            {
                Require(end - start >= 16);
                size = BinaryPrimitives.ReadInt64BigEndian(ReadAt(file, start + 8, 8));
                headerSize = 16;
            }
            else if (size == 0) size = end - start;
            Require(size >= headerSize && size <= end - start);
            yield return new Box(Encoding.Latin1.GetString(header, 4, 4), start + headerSize, start + size);
            start += size;
        }
    }

    private static (uint Scale, ulong Ticks) Timing(FileStream file, Box box)
    {
        if (box.End - box.Start < 20) return default;
        var bytes = ReadAt(file, box.Start, (int)Math.Min(32, box.End - box.Start));
        if (bytes[0] > 1 || (bytes[0] == 1 && bytes.Length < 32)) return default;
        bool wide = bytes[0] == 1;
        ulong ticks = wide ? BinaryPrimitives.ReadUInt64BigEndian(bytes.AsSpan(24)) : Be32(bytes, 16);
        return (Be32(bytes, wide ? 20 : 12), ticks == (wide ? ulong.MaxValue : uint.MaxValue) ? 0 : ticks);
    }

    // elst 的 segment_duration 使用电影时间基，空编辑也计入呈现时长。
    private static ulong PresentationTicks(FileStream file, Box edits)
    {
        var list = Children(file, edits.Start, edits.End).FirstOrDefault(b => b.Type == "elst");
        if (list.End - list.Start < 8) return 0;
        var header = ReadAt(file, list.Start, 8);
        int stride = header[0] == 1 ? 20 : 12;
        uint count = Be32(header, 4);
        if (header[0] > 1 || count > 4096 || count > (list.End - list.Start - 8) / stride) return 0;
        var rows = ReadAt(file, list.Start + 8, (int)count * stride);
        ulong sum = 0;
        for (int pos = 0; pos < rows.Length; pos += stride)
        {
            ulong duration = stride == 20 ? BinaryPrimitives.ReadUInt64BigEndian(rows.AsSpan(pos)) : Be32(rows, pos);
            if (duration > ulong.MaxValue - sum) return 0;
            sum += duration;
        }
        return sum;
    }

    private static bool ApplyAudioTrackTiming(FileStream file, LocalMusicMetadata result)
    {
        var movie = Children(file, 0, file.Length).First(b => b.Type == "moov");
        var contents = Children(file, movie.Start, movie.End).ToArray();
        var movieTime = Timing(file, contents.FirstOrDefault(b => b.Type == "mvhd"));
        bool encryptedOnly = false;
        foreach (var track in contents.Where(b => b.Type == "trak").Take(128))
        {
            var parts = Children(file, track.Start, track.End).ToArray();
            var media = parts.FirstOrDefault(b => b.Type == "mdia");
            var fields = Children(file, media.Start, media.End).ToArray();
            var handler = fields.FirstOrDefault(b => b.Type == "hdlr");
            if (handler.End - handler.Start < 12 || !Is(ReadAt(file, handler.Start + 8, 4), 0, "soun")) continue;
            var info = fields.FirstOrDefault(b => b.Type == "minf");
            var table = Children(file, info.Start, info.End).FirstOrDefault(b => b.Type == "stbl");
            var codec = Children(file, table.Start, table.End).FirstOrDefault(b => b.Type == "stsd");
            // 只跳过 stsd 的版本/标记和条目数。条目内的音频固定字段不当作子盒遍历。
            var entries = Children(file, codec.Start + 8, codec.End).ToArray();
            if (!entries.Any(b => b.Type is "alac" or "mp4a"))
            {
                encryptedOnly |= entries.Any(b => b.Type == "enca");
                continue;
            }

            var time = Timing(file, fields.FirstOrDefault(b => b.Type == "mdhd"));
            var edits = parts.FirstOrDefault(b => b.Type == "edts");
            if (edits.End != 0)
            {
                ulong ticks = PresentationTicks(file, edits);
                time = ticks > 0 && movieTime.Scale > 0 ? (movieTime.Scale, ticks) : movieTime;
            }
            if (time.Scale > 0 && time.Ticks > 0 && time.Ticks * 1000d / time.Scale <= TimeSpan.MaxValue.TotalMilliseconds)
                result.DurationMs = Milliseconds(time.Ticks, time.Scale);
            else if (edits.End != 0) result.DurationMs = 0; // 无法确定剪辑时长，交由播放引擎探测。
            return true;
        }
        return !encryptedOnly;
    }
}

using System.Buffers.Binary;
using System.IO;

namespace CloudLitePlayer.Services;

internal static partial class LocalMusicMetadataReader
{
    private static LocalMusicMetadata ReadWav(FileStream stream, bool includePicture, bool includeLyrics)
    {
        var header = ReadAt(stream, 0, 12);
        Require(Is(header, 0, "RIFF") && Is(header, 8, "WAVE"));
        long limit = 8L + U32(header, 4);
        Require(limit <= stream.Length && limit >= 12);
        var result = new LocalMusicMetadata();
        long audioBytes = 0;
        uint byteRate = 0;
        long metadataBytes = 0;
        int chunks = 0;
        for (long offset = 12; offset + 8 <= limit;)
        {
            Require(++chunks <= 4096);
            var chunk = ReadAt(stream, offset, 8);
            long size = U32(chunk, 4), start = offset + 8;
            Require(start + size <= limit);
            if (Is(chunk, 0, "fmt "))
            {
                Require(size >= 16);
                var format = ReadAt(stream, start, 16);
                Require(U16(format, 0) != 0 && U16(format, 2) > 0 && U32(format, 4) > 0 && U16(format, 12) > 0);
                byteRate = U32(format, 8);
            }
            else if (Is(chunk, 0, "data")) audioBytes += size;
            else if (Is(chunk, 0, "LIST") && size is >= 4 and <= MaxCommentBytes &&
                     (metadataBytes += size) <= MaxTagBytes)
                ReadWaveInfo(ReadAt(stream, start, (int)size), result);
            else if ((Is(chunk, 0, "id3 ") || Is(chunk, 0, "ID3 ")) && size >= 10 &&
                     (metadataBytes += size) <= MaxTagBytes)
            {
                try { ParseId3v2Buffer(ReadAt(stream, start, (int)size), result, includePicture, includeLyrics); }
                catch (Exception ex) when (ex is InvalidDataException or OverflowException)
                {
                    // A corrupt optional ID3 chunk must not hide the INFO fields or duration.
                }
            }
            offset = start + size + (size & 1);
        }
        Require(byteRate > 0 && audioBytes > 0);
        result.DurationMs = Milliseconds(audioBytes, byteRate);
        return result;
    }

    private static void ReadWaveInfo(byte[] data, LocalMusicMetadata result)
    {
        if (!Is(data, 0, "INFO")) return;
        for (int offset = 4; offset + 8 <= data.Length;)
        {
            uint length = U32(data, offset + 4);
            if (length > data.Length - offset - 8) break;
            var value = DecodeLegacyBytes(data.AsSpan(offset + 8, (int)length));
            if (Is(data, offset, "INAM")) result.Title = value;
            else if (Is(data, offset, "IART")) result.Artist = value;
            else if (Is(data, offset, "IPRD")) result.Album = value;
            offset += 8 + (int)length + ((int)length & 1);
        }
    }

    // 仅拼接选定音轨的两个头包。其他逻辑流可以交错出现，后续音频页只读页头和段表。
    private static LocalMusicMetadata? ReadOgg(FileStream stream, bool includePicture, bool includeLyrics)
    {
        var result = new LocalMusicMetadata();
        using var packet = new MemoryStream();
        uint? serial = null;
        uint rate = 0, skip = 0;
        long offset = 0;
        int index = 0, pages = 0;
        bool haveTags = false, opus = false, uncertain = false;
        double total = 0;
        while (offset < stream.Length && ++pages <= 65536)
        {
            if (stream.Length - offset < 27) break;
            var page = ReadAt(stream, offset, 27);
            if (!Is(page, 0, "OggS") || page[4] != 0) break;
            uint id = U32(page, 14);
            var lacing = ReadAt(stream, offset + 27, page[26]);
            long pos = offset + 27 + lacing.Length;
            long end = pos + lacing.Sum(b => (int)b);
            if (end > stream.Length) break;
            offset = end;
            if ((page[5] & 2) != 0)
            {
                var head = ReadAt(stream, pos, (int)Math.Min(30, end - pos));
                bool isOpus = head.Length >= 19 && Is(head, 0, "OpusHead") && head[8] < 16 && head[9] > 0;
                bool vorbis = head.Length >= 30 && head[0] == 1 && Is(head, 1, "vorbis") && head[11] > 0;
                if (!isOpus && !vorbis) continue;
                if (serial != null) { uncertain = true; continue; }
                serial = id;
                opus = isOpus;
                rate = opus ? 48000u : U32(head, 12);
                skip = opus ? U16(head, 10) : 0u;
                index = 0;
                packet.SetLength(0);
            }
            if (serial != id) continue;

            if (!haveTags && index < 2)
            {
                foreach (byte length in lacing)
                {
                    if (index == 1)
                    {
                        Require(packet.Length + length <= MaxTagBytes);
                        packet.Write(ReadAt(stream, pos, length));
                    }
                    pos += length;
                    if (length == 255 || ++index < 2) continue;
                    var data = packet.ToArray();
                    if (opus && data.Length >= 8 && Is(data, 0, "OpusTags"))
                        ReadVorbisComments(data, 8, result, includePicture, includeLyrics);
                    else if (!opus && data.Length >= 7 && data[0] == 3 && Is(data, 1, "vorbis"))
                        ReadVorbisComments(data, 7, result, includePicture, includeLyrics);
                    haveTags = true;
                    break;
                }
            }

            if ((page[5] & 4) == 0) continue;
            long samples = BinaryPrimitives.ReadInt64LittleEndian(page.AsSpan(6));
            if (samples > skip && rate > 0) total += (samples - skip) * 1000d / rate;
            else uncertain = true;
            serial = null;
        }
        if (offset == stream.Length && serial == null && !uncertain && total > 0 && total <= TimeSpan.MaxValue.TotalMilliseconds)
            result.DurationMs = (long)Math.Round(total);
        return haveTags || result.DurationMs > 0 ? result : null;
    }

    private static ushort U16(byte[] data, int offset) => BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(offset, 2));
}

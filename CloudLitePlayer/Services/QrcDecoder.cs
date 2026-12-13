// Cloud QRC format adapter based on https://github.com/jixunmoe-go/qrc
// Copyright (c) 2023 Jixun Wu, MIT. See LICENSE.qrc.
using System.Buffers.Binary;
using System.IO;
using System.IO.Compression;
using System.Text;

namespace CloudLitePlayer.Services;

internal static class QrcDecoder
{
    // QRC numbers bits from the high end of each little-endian 32-bit word.
    // Its substitution tables differ from the standard DES implementation.
    private static readonly ulong[] Rounds = [
        .. Schedule("!@#)(NHL"u8, reverse: true),
        .. Schedule("123ZXC!@"u8, reverse: false),
        .. Schedule("!@#)(*$%"u8, reverse: true)
    ];

    internal static string Decode(string encoded)
    {
        if (encoded.Length is 0 or > 524288 || encoded.Length % 16 != 0) return "";
        byte[] bytes = Convert.FromHexString(encoded);
        for (int offset = 0; offset < bytes.Length; offset += 8)
        {
            var block = bytes.AsSpan(offset, 8);
            ulong state = Map(BinaryPrimitives.ReadUInt64LittleEndian(block), Initial);
            for (int round = 0; round < Rounds.Length; round++)
            {
                uint right = (uint)(state >> 32);
                ulong bits = Map(right, Expansion) ^ Rounds[round];
                uint value = 0;
                for (int i = 0; i < 8; i++)
                {
                    int index = (int)(bits >> BoxShifts[i]) & 63;
                    value = (value << 4) | Boxes[i * 64 + index];
                }
                uint next = (uint)state ^ (uint)Map(value, Permutation);
                state = ((ulong)next << 32) | right;
                if (round % 16 == 15) state = (state >> 32) | (state << 32);
            }
            BinaryPrimitives.WriteUInt64LittleEndian(block, Map(state, Final));
        }

        using var input = new ZLibStream(new MemoryStream(bytes), CompressionMode.Decompress);
        using var output = new MemoryStream();
        Span<byte> buffer = stackalloc byte[4096];
        int count;
        while ((count = input.Read(buffer)) > 0)
        {
            if (output.Length + count > 1048576) return "";
            output.Write(buffer[..count]);
        }
        return Encoding.UTF8.GetString(output.GetBuffer(), 0, (int)output.Length);
    }

    private static ulong[] Schedule(ReadOnlySpan<byte> key, bool reverse)
    {
        ulong words = Map(BinaryPrimitives.ReadUInt64LittleEndian(key), KeyBits);
        var keys = new ulong[16];
        for (int i = 0; i < keys.Length; i++)
        {
            int shift = Rotations[i];
            uint Rotate(uint value) => (value << shift) | ((value >> (28 - shift)) & 0xfffffff0);
            words = ((ulong)Rotate((uint)(words >> 32)) << 32) | Rotate((uint)words);
            keys[reverse ? 15 - i : i] = Map(words, SubkeyBits);
        }
        return keys;
    }

    private static ulong Map(ulong bits, ReadOnlySpan<byte> table)
    {
        ulong value = 0;
        int width = table.Length == 32 ? 32 : table.Length / 2;
        for (int i = 0; i < table.Length; i++)
        {
            int dest = i < width ? 31 - i : 63 - (i - width);
            value |= ((bits >> table[i]) & 1) << dest;
        }
        return value;
    }

    private static ReadOnlySpan<byte> Rotations =>
    [
         1,  1,  2,  2,  2,  2,  2,  2,  1,  2,  2,  2,  2,  2,  2,  1,
    ];

    private static ReadOnlySpan<byte> BoxShifts =>
    [
        26, 20, 14,  8, 58, 52, 46, 40,
    ];

    private static ReadOnlySpan<byte> Boxes =>
    [
        14,  0,  4, 15, 13,  7,  1,  4,  2, 14, 15,  2, 11, 13,  8,  1,
         3, 10, 10,  6,  6, 12, 12, 11,  5,  9,  9,  5,  0,  3,  7,  8,
         4, 15,  1, 12, 14,  8,  8,  2, 13,  4,  6,  9,  2,  1, 11,  7,
        15,  5, 12, 11,  9,  3,  7, 14,  3, 10, 10,  0,  5,  6,  0, 13,
        15,  3,  1, 13,  8,  4, 14,  7,  6, 15, 11,  2,  3,  8,  4, 15,
         9, 12,  7,  0,  2,  1, 13, 10, 12,  6,  0,  9,  5, 11, 10,  5,
         0, 13, 14,  8,  7, 10, 11,  1, 10,  3,  4, 15, 13,  4,  1,  2,
         5, 11,  8,  6, 12,  7,  6, 12,  9,  0,  3,  5,  2, 14, 15,  9,
        10, 13,  0,  7,  9,  0, 14,  9,  6,  3,  3,  4, 15,  6,  5, 10,
         1,  2, 13,  8, 12,  5,  7, 14, 11, 12,  4, 11,  2, 15,  8,  1,
        13,  1,  6, 10,  4, 13,  9,  0,  8,  6, 15,  9,  3,  8,  0,  7,
        11,  4,  1, 15,  2, 14, 12,  3,  5, 11, 10,  5, 14,  2,  7, 12,
         7, 13, 13,  8, 14, 11,  3,  5,  0,  6,  6, 15,  9,  0, 10,  3,
         1,  4,  2,  7,  8,  2,  5, 12, 11,  1, 12, 10,  4, 14, 15,  9,
        10,  3,  6, 15,  9,  0,  0,  6, 12, 10, 11, 10,  7, 13, 13,  8,
        15,  9,  1,  4,  3,  5, 14, 11,  5, 12,  2,  7,  8,  2,  4, 14,
         2, 14, 12, 11,  4,  2,  1, 12,  7,  4, 10,  7, 11, 13,  6,  1,
         8,  5,  5,  0,  3, 15, 15, 10, 13,  3,  0,  9, 14,  8,  9,  6,
         4, 11,  2,  8,  1, 12, 11,  7, 10,  1, 13, 14,  7,  2,  8, 13,
        15,  6,  9, 15, 12,  0,  5,  9,  6, 10,  3,  4,  0,  5, 14,  3,
        12, 10,  1, 15, 10,  4, 15,  2,  9,  7,  2, 12,  6,  9,  8,  5,
         0,  6, 13,  1,  3, 13,  4, 14, 14,  0,  7, 11,  5,  3, 11,  8,
         9,  4, 14,  3, 15,  2,  5, 12,  2,  9,  8,  5, 12, 15,  3, 10,
         7, 11,  0, 14,  4,  1, 10,  7,  1,  6, 13,  0, 11,  8,  6, 13,
         4, 13, 11,  0,  2, 11, 14,  7, 15,  4,  0,  9,  8,  1, 13, 10,
         3, 14, 12,  3,  9,  5,  7, 12,  5,  2, 10, 15,  6,  8,  1,  6,
         1,  6,  4, 11, 11, 13, 13,  8, 12,  1,  3,  4,  7, 10, 14,  7,
        10,  9, 15,  5,  6,  0,  8, 15,  0, 14,  5,  2,  9,  3,  2, 12,
        13,  1,  2, 15,  8, 13,  4,  8,  6, 10, 15,  3, 11,  7,  1,  4,
        10, 12,  9,  5,  3,  6, 14, 11,  5,  0,  0, 14, 12,  9,  7,  2,
         7,  2, 11,  1,  4, 14,  1,  7,  9,  4, 12, 10, 14,  8,  2, 13,
         0, 15,  6, 12, 10,  9, 13,  0, 15,  3,  3,  5,  5,  6,  8, 11,
    ];

    private static ReadOnlySpan<byte> Initial =>
    [
        38, 46, 54, 62,  6, 14, 22, 30, 36, 44, 52, 60,  4, 12, 20, 28,
        34, 42, 50, 58,  2, 10, 18, 26, 32, 40, 48, 56,  0,  8, 16, 24,
        39, 47, 55, 63,  7, 15, 23, 31, 37, 45, 53, 61,  5, 13, 21, 29,
        35, 43, 51, 59,  3, 11, 19, 27, 33, 41, 49, 57,  1,  9, 17, 25,
    ];

    private static ReadOnlySpan<byte> Final =>
    [
        56, 24, 48, 16, 40,  8, 32,  0, 57, 25, 49, 17, 41,  9, 33,  1,
        58, 26, 50, 18, 42, 10, 34,  2, 59, 27, 51, 19, 43, 11, 35,  3,
        60, 28, 52, 20, 44, 12, 36,  4, 61, 29, 53, 21, 45, 13, 37,  5,
        62, 30, 54, 22, 46, 14, 38,  6, 63, 31, 55, 23, 47, 15, 39,  7,
    ];

    private static ReadOnlySpan<byte> KeyBits =>
    [
        39, 47, 55, 63,  7, 15, 23, 31, 38, 46, 54, 62,  6, 14, 22, 30,
        37, 45, 53, 61,  5, 13, 21, 29, 36, 44, 52, 60, 33, 41, 49, 57,
         1,  9, 17, 25, 34, 42, 50, 58,  2, 10, 18, 26, 35, 43, 51, 59,
         3, 11, 19, 27,  4, 12, 20, 28,
    ];

    private static ReadOnlySpan<byte> SubkeyBits =>
    [
        18, 15, 21,  8, 31, 27, 29,  4, 17, 26, 11, 22,  9, 13, 20, 28,
         6, 24, 16, 25,  5, 12, 19, 30, 50, 39, 60, 54, 44, 36, 61, 51,
        40, 46, 58, 43, 47, 42, 52, 35, 57, 38, 45, 49, 41, 55, 62, 59,
    ];

    private static ReadOnlySpan<byte> Expansion =>
    [
         0, 31, 30, 29, 28, 27, 28, 27, 26, 25, 24, 23, 24, 23, 22, 21,
        20, 19, 20, 19, 18, 17, 16, 15, 16, 15, 14, 13, 12, 11, 12, 11,
        10,  9,  8,  7,  8,  7,  6,  5,  4,  3,  4,  3,  2,  1,  0, 31,
    ];

    private static ReadOnlySpan<byte> Permutation =>
    [
        16, 25, 12, 11,  3, 20,  4, 15, 31, 17,  9,  6, 27, 14,  1, 22,
        30, 24,  8, 18,  0,  5, 29, 23, 13, 19,  2, 26, 10, 21, 28,  7,
    ];
}

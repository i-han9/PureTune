using System.Text;
using System.Text.RegularExpressions;
using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

public static partial class LrcParser
{
    [GeneratedRegex(@"\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]")]
    private static partial Regex TimestampRegex();

    [GeneratedRegex(@"^\[(\d+),(\d+)\](.*)$")]
    private static partial Regex YrcLineRegex();

    [GeneratedRegex(@"\((\d+),(\d+),\d+\)([^\(]*)")]
    private static partial Regex YrcWordRegex();

    [GeneratedRegex(@"([^\(]+)\((\d+),(\d+)\)")]
    private static partial Regex SuffixWordRegex();

    [GeneratedRegex(@"\(\d+,\d+(?:,\d+)?\)")]
    private static partial Regex InlineWordTimingRegex();

    [GeneratedRegex(@"<\d+,\d+(?:,\d+)?>")]
    private static partial Regex AngleWordTimingRegex();

    public static List<LyricLine> Parse(
        string? lrc,
        string? tlyric = null,
        string? romalrc = null,
        string? yrc = null,
        string? ytlrc = null,
        string? yromalrc = null)
    {
        var yrcLines = ParseYrc(string.IsNullOrWhiteSpace(yrc) && lrc?.Contains("]") == true && lrc.Contains('(') ? lrc : yrc);
        var lrcEntries = ParseSingle(lrc, isAuxiliary: false);
        var transEntries = ParseSingle(tlyric, isAuxiliary: true);
        var romaEntries = ParseSingle(romalrc, isAuxiliary: true);

        if (yrcLines.Any(line => line.HasTimedWords))
        {
            var yrcTransEntries = ParseSingle(ytlrc, isAuxiliary: true);
            var yrcRomaEntries = ParseSingle(yromalrc, isAuxiliary: true);

            // 部分网易云歌曲的作词/作曲/编曲等头部信息只存在于 lrc 中而不在 yrc 中：
            // 将 lrc 里早于首句 YRC 演唱时间且未重复的头部元信息行自动补齐到顶部
            var firstSungYrc = yrcLines.FirstOrDefault(l => l.Words.Count > 0);
            if (firstSungYrc != null && lrcEntries.Count > 0)
            {
                var existingTexts = new HashSet<string>(
                    yrcLines.Where(l => l.Time <= firstSungYrc.Time).Select(l => l.Text),
                    StringComparer.OrdinalIgnoreCase);

                var leadingCredits = new List<LyricLine>();
                foreach (var (time, text) in lrcEntries)
                {
                    if (time >= firstSungYrc.Time)
                        break;
                    if (!existingTexts.Add(text))
                        continue;
                    leadingCredits.Add(new LyricLine
                    {
                        Time = time,
                        Duration = TimeSpan.FromMilliseconds(2000),
                        Text = text,
                        Words = []
                    });
                }

                if (leadingCredits.Count > 0)
                {
                    yrcLines.InsertRange(0, leadingCredits);
                    yrcLines.Sort((a, b) => a.Time.CompareTo(b.Time));
                }
            }

            // 翻译：优先使用官方 YRC 同轴 ytlrc；若缺失或命中极低，则通过 LRC 文本桥接 + 偏移补偿回退到 tlyric
            var resolvedTrans = ResolveAuxiliaryForYrc(yrcLines, yrcTransEntries, lrcEntries, transEntries);
            // 音译（罗马音/韩语注音/粤拼）：同样优先 yromalrc，其次 LRC 桥接回退 romalrc
            var resolvedRoma = ResolveAuxiliaryForYrc(yrcLines, yrcRomaEntries, lrcEntries, romaEntries);

            for (int i = 0; i < yrcLines.Count; i++)
            {
                yrcLines[i].Translation = resolvedTrans[i];
                yrcLines[i].Romaji = resolvedRoma[i];
            }
            return yrcLines;
        }

        if (lrcEntries.Count == 0)
            return [];

        var result = new List<LyricLine>(lrcEntries.Count);
        var lrcTimes = new TimeSpan[lrcEntries.Count];
        var isSung = new bool[lrcEntries.Count];
        for (int i = 0; i < lrcEntries.Count; i++)
        {
            lrcTimes[i] = lrcEntries[i].Time;
            isSung[i] = true;
        }

        var matchedTrans = MatchAuxiliaryMonotonic(lrcTimes, isSung, transEntries, maxWindowMs: 900.0);
        var matchedRoma = MatchAuxiliaryMonotonic(lrcTimes, isSung, romaEntries, maxWindowMs: 900.0);

        for (int i = 0; i < lrcEntries.Count; i++)
        {
            var (time, text) = lrcEntries[i];
            double durMs = (i + 1 < lrcEntries.Count)
                ? Math.Clamp((lrcEntries[i + 1].Time - time).TotalMilliseconds, 1000.0, 8500.0)
                : 4500.0;
            var duration = TimeSpan.FromMilliseconds(durMs);

            result.Add(new LyricLine
            {
                Time = time,
                Duration = duration,
                Text = text,
                Words = BuildFallbackWords(time, duration, text),
                Translation = matchedTrans[i],
                Romaji = matchedRoma[i]
            });
        }

        return result;
    }

    /// <summary>
    /// 为 YRC 逐字歌词精准匹配翻译或音译：
    /// 1) 优先直接对齐官方 YRC 专属辅轨（ytlrc / yromalrc）；
    /// 2) 若无专属辅轨或匹配率偏低，则先将普通 tlyric/romalrc 对齐到同轴 lrc，再按归一化原文单调桥接到 YRC（彻底消除 YRC 与 LRC 时间差导致的丢行与错行）；
    /// 3) 仍未命中的行再用中位数时间偏移补偿进行 1 对 1 中点限界时间匹配。
    /// </summary>
    private static string[] ResolveAuxiliaryForYrc(
        List<LyricLine> yrcLines,
        List<(TimeSpan Time, string Text)> yrcAuxEntries,
        List<(TimeSpan Time, string Text)> lrcEntries,
        List<(TimeSpan Time, string Text)> lrcAuxEntries)
    {
        int n = yrcLines.Count;
        var empty = new string[n];
        Array.Fill(empty, string.Empty);
        if (n == 0 || (yrcAuxEntries.Count == 0 && lrcAuxEntries.Count == 0))
            return empty;

        var yrcTimes = new TimeSpan[n];
        var yrcSung = new bool[n];
        int sungCount = 0;
        for (int i = 0; i < n; i++)
        {
            yrcTimes[i] = yrcLines[i].Time;
            yrcSung[i] = yrcLines[i].HasTimedWords;
            if (yrcSung[i]) sungCount++;
        }

        // 1) 优先使用官方 ytlrc / yromalrc 直接对齐 YRC 时间轴
        string[]? yrcDirect = null;
        int yrcDirectHits = 0;
        if (yrcAuxEntries.Count > 0)
        {
            yrcDirect = MatchAuxiliaryMonotonic(yrcTimes, yrcSung, yrcAuxEntries, maxWindowMs: 900.0);
            yrcDirectHits = CountHits(yrcDirect, yrcSung);
            // 若官方 ytlrc/yromalrc 已覆盖全部演唱行，或没有 lrc 辅轨可补洞，直接返回
            if (lrcAuxEntries.Count == 0 || yrcDirectHits >= sungCount)
                return yrcDirect;
        }

        if (lrcAuxEntries.Count == 0)
            return yrcDirect ?? empty;

        // 2) 通过 LRC 同轴桥接 tlyric / romalrc 到 YRC（解决网易云 YRC 与 LRC 存在 400ms~3000ms 时间差，以及 ytlrc 漏掉部分行的问题）
        var bridged = new string[n];
        Array.Fill(bridged, string.Empty);
        int bridgedHits = 0;

        if (lrcEntries.Count > 0)
        {
            var lrcTimes = new TimeSpan[lrcEntries.Count];
            var lrcSung = new bool[lrcEntries.Count];
            for (int i = 0; i < lrcEntries.Count; i++)
            {
                lrcTimes[i] = lrcEntries[i].Time;
                lrcSung[i] = true;
            }
            var lrcMatchedAux = MatchAuxiliaryMonotonic(lrcTimes, lrcSung, lrcAuxEntries, maxWindowMs: 900.0);

            var lrcNorms = new string[lrcEntries.Count];
            for (int i = 0; i < lrcEntries.Count; i++)
                lrcNorms[i] = NormalizeForMatch(lrcEntries[i].Text);

            var deltas = new List<double>();
            var lrcUsed = new bool[lrcEntries.Count];
            int lrcCursor = 0;

            for (int i = 0; i < n; i++)
            {
                if (!yrcSung[i]) continue;
                string yNorm = NormalizeForMatch(yrcLines[i].Text);
                if (yNorm.Length == 0) continue;

                // 推进扫描起点（保留 6 秒回看窗口以防大偏移）
                while (lrcCursor < lrcEntries.Count && (yrcLines[i].Time - lrcEntries[lrcCursor].Time).TotalMilliseconds > 6000)
                    lrcCursor++;

                int bestLrc = -1;
                double bestScore = double.MaxValue;
                for (int j = lrcCursor; j < lrcEntries.Count; j++)
                {
                    if (lrcUsed[j]) continue;
                    double dt = (lrcEntries[j].Time - yrcLines[i].Time).TotalMilliseconds;
                    if (dt > 6000) break;

                    string lNorm = lrcNorms[j];
                    if (lNorm.Length == 0) continue;

                    bool textMatch = string.Equals(yNorm, lNorm, StringComparison.Ordinal) ||
                                     (yNorm.Length >= 4 && lNorm.Length >= 4 &&
                                      (yNorm.Contains(lNorm, StringComparison.Ordinal) || lNorm.Contains(yNorm, StringComparison.Ordinal)));
                    if (!textMatch) continue;

                    double score = Math.Abs(dt) + (string.Equals(yNorm, lNorm, StringComparison.Ordinal) ? 0.0 : 350.0);
                    if (score < bestScore)
                    {
                        bestScore = score;
                        bestLrc = j;
                    }
                }

                if (bestLrc >= 0)
                {
                    lrcUsed[bestLrc] = true;
                    deltas.Add((lrcEntries[bestLrc].Time - yrcLines[i].Time).TotalMilliseconds);
                    if (!string.IsNullOrEmpty(lrcMatchedAux[bestLrc]))
                    {
                        bridged[i] = lrcMatchedAux[bestLrc];
                        bridgedHits++;
                    }
                }
            }

            // 若有部分 YRC 行因标点/分句差异未能按文本桥接，用中位数偏移补偿后按时间兜底补齐
            if (bridgedHits < sungCount)
            {
                double offsetMs = 0;
                if (deltas.Count >= 3)
                {
                    deltas.Sort();
                    offsetMs = Math.Clamp(deltas[deltas.Count / 2], -3000.0, 3000.0);
                }

                var shiftedTimes = new TimeSpan[n];
                for (int i = 0; i < n; i++)
                    shiftedTimes[i] = yrcTimes[i] + TimeSpan.FromMilliseconds(offsetMs);

                var fallback = MatchAuxiliaryMonotonic(shiftedTimes, yrcSung, lrcAuxEntries, maxWindowMs: 1100.0);
                for (int i = 0; i < n; i++)
                {
                    if (string.IsNullOrEmpty(bridged[i]) && !string.IsNullOrEmpty(fallback[i]))
                    {
                        bridged[i] = fallback[i];
                        if (yrcSung[i]) bridgedHits++;
                    }
                }
            }
        }
        else
        {
            bridged = MatchAuxiliaryMonotonic(yrcTimes, yrcSung, lrcAuxEntries, maxWindowMs: 1100.0);
            bridgedHits = CountHits(bridged, yrcSung);
        }

        // 3) 若官方 ytlrc/yromalrc 已有较高命中率，保留其精确结果，并用 LRC 文本桥接补齐官方 ytlrc 漏译的空洞行
        if (yrcDirect != null && yrcDirectHits > 0)
        {
            var merged = (string[])yrcDirect.Clone();
            for (int i = 0; i < n; i++)
            {
                if (string.IsNullOrEmpty(merged[i]) && !string.IsNullOrEmpty(bridged[i]))
                    merged[i] = bridged[i];
            }
            if (CountHits(merged, yrcSung) >= bridgedHits)
                return merged;
        }

        // 4) 也尝试将 tlyric/romalrc 直接对齐到 YRC（应对部分歌曲 tlyric 直接按 YRC 打轴、而 lrc 反而滞后的情况），取命中率更高者
        var directFallback = MatchAuxiliaryMonotonic(yrcTimes, yrcSung, lrcAuxEntries, maxWindowMs: 900.0);
        int directFallbackHits = CountHits(directFallback, yrcSung);

        return directFallbackHits > bridgedHits ? directFallback : bridged;
    }

    private static int CountHits(string[] matched, bool[] isSung)
    {
        int hits = 0;
        for (int i = 0; i < matched.Length; i++)
        {
            if (isSung[i] && !string.IsNullOrEmpty(matched[i]))
                hits++;
        }
        return hits;
    }

    /// <summary>
    /// 中点限界的 1 对 1 单调最近邻匹配：
    /// - 每条辅轨（翻译/音译）最多被消费一次（cursor = bestIdx + 1），杜绝相邻快词互相抢翻译或错行；
    /// - 每行的允许匹配区间受限于相邻主歌词行的中点且不超过 ±maxWindowMs，兼顾时间微漂移与不串行；
    /// - 非演唱头部元信息行（作词/作曲）仅允许 ±150ms 精确匹配，绝不抢走首句演唱歌词的翻译。
    /// </summary>
    private static string[] MatchAuxiliaryMonotonic(
        TimeSpan[] mainTimes,
        bool[] isSung,
        List<(TimeSpan Time, string Text)> entries,
        double maxWindowMs)
    {
        int n = mainTimes.Length;
        var matched = new string[n];
        Array.Fill(matched, string.Empty);

        int m = entries.Count;
        if (n == 0 || m == 0)
            return matched;

        int cursor = 0;
        for (int i = 0; i < n; i++)
        {
            double t = mainTimes[i].TotalMilliseconds;
            double window = isSung[i] ? maxWindowMs : 150.0;

            double minMs = t - window;
            double maxMs = t + window;
            if (i > 0)
            {
                double prevMid = (mainTimes[i - 1].TotalMilliseconds + t) * 0.5;
                if (prevMid > minMs) minMs = prevMid;
            }
            if (i + 1 < n)
            {
                double nextMid = (t + mainTimes[i + 1].TotalMilliseconds) * 0.5;
                if (nextMid < maxMs) maxMs = nextMid;
            }
            // 同时间戳双声部/重叠行保留微小容差，确保按顺序 1 对 1 消费
            if (minMs > t - 30.0) minMs = t - 30.0;
            if (maxMs < t + 30.0) maxMs = t + 30.0;

            while (cursor < m && entries[cursor].Time.TotalMilliseconds < minMs)
                cursor++;

            int bestIdx = -1;
            double bestDiff = double.MaxValue;
            for (int j = cursor; j < m; j++)
            {
                double et = entries[j].Time.TotalMilliseconds;
                if (et > maxMs)
                    break;

                double diff = Math.Abs(et - t);
                if (diff < bestDiff)
                {
                    bestDiff = diff;
                    bestIdx = j;
                    if (diff < 1.0)
                        break; // 精确同毫秒命中，立即按顺序消费（支持同时间戳多行）
                }
            }

            if (bestIdx >= 0)
            {
                matched[i] = entries[bestIdx].Text;
                cursor = bestIdx + 1;
            }
        }

        return matched;
    }

    private static string NormalizeForMatch(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return string.Empty;

        var sb = new StringBuilder(text.Length);
        foreach (char c in text)
        {
            if (char.IsLetterOrDigit(c))
                sb.Append(char.ToLowerInvariant(c));
        }
        return sb.ToString();
    }

    private static List<LyricLine> ParseYrc(string? yrc)
    {
        var list = new List<LyricLine>();
        if (string.IsNullOrWhiteSpace(yrc))
            return list;

        var lines = yrc.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        foreach (var raw in lines)
        {
            var trimmed = raw.Trim();
            if (trimmed.Length == 0)
                continue;

            // 网易云 YRC 开头的作词/作曲/编曲/制作人等元信息行格式为 {"t":0,"c":[{"tx":"作词: "},{"tx":"xxx"}]}
            if (trimmed[0] == '{')
            {
                if (TryParseYrcCreditJson(trimmed, out var creditLine))
                    list.Add(creditLine);
                continue;
            }

            var lm = YrcLineRegex().Match(trimmed);
            if (!lm.Success)
                continue;

            if (!long.TryParse(lm.Groups[1].ValueSpan, out long lineStartMs) ||
                !long.TryParse(lm.Groups[2].ValueSpan, out long lineDurMs))
                continue;

            var body = lm.Groups[3].Value;
            var wordMatches = YrcWordRegex().Matches(body);
            bool suffix = wordMatches.Count == 0;
            if (suffix) wordMatches = SuffixWordRegex().Matches(body);
            if (wordMatches.Count == 0) continue;

            var words = new List<LyricWord>(wordMatches.Count);
            var sb = new StringBuilder(body.Length);
            foreach (Match wm in wordMatches)
            {
                if (!long.TryParse(wm.Groups[suffix ? 2 : 1].ValueSpan, out long wStartMs) ||
                    !long.TryParse(wm.Groups[suffix ? 3 : 2].ValueSpan, out long wDurMs))
                    continue;
                string wText = wm.Groups[suffix ? 1 : 3].Value;
                if (wText.Length == 0)
                    continue;
                sb.Append(wText);
                words.Add(new LyricWord
                {
                    Start = TimeSpan.FromMilliseconds(wStartMs),
                    Duration = TimeSpan.FromMilliseconds(Math.Max(60, wDurMs)),
                    Text = wText
                });
            }

            string fullText = sb.ToString().Trim();
            if (string.IsNullOrEmpty(fullText) || words.Count == 0)
                continue;

            list.Add(new LyricLine
            {
                Time = TimeSpan.FromMilliseconds(lineStartMs),
                Duration = TimeSpan.FromMilliseconds(Math.Max(300, lineDurMs)),
                Text = fullText,
                HasTimedWords = true,
                Words = words
            });
        }

        list.Sort((a, b) => a.Time.CompareTo(b.Time));
        return list;
    }

    private static bool TryParseYrcCreditJson(string jsonLine, out LyricLine line)
    {
        line = null!;
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(jsonLine);
            var root = doc.RootElement;
            if (!root.TryGetProperty("t", out var tEl) || !root.TryGetProperty("c", out var cEl) || cEl.ValueKind != System.Text.Json.JsonValueKind.Array)
                return false;

            long ms = tEl.ValueKind == System.Text.Json.JsonValueKind.Number ? tEl.GetInt64() : 0;
            var sb = new StringBuilder();
            foreach (var item in cEl.EnumerateArray())
            {
                if (item.TryGetProperty("tx", out var txEl))
                    sb.Append(txEl.GetString());
            }

            string text = sb.ToString().Trim();
            if (string.IsNullOrEmpty(text))
                return false;

            line = new LyricLine
            {
                Time = TimeSpan.FromMilliseconds(Math.Max(0, ms)),
                Duration = TimeSpan.FromMilliseconds(2000),
                Text = text,
                Words = []
            };
            return true;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>无 YRC 逐字时间轴时（普通 LRC / QQ / 本地歌词），按词/字权重生成丝滑逐词时间轴。</summary>
    private static List<LyricWord> BuildFallbackWords(TimeSpan lineStart, TimeSpan lineDuration, string text)
    {
        var tokens = new List<string>();
        int i = 0;
        while (i < text.Length)
        {
            char c = text[i];
            if (IsAsciiWordChar(c))
            {
                int start = i;
                while (i < text.Length && IsAsciiWordChar(text[i])) i++;
                while (i < text.Length && text[i] == ' ') i++;
                tokens.Add(text[start..i]);
            }
            else
            {
                int start = i;
                i++;
                while (i < text.Length && text[i] == ' ') i++;
                tokens.Add(text[start..i]);
            }
        }

        if (tokens.Count == 0)
            return [];

        // 留出末尾 12% 余韵时间，让整行在唱完前自然点亮完毕
        double activeMs = Math.Max(400.0, lineDuration.TotalMilliseconds * 0.88);
        double totalWeight = 0;
        var weights = new double[tokens.Count];
        for (int k = 0; k < tokens.Count; k++)
        {
            string tk = tokens[k].Trim();
            double w = tk.Length == 0 ? 0.35 : (IsAsciiWordChar(tk[0]) ? Math.Max(1.0, tk.Length * 0.45) : 1.0);
            weights[k] = w;
            totalWeight += w;
        }

        var words = new List<LyricWord>(tokens.Count);
        double cursorMs = lineStart.TotalMilliseconds;
        for (int k = 0; k < tokens.Count; k++)
        {
            double wMs = Math.Max(60.0, activeMs * (weights[k] / Math.Max(0.1, totalWeight)));
            words.Add(new LyricWord
            {
                Start = TimeSpan.FromMilliseconds(cursorMs),
                Duration = TimeSpan.FromMilliseconds(wMs),
                Text = tokens[k]
            });
            cursorMs += wMs;
        }
        return words;
    }

    private static bool IsAsciiWordChar(char c)
        => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '\'' || c == '-';

    private static string CleanAuxiliaryText(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
            return string.Empty;

        string text = InlineWordTimingRegex().Replace(raw, string.Empty);
        text = AngleWordTimingRegex().Replace(text, string.Empty);
        text = text.Trim();
        if (text == "//" || text == "/")
            return string.Empty;
        return text;
    }

    private static List<(TimeSpan Time, string Text)> ParseSingle(string? raw, bool isAuxiliary)
    {
        var list = new List<(TimeSpan, string)>();
        if (string.IsNullOrWhiteSpace(raw))
            return list;

        var lines = raw.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        foreach (var line in lines)
        {
            var trimmed = line.Trim();
            if (trimmed.Length == 0)
                continue;

            if (trimmed[0] == '{')
            {
                if (!isAuxiliary && TryParseYrcCreditJson(trimmed, out var credit))
                    list.Add((credit.Time, credit.Text));
                continue;
            }

            // 兼容网易云 ytlrc / yromalrc 及 QQ 音乐的 [startMs,durMs] 行时间戳格式
            var ym = YrcLineRegex().Match(trimmed);
            if (ym.Success && long.TryParse(ym.Groups[1].ValueSpan, out long yStartMs))
            {
                var yBody = isAuxiliary ? CleanAuxiliaryText(ym.Groups[3].Value) : InlineWordTimingRegex().Replace(ym.Groups[3].Value, string.Empty).Trim();
                if (!string.IsNullOrEmpty(yBody))
                    list.Add((TimeSpan.FromMilliseconds(Math.Max(0, yStartMs)), yBody));
                continue;
            }

            var matches = TimestampRegex().Matches(line);
            if (matches.Count == 0)
                continue;

            var text = TimestampRegex().Replace(line, string.Empty);
            text = isAuxiliary ? CleanAuxiliaryText(text) : text.Trim();
            if (string.IsNullOrEmpty(text))
                continue;

            foreach (Match m in matches)
            {
                int min = int.Parse(m.Groups[1].ValueSpan);
                int sec = int.Parse(m.Groups[2].ValueSpan);
                int ms = 0;
                if (m.Groups[3].Success)
                {
                    var frac = m.Groups[3].ValueSpan;
                    ms = frac.Length switch
                    {
                        1 => int.Parse(frac) * 100,
                        2 => int.Parse(frac) * 10,
                        _ => int.Parse(frac[..3])
                    };
                }
                list.Add((new TimeSpan(0, 0, min, sec, ms), text));
            }
        }

        list.Sort((a, b) => a.Item1.CompareTo(b.Item1));
        return list;
    }
}

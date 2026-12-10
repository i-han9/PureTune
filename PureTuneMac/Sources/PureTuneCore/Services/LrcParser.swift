import Foundation

public enum LrcParser {
    private struct Entry { let ms: Int; let text: String; let order: Int }
    public static func parse(_ lrc: String?, _ tlyric: String? = nil) -> [LyricLine] {
        let main = entries(lrc, translation: false)
        let translations = entries(tlyric, translation: true)
        // 合并相同时间戳，保留原版在距离相等时选择首条译文的行为。
        var unique: [Entry] = []
        for entry in translations where unique.last?.ms != entry.ms { unique.append(entry) }
        var cursor = 0
        return main.map { line in
            while cursor + 1 < unique.count && unique[cursor + 1].ms <= line.ms { cursor += 1 }
            var best: Entry?
            for i in cursor...min(cursor + 1, max(0, unique.count - 1)) where i < unique.count {
                let candidate = unique[i]
                if abs(candidate.ms - line.ms) <= 400 && (best == nil || abs(candidate.ms - line.ms) < abs(best!.ms - line.ms)) {
                    best = candidate
                }
            }
            return LyricLine(time: Double(line.ms) / 1000, text: line.text, translation: best?.text ?? "")
        }
    }
    private static func entries(_ raw: String?, translation: Bool) -> [Entry] {
        guard let raw, let regex = try? NSRegularExpression(pattern: #"\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]"#) else { return [] }
        var result: [Entry] = []
        for line in raw.components(separatedBy: .newlines) {
            let range = NSRange(line.startIndex..., in: line)
            let matches = regex.matches(in: line, range: range)
            let text = regex.stringByReplacingMatches(in: line, range: range, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !(translation && (text == "/" || text == "//")) else { continue }
            for match in matches {
                func part(_ n: Int) -> String { Range(match.range(at: n), in: line).map { String(line[$0]) } ?? "" }
                let fraction = part(3)
                let ms = (Int(fraction) ?? 0) * (fraction.count == 1 ? 100 : fraction.count == 2 ? 10 : 1)
                result.append(Entry(ms: (Int(part(1)) ?? 0) * 60_000 + (Int(part(2)) ?? 0) * 1000 + ms, text: text, order: result.count))
            }
        }
        return result.sorted { $0.ms == $1.ms ? $0.order < $1.order : $0.ms < $1.ms }
    }
}

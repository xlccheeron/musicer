import Foundation

/// 逐字时间戳（LRC enhanced 格式）
struct LyricWord: Identifiable, Equatable {
    let id: Int
    /// 该词的起始时间
    let time: TimeInterval
    let text: String
}

struct LyricLine: Identifiable, Equatable {
    var id: String {
        "\(time.map { String(format: "%.2f", $0) } ?? "plain")-\(id_seed)"
    }
    let id_seed: Int
    let time: TimeInterval?
    let text: String
    /// 同一时间段的翻译文本
    var translation: String?
    /// 逐字时间戳（为空表示整行 LRC）
    var words: [LyricWord] = []

    var isWordTimed: Bool { !words.isEmpty }
}

/// 解析 LRC 歌词：支持逐行 `[mm:ss.xx]`、逐字 `<mm:ss.xx>`，
/// 以及同一时间段成对出现的翻译行。
enum LyricsParser {
    private struct Entry {
        let time: TimeInterval
        let text: String
        let words: [LyricWord]
    }

    static func parse(_ raw: String?) -> [LyricLine] {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        // 部分写入器（如 ffmpeg）会把歌词里的换行存成字面量 \n
        let normalized = raw.replacingOccurrences(of: "\\n", with: "\n")

        var timed: [Entry] = []
        var plain: [LyricLine] = []
        let lineRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        let wordRegex = try? NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#)

        for rawLine in normalized.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            var matches: [(time: TimeInterval, range: NSRange)] = []
            if let lineRegex {
                let range = NSRange(line.startIndex..., in: line)
                for result in lineRegex.matches(in: line, range: range) {
                    guard result.numberOfRanges >= 3,
                          let minRange = Range(result.range(at: 1), in: line),
                          let secRange = Range(result.range(at: 2), in: line) else { continue }
                    let minutes = Double(line[minRange]) ?? 0
                    let seconds = Double(line[secRange]) ?? 0
                    var fraction = 0.0
                    if result.numberOfRanges > 3,
                       let fracRange = Range(result.range(at: 3), in: line) {
                        let digits = line[fracRange]
                        fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                    }
                    matches.append((minutes * 60 + seconds + fraction, result.range(at: 0)))
                }
            }

            if let last = matches.last {
                // 去掉行首所有 [mm:ss.xx] 标记，保留同一时间轴的重复行文本
                var text = line
                for match in matches.reversed() {
                    if let range = Range(match.range, in: text) {
                        text.removeSubrange(range)
                    }
                }
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)

                // 逐字时间戳
                var words: [LyricWord] = []
                if let wordRegex {
                    let ns = text as NSString
                    let range = NSRange(location: 0, length: ns.length)
                    let found = wordRegex.matches(in: text, range: range)
                    for (index, match) in found.enumerated() {
                        guard match.numberOfRanges >= 3,
                              let minRange = Range(match.range(at: 1), in: text),
                              let secRange = Range(match.range(at: 2), in: text) else { continue }
                        let minutes = Double(text[minRange]) ?? 0
                        let seconds = Double(text[secRange]) ?? 0
                        var fraction = 0.0
                        if match.numberOfRanges > 3,
                           let fracRange = Range(match.range(at: 3), in: text) {
                            let digits = text[fracRange]
                            fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                        }
                        let time = minutes * 60 + seconds + fraction
                        // 词文本 = 本时间戳之后、下一个时间戳之前的内容
                        let start = match.range.location + match.range.length
                        let end = index + 1 < found.count ? found[index + 1].range.location : ns.length
                        let piece = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
                            .replacingOccurrences(of: "\r", with: "")
                            .replacingOccurrences(of: "\n", with: "")
                        if piece.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                        words.append(LyricWord(id: words.count, time: time, text: piece))
                    }
                }

                var plainText = text
                if !words.isEmpty {
                    plainText = words.map(\.text).joined()
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !plainText.isEmpty {
                    timed.append(Entry(time: last.time, text: plainText, words: words))
                }
            } else {
                plain.append(LyricLine(id_seed: plain.count, time: nil, text: line))
            }
        }

        guard !timed.isEmpty else { return plain }

        // 相同时间段的多行：首行为原文，其余为翻译
        // 按「时间 + 原始顺序」排序：Swift 的排序不保证稳定，直接按时间排可能把原文与翻译调换
        var result: [LyricLine] = []
        let ordered = timed.enumerated().sorted {
            $0.element.time == $1.element.time ? $0.offset < $1.offset : $0.element.time < $1.element.time
        }.map(\.element)
        for entry in ordered {
            if var last = result.last, let lastTime = last.time, abs(lastTime - entry.time) < 0.05 {
                if last.words.isEmpty && !entry.words.isEmpty {
                    // 逐字行才是原文，原来的整行作为翻译
                    result[result.count - 1] = LyricLine(
                        id_seed: last.id_seed,
                        time: entry.time,
                        text: entry.text,
                        translation: last.text,
                        words: entry.words
                    )
                } else if last.translation == nil {
                    last.translation = entry.text
                    result[result.count - 1] = last
                } else {
                    last.translation = (last.translation ?? "") + "\n" + entry.text
                    result[result.count - 1] = last
                }
                continue
            }
            result.append(LyricLine(id_seed: result.count, time: entry.time, text: entry.text, translation: nil, words: entry.words))
        }
        return result
    }

    /// 当前时间对应的歌词行下标（没有时间轴时返回 nil）。
    static func index(at time: TimeInterval, in lines: [LyricLine]) -> Int? {
        guard lines.contains(where: { $0.time != nil }) else { return nil }
        var index: Int?
        for (i, line) in lines.enumerated() {
            if let t = line.time, t <= time + 0.15 { index = i } else { break }
        }
        return index
    }

    /// 逐字高亮：返回当前正在唱的词下标
    static func activeWordIndex(at time: TimeInterval, in line: LyricLine) -> Int? {
        guard line.isWordTimed else { return nil }
        var index: Int?
        for (i, word) in line.words.enumerated() {
            if word.time <= time + 0.05 { index = i } else { break }
        }
        return index
    }
}

import Foundation

/// 轻量 ID3v2 读取器：直接从文件字节读取歌词（USLT/SYLT/TXXX）和封面（APIC）。
/// 只读、不落盘、不复制任何音频数据。
enum ID3Reader {
    struct Result {
        var title: String?
        var artist: String?
        var album: String?
        var lyrics: String?
        var artwork: Data?
    }

    static func read(_ url: URL) -> Result? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let header = handle.readData(ofLength: 10)
        guard header.count == 10 else { return nil }
        let head = [UInt8](header)
        guard head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 else { return nil } // ID3
        let version = head[3]
        guard version == 2 || version == 3 || version == 4 else { return nil }

        var tagSize = synchsafe(Array(header[6..<10]))
        if head[5] & 0x40 != 0 { // 扩展头，跳过后按剩余长度解析
            guard let extBytes = try? handle.read(upToCount: 4).map({ [UInt8]($0) }), extBytes.count == 4 else { return nil }
            let extSize = version == 2
                ? Int(extBytes[0]) << 16 | Int(extBytes[1]) << 8 | Int(extBytes[2])
                : synchsafe(extBytes) + 4
            _ = try? handle.read(upToCount: max(0, extSize - 4))
            tagSize = max(0, tagSize - extSize)
        }

        guard let raw = try? handle.read(upToCount: tagSize) else { return nil }
        let bytes = [UInt8](raw)
        var result = Result()
        var offset = 0

        while offset + 4 <= bytes.count {
            let headerLength = version == 2 ? 6 : 10
            guard offset + headerLength <= bytes.count else { break }
            let id = String(bytes: Array(bytes[offset..<(offset + (version == 2 ? 3 : 4))]), encoding: .ascii) ?? ""
            guard !id.isEmpty, id.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) else { break }

            let frameSize: Int
            if version == 2 {
                frameSize = Int(bytes[offset + 3]) << 16 | Int(bytes[offset + 4]) << 8 | Int(bytes[offset + 5])
            } else if version == 4 {
                frameSize = synchsafe(Array(bytes[(offset + 4)..<(offset + 8)]))
            } else {
                let s = Array(bytes[(offset + 4)..<(offset + 8)])
                frameSize = Int(s[0]) << 24 | Int(s[1]) << 16 | Int(s[2]) << 8 | Int(s[3])
            }
            guard frameSize > 0, offset + headerLength + frameSize <= bytes.count else { break }
            let body = Array(bytes[(offset + headerLength)..<(offset + headerLength + frameSize)])
            apply(frame: mapped(id), body: body, to: &result)
            offset += headerLength + frameSize
        }
        return result
    }

    private static func mapped(_ id: String) -> String {
        ["TT2": "TIT2", "TP1": "TPE1", "TAL": "TALB", "ULT": "USLT", "PIC": "APIC"][id] ?? id
    }

    private static func apply(frame id: String, body: [UInt8], to result: inout Result) {
        guard !body.isEmpty else { return }
        switch id {
        case "TIT2", "TPE1", "TALB", "TIT1", "TPE2":
            let text = decodeText(Array(body.dropFirst()), encoding: body[0]) ?? ""
            if id == "TIT2" || id == "TIT1" { result.title = nonempty(text) }
            if id == "TPE1" || id == "TPE2" { result.artist = nonempty(text) }
            if id == "TALB" { result.album = nonempty(text) }

        case "USLT":
            // encoding(1) + language(3) + descriptor(terminated) + text
            guard body.count >= 5 else { return }
            let encoding = body[0]
            let (_, textStart) = terminated(body, start: 4, encoding: encoding)
            let text = decodeText(Array(body[min(textStart, body.count)...]), encoding: encoding) ?? ""
            if result.lyrics == nil { result.lyrics = nonempty(text) }

        case "SYLT":
            // encoding(1) + language(3) + timestamp format(1) + type(1) + descriptor(terminated)
            guard body.count >= 7 else { return }
            let encoding = body[0]
            let (_, textStart) = terminated(body, start: 6, encoding: encoding)
            var lines: [String] = []
            var pos = min(textStart, body.count)
            while pos + 4 <= body.count {
                let (text, next) = terminated(body, start: pos, encoding: encoding)
                let tsStart = next
                guard tsStart + 4 <= body.count else { break }
                let s = Array(body[tsStart..<(tsStart + 4)])
                let stamp = UInt32(s[0]) << 24 | UInt32(s[1]) << 16 | UInt32(s[2]) << 8 | UInt32(s[3])
                let seconds = TimeInterval(stamp) / 1000
                let minutes = Int(seconds / 60)
                let secs = Int(seconds) % 60
                let centis = Int((seconds - floor(seconds)) * 100)
                if !text.isEmpty { lines.append(String(format: "[%02d:%02d.%02d]%@", minutes, secs, centis, text)) }
                pos = tsStart + 4
            }
            if result.lyrics == nil, !lines.isEmpty { result.lyrics = lines.joined(separator: "\n") }

        case "TXXX":
            guard body.count >= 2 else { return }
            let encoding = body[0]
            let (desc, afterDesc) = terminated(body, start: 1, encoding: encoding)
            let value = decodeText(Array(body[min(afterDesc, body.count)...]), encoding: encoding) ?? ""
            let d = desc.lowercased()
            let isLyrics = d.contains("lyric") || d == "uslt" || d == "sylt" || d == "unsyncedlyrics"
            if isLyrics && !value.isEmpty, result.lyrics == nil { result.lyrics = value }

        case "APIC", "PIC":
            guard body.count >= 4 else { return }
            let encoding = body[0]
            let (_, afterMIME) = terminated(body, start: 1, encoding: 0)
            let descStart = afterMIME + 1 // 跳过图片类型字节
            let (_, afterDesc) = terminated(body, start: descStart, encoding: encoding)
            let image = Data(body[min(afterDesc, body.count)...])
            if image.count > 1024, result.artwork == nil { result.artwork = image }

        default:
            break
        }
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private static func synchsafe(_ bytes: [UInt8]) -> Int {
        bytes.reduce(0) { ($0 << 7) | Int($1 & 0x7F) }
    }

    private static func decodeText(_ bytes: [UInt8], encoding: UInt8) -> String? {
        let data = Data(bytes)
        let value: String?
        switch encoding {
        case 0: value = String(data: data, encoding: .isoLatin1)
        case 1:
            if data.count >= 2, data[data.startIndex] == 0xFF, data[data.index(after: data.startIndex)] == 0xFE {
                value = String(data: data, encoding: .utf16LittleEndian)
            } else {
                value = String(data: data, encoding: .utf16BigEndian) ?? String(data: data, encoding: .utf16)
            }
        case 2: value = String(data: data, encoding: .utf16BigEndian)
        default: value = String(data: data, encoding: .utf8)
        }
        guard var value else { return nil }
        if value.first == "\u{FEFF}" { value.removeFirst() }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0000}"))
    }

    /// 按编码读取以 0 结尾的字段，返回 (字符串, 终止符后的下标)
    private static func terminated(_ bytes: [UInt8], start: Int, encoding: UInt8) -> (String, Int) {
        let unit = (encoding == 1 || encoding == 2) ? 2 : 1
        var i = start
        while i + unit <= bytes.count {
            if bytes[i..<(i + unit)].allSatisfy({ $0 == 0 }) {
                return (decodeText(Array(bytes[start..<i]), encoding: encoding) ?? "", i + unit)
            }
            i += unit
        }
        return (decodeText(Array(bytes[min(start, bytes.count)...]), encoding: encoding) ?? "", bytes.count)
    }
}

import Foundation
import UIKit

/// 一首本地歌曲。注意：这里只保存文件的安全书签与从文件现场读取到的元数据，
/// 永远不会把音乐文件复制进 App 沙盒、缓存或程序目录。
struct Track: Identifiable, Equatable {
    let id: String
    let url: URL
    let bookmarkData: Data
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let artworkData: Data?
    let lyricsText: String?
    let dateAdded: Date
    /// 音质信息（来自文件元数据）
    let codec: String?
    let sampleRate: Double?
    /// 是否杜比全景声
    let isAtmos: Bool
    /// 所属音乐来源
    let sourceId: String?

    var isLossless: Bool {
        guard let codec else { return false }
        return ["ALAC", "FLAC", "PCM"].contains(codec)
    }

    /// 高解析度无损：采样率高于 48 kHz（Apple 交付上限 192 kHz）
    var isHiRes: Bool {
        (sampleRate ?? 0) > 48_000
    }

    /// 音质档位（参考 Apple Music：标准 / 无损 / 高解析无损 / 杜比全景声）
    var qualityTier: QualityTier {
        if isAtmos { return .dolbyAtmos }
        if isLossless { return isHiRes ? .hiResLossless : .lossless }
        return .aac
    }

    var artwork: UIImage? {
        guard let artworkData else { return nil }
        return UIImage(data: artworkData)
    }

    var lyrics: [LyricLine] {
        LyricsParser.parse(lyricsText ?? "")
    }

    /// 按 id 判断同一首歌（避免逐字段比较大块二进制数据）
    static func == (lhs: Track, rhs: Track) -> Bool { lhs.id == rhs.id }

    var durationText: String {
        guard duration.isFinite, duration > 0 else { return "0:00" }
        let total = Int(duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 音质档位
enum QualityTier: String {
    /// 标准 AAC（256 kbps / 44.1 kHz）
    case aac
    /// 无损（44.1–48 kHz，最高 24 bit / 48 kHz）
    case lossless
    /// 高解析度无损（44.1–192 kHz，最高 24 bit / 192 kHz）
    case hiResLossless
    /// 杜比全景声（48 kHz / 24 bit）
    case dolbyAtmos

    var title: String {
        switch self {
        case .aac: return "AAC"
        case .lossless: return "Lossless"
        case .hiResLossless: return "Hi-Res Lossless"
        case .dolbyAtmos: return "Dolby Atmos"
        }
    }

    var symbol: String {
        switch self {
        case .aac: return "waveform"
        case .lossless: return "diamond.fill"
        case .hiResLossless: return "diamond.fill"
        case .dolbyAtmos: return "dot.radiowaves.left.and.right"
        }
    }
}

struct BookmarkRecord: Codable {
    let id: String
    let bookmarkData: Data
    let dateAdded: Date
    var sourceId: String?
}

/// 音乐来源：一次导入的文件或文件夹
struct MediaSource: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case files, folder
        var title: String { self == .folder ? "文件夹" : "文件" }
        var symbol: String { self == .folder ? "folder" : "doc" }
    }

    let id: String
    var name: String
    var kind: Kind
    var addedAt: Date
    /// 文件夹来源的安全书签，用于重新扫描（文件来源为 nil）
    var bookmarkData: Data? = nil
}

enum RepeatMode: String, CaseIterable {
    case off, all, one
}

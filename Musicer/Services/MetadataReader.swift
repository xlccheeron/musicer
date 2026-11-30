import Foundation
import AVFoundation

struct MusicMetadata {
    var title: String?
    var artist: String?
    var album: String?
    var duration: TimeInterval
    var artwork: Data?
    var lyrics: String?
    var codec: String?
    var sampleRate: Double?
    var isAtmos: Bool
}

/// 只读地解析音乐文件元信息：AVFoundation 负责通用/M4A/Vorbis 标签，
/// ID3Reader 兜底直接读取 MP3 的 USLT/SYLT 歌词与 APIC 封面。
enum MetadataReader {
    static func read(url: URL) async -> MusicMetadata {
        let asset = AVURLAsset(url: url)
        async let durationValue = loadDuration(asset)
        async let common: [AVMetadataItem] = (try? await asset.load(.commonMetadata)) ?? []
        async let id3 = asset.loadMetadata(for: .id3Metadata)
        async let itunes = asset.loadMetadata(for: .iTunesMetadata)
        async let all: [AVMetadataItem] = (try? await asset.load(.metadata)) ?? []

        var meta = MusicMetadata(
            title: nil,
            artist: nil,
            album: nil,
            duration: await durationValue,
            artwork: nil,
            lyrics: nil,
            codec: nil,
            sampleRate: nil,
            isAtmos: false
        )

        // 1) ID3 原始字节：歌词与封面最可靠的来源
        if let id3Info = ID3Reader.read(url) {
            meta.title = id3Info.title
            meta.artist = id3Info.artist
            meta.album = id3Info.album
            meta.lyrics = id3Info.lyrics
            meta.artwork = id3Info.artwork
        }

        // 2) AVFoundation 通用字段（M4A 的 key 是数字，用 identifier 后缀匹配）
        for item in await common {
            let key = (item.key as? String) ?? ""
            let identifier = item.identifier?.rawValue ?? ""
            let tag = (key + " " + identifier).lowercased()
            if meta.title == nil && (tag.hasSuffix("title") || tag.hasSuffix("tit2") || tag.hasSuffix("%a9nam")) {
                meta.title = await stringValue(item)
            } else if meta.artist == nil && (tag.hasSuffix("artist") || tag.hasSuffix("tpe1") || tag.hasSuffix("%a9art")) {
                meta.artist = await stringValue(item)
            } else if meta.album == nil && (tag.hasSuffix("albumname") || tag.hasSuffix("talb") || tag.hasSuffix("%a9alb")) {
                meta.album = await stringValue(item)
            } else if meta.artwork == nil && (tag.hasSuffix("artwork") || tag.hasSuffix("apic") || tag.hasSuffix("covr")) {
                meta.artwork = try? await item.load(.dataValue)
            }
        }

        // 3) 各容器格式的歌词字段（M4A 的 ©lyr、Vorbis 的 LYRICS 等）
        let candidates = ((try? await id3) ?? []) + ((try? await itunes) ?? []) + (await all)
        for item in candidates {
            guard meta.lyrics == nil else { break }
            let key = (item.key as? String) ?? ""
            let identifier = item.identifier?.rawValue ?? ""
            let tag = (key + " " + identifier).lowercased()
            guard tag.contains("lyr") || tag.contains("uslt") || tag.contains("sylt") else { continue }
            guard let value = await stringValue(item), !value.isEmpty else { continue }
            // TXXX 里可能混有其他自定义字段，只接受看起来像歌词的内容
            if !tag.contains("txxx") || value.contains("[") || value.count > 12 {
                meta.lyrics = value
            }
        }

        // 4) 兜底展示名
        meta.title = nonempty(meta.title) ?? url.deletingPathExtension().lastPathComponent
        meta.artist = nonempty(meta.artist) ?? "未知艺术家"
        meta.album = nonempty(meta.album) ?? "未知专辑"

        // 5) 音质信息（复用已加载的 metadata，避免二次读取）
        await readQuality(of: asset, metadata: all, into: &meta)
        return meta
    }

    /// 读取编码格式、采样率，以及杜比全景声标记
    private static func readQuality(of asset: AVAsset, metadata items: [AVMetadataItem], into meta: inout MusicMetadata) async {
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard let track = tracks.first else { return }

        if let descriptions = try? await track.load(.formatDescriptions), let description = descriptions.first {
            if let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                meta.sampleRate = format.mSampleRate
                meta.codec = codecName(for: format.mFormatID)
                if format.mFormatID == 0x64766865 || format.mFormatID == 0x64766320 { // 'dvhe' / 'dvc '
                    meta.isAtmos = true
                }
            }
        }

        // 元数据里也可能带 atmos / dolby 标记
        for item in items {
            let key = (item.key as? String) ?? ""
            let identifier = item.identifier?.rawValue ?? ""
            let tag = (key + " " + identifier).lowercased()
            if tag.contains("atmos") || tag.contains("dolby") {
                meta.isAtmos = true
                break
            }
        }
    }

    private static func codecName(for formatID: AudioFormatID) -> String {
        switch formatID {
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEG4AAC: return "AAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case 0x664C6143: return "FLAC" // 'fLaC'
        case 0x4F707573: return "Opus" // 'Opus'
        case kAudioFormatAMR: return "AMR"
        default: return "音频"
        }
    }

    private static func loadDuration(_ asset: AVAsset) async -> TimeInterval {
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        return seconds.isFinite ? seconds : 0
    }

    private static func stringValue(_ item: AVMetadataItem) async -> String? {
        try? await item.load(.stringValue)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}

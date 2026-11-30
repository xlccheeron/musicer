import Foundation
import AVFoundation
import MediaToolbox

struct EQBand: Codable, Identifiable, Equatable {
    var id: Int
    var frequency: Double
    var gain: Double

    static let defaults: [EQBand] = [
        EQBand(id: 0, frequency: 31, gain: 0),
        EQBand(id: 1, frequency: 62, gain: 0),
        EQBand(id: 2, frequency: 125, gain: 0),
        EQBand(id: 3, frequency: 250, gain: 0),
        EQBand(id: 4, frequency: 500, gain: 0),
        EQBand(id: 5, frequency: 1000, gain: 0),
        EQBand(id: 6, frequency: 2000, gain: 0),
        EQBand(id: 7, frequency: 4000, gain: 0),
        EQBand(id: 8, frequency: 8000, gain: 0),
        EQBand(id: 9, frequency: 16000, gain: 0)
    ]

    var title: String {
        frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
    }
}

enum EQPreset: String, CaseIterable, Identifiable {
    case flat = "平坦"
    case pop = "流行"
    case rock = "摇滚"
    case jazz = "爵士"
    case classical = "古典"
    case vocal = "人声"
    case bassBoost = "低音增强"

    var id: String { rawValue }

    /// 10 段增益（dB），顺序与 EQBand.defaults 一致
    var gains: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .pop: return [-1, 0, 2, 3, 1, -1, -1, 1, 2, 1]
        case .rock: return [4, 3, 1, -1, -2, 0, 2, 3, 3, 2]
        case .jazz: return [3, 2, 0, 1, -1, -1, 0, 1, 2, 2]
        case .classical: return [3, 2, 1, 0, 0, 0, -1, -2, -2, -3]
        case .vocal: return [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1]
        case .bassBoost: return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        }
    }
}

/// 双二阶峰值滤波器（RBJ cookbook）
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    mutating func process(_ input: Double) -> Double {
        let output = b0 * input + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = input
        y2 = y1; y1 = output
        return output
    }

    static func peaking(frequency: Double, gainDB: Double, q: Double, sampleRate: Double) -> Biquad {
        guard sampleRate > 0, abs(gainDB) > 0.001 else { return Biquad() }
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let alpha = sin(w0) / (2.0 * max(0.3, q))
        let a0 = 1.0 + alpha / a
        var filter = Biquad()
        filter.b0 = (1.0 + alpha * a) / a0
        filter.b1 = (-2.0 * cosW0) / a0
        filter.b2 = (1.0 - alpha * a) / a0
        filter.a1 = (-2.0 * cosW0) / a0
        filter.a2 = (1.0 - alpha / a) / a0
        return filter
    }
}

/// 通过 MTAudioProcessingTap 为 AVPlayer 附加真实的十段图形均衡器。
/// 默认关闭（不挂载 tap），打开后对播放中的两路 deck 同时生效。
final class EQTapProcessor {
    private(set) var bands: [EQBand]
    private var format: AudioStreamBasicDescription?
    private var filters: [[Biquad]] = []
    private var sampleRate: Double = 44100
    private var channelCount: Int = 2

    init(bands: [EQBand]) {
        self.bands = bands
    }

    func update(bands: [EQBand]) {
        self.bands = bands
        rebuildFilters()
    }

    /// 由 prepare 回调写入处理格式
    fileprivate func prepare(format: AudioStreamBasicDescription) {
        self.format = format
        rebuildFilters()
    }

    private func rebuildFilters() {
        guard let format, format.mSampleRate > 0 else { return }
        sampleRate = format.mSampleRate
        channelCount = max(1, Int(format.mChannelsPerFrame))
        filters = (0..<channelCount).map { _ in
            bands.map { Biquad.peaking(frequency: $0.frequency, gainDB: $0.gain, q: 1.1, sampleRate: sampleRate) }
        }
    }

    // MARK: - 实时处理

    fileprivate func process(_ bufferListInOut: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard let format, !filters.isEmpty, frames > 0 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
        guard buffers.count > 0 else { return }

        let channels = max(1, Int(format.mChannelsPerFrame))
        let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let bits = Int(format.mBitsPerChannel)
        let interleaved = buffers.count == 1 && channels > 1

        for index in buffers.indices {
            let buffer = buffers[index]
            guard let data = buffer.mData, buffer.mDataByteSize > 0 else { continue }
            let channel = interleaved ? 0 : min(index, channelCount - 1)

            if isFloat, bits == 32 {
                let pointer = data.assumingMemoryBound(to: Float.self)
                if interleaved {
                    for frame in 0..<frames {
                        for c in 0..<channels {
                            let i = frame * channels + c
                            guard i < frames * channels else { break }
                            pointer[i] = Float(apply(Double(pointer[i]), channel: c))
                        }
                    }
                } else {
                    for frame in 0..<frames {
                        guard frame < buffer.mDataByteSize / 4 else { break }
                        pointer[frame] = Float(apply(Double(pointer[frame]), channel: channel))
                    }
                }
            } else if !isFloat, bits == 16 {
                let pointer = data.assumingMemoryBound(to: Int16.self)
                if interleaved {
                    for frame in 0..<frames {
                        for c in 0..<channels {
                            let i = frame * channels + c
                            guard i < frames * channels else { break }
                            let processed = apply(Double(pointer[i]), channel: c)
                            pointer[i] = Int16(max(-32768, min(32767, processed)))
                        }
                    }
                } else {
                    for frame in 0..<frames {
                        guard frame < buffer.mDataByteSize / 2 else { break }
                        let processed = apply(Double(pointer[frame]), channel: channel)
                        pointer[frame] = Int16(max(-32768, min(32767, processed)))
                    }
                }
            }
        }
    }

    private func apply(_ sample: Double, channel: Int) -> Double {
        guard channel < filters.count else { return sample }
        var value = sample
        for index in filters[channel].indices {
            value = filters[channel][index].process(value)
        }
        return value
    }

    /// 生成可挂到 AVPlayerItem 上的 tap
    func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: EQTapCallbacks.initCallback,
            finalize: EQTapCallbacks.finalizeCallback,
            prepare: EQTapCallbacks.prepareCallback,
            unprepare: EQTapCallbacks.unprepareCallback,
            process: EQTapCallbacks.processCallback
        )
        var tap: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tap
        )
        guard status == noErr else { return nil }
        return tap?.takeRetainedValue()
    }
}

private enum EQTapCallbacks {
    /// 把处理器指针放进 tapStorage，供 process 回调取用
    static let initCallback: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
        if let clientInfo {
            tapStorageOut.pointee = clientInfo
        }
    }

    static let finalizeCallback: MTAudioProcessingTapFinalizeCallback = { _ in }

    static let prepareCallback: MTAudioProcessingTapPrepareCallback = { tap, _, processingFormat in
        let processor = Unmanaged<EQTapProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        processor.prepare(format: processingFormat.pointee)
    }

    static let unprepareCallback: MTAudioProcessingTapUnprepareCallback = { _ in }

    static let processCallback: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
        let processor = Unmanaged<EQTapProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()

        var frames = numberFrames
        var sourceFlags = MTAudioProcessingTapFlags()
        let status = MTAudioProcessingTapGetSourceAudio(
            tap,
            numberFrames,
            bufferListInOut,
            &sourceFlags,
            nil,
            &frames
        )
        if status == noErr {
            processor.process(bufferListInOut, frames: Int(frames))
        }
        numberFramesOut.pointee = frames
        flagsOut.pointee = sourceFlags
    }
}

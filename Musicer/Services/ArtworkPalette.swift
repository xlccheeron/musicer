import Foundation
import UIKit
import SwiftUI
import CoreImage

/// 从封面图中提取主色，用于播放器背景配色与「随机」强调色。
enum ArtworkPalette {
    struct Palette {
        /// 饱和度较高、适合做强调色
        var vivid: UIColor
    }

    private static var cache: [String: Palette] = [:]

    /// `cacheKey` 应使用曲目 ID。只有没有稳定标识的旧调用才退回 Data 哈希。
    static func palette(from data: Data?, cacheKey: String? = nil) -> Palette? {
        guard let data else { return nil }
        let key = cacheKey ?? "artwork-\(data.hashValue)"
        if let cached = cache[key] { return cached }
        guard let result = compute(from: data) else { return nil }
        cache[key] = result
        return result
    }

    /// 供 SwiftUI 使用的强调色
    static func accent(from data: Data?, cacheKey: String? = nil) -> Color? {
        guard let palette = palette(from: data, cacheKey: cacheKey) else { return nil }
        return Color(uiColor: palette.vivid)
    }

    private static func compute(from data: Data) -> Palette? {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else { return nil }
        let ciImage = CIImage(cgImage: cgImage)

        // 采样 12x12 网格，找出最鲜艳的颜色与整体平均色
        let width = 12
        let height = 12
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: CGFloat(width) / ciImage.extent.width,
                                                                 y: CGFloat(height) / ciImage.extent.height))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        guard let provider = cg.dataProvider, let cfData = provider.data else { return nil }
        let base = CFDataGetBytePtr(cfData)!
        let totalLength = CFDataGetLength(cfData)
        let bytesPerRow = width * 4
        guard totalLength >= bytesPerRow * height else { return nil }

        var bestScore: CGFloat = -1
        var best = UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)

        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bytesPerRow + x * 4
                let r = CGFloat(base[offset]) / 255
                let g = CGFloat(base[offset + 1]) / 255
                let b = CGFloat(base[offset + 2]) / 255

                let (hue, saturation, brightness) = rgbToHSB(r: r, g: g, b: b)
                // 忽略接近黑白的像素，避免选中脏背景
                guard saturation > 0.12, brightness > 0.12 else { continue }
                let score = saturation * 1.6 + brightness * 0.4 + (hue > 0.95 || hue < 0.08 ? 0.12 : 0)
                if score > bestScore {
                    bestScore = score
                    best = UIColor(hue: hue, saturation: min(1, max(0.55, saturation)), brightness: min(0.92, max(0.45, brightness)), alpha: 1)
                }
            }
        }

        return Palette(vivid: best)
    }

    private static func rgbToHSB(r: CGFloat, g: CGFloat, b: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let maxValue = max(r, g, b)
        let minValue = min(r, g, b)
        let delta = maxValue - minValue
        var hue: CGFloat = 0
        if delta != 0 {
            if maxValue == r {
                hue = (g - b) / delta.truncatingRemainder(dividingBy: 6)
            } else if maxValue == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        let saturation = maxValue == 0 ? 0 : delta / maxValue
        return (hue / 360, saturation, maxValue)
    }
}

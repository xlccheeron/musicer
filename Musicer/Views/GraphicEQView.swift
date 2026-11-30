import SwiftUI

/// 十段图形均衡器：可拖拽调节每一段增益，并显示实时曲线。
struct GraphicEQView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var player: CrossfadePlayer

    private let gainRange: Double = 12

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 14) {
                Toggle("启用均衡器", isOn: $settings.eqEnabled)
                    .onChange(of: settings.eqEnabled) { _, _ in
                        player.refreshEqualizer()
                    }

                presets
                    .grayscale(settings.eqEnabled ? 0 : 1)
                    .opacity(settings.eqEnabled ? 1 : 0.45)

                curveSection(height: geo.size.height * 0.62)
                    .grayscale(settings.eqEnabled ? 0 : 1)
                    .opacity(settings.eqEnabled ? 1 : 0.45)

                bandLabels
                    .grayscale(settings.eqEnabled ? 0 : 1)
                    .opacity(settings.eqEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .navigationTitle("GraphicEQ 均衡器")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(EQPreset.allCases) { preset in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { settings.applyPreset(preset) }
                        player.refreshEqualizer()
                    } label: {
                        Text(preset.rawValue)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                settings.eqPresetName == preset.rawValue
                                    ? Color.accentColor.opacity(0.2)
                                    : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                            .foregroundStyle(settings.eqPresetName == preset.rawValue ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func curveSection(height: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack {
                grid(in: geo.size)
                EQCurveShape(bands: settings.eqBands, gainRange: gainRange)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                ForEach(Array(settings.eqBands.enumerated()), id: \.element.id) { index, band in
                    BandHandle(
                        band: band,
                        x: geo.size.width * (CGFloat(index) + 0.5) / CGFloat(settings.eqBands.count),
                        height: geo.size.height,
                        gainRange: gainRange
                    ) { newGain in
                        var bands = settings.eqBands
                        bands[index].gain = newGain
                        settings.eqBands = bands
                        settings.eqPresetName = "自定义"
                        player.refreshEqualizer()
                    }
                }
            }
        }
        .frame(height: height)
    }

    private func grid(in size: CGSize) -> some View {
        Path { path in
            let steps = 6
            for i in 0...steps {
                let y = size.height * CGFloat(i) / CGFloat(steps)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            for i in 0...6 {
                let x = size.width * CGFloat(i) / 6
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
        .stroke(Color.secondary.opacity(0.18), lineWidth: 0.5)
    }

    private var bandLabels: some View {
        HStack(spacing: 0) {
            ForEach(settings.eqBands) { band in
                Text(band.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// 均衡器曲线
private struct EQCurveShape: Shape {
    let bands: [EQBand]
    let gainRange: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard !bands.isEmpty else { return path }
        let count = CGFloat(bands.count)
        for (index, band) in bands.enumerated() {
            let x = rect.width * (CGFloat(index) + 0.5) / count
            let normalized = CGFloat((band.gain + gainRange) / (gainRange * 2))
            let y = rect.height * (1 - normalized)
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}

/// 单个频段的拖拽手柄
private struct BandHandle: View {
    let band: EQBand
    let x: CGFloat
    let height: CGFloat
    let gainRange: Double
    let onChange: (Double) -> Void

    @State private var startGain: Double?

    var body: some View {
        let normalized = CGFloat((band.gain + gainRange) / (gainRange * 2))
        let y = height * (1 - normalized)
        return ZStack {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 20, height: 20)
                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 2))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            Text(String(format: "%+.0f", band.gain))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.45), in: Capsule())
                .offset(y: -24)
        }
        .position(x: x, y: y)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let base = startGain ?? band.gain
                    if startGain == nil { startGain = base }
                    let delta = -Double(value.translation.height / height) * gainRange * 2
                    let newGain = max(-gainRange, min(gainRange, base + delta))
                    onChange((newGain * 2).rounded() / 2)
                }
                .onEnded { _ in startGain = nil }
        )
    }
}

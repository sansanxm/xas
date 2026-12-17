import SwiftUI

struct TrackEQPanelView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager

    private var targetCue: SoundCue? {
        store.selectedSound ?? store.activePlayingSound
    }

    private var isShowingPlayingFallback: Bool {
        store.selectedSound == nil && store.activePlayingSound != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if store.settings.showEQPanel {
                Divider()
                eqConsoleBody
                    .transition(.opacity)
            }
        }
        .background(.bar)
    }

    private var headerBar: some View {
        let cue = targetCue
        let gains = cue?.eqGains ?? EQBands.defaultGains
        let eqEnabled = cue?.eqEnabled ?? true
        let activePreset = EQBands.matchingPreset(for: gains)
        let hasChanges = gains.contains { abs($0) > 0.05 }

        return HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    store.settings.showEQPanel.toggle()
                    store.saveSettings()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(cue?.hasCustomEQ == true ? (cue?.swiftUIColor ?? store.settings.accent.color) : .secondary)
                    Text("EQ 8-Band")
                        .font(.subheadline.weight(.bold))
                    Image(systemName: store.settings.showEQPanel ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let cue {
                HStack(spacing: 6) {
                    Circle()
                        .fill(cue.swiftUIColor)
                        .frame(width: 7, height: 7)
                    Text(
                        isShowingPlayingFallback
                            ? (store.lang == .vi ? "Đang phát: \(cue.name)" : "Playing: \(cue.name)")
                            : cue.name
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: 190, alignment: .leading)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(cue.swiftUIColor.opacity(0.12), in: Capsule())
            } else {
                Text(store.lang == .vi ? "Chọn 1 bài nhạc để chỉnh EQ riêng" : "Select a track to edit its EQ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if store.settings.showEQPanel, let cue {
                HStack(spacing: 4) {
                    ForEach(EQPreset.selectablePresets) { preset in
                        let selected = activePreset == preset
                        Button {
                            store.updateEQ(for: cue.id) {
                                $0.eqGains = preset.gains
                                $0.eqEnabled = true
                            }
                        } label: {
                            Text(preset.title(lang: store.lang))
                                .font(.system(size: 11, weight: selected ? .bold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    selected ? cue.swiftUIColor.opacity(0.20) : Color.primary.opacity(0.05),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? cue.swiftUIColor : .secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if activePreset == .custom {
                        Text(EQPreset.custom.title(lang: store.lang))
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(cue.swiftUIColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(cue.swiftUIColor)
                    }
                }

                Divider()
                    .frame(height: 14)

                Button {
                    store.updateEQ(for: cue.id) {
                        $0.eqEnabled.toggle()
                    }
                } label: {
                    Text(eqEnabled ? (store.lang == .vi ? "Đang bật" : "Active") : "Bypass")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            eqEnabled ? Color.green.opacity(0.18) : Color.orange.opacity(0.18),
                            in: Capsule()
                        )
                        .foregroundStyle(eqEnabled ? .green : .orange)
                }
                .buttonStyle(.plain)
                .help(store.lang == .vi ? "Bật / Tạm tắt (Bypass) EQ cho bài này" : "Toggle / Bypass EQ for this track")

                Button {
                    store.updateEQ(for: cue.id) {
                        $0.eqGains = EQBands.defaultGains
                        $0.eqEnabled = true
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(hasChanges ? .primary : .tertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!hasChanges && eqEnabled)
                .help(store.lang == .vi ? "Đưa EQ bài này về Phẳng (0 dB)" : "Reset track EQ to Flat (0 dB)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private var eqConsoleBody: some View {
        let cue = targetCue
        let gains = cue?.eqGains ?? EQBands.defaultGains
        let eqEnabled = cue?.eqEnabled ?? true
        let accent = cue?.swiftUIColor ?? store.settings.accent.color

        return HStack(spacing: 12) {
            VStack {
                Text("+12")
                Spacer()
                Text("0 dB")
                Spacer()
                Text("-12")
            }
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.tertiary)
            .frame(width: 26, height: 84)
            .padding(.bottom, 14)

            ZStack {
                EQResponseCurveOverlay(
                    gains: gains,
                    accentColor: accent,
                    isActive: cue != nil && eqEnabled
                )
                .padding(.top, 16)
                .padding(.bottom, 18)
                .padding(.horizontal, 18)

                HStack(spacing: 10) {
                    ForEach(0..<8, id: \.self) { idx in
                        EQVerticalBandFader(
                            freqLabel: EQBands.shortLabels[idx],
                            gain: gains[idx],
                            accentColor: accent,
                            isDisabled: cue == nil,
                            isBypassed: !eqEnabled,
                            onChange: { newVal in
                                guard let cue else { return }
                                store.updateEQ(for: cue.id) {
                                    var updated = EQBands.normalized($0.eqGains)
                                    updated[idx] = newVal
                                    $0.eqGains = updated
                                    if !$0.eqEnabled { $0.eqEnabled = true }
                                }
                            },
                            onResetBand: {
                                guard let cue else { return }
                                store.updateEQ(for: cue.id) {
                                    var updated = EQBands.normalized($0.eqGains)
                                    updated[idx] = 0.0
                                    $0.eqGains = updated
                                }
                            }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(height: 136)
        .opacity(cue == nil ? 0.45 : (eqEnabled ? 1.0 : 0.62))
    }
}

private struct EQResponseCurveOverlay: View {
    let gains: [Double]
    let accentColor: Color
    let isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let midY = h / 2

            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: midY))
                    p.addLine(to: CGPoint(x: w, y: midY))
                }
                .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if w > 16, h > 8 {
                    let points: [CGPoint] = (0..<8).map { i in
                        let x = w * CGFloat(i) / 7.0
                        let norm = max(-1.0, min(1.0, gains[i] / EQBands.maxGain))
                        let y = midY - CGFloat(norm) * (h / 2)
                        return CGPoint(x: x, y: y)
                    }

                    Path { p in
                        guard let first = points.first else { return }
                        p.move(to: first)
                        for i in 1..<points.count {
                            let prev = points[i - 1]
                            let curr = points[i]
                            let midX = (prev.x + curr.x) / 2
                            p.addCurve(
                                to: curr,
                                control1: CGPoint(x: midX, y: prev.y),
                                control2: CGPoint(x: midX, y: curr.y)
                            )
                        }
                    }
                    .stroke(
                        (isActive ? accentColor : Color.secondary).opacity(0.45),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct EQVerticalBandFader: View {
    let freqLabel: String
    let gain: Double
    let accentColor: Color
    let isDisabled: Bool
    let isBypassed: Bool
    let onChange: (Double) -> Void
    let onResetBand: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            Text(formattedGain)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(abs(gain) > 0.05 && !isBypassed && !isDisabled ? accentColor : .secondary)
                .frame(height: 13)

            GeometryReader { geo in
                let h = max(24, geo.size.height)
                let midY = h / 2
                let clamped = max(EQBands.minGain, min(EQBands.maxGain, gain))
                let norm = clamped / EQBands.maxGain // -1...1
                let thumbY = midY - CGFloat(norm) * (h / 2 - 6)
                let fillTop = min(midY, thumbY)
                let fillHeight = abs(thumbY - midY)
                let activeColor = isBypassed ? Color.secondary : accentColor

                ZStack {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 4, height: h)

                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 10, height: 1)

                    if fillHeight > 1 {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(activeColor.opacity(0.82))
                            .frame(width: 4, height: fillHeight)
                            .position(x: geo.size.width / 2, y: fillTop + fillHeight / 2)
                    }

                    Circle()
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .frame(width: 13, height: 13)
                        .overlay(
                            Circle()
                                .strokeBorder(activeColor, lineWidth: 2)
                        )
                        .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5)
                        .position(x: geo.size.width / 2, y: thumbY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !isDisabled else { return }
                            let usable = max(12, h - 12)
                            let clampedY = max(6, min(h - 6, value.location.y))
                            let ratio = (midY - clampedY) / (usable / 2)
                            let rawDb = max(EQBands.minGain, min(EQBands.maxGain, Double(ratio) * EQBands.maxGain))
                            let stepped = (rawDb * 2.0).rounded() / 2.0
                            let snapped = abs(stepped) < 0.25 ? 0.0 : stepped
                            onChange(snapped)
                        }
                )
                .onTapGesture(count: 2) {
                    guard !isDisabled else { return }
                    onResetBand()
                }
            }
            .frame(maxWidth: .infinity)

            Text(freqLabel)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(height: 13)
        }
    }

    private var formattedGain: String {
        if abs(gain) < 0.05 { return "0" }
        return gain > 0 ? String(format: "+%.1f", gain) : String(format: "%.1f", gain)
    }
}

import SwiftUI

struct TrackEQPanelView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool {
        colorScheme == .dark
    }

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
                    .frame(minWidth: 60, maxWidth: 180, alignment: .leading)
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

            Spacer(minLength: 4)

            if store.settings.showEQPanel, let cue {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(EQPreset.selectablePresets) { preset in
                            let selected = activePreset == preset
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    store.updateEQ(for: cue.id) {
                                        $0.eqGains = preset.gains
                                        $0.eqEnabled = true
                                    }
                                }
                            } label: {
                                Text(preset.title(lang: store.lang))
                                    .font(.system(size: 11, weight: selected ? .bold : .medium))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        selected ? cue.swiftUIColor.opacity(0.22) : Color.primary.opacity(0.06),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selected ? cue.swiftUIColor : .secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        if activePreset == .custom {
                            Text(EQPreset.custom.title(lang: store.lang))
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(cue.swiftUIColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(cue.swiftUIColor)
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)

                Divider()
                    .frame(height: 14)

                Button {
                    store.updateEQ(for: cue.id) {
                        $0.eqEnabled.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(eqEnabled ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(eqEnabled ? (store.lang == .vi ? "Đang bật" : "Active") : "Bypass")
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        eqEnabled ? Color.green.opacity(0.16) : Color.orange.opacity(0.18),
                        in: Capsule()
                    )
                    .foregroundStyle(eqEnabled ? .green : .orange)
                }
                .buttonStyle(.plain)
                .help(store.lang == .vi ? "Bật / Tạm tắt (Bypass) EQ cho bài này" : "Toggle / Bypass EQ for this track")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        store.updateEQ(for: cue.id) {
                            $0.eqGains = EQBands.defaultGains
                            $0.eqEnabled = true
                        }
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

        let chassisColors: [Color] = isDark
            ? [Color(hex: "#21252F"), Color(hex: "#161922"), Color(hex: "#12151C")]
            : [Color(hex: "#F6F8FB"), Color(hex: "#ECEFF5"), Color(hex: "#E2E7F0")]

        let borderGradient: [Color] = isDark
            ? [Color.white.opacity(0.14), Color.black.opacity(0.45)]
            : [Color.white.opacity(0.95), Color.black.opacity(0.12)]

        return ZStack {
            // Adaptive Brushed Aluminum (Light) / Anodized Charcoal (Dark) Studio Chassis
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: chassisColors,
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: borderGradient,
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.18 : 0.07), radius: 5, y: 2)

            HStack(spacing: 10) {
                // Calibrated Studio dB Scale
                VStack {
                    Text("+12")
                    Spacer()
                    Text("+6")
                    Spacer()
                    Text("0 dB")
                        .foregroundStyle(isDark ? Color.white.opacity(0.70) : Color(hex: "#334155"))
                    Spacer()
                    Text("-6")
                    Spacer()
                    Text("-12")
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(isDark ? Color.white.opacity(0.40) : Color(hex: "#64748B"))
                .frame(width: 26)
                .padding(.top, 28)
                .padding(.bottom, 26)

                // EQ Frequency Response Curve + 8 Realistic Hardware Faders
                ZStack {
                    EQHardwareGridAndCurve(
                        gains: gains,
                        accentColor: accent,
                        isActive: cue != nil && eqEnabled,
                        isDark: isDark
                    )
                    .padding(.top, 28)
                    .padding(.bottom, 26)
                    .padding(.horizontal, 18)

                    HStack(spacing: 8) {
                        ForEach(0..<8, id: \.self) { idx in
                            EQHardwareFaderChannel(
                                freqLabel: EQBands.shortLabels[idx],
                                freqHz: Int(EQBands.frequencies[idx]),
                                gain: gains[idx],
                                accentColor: accent,
                                isDisabled: cue == nil,
                                isBypassed: !eqEnabled,
                                isDark: isDark,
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
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                        store.updateEQ(for: cue.id) {
                                            var updated = EQBands.normalized($0.eqGains)
                                            updated[idx] = 0.0
                                            $0.eqGains = updated
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .opacity(cue == nil ? 0.52 : (eqEnabled ? 1.0 : 0.62))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(height: 178)
    }
}

private struct EQHardwareGridAndCurve: View {
    let gains: [Double]
    let accentColor: Color
    let isActive: Bool
    let isDark: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let midY = h / 2

            ZStack {
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { frac in
                    let y = h * CGFloat(frac)
                    let centerColor = isDark ? Color.white.opacity(0.18) : Color(hex: "#64748B").opacity(0.32)
                    let subColor = isDark ? Color.white.opacity(0.06) : Color(hex: "#64748B").opacity(0.13)
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
                    }
                    .stroke(
                        frac == 0.5 ? centerColor : subColor,
                        style: frac == 0.5 ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 0.75, dash: [3, 4])
                    )
                }

                if w > 16, h > 8 {
                    let points: [CGPoint] = (0..<8).map { i in
                        let x = w * CGFloat(i) / 7.0
                        let norm = max(-1.0, min(1.0, gains[i] / EQBands.maxGain))
                        let y = midY - CGFloat(norm) * (h / 2)
                        return CGPoint(x: x, y: y)
                    }

                    Path { p in
                        guard let first = points.first, let last = points.last else { return }
                        p.move(to: CGPoint(x: first.x, y: midY))
                        p.addLine(to: first)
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
                        p.addLine(to: CGPoint(x: last.x, y: midY))
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                (isActive ? accentColor : Color.gray).opacity(isDark ? 0.28 : 0.22),
                                (isActive ? accentColor : Color.gray).opacity(0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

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
                        (isActive ? accentColor : Color.gray).opacity(isDark ? 0.85 : 0.88),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: (isActive ? accentColor : .clear).opacity(isDark ? 0.55 : 0.25), radius: 3)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct EQHardwareFaderChannel: View {
    let freqLabel: String
    let freqHz: Int
    let gain: Double
    let accentColor: Color
    let isDisabled: Bool
    let isBypassed: Bool
    let isDark: Bool
    let onChange: (Double) -> Void
    let onResetBand: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false

    var body: some View {
        let isChanged = abs(gain) > 0.05
        let ledColor = isBypassed ? Color.gray : accentColor
        let inactiveReadout = isDark ? Color.white.opacity(0.58) : Color(hex: "#475569")
        let lcdBg = isDark ? Color(hex: "#0C0E13") : Color.white.opacity(0.88)
        let lcdBorder = isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.09)
        let slotColors = isDark
            ? [Color(hex: "#06070A"), Color(hex: "#0D1016")]
            : [Color(hex: "#BCC5D3"), Color(hex: "#D3DAE6")]
        let slotBorder = isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.75)

        VStack(spacing: 5) {
            // Digital gain readout window
            Text(formattedGain)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(isChanged && !isBypassed && !isDisabled ? accentColor : inactiveReadout)
                .frame(minWidth: 38, maxWidth: 44)
                .frame(height: 17)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(lcdBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(lcdBorder, lineWidth: 0.7)
                        )
                )

            // Mechanical Fader Well + Ruler Ticks + 3D Machined Fader Cap
            GeometryReader { geo in
                let h = max(32, geo.size.height)
                let capH: CGFloat = 15
                let pad = capH / 2 + 1
                let usable = max(12, h - pad * 2)
                let midY = h / 2
                let clamped = max(EQBands.minGain, min(EQBands.maxGain, gain))
                let norm = clamped / EQBands.maxGain
                let thumbY = midY - CGFloat(norm) * (usable / 2)
                let fillTop = min(midY, thumbY)
                let fillHeight = abs(thumbY - midY)

                ZStack {
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { frac in
                        let tickY = pad + usable * CGFloat(frac)
                        let isCenter = frac == 0.5
                        let tickColor = isDark
                            ? Color.white.opacity(isCenter ? 0.34 : 0.14)
                            : Color(hex: "#475569").opacity(isCenter ? 0.45 : 0.22)
                        HStack(spacing: isCenter ? 14 : 16) {
                            Rectangle()
                                .fill(tickColor)
                                .frame(width: isCenter ? 7 : 4, height: isCenter ? 1.2 : 0.8)
                            Rectangle()
                                .fill(tickColor)
                                .frame(width: isCenter ? 7 : 4, height: isCenter ? 1.2 : 0.8)
                        }
                        .position(x: geo.size.width / 2, y: tickY)
                    }

                    // Recessed mechanical fader slot
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: slotColors,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 6, height: h - 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(slotBorder, lineWidth: 0.7)
                        )

                    // Bi-directional glowing LED bar from 0 dB center
                    if fillHeight > 1 {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [ledColor.opacity(0.95), ledColor.opacity(0.65)],
                                    startPoint: gain >= 0 ? .top : .bottom,
                                    endPoint: gain >= 0 ? .bottom : .top
                                )
                            )
                            .frame(width: 4, height: fillHeight)
                            .shadow(color: isBypassed ? .clear : ledColor.opacity(isDark ? 0.65 : 0.35), radius: 3.5)
                            .position(x: geo.size.width / 2, y: fillTop + fillHeight / 2)
                    }

                    // Realistic 3D Machined Studio Fader Cap
                    HardwareFaderCap(
                        accentColor: ledColor,
                        isActive: !isDisabled && !isBypassed && (isChanged || isDragging || isHovered),
                        isDark: isDark
                    )
                    .scaleEffect(isDragging ? 1.06 : (isHovered ? 1.03 : 1.0))
                    .position(x: geo.size.width / 2, y: thumbY)
                }
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovered = hovering
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !isDisabled else { return }
                            isDragging = true
                            let clampedY = max(pad, min(h - pad, value.location.y))
                            let ratio = (midY - clampedY) / (usable / 2)
                            let rawDb = max(EQBands.minGain, min(EQBands.maxGain, Double(ratio) * EQBands.maxGain))
                            let stepped = (rawDb * 2.0).rounded() / 2.0
                            let snapped = abs(stepped) < 0.25 ? 0.0 : stepped
                            onChange(snapped)
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
                .onTapGesture(count: 2) {
                    guard !isDisabled else { return }
                    onResetBand()
                }
            }
            .frame(maxWidth: .infinity)

            Text(freqLabel + "Hz")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(isDark ? Color.white.opacity(0.65) : Color(hex: "#475569"))
                .frame(height: 14)
        }
        .help("\(freqHz) Hz (Nháy đúp để đưa về 0 dB)")
    }

    private var formattedGain: String {
        if abs(gain) < 0.05 { return "0.0" }
        return gain > 0 ? String(format: "+%.1f", gain) : String(format: "%.1f", gain)
    }
}

private struct HardwareFaderCap: View {
    let accentColor: Color
    let isActive: Bool
    let isDark: Bool

    var body: some View {
        let capStops: [Gradient.Stop] = isDark
            ? [
                .init(color: Color(hex: "#586070"), location: 0.0),
                .init(color: Color(hex: "#393F4B"), location: 0.18),
                .init(color: Color(hex: "#282D36"), location: 0.50),
                .init(color: Color(hex: "#313742"), location: 0.84),
                .init(color: Color(hex: "#191C22"), location: 1.0)
            ]
            : [
                .init(color: Color(hex: "#FFFFFF"), location: 0.0),
                .init(color: Color(hex: "#F1F4F9"), location: 0.22),
                .init(color: Color(hex: "#E1E6EF"), location: 0.50),
                .init(color: Color(hex: "#EAEFF7"), location: 0.82),
                .init(color: Color(hex: "#C5CEDC"), location: 1.0)
            ]

        let borderColors: [Color] = isDark
            ? [Color.white.opacity(0.32), Color.black.opacity(0.55)]
            : [Color.white, Color.black.opacity(0.22)]

        let grooveColor = isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.14)
        let idleIndicator = isDark ? Color.white.opacity(0.75) : Color(hex: "#64748B")

        return ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(LinearGradient(stops: capStops, startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: borderColors, startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.8
                        )
                )

            VStack(spacing: 5) {
                Rectangle()
                    .fill(grooveColor)
                    .frame(width: 18, height: 0.8)
                Rectangle()
                    .fill(grooveColor)
                    .frame(width: 18, height: 0.8)
            }

            Capsule()
                .fill(isActive ? accentColor : idleIndicator)
                .frame(width: 20, height: 2.2)
                .shadow(color: isActive ? accentColor.opacity(isDark ? 0.85 : 0.45) : .clear, radius: 2.5)
        }
        .frame(width: 28, height: 15)
        .shadow(color: Color.black.opacity(isDark ? 0.62 : 0.24), radius: 2.5, y: 1.5)
    }
}

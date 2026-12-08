import SwiftUI
@preconcurrency import AVFoundation

enum TrimMode: String, CaseIterable, Identifiable {
    case ends
    case middle
    var id: String { rawValue }
}

@MainActor
final class TrimmerPlayer: ObservableObject {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var playTimer: Timer?
    private var segmentStart: Double = 0
    private var segmentLength: Double = 0
    private var isMiddleCutPreview = false
    private var cutStart: Double = 0
    private var cutEnd: Double = 0
    private var fullBuffer: AVAudioPCMBuffer?
    private var generation: UInt64 = 0

    @Published var isPlaying = false
    @Published var playheadTime: Double = 0

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: nil)
    }

    func playRange(buffer: AVAudioPCMBuffer, from start: Double, to end: Double) {
        stop()
        guard end > start + 0.02,
              let seg = AudioEngineManager.sliceBuffer(buffer, from: start, to: end) else { return }

        startEngineIfNeeded()
        if engine.outputNode.outputFormat(forBus: 0).channelCount > 0 {
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: seg.format)
        }

        generation &+= 1
        let gen = generation
        fullBuffer = buffer
        segmentStart = start
        segmentLength = Double(seg.frameLength) / seg.format.sampleRate
        isMiddleCutPreview = false
        playheadTime = start
        isPlaying = true

        player.scheduleBuffer(seg, at: nil, options: []) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.generation == gen else { return }
                self.stop()
            }
        }
        player.play()
        startTimer(gen: gen)
    }

    func playMiddleCut(buffer: AVAudioPCMBuffer, cutFrom: Double, cutTo: Double) {
        stop()
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        guard let spliced = AudioEngineManager.cutMiddleBuffer(buffer, from: cutFrom, to: cutTo) else { return }

        startEngineIfNeeded()
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: spliced.format)

        generation &+= 1
        let gen = generation
        fullBuffer = buffer
        segmentStart = 0
        segmentLength = Double(spliced.frameLength) / spliced.format.sampleRate
        isMiddleCutPreview = true
        cutStart = cutFrom
        cutEnd = cutTo
        playheadTime = cutFrom <= 0.05 ? cutTo : 0
        isPlaying = true

        player.scheduleBuffer(spliced, at: nil, options: []) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.generation == gen else { return }
                self.stop()
            }
        }
        player.play()
        startTimer(gen: gen, totalDuration: duration)
    }

    func stop() {
        generation &+= 1
        playTimer?.invalidate()
        playTimer = nil
        player.stop()
        isPlaying = false
    }

    private func startEngineIfNeeded() {
        if !engine.isRunning {
            engine.prepare()
            try? engine.start()
        }
    }

    private func startTimer(gen: UInt64, totalDuration: Double = 0) {
        playTimer?.invalidate()
        playTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.generation == gen, self.isPlaying else { return }
                guard let nodeTime = self.player.lastRenderTime,
                      let playerTime = self.player.playerTime(forNodeTime: nodeTime) else { return }
                let sr = self.fullBuffer?.format.sampleRate ?? 44100.0
                let elapsed = Double(playerTime.sampleTime) / sr
                if self.isMiddleCutPreview {
                    if elapsed < self.cutStart {
                        self.playheadTime = elapsed
                    } else {
                        let tailElapsed = elapsed - self.cutStart
                        self.playheadTime = min(totalDuration, self.cutEnd + tailElapsed)
                    }
                } else {
                    self.playheadTime = min(self.segmentStart + self.segmentLength, self.segmentStart + elapsed)
                }
            }
        }
    }
}

struct AudioTrimmerSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let cue: SoundCue
    var onClose: (() -> Void)? = nil

    @StateObject private var player = TrimmerPlayer()
    @State private var currentBuffer: AVAudioPCMBuffer? = nil
    @State private var undoStack: [AVAudioPCMBuffer] = []
    @State private var redoStack: [AVAudioPCMBuffer] = []
    @State private var trimMode: TrimMode = .ends
    @State private var startTime: Double = 0
    @State private var endTime: Double = 0
    @State private var peaks: [Float] = []
    @State private var isLoading = true
    @State private var loadError: String? = nil

    private var duration: Double {
        guard let buf = currentBuffer else { return cue.duration }
        return Double(buf.frameLength) / buf.format.sampleRate
    }

    private var selectedLength: Double {
        max(0, endTime - startTime)
    }

    private var resultLength: Double {
        trimMode == .ends ? selectedLength : max(0, duration - selectedLength)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Image(systemName: "scissors")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(store.settings.accent.color)
                Text(store.lang == .vi ? "Cắt nhạc: \(cue.name)" : "Trim Audio: \(cue.name)")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(formatPreciseTime(duration))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }

            // Mode Picker
            Picker("", selection: $trimMode) {
                Text(store.lang == .vi ? "✂️ Cắt 2 đầu (Giữ phần giữa)" : "✂️ Trim Ends (Keep Middle)")
                    .tag(TrimMode.ends)
                Text(store.lang == .vi ? "✂️ Cắt đoạn giữa (Ghép đầu & đuôi)" : "✂️ Cut Middle (Splice Ends)")
                    .tag(TrimMode.middle)
            }
            .pickerStyle(.segmented)
            .onChange(of: trimMode) { _, newMode in
                player.stop()
                if newMode == .middle {
                    startTime = duration * 0.25
                    endTime = duration * 0.75
                } else {
                    startTime = 0
                    endTime = duration
                }
            }

            // Waveform + Interactive Handles
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(store.lang == .vi ? "Đang phân tích sóng âm..." : "Analyzing waveform...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            } else if let err = loadError {
                ContentUnavailableView(
                    store.lang == .vi ? "Không thể mở file âm thanh" : "Unable to load audio",
                    systemImage: "exclamationmark.triangle",
                    description: Text(err)
                )
                .frame(height: 170)
            } else {
                waveformEditor
            }

            // Time Readouts
            HStack(spacing: 12) {
                readoutPill(
                    title: trimMode == .ends ? "IN" : (store.lang == .vi ? "CẮT TỪ" : "CUT FROM"),
                    value: formatPreciseTime(startTime)
                )
                readoutPill(
                    title: trimMode == .ends ? "OUT" : (store.lang == .vi ? "ĐẾN" : "CUT TO"),
                    value: formatPreciseTime(endTime)
                )
                readoutPill(
                    title: store.lang == .vi ? "VÙNG CHỌN" : "SELECTED",
                    value: formatPreciseTime(selectedLength)
                )
                readoutPill(
                    title: store.lang == .vi ? "SAU KHI CẮT" : "RESULT",
                    value: formatPreciseTime(resultLength),
                    highlight: true
                )
            }

            // Preview & Edit Actions
            HStack(spacing: 8) {
                Button {
                    if let buf = currentBuffer {
                        player.playRange(buffer: buf, from: 0, to: duration)
                    }
                } label: {
                    Label(store.lang == .vi ? "Phát hết" : "Play All", systemImage: "play")
                }
                .buttonStyle(.bordered)
                .disabled(currentBuffer == nil)

                Button {
                    guard let buf = currentBuffer else { return }
                    if trimMode == .ends {
                        player.playRange(buffer: buf, from: startTime, to: endTime)
                    } else {
                        player.playMiddleCut(buffer: buf, cutFrom: startTime, cutTo: endTime)
                    }
                } label: {
                    Label(store.lang == .vi ? "Nghe thử kết quả" : "Preview Result", systemImage: "play.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(currentBuffer == nil)

                Button {
                    player.stop()
                } label: {
                    Label(store.lang == .vi ? "Dừng" : "Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!player.isPlaying)

                Spacer()

                Button {
                    applyCut()
                } label: {
                    Label(store.lang == .vi ? "Áp dụng cắt" : "Apply Cut", systemImage: "scissors")
                }
                .buttonStyle(.bordered)
                .disabled(currentBuffer == nil || resultLength < 0.1)

                Button {
                    performUndo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .disabled(undoStack.isEmpty)
                .help(store.lang == .vi ? "Hoàn tác (\(undoStack.count))" : "Undo (\(undoStack.count))")

                Button {
                    performRedo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .buttonStyle(.bordered)
                .disabled(redoStack.isEmpty)
                .help(store.lang == .vi ? "Làm lại (\(redoStack.count))" : "Redo (\(redoStack.count))")
            }

            Divider()

            // Footer
            HStack {
                Text(
                    store.lang == .vi
                        ? "Kéo 2 thanh IN / OUT trên sóng âm để chọn đoạn muốn cắt."
                        : "Drag the IN / OUT handles on the waveform to select your edit range."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer()

                Button(store.lang == .vi ? "Hủy bỏ" : "Cancel") {
                    player.stop()
                    closeSheet()
                }
                .keyboardShortcut(.cancelAction)

                Button(store.lang == .vi ? "Lưu & Áp dụng" : "Save & Apply") {
                    saveAndClose()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(currentBuffer == nil)
            }
        }
        .padding(20)
        .frame(width: 720)
        .onAppear {
            loadInitialBuffer()
        }
        .onDisappear {
            player.stop()
        }
    }

    // MARK: - Waveform Canvas + Handles

    private var waveformEditor: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let safeDur = max(0.01, duration)
            let startX = CGFloat(startTime / safeDur) * w
            let endX = CGFloat(endTime / safeDur) * w
            let accent = store.settings.accent.color
            let rangeColor: Color = trimMode == .ends ? accent : .red

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.65))

                // Waveform Bars
                Canvas { ctx, size in
                    let count = peaks.count
                    guard count > 0 else { return }
                    let gap = size.width / CGFloat(count)
                    let barW = max(2.0, gap * 0.62)
                    let midY = size.height / 2

                    for i in 0..<count {
                        let x = CGFloat(i) * gap + (gap - barW) / 2
                        let barH = max(4, CGFloat(peaks[i]) * (size.height * 0.82))
                        let rect = CGRect(x: x, y: midY - barH / 2, width: barW, height: barH)
                        let inRange = x >= startX && x <= endX
                        let color: Color
                        if trimMode == .ends {
                            color = inRange ? accent : Color.secondary.opacity(0.28)
                        } else {
                            color = inRange ? Color.red.opacity(0.75) : accent
                        }
                        ctx.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(color))
                    }
                }
                .padding(.vertical, 8)

                // Selected / Cut Range Overlay
                Rectangle()
                    .fill(rangeColor.opacity(0.14))
                    .frame(width: max(0, endX - startX), height: h)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                // Playhead Line
                if player.isPlaying {
                    let playX = CGFloat(player.playheadTime / safeDur) * w
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: h)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: max(0, min(w - 2, playX)))
                        .allowsHitTesting(false)
                }

                // Start Handle (IN)
                handleView(
                    color: trimMode == .ends ? accent : .red,
                    label: trimMode == .ends ? "IN" : "CUT",
                    isLeft: true,
                    height: h
                )
                .offset(x: max(0, min(w - 14, startX - 7)))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let newX = max(0, min(endX - 8, val.location.x))
                            startTime = Double(newX / w) * safeDur
                        }
                )

                // End Handle (OUT)
                handleView(
                    color: trimMode == .ends ? accent : .red,
                    label: trimMode == .ends ? "OUT" : "END",
                    isLeft: false,
                    height: h
                )
                .offset(x: max(8, min(w - 14, endX - 7)))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let newX = max(startX + 8, min(w, val.location.x))
                            endTime = Double(newX / w) * safeDur
                        }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
        .frame(height: 170)
    }

    private func handleView(color: Color, label: String, isLeft: Bool, height: CGFloat) -> some View {
        ZStack(alignment: isLeft ? .top : .bottom) {
            Rectangle()
                .fill(color)
                .frame(width: 3, height: height)

            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(color, in: RoundedRectangle(cornerRadius: 4))
                .padding(.vertical, 4)
        }
        .frame(width: 14, height: height)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
    }

    private func readoutPill(title: String, value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(highlight ? store.settings.accent.color : .primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Actions

    private func loadInitialBuffer() {
        let path = cue.filePath
        Task.detached(priority: .userInitiated) {
            do {
                let decoded = try AudioEngineManager.decodeAudio(filePath: path, targetFormat: nil, computePeaks: false)
                let editorPeaks = AudioEngineManager.extractPeaks(from: decoded.buffer, barCount: 130)
                await MainActor.run {
                    self.currentBuffer = decoded.buffer
                    self.peaks = editorPeaks
                    self.startTime = 0
                    self.endTime = decoded.duration
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.loadError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func applyCut() {
        guard let buf = currentBuffer else { return }
        player.stop()
        if let snap = AudioEngineManager.cloneBuffer(buf) {
            undoStack.append(snap)
            redoStack.removeAll()
        }

        let newBuf: AVAudioPCMBuffer?
        if trimMode == .ends {
            newBuf = AudioEngineManager.sliceBuffer(buf, from: startTime, to: endTime)
        } else {
            newBuf = AudioEngineManager.cutMiddleBuffer(buf, from: startTime, to: endTime)
        }

        if let nb = newBuf {
            currentBuffer = nb
            peaks = AudioEngineManager.extractPeaks(from: nb, barCount: 130)
            startTime = 0
            endTime = Double(nb.frameLength) / nb.format.sampleRate
        }
    }

    private func performUndo() {
        guard let prev = undoStack.popLast(), let cur = currentBuffer else { return }
        player.stop()
        if let snap = AudioEngineManager.cloneBuffer(cur) {
            redoStack.append(snap)
        }
        currentBuffer = prev
        peaks = AudioEngineManager.extractPeaks(from: prev, barCount: 130)
        startTime = 0
        endTime = Double(prev.frameLength) / prev.format.sampleRate
    }

    private func performRedo() {
        guard let next = redoStack.popLast(), let cur = currentBuffer else { return }
        player.stop()
        if let snap = AudioEngineManager.cloneBuffer(cur) {
            undoStack.append(snap)
        }
        currentBuffer = next
        peaks = AudioEngineManager.extractPeaks(from: next, barCount: 130)
        startTime = 0
        endTime = Double(next.frameLength) / next.format.sampleRate
    }

    private func saveAndClose() {
        guard let buf = currentBuffer else { return }
        player.stop()

        let trimDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiao.audiostage.native/trimmed_audio")
        try? FileManager.default.createDirectory(at: trimDir, withIntermediateDirectories: true)

        let timestamp = Int(Date().timeIntervalSince1970)
        let outURL = trimDir.appendingPathComponent("\(cue.id.uuidString)_\(timestamp).wav")

        do {
            try AudioEngineManager.writeWAV(buffer: buf, to: outURL)
            let newDur = Double(buf.frameLength) / buf.format.sampleRate
            let cardPeaks = AudioEngineManager.extractPeaks(from: buf, barCount: 56)
            store.applyTrimmedAudio(for: cue.id, newFilePath: outURL.path, newDuration: newDur, newPeaks: cardPeaks)
            closeSheet()
        } catch {
            store.showToast(
                (store.lang == .vi ? "Lỗi lưu file cắt: " : "Trim save error: ") + error.localizedDescription,
                style: .error
            )
        }
    }

    private func closeSheet() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func formatPreciseTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00.0" }
        let mins = Int(seconds) / 60
        let secs = seconds.truncatingRemainder(dividingBy: 60)
        return String(format: "%02d:%04.1f", mins, secs)
    }
}

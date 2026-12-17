import Foundation
@preconcurrency import AVFoundation
import CoreAudio
import Combine

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let isDefault: Bool
}

struct CachedCueAudio {
    let originalBuffer: AVAudioPCMBuffer
    var instrumentalBuffer: AVAudioPCMBuffer?
    let duration: Double
    let peaks: [Float]
}

@MainActor
final class AudioProgressModel: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var currentDuration: Double = 0
    @Published var trackProgress: [UUID: Double] = [:]
}

@MainActor
final class AudioEngineManager: ObservableObject {
    private final class NodeSlot {
        let origNode = AVAudioPlayerNode()
        let instNode = AVAudioPlayerNode()
        let subMixer = AVAudioMixerNode()
        let eqNode = AVAudioUnitEQ(numberOfBands: 8)
        var inUse = false

        init() {
            for (i, freq) in EQBands.frequencies.enumerated() {
                let band = eqNode.bands[i]
                if i == 0 {
                    band.filterType = .lowShelf
                } else if i == EQBands.frequencies.count - 1 {
                    band.filterType = .highShelf
                } else {
                    band.filterType = .parametric
                    band.bandwidth = 1.0
                }
                band.frequency = Float(freq)
                band.gain = 0
                band.bypass = false
            }
            eqNode.bypass = true
        }
    }

    struct ActiveTrack {
        let cueId: UUID
        var slotIndex: Int
        var generation: UInt64
        let originalBuffer: AVAudioPCMBuffer
        var instrumentalBuffer: AVAudioPCMBuffer?
        let duration: Double
        let sampleRate: Double
        var startFrameOffset: AVAudioFramePosition
        var volume: Float
        var isKaraoke: Bool
        var loop: Bool
        var fadeInDuration: Double
        var fadeOutDuration: Double
        var isPaused: Bool = false
        var nodePaused: Bool = false
        var pausedElapsedSec: Double = 0
        var fadeTask: Task<Void, Never>?
    }

    private let engine = AVAudioEngine()
    private var mixerFormat: AVAudioFormat!
    private var slots: [NodeSlot] = []
    private var activeTracks: [UUID: ActiveTrack] = [:]
    private var bufferCache: [UUID: CachedCueAudio] = [:]
    private var preloadingIds: Set<UUID> = []
    private var progressTimer: Timer?
    private var nextGeneration: UInt64 = 0

    private func issueGeneration() -> UInt64 {
        nextGeneration &+= 1
        return nextGeneration
    }

    @Published var playingIds: Set<UUID> = []
    @Published var pausedIds: Set<UUID> = []
    @Published var activeCueId: UUID? = nil

    let progressModel = AudioProgressModel()

    var currentTime: Double {
        get { progressModel.currentTime }
        set { progressModel.currentTime = newValue }
    }
    var currentDuration: Double {
        get { progressModel.currentDuration }
        set { progressModel.currentDuration = newValue }
    }
    var trackProgress: [UUID: Double] {
        get { progressModel.trackProgress }
        set { progressModel.trackProgress = newValue }
    }
    @Published var masterVolume: Double = 1.0 {
        didSet {
            engine.mainMixerNode.outputVolume = Float(masterVolume)
        }
    }
    @Published var outputDevices: [AudioOutputDevice] = []
    @Published var selectedDeviceId: AudioDeviceID = 0

    var onTrackFinishedNaturally: ((UUID) -> Void)?
    var onCueMetadataDecoded: ((UUID, Double, [Float]) -> Void)?

    init() {
        let hwFormat = engine.outputNode.outputFormat(forBus: 0)
        let sr = hwFormat.sampleRate > 0 ? hwFormat.sampleRate : 44100.0
        self.mixerFormat = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!

        // Pre-attach and pre-connect 16 stereo node pairs -> subMixer -> 8-band EQ -> mainMixerNode
        for _ in 0..<16 {
            let slot = NodeSlot()
            engine.attach(slot.origNode)
            engine.attach(slot.instNode)
            engine.attach(slot.subMixer)
            engine.attach(slot.eqNode)
            engine.connect(slot.origNode, to: slot.subMixer, format: mixerFormat)
            engine.connect(slot.instNode, to: slot.subMixer, format: mixerFormat)
            engine.connect(slot.subMixer, to: slot.eqNode, format: mixerFormat)
            engine.connect(slot.eqNode, to: engine.mainMixerNode, format: mixerFormat)
            slots.append(slot)
        }

        refreshOutputDevices()
        startEngineIfNeeded()
        startProgressLoop()
    }

    private func startEngineIfNeeded() {
        if !engine.isRunning {
            do {
                _ = engine.mainMixerNode
                engine.prepare()
                try engine.start()
            } catch {
                print("AVAudioEngine start error: \(error)")
            }
        }
    }

    // MARK: - Preloading & Waveform Extraction

    func preloadCues(_ cues: [SoundCue]) {
        for cue in cues {
            preloadCue(cue)
        }
    }

    func preloadCue(_ cue: SoundCue, forceReload: Bool = false) {
        if !forceReload && bufferCache[cue.id] != nil { return }
        if preloadingIds.contains(cue.id) { return }
        guard FileManager.default.fileExists(atPath: cue.filePath) else { return }

        preloadingIds.insert(cue.id)
        let cueId = cue.id
        let filePath = cue.filePath
        let instPath = cue.instrumentalPath
        let targetFormat = self.mixerFormat!

        Task.detached(priority: .utility) { [weak self] in
            guard let decoded = try? Self.decodeAudio(filePath: filePath, targetFormat: targetFormat) else {
                _ = await MainActor.run { [weak self] in
                    self?.preloadingIds.remove(cueId)
                }
                return
            }

            var instBuf: AVAudioPCMBuffer? = nil
            if let ip = instPath, FileManager.default.fileExists(atPath: ip),
               let instDecoded = try? Self.decodeAudio(filePath: ip, targetFormat: targetFormat, computePeaks: false) {
                instBuf = instDecoded.buffer
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.preloadingIds.remove(cueId)
                self.bufferCache[cueId] = CachedCueAudio(
                    originalBuffer: decoded.buffer,
                    instrumentalBuffer: instBuf,
                    duration: decoded.duration,
                    peaks: decoded.peaks
                )
                self.onCueMetadataDecoded?(cueId, decoded.duration, decoded.peaks)
            }
        }
    }

    func invalidateCache(for cueId: UUID) {
        bufferCache.removeValue(forKey: cueId)
    }

    func updateInstrumentalCache(for cueId: UUID, instPath: String?) {
        guard let ip = instPath, FileManager.default.fileExists(atPath: ip) else { return }
        let targetFormat = self.mixerFormat!
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let instDecoded = try? Self.decodeAudio(filePath: ip, targetFormat: targetFormat, computePeaks: false) else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if var existing = self.bufferCache[cueId] {
                    existing.instrumentalBuffer = instDecoded.buffer
                    self.bufferCache[cueId] = existing
                }
            }
        }
    }

    func getCachedBuffer(for cueId: UUID) -> AVAudioPCMBuffer? {
        bufferCache[cueId]?.originalBuffer
    }

    // MARK: - CoreAudio Output Devices

    func refreshOutputDevices() {
        var propAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize) == noErr else {
            return
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIds = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize, &deviceIds) == noErr else {
            return
        }

        var defaultDevId: AudioDeviceID = 0
        var defaultSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultAddr, 0, nil, &defaultSize, &defaultDevId)

        var list: [AudioOutputDevice] = []
        for devId in deviceIds {
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            if AudioObjectGetPropertyDataSize(devId, &streamAddr, 0, nil, &streamSize) != noErr || streamSize == 0 {
                continue
            }

            var nameAddr = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var cfName: Unmanaged<CFString>?
            if AudioObjectGetPropertyData(devId, &nameAddr, 0, nil, &nameSize, &cfName) == noErr,
               let str = cfName?.takeUnretainedValue() as String? {
                list.append(AudioOutputDevice(id: devId, name: str, isDefault: devId == defaultDevId))
            }
        }

        self.outputDevices = list
        if self.selectedDeviceId == 0 {
            self.selectedDeviceId = defaultDevId
        }
    }

    func selectOutputDevice(_ deviceId: AudioDeviceID) {
        var devId = deviceId
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if let audioUnit = engine.outputNode.audioUnit {
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &devId,
                size
            )
            if status == noErr {
                self.selectedDeviceId = deviceId
                startEngineIfNeeded()
            } else {
                print("Failed to set output device: \(status)")
            }
        }
    }

    // MARK: - Playback Controls (Instant Pre-Connected Slot Scheduling)

    func isPlaying(_ id: UUID) -> Bool {
        playingIds.contains(id) && !pausedIds.contains(id)
    }

    func play(cue: SoundCue, startAt seconds: Double = 0, applyFadeIn: Bool = true) {
        guard FileManager.default.fileExists(atPath: cue.filePath) else {
            print("Audio file not found: \(cue.filePath)")
            return
        }

        // Handle Solo mode: fade out other playing tracks
        if cue.playMode == .solo {
            for (otherId, track) in activeTracks where otherId != cue.id {
                stopTrack(id: otherId, fadeOut: track.fadeOutDuration)
            }
        }

        // Stop existing playback of this same cue cleanly
        if activeTracks[cue.id] != nil {
            cleanupTrack(id: cue.id)
        }

        startEngineIfNeeded()

        // Get cached buffer or decode immediately if not yet cached
        let cached: CachedCueAudio
        if let existing = bufferCache[cue.id] {
            cached = existing
        } else {
            guard let decoded = try? Self.decodeAudio(filePath: cue.filePath, targetFormat: mixerFormat) else {
                print("Failed to decode cue \(cue.name)")
                return
            }
            var instBuf: AVAudioPCMBuffer? = nil
            if let ip = cue.instrumentalPath, FileManager.default.fileExists(atPath: ip),
               let instDecoded = try? Self.decodeAudio(filePath: ip, targetFormat: mixerFormat, computePeaks: false) {
                instBuf = instDecoded.buffer
            }
            let entry = CachedCueAudio(
                originalBuffer: decoded.buffer,
                instrumentalBuffer: instBuf,
                duration: decoded.duration,
                peaks: decoded.peaks
            )
            bufferCache[cue.id] = entry
            onCueMetadataDecoded?(cue.id, decoded.duration, decoded.peaks)
            cached = entry
        }

        // Grab an idle pre-connected slot (or reuse oldest if > 16 simultaneous)
        guard let slotIndex = allocateSlotIndex() else { return }
        let slot = slots[slotIndex]
        slot.inUse = true
        let gen = issueGeneration()

        let origBuf = cached.originalBuffer
        let instBuf = cached.instrumentalBuffer
        let sampleRate = origBuf.format.sampleRate
        let duration = cached.duration
        let startFrame = AVAudioFramePosition(max(0, min(seconds, duration)) * sampleRate)

        let origSegment = startFrame > 0 ? (Self.noCopySlice(origBuf, startFrame: startFrame) ?? origBuf) : origBuf
        let instSegment: AVAudioPCMBuffer? = instBuf.flatMap { buf in
            let f = min(startFrame, max(0, AVAudioFramePosition(buf.frameLength) - 1))
            return f > 0 ? Self.noCopySlice(buf, startFrame: f) : buf
        }

        let targetVol = Float(cue.volume)
        let useKaraoke = cue.isKaraoke && instSegment != nil
        let shouldFade = applyFadeIn && cue.fadeIn > 0.05

        applyEQ(gains: cue.eqGains, enabled: cue.eqEnabled, to: slot.eqNode)

        if shouldFade {
            slot.origNode.volume = 0
            slot.instNode.volume = 0
        } else {
            slot.origNode.volume = useKaraoke ? 0 : targetVol
            slot.instNode.volume = useKaraoke ? targetVol : 0
        }

        let cueId = cue.id
        slot.origNode.scheduleBuffer(origSegment, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePlaybackEnded(for: cueId, slotIndex: slotIndex, generation: gen)
            }
        }

        if let iSeg = instSegment {
            slot.instNode.scheduleBuffer(iSeg, at: nil, options: [], completionHandler: nil)
        }

        slot.origNode.play()
        if instSegment != nil {
            slot.instNode.play()
        }

        var track = ActiveTrack(
            cueId: cue.id,
            slotIndex: slotIndex,
            generation: gen,
            originalBuffer: origBuf,
            instrumentalBuffer: instBuf,
            duration: duration,
            sampleRate: sampleRate,
            startFrameOffset: startFrame,
            volume: targetVol,
            isKaraoke: useKaraoke,
            loop: cue.loop,
            fadeInDuration: cue.fadeIn,
            fadeOutDuration: cue.fadeOut
        )

        if shouldFade {
            track.fadeTask = animateVolume(
                duration: cue.fadeIn,
                steps: 30,
                update: { [weak self] progress in
                    guard let self = self, let t = self.activeTracks[cueId], t.generation == gen else { return }
                    let s = self.slots[t.slotIndex]
                    let vol = t.volume * Float(progress)
                    if t.isKaraoke && t.instrumentalBuffer != nil {
                        s.origNode.volume = 0
                        s.instNode.volume = vol
                    } else {
                        s.origNode.volume = vol
                        s.instNode.volume = 0
                    }
                },
                completion: nil
            )
        }

        activeTracks[cue.id] = track
        playingIds.insert(cue.id)
        pausedIds.remove(cue.id)
        activeCueId = cue.id
        currentDuration = duration
        currentTime = seconds
        trackProgress[cue.id] = duration > 0 ? (seconds / duration) : 0
    }

    func togglePlay(cue: SoundCue) {
        if playingIds.contains(cue.id) {
            stopTrack(id: cue.id, fadeOut: cue.fadeOut)
        } else {
            play(cue: cue)
        }
    }

    func stopTrack(id: UUID, fadeOut: Double = 0) {
        guard var track = activeTracks[id] else { return }
        track.fadeTask?.cancel()
        let gen = track.generation

        // Immediately update UI playing state so stopped/switching tracks turn off right away
        playingIds.remove(id)
        pausedIds.remove(id)
        trackProgress.removeValue(forKey: id)
        if activeCueId == id {
            if let nextId = playingIds.first, let nextTrack = activeTracks[nextId] {
                activeCueId = nextId
                currentDuration = nextTrack.duration
                currentTime = currentElapsedTime(for: nextTrack)
            } else {
                activeCueId = nil
                currentTime = 0
                currentDuration = 0
            }
        }

        if fadeOut > 0.05 && !track.isPaused {
            let slot = slots[track.slotIndex]
            let startOrigVol = slot.origNode.volume
            let startInstVol = slot.instNode.volume
            track.fadeTask = animateVolume(
                duration: fadeOut,
                steps: 25,
                update: { [weak self] progress in
                    guard let self = self, let t = self.activeTracks[id], t.generation == gen else { return }
                    let s = self.slots[t.slotIndex]
                    let factor = Float(1.0 - progress)
                    s.origNode.volume = startOrigVol * factor
                    s.instNode.volume = startInstVol * factor
                },
                completion: { [weak self] in
                    guard let self = self, let t = self.activeTracks[id], t.generation == gen else { return }
                    self.cleanupTrack(id: id)
                }
            )
            activeTracks[id] = track
        } else {
            cleanupTrack(id: id)
        }
    }

    func stopAll() {
        let ids = Array(activeTracks.keys)
        for id in ids {
            cleanupTrack(id: id)
        }
    }

    func fadeAll(duration: Double = 2.0) {
        let ids = Array(activeTracks.keys)
        for id in ids {
            stopTrack(id: id, fadeOut: duration)
        }
    }

    func togglePauseAll() {
        guard !activeTracks.isEmpty else { return }
        let anyPlaying = activeTracks.values.contains { !$0.isPaused }

        for (id, var track) in activeTracks {
            let slot = slots[track.slotIndex]
            track.fadeTask?.cancel()
            let gen = track.generation

            if anyPlaying && !track.isPaused {
                let capturedElapsed = currentElapsedTime(for: track)
                track.pausedElapsedSec = capturedElapsed
                track.isPaused = true
                pausedIds.insert(id)
                trackProgress[id] = track.duration > 0 ? min(1, max(0, capturedElapsed / track.duration)) : 0
                if activeCueId == id {
                    currentTime = capturedElapsed
                }

                let startOrigVol = slot.origNode.volume
                let startInstVol = slot.instNode.volume
                let pauseFade = track.fadeOutDuration > 0.05 ? track.fadeOutDuration : 0.6

                track.fadeTask = animateVolume(
                    duration: pauseFade,
                    steps: 24,
                    update: { [weak self] progress in
                        guard let self = self,
                              var t = self.activeTracks[id],
                              t.generation == gen,
                              t.isPaused else { return }
                        let s = self.slots[t.slotIndex]
                        let factor = Float(1.0 - progress)
                        s.origNode.volume = startOrigVol * factor
                        s.instNode.volume = startInstVol * factor

                        let liveElapsed = self.liveNodeElapsedTime(for: t)
                        t.pausedElapsedSec = liveElapsed
                        self.activeTracks[id] = t
                        self.trackProgress[id] = t.duration > 0 ? min(1, max(0, liveElapsed / t.duration)) : 0
                        if self.activeCueId == id {
                            self.currentTime = liveElapsed
                        }
                    },
                    completion: { [weak self] in
                        guard let self = self,
                              var t = self.activeTracks[id],
                              t.generation == gen,
                              t.isPaused else { return }
                        let s = self.slots[t.slotIndex]
                        let finalElapsed = self.liveNodeElapsedTime(for: t)
                        t.pausedElapsedSec = finalElapsed
                        t.nodePaused = true
                        s.origNode.pause()
                        if t.instrumentalBuffer != nil {
                            s.instNode.pause()
                        }
                        self.activeTracks[id] = t
                        self.trackProgress[id] = t.duration > 0 ? min(1, max(0, finalElapsed / t.duration)) : 0
                        if self.activeCueId == id {
                            self.currentTime = finalElapsed
                        }
                    }
                )
                activeTracks[id] = track
            } else if !anyPlaying && track.isPaused {
                track.isPaused = false
                pausedIds.remove(id)

                if track.nodePaused {
                    slot.origNode.volume = 0
                    slot.instNode.volume = 0
                    slot.origNode.play()
                    if track.instrumentalBuffer != nil {
                        slot.instNode.play()
                    }
                    track.nodePaused = false
                }

                let startOrigVol = slot.origNode.volume
                let startInstVol = slot.instNode.volume
                let resumeFade = track.fadeInDuration > 0.05 ? track.fadeInDuration : 0.6

                track.fadeTask = animateVolume(
                    duration: resumeFade,
                    steps: 24,
                    update: { [weak self] progress in
                        guard let self = self,
                              let t = self.activeTracks[id],
                              t.generation == gen,
                              !t.isPaused else { return }
                        let s = self.slots[t.slotIndex]
                        let p = Float(progress)
                        if t.isKaraoke && t.instrumentalBuffer != nil {
                            s.origNode.volume = startOrigVol * (1.0 - p)
                            s.instNode.volume = startInstVol + (t.volume - startInstVol) * p
                        } else {
                            s.origNode.volume = startOrigVol + (t.volume - startOrigVol) * p
                            s.instNode.volume = startInstVol * (1.0 - p)
                        }
                    },
                    completion: nil
                )
                activeTracks[id] = track
            }
        }
    }

    func updateTrackVolume(id: UUID, volume: Double) {
        guard var track = activeTracks[id] else { return }
        track.volume = Float(volume)
        let slot = slots[track.slotIndex]
        if track.isKaraoke && track.instrumentalBuffer != nil {
            slot.instNode.volume = track.volume
            slot.origNode.volume = 0
        } else {
            slot.origNode.volume = track.volume
            slot.instNode.volume = 0
        }
        activeTracks[id] = track
    }

    func setKaraokeMode(id: UUID, enabled: Bool) {
        guard var track = activeTracks[id] else { return }
        let canKaraoke = enabled && track.instrumentalBuffer != nil
        track.isKaraoke = canKaraoke
        let slot = slots[track.slotIndex]
        slot.origNode.volume = canKaraoke ? 0 : track.volume
        slot.instNode.volume = canKaraoke ? track.volume : 0
        activeTracks[id] = track
    }

    func updateTrackEQ(id: UUID, gains: [Double], enabled: Bool) {
        guard let track = activeTracks[id] else { return }
        let slot = slots[track.slotIndex]
        applyEQ(gains: gains, enabled: enabled, to: slot.eqNode)
    }

    private func applyEQ(gains: [Double], enabled: Bool, to eqNode: AVAudioUnitEQ) {
        let norm = EQBands.normalized(gains)
        let hasNonZero = norm.contains { abs($0) > 0.05 }
        eqNode.bypass = !enabled || !hasNonZero
        for (i, val) in norm.enumerated() where i < eqNode.bands.count {
            eqNode.bands[i].gain = Float(val)
        }
    }

    func seekActiveTrack(to seconds: Double, cue: SoundCue) {
        guard var track = activeTracks[cue.id] else {
            play(cue: cue, startAt: seconds, applyFadeIn: false)
            return
        }

        track.fadeTask?.cancel()
        let clampedSeconds = max(0, min(seconds, max(0, track.duration - 0.05)))
        let startFrame = AVAudioFramePosition(clampedSeconds * track.sampleRate)
        let origBuf = track.originalBuffer
        let instBuf = track.instrumentalBuffer

        guard let origSegment = startFrame > 0 ? Self.noCopySlice(origBuf, startFrame: startFrame) : origBuf else {
            return
        }
        let instSegment: AVAudioPCMBuffer? = instBuf.flatMap { buf in
            let f = min(startFrame, max(0, AVAudioFramePosition(buf.frameLength) - 1))
            return f > 0 ? Self.noCopySlice(buf, startFrame: f) : buf
        }

        let oldSlotIndex = track.slotIndex
        let wasPaused = track.isPaused
        let targetVol = track.volume
        let useKaraoke = track.isKaraoke && instSegment != nil

        // Crossfade onto a spare slot when possible for zero pop / zero glitch
        if let newSlotIndex = slots.indices.first(where: { !slots[$0].inUse }) {
            let oldSlot = slots[oldSlotIndex]

            let newSlot = slots[newSlotIndex]
            newSlot.inUse = true
            let newGen = issueGeneration()

            newSlot.origNode.volume = 0
            newSlot.instNode.volume = 0

            let cueId = cue.id
            newSlot.origNode.scheduleBuffer(origSegment, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePlaybackEnded(for: cueId, slotIndex: newSlotIndex, generation: newGen)
                }
            }
            if let iSeg = instSegment {
                newSlot.instNode.scheduleBuffer(iSeg, at: nil, options: [], completionHandler: nil)
            }

            if !wasPaused {
                newSlot.origNode.play()
                if instSegment != nil {
                    newSlot.instNode.play()
                }
            }

            track.slotIndex = newSlotIndex
            track.generation = newGen
            track.startFrameOffset = startFrame
            if wasPaused {
                track.pausedElapsedSec = clampedSeconds
                track.nodePaused = true
            }

            if wasPaused {
                oldSlot.origNode.stop()
                oldSlot.instNode.stop()
                oldSlot.inUse = false
                newSlot.origNode.volume = useKaraoke ? 0 : targetVol
                newSlot.instNode.volume = useKaraoke ? targetVol : 0
            } else {
                // Smooth 14ms de-click crossfade (old slot down, new slot up)
                let oldStartOrig = oldSlot.origNode.volume
                let oldStartInst = oldSlot.instNode.volume
                track.fadeTask = Task { @MainActor [weak self] in
                    let steps = 7
                    for step in 1...steps {
                        try? await Task.sleep(for: .milliseconds(2))
                        guard let self = self, !Task.isCancelled else { return }
                        let p = Float(step) / Float(steps)
                        oldSlot.origNode.volume = oldStartOrig * (1.0 - p)
                        oldSlot.instNode.volume = oldStartInst * (1.0 - p)
                        if let t = self.activeTracks[cueId], t.generation == newGen {
                            if t.isKaraoke && t.instrumentalBuffer != nil {
                                newSlot.origNode.volume = 0
                                newSlot.instNode.volume = t.volume * p
                            } else {
                                newSlot.origNode.volume = t.volume * p
                                newSlot.instNode.volume = 0
                            }
                        }
                    }
                    oldSlot.origNode.stop()
                    oldSlot.instNode.stop()
                    oldSlot.inUse = false
                }
            }

            activeTracks[cue.id] = track
        } else {
            // Fallback on same slot if all 16 slots are busy
            let slot = slots[oldSlotIndex]
            let gen = issueGeneration()
            track.generation = gen
            track.startFrameOffset = startFrame
            if wasPaused {
                track.pausedElapsedSec = clampedSeconds
                track.nodePaused = true
            }
            activeTracks[cue.id] = track

            slot.origNode.stop()
            slot.instNode.stop()

            let cueId = cue.id
            slot.origNode.scheduleBuffer(origSegment, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePlaybackEnded(for: cueId, slotIndex: oldSlotIndex, generation: gen)
                }
            }
            if let iSeg = instSegment {
                slot.instNode.scheduleBuffer(iSeg, at: nil, options: [], completionHandler: nil)
            }
            slot.origNode.volume = useKaraoke ? 0 : targetVol
            slot.instNode.volume = useKaraoke ? targetVol : 0
            if !wasPaused {
                slot.origNode.play()
                if instSegment != nil { slot.instNode.play() }
            }
        }

        if activeCueId == cue.id {
            currentTime = clampedSeconds
        }
        trackProgress[cue.id] = track.duration > 0 ? (clampedSeconds / track.duration) : 0
    }

    func focusActiveTrackIfPlaying(_ id: UUID) {
        if let track = activeTracks[id] {
            activeCueId = id
            currentDuration = track.duration
            currentTime = currentElapsedTime(for: track)
        }
    }

    // MARK: - Static Audio Utilities (Waveform, Decode, Slice, Cut Middle, WAV Write)

    nonisolated static func probeDuration(filePath: String) -> Double {
        let url = URL(fileURLWithPath: filePath)
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    nonisolated static func decodeAudio(
        filePath: String,
        targetFormat: AVAudioFormat? = nil,
        computePeaks: Bool = true
    ) throws -> (buffer: AVAudioPCMBuffer, duration: Double, peaks: [Float]) {
        let url = URL(fileURLWithPath: filePath)
        let file = try AVAudioFile(forReading: url)
        let srcFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)

        guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else {
            throw NSError(domain: "AudioEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate PCM buffer"])
        }
        try file.read(into: srcBuffer)

        let finalBuffer: AVAudioPCMBuffer
        if let target = targetFormat,
           (srcFormat.sampleRate != target.sampleRate || srcFormat.channelCount != target.channelCount || srcFormat.commonFormat != target.commonFormat) {
            finalBuffer = convertBuffer(srcBuffer, to: target) ?? srcBuffer
        } else {
            finalBuffer = srcBuffer
        }

        let duration = Double(finalBuffer.frameLength) / finalBuffer.format.sampleRate
        let peaks = computePeaks ? extractPeaks(from: finalBuffer, barCount: 56) : []
        return (finalBuffer, duration, peaks)
    }

    nonisolated static func convertBuffer(_ srcBuffer: AVAudioPCMBuffer, to targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let converter = AVAudioConverter(from: srcBuffer.format, to: targetFormat) else { return nil }
        let ratio = targetFormat.sampleRate / srcBuffer.format.sampleRate
        let targetFrames = AVAudioFrameCount(Double(srcBuffer.frameLength) * ratio + 64)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: targetFrames) else { return nil }

        final class InputState: @unchecked Sendable {
            var consumed = false
        }
        let state = InputState()
        var error: NSError?

        let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if state.consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            state.consumed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }

        if status == .error || error != nil {
            return nil
        }
        return outBuffer
    }

    nonisolated static func extractPeaks(from buffer: AVAudioPCMBuffer, barCount: Int = 56) -> [Float] {
        guard let floatData = buffer.floatChannelData, buffer.frameLength > 0, barCount > 0 else {
            return Array(repeating: 0.15, count: max(1, barCount))
        }
        let ch0 = floatData[0]
        let total = Int(buffer.frameLength)
        let step = max(1, total / barCount)
        let strideStep = max(1, step / 24)

        var rawPeaks: [Float] = []
        rawPeaks.reserveCapacity(barCount)
        var maxPeak: Float = 0.001

        for i in 0..<barCount {
            let start = i * step
            let end = min(total, start + step)
            var peak: Float = 0
            var idx = start
            while idx < end {
                let val = abs(ch0[idx])
                if val > peak { peak = val }
                idx += strideStep
            }
            rawPeaks.append(peak)
            if peak > maxPeak { maxPeak = peak }
        }

        // Normalize to 0.08 ... 1.0
        return rawPeaks.map { max(0.08, min(1.0, $0 / maxPeak)) }
    }

    nonisolated static func noCopySlice(_ buffer: AVAudioPCMBuffer, startFrame: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        let total = AVAudioFramePosition(buffer.frameLength)
        guard startFrame >= 0, startFrame < total else { return nil }
        let remaining = AVAudioFrameCount(total - startFrame)
        let channels = Int(buffer.format.channelCount)
        guard let floatData = buffer.floatChannelData, remaining > 0 else { return nil }

        let listByteSize = MemoryLayout<AudioBufferList>.size + max(0, channels - 1) * MemoryLayout<AudioBuffer>.size
        let rawMem = UnsafeMutableRawPointer.allocate(byteCount: listByteSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        let listPtr = rawMem.assumingMemoryBound(to: AudioBufferList.self)
        listPtr.pointee.mNumberBuffers = UInt32(channels)

        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        let byteCount = UInt32(remaining) * UInt32(MemoryLayout<Float>.size)
        for ch in 0..<channels {
            buffers[ch].mNumberChannels = 1
            buffers[ch].mDataByteSize = byteCount
            buffers[ch].mData = UnsafeMutableRawPointer(floatData[ch].advanced(by: Int(startFrame)))
        }

        return AVAudioPCMBuffer(pcmFormat: buffer.format, bufferListNoCopy: listPtr) { _ in
            _ = buffer
            rawMem.deallocate()
        }
    }

    nonisolated static func sliceBufferFrames(_ buffer: AVAudioPCMBuffer, startFrame: AVAudioFramePosition, endFrame: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        let total = AVAudioFramePosition(buffer.frameLength)
        let clampedStart = max(0, min(startFrame, total))
        let clampedEnd = max(clampedStart, min(endFrame, total))
        let count = AVAudioFrameCount(clampedEnd - clampedStart)
        guard count > 0, let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: count) else { return nil }
        out.frameLength = count

        let channels = Int(buffer.format.channelCount)
        if let src = buffer.floatChannelData, let dst = out.floatChannelData {
            for ch in 0..<channels {
                let srcPtr = src[ch].advanced(by: Int(clampedStart))
                dst[ch].update(from: srcPtr, count: Int(count))
            }
        }
        return out
    }

    nonisolated static func sliceBuffer(_ buffer: AVAudioPCMBuffer, from startSec: Double, to endSec: Double) -> AVAudioPCMBuffer? {
        let sr = buffer.format.sampleRate
        let startFrame = AVAudioFramePosition(max(0, startSec) * sr)
        let endFrame = AVAudioFramePosition(max(startSec, endSec) * sr)
        return sliceBufferFrames(buffer, startFrame: startFrame, endFrame: endFrame)
    }

    nonisolated static func cutMiddleBuffer(_ buffer: AVAudioPCMBuffer, from cutStartSec: Double, to cutEndSec: Double) -> AVAudioPCMBuffer? {
        let sr = buffer.format.sampleRate
        let total = AVAudioFramePosition(buffer.frameLength)
        let cutStart = max(0, min(AVAudioFramePosition(cutStartSec * sr), total))
        let cutEnd = max(cutStart, min(AVAudioFramePosition(cutEndSec * sr), total))

        let headCount = cutStart
        let tailCount = total - cutEnd
        let newTotal = AVAudioFrameCount(headCount + tailCount)
        guard newTotal > 0, let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: newTotal) else { return nil }
        out.frameLength = newTotal

        let channels = Int(buffer.format.channelCount)
        if let src = buffer.floatChannelData, let dst = out.floatChannelData {
            for ch in 0..<channels {
                if headCount > 0 {
                    dst[ch].update(from: src[ch], count: Int(headCount))
                }
                if tailCount > 0 {
                    dst[ch].advanced(by: Int(headCount)).update(from: src[ch].advanced(by: Int(cutEnd)), count: Int(tailCount))
                }
            }
        }
        return out
    }

    nonisolated static func cloneBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        sliceBufferFrames(buffer, startFrame: 0, endFrame: AVAudioFramePosition(buffer.frameLength))
    }

    nonisolated static func writeWAV(buffer: AVAudioPCMBuffer, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: buffer.format.sampleRate,
            AVNumberOfChannelsKey: buffer.format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: buffer.format.commonFormat, interleaved: buffer.format.isInterleaved)
        try file.write(from: buffer)
    }

    // MARK: - Internal Slot Management

    private func allocateSlotIndex() -> Int? {
        if let idx = slots.firstIndex(where: { !$0.inUse }) {
            return idx
        }
        // If all 16 slots busy, recycle the first one
        if let firstTrackId = activeTracks.keys.first {
            cleanupTrack(id: firstTrackId)
            return slots.firstIndex(where: { !$0.inUse })
        }
        return nil
    }

    private func handlePlaybackEnded(for id: UUID, slotIndex: Int, generation: UInt64) {
        guard let track = activeTracks[id],
              track.slotIndex == slotIndex,
              track.generation == generation else { return }

        let shouldLoop = track.loop
        let cueId = track.cueId

        if shouldLoop {
            let slot = slots[track.slotIndex]
            let nextGen = issueGeneration()
            var updated = track
            updated.generation = nextGen
            updated.startFrameOffset = 0
            activeTracks[cueId] = updated

            slot.origNode.stop()
            slot.origNode.scheduleBuffer(track.originalBuffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePlaybackEnded(for: cueId, slotIndex: track.slotIndex, generation: nextGen)
                }
            }
            if let iBuf = track.instrumentalBuffer {
                slot.instNode.stop()
                slot.instNode.scheduleBuffer(iBuf, at: nil, options: [], completionHandler: nil)
                slot.instNode.play()
            }
            slot.origNode.play()
        } else {
            cleanupTrack(id: cueId)
            onTrackFinishedNaturally?(cueId)
        }
    }

    private func cleanupTrack(id: UUID) {
        guard let track = activeTracks.removeValue(forKey: id) else { return }
        track.fadeTask?.cancel()
        let slot = slots[track.slotIndex]
        slot.origNode.stop()
        slot.instNode.stop()
        slot.eqNode.bypass = true
        slot.inUse = false

        playingIds.remove(id)
        pausedIds.remove(id)
        trackProgress.removeValue(forKey: id)

        if activeCueId == id {
            if let nextId = playingIds.first, let nextTrack = activeTracks[nextId] {
                activeCueId = nextId
                currentDuration = nextTrack.duration
                currentTime = currentElapsedTime(for: nextTrack)
            } else {
                activeCueId = nil
                currentTime = 0
                currentDuration = 0
            }
        }
    }

    private func liveNodeElapsedTime(for track: ActiveTrack) -> Double {
        let slot = slots[track.slotIndex]
        guard let nodeTime = slot.origNode.lastRenderTime,
              let playerTime = slot.origNode.playerTime(forNodeTime: nodeTime) else {
            return track.isPaused ? track.pausedElapsedSec : (Double(track.startFrameOffset) / track.sampleRate)
        }
        let frames = track.startFrameOffset + playerTime.sampleTime
        return min(track.duration, max(0, Double(frames) / track.sampleRate))
    }

    private func currentElapsedTime(for track: ActiveTrack) -> Double {
        if track.isPaused {
            return track.pausedElapsedSec
        }
        return liveNodeElapsedTime(for: track)
    }

    private func startProgressLoop() {
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.playingIds.isEmpty else { return }
                var hasUnpaused = false
                for id in self.playingIds {
                    if let track = self.activeTracks[id], !track.isPaused {
                        hasUnpaused = true
                        break
                    }
                }
                guard hasUnpaused else { return }
                for id in self.playingIds {
                    guard let track = self.activeTracks[id], !track.isPaused else { continue }
                    let t = self.currentElapsedTime(for: track)
                    self.trackProgress[id] = track.duration > 0 ? min(1, max(0, t / track.duration)) : 0
                    if id == self.activeCueId {
                        self.currentTime = t
                        self.currentDuration = track.duration
                    }
                }
            }
        }
    }

    private func animateVolume(
        duration: Double,
        steps: Int,
        update: @escaping @MainActor (Double) -> Void,
        completion: (@MainActor () -> Void)?
    ) -> Task<Void, Never> {
        let interval = max(0.015, duration / Double(steps))
        return Task { @MainActor in
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { return }
                let progress = min(1.0, Double(step) / Double(steps))
                update(progress)
            }
            if !Task.isCancelled {
                completion?()
            }
        }
    }
}

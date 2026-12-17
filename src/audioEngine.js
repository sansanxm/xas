// Professional Web Audio Engine for Stage & Event Cue Playback
// Hardened against concurrency bugs, orphaned sources, and rapid key presses.

class AudioEngine {
  constructor() {
    this.ctx = null;
    this.masterGain = null;
    this.analyser = null;
    this.analyserData = null;

    // Map: soundId -> PlaybackInstance
    this.activePlays = new Map();

    // Cache of decoded AudioBuffers: soundId -> { buffer, duration, peaks }
    this.bufferCache = new Map();
    // Cache of decoded Instrumental AudioBuffers: soundId -> { buffer, duration, peaks }
    this.instrumentalCache = new Map();

    // Callbacks
    this.onStateChange = null; // (soundId, state, currentTime)
    this.onEnded = null;       // (soundId, sound)

    this.vuLevel = { left: 0, right: 0 };
    this._rafMeter = null;

    // Debounce tracker for rapid toggles
    this._lastToggleTime = new Map();

    // Audio Output Device ID & pending seek offsets for idle tracks
    this.currentDeviceId = 'default';
    this.pendingOffsets = new Map();
  }

  ensureContext() {
    if (!this.ctx) {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      this.ctx = new AudioCtx();

      this.masterGain = this.ctx.createGain();
      const initialVol = this._masterVolume !== undefined ? this._masterVolume : 1.0;
      this.masterGain.gain.setValueAtTime(initialVol, this.ctx.currentTime);

      this.analyser = this.ctx.createAnalyser();
      this.analyser.fftSize = 256;
      this.analyser.smoothingTimeConstant = 0.8;
      this.analyserData = new Uint8Array(this.analyser.frequencyBinCount);

      this.masterGain.connect(this.analyser);
      this.analyser.connect(this.ctx.destination);

      if (this.currentDeviceId && this.currentDeviceId !== 'default' && typeof this.ctx.setSinkId === 'function') {
        this.ctx.setSinkId(this.currentDeviceId).catch(err => {
          console.warn('Initial setSinkId failed:', err);
        });
      }

      this._startVUMeter();
    }
    if (this.ctx.state === 'suspended') {
      this.ctx.resume();
    }
    return this.ctx;
  }

  _startVUMeter() {
    const update = () => {
      if (this.analyser && this.analyserData) {
        this.analyser.getByteTimeDomainData(this.analyserData);
        let sum = 0;
        for (let i = 0; i < this.analyserData.length; i++) {
          const val = (this.analyserData[i] - 128) / 128;
          sum += val * val;
        }
        const rms = Math.sqrt(sum / this.analyserData.length);
        const peak = Math.min(1, rms * 3.5);

        this.vuLevel.left = peak;
        this.vuLevel.right = Math.min(1, peak * (0.95 + Math.random() * 0.1));
      }
      this._rafMeter = requestAnimationFrame(update);
    };
    this._rafMeter = requestAnimationFrame(update);
  }

  getVULevels() {
    return this.vuLevel;
  }

  setMasterVolume(val) {
    const clamped = Math.max(0, Math.min(1.5, val));
    this._masterVolume = clamped;
    if (this.ctx && this.masterGain) {
      const now = this.ctx.currentTime;
      this.masterGain.gain.cancelScheduledValues(now);
      this.masterGain.gain.linearRampToValueAtTime(clamped, now + 0.05);
    }
  }

  getMasterVolume() {
    return this.masterGain ? this.masterGain.gain.value : 1.0;
  }

  extractPeaks(audioBuffer, numPoints = 160) {
    const channelData = audioBuffer.getChannelData(0);
    const step = Math.floor(channelData.length / numPoints);
    const peaks = new Float32Array(numPoints);

    for (let i = 0; i < numPoints; i++) {
      const start = i * step;
      const end = Math.min(start + step, channelData.length);
      let max = 0;
      for (let j = start; j < end; j++) {
        const val = Math.abs(channelData[j]);
        if (val > max) max = val;
      }
      peaks[i] = Math.max(0.04, Math.min(1, max));
    }
    return Array.from(peaks);
  }

  async loadAudioBuffer(soundId, arrayBuffer) {
    this.ensureContext();
    const copy = arrayBuffer.slice(0);
    const audioBuffer = await this.ctx.decodeAudioData(copy);
    const duration = audioBuffer.duration;
    const peaks = this.extractPeaks(audioBuffer);

    const data = { buffer: audioBuffer, duration, peaks };
    this.bufferCache.set(soundId, data);
    return data;
  }

  async loadInstrumentalBuffer(soundId, arrayBuffer) {
    this.ensureContext();
    const copy = arrayBuffer.slice(0);
    const audioBuffer = await this.ctx.decodeAudioData(copy);
    const duration = audioBuffer.duration;
    const peaks = this.extractPeaks(audioBuffer);

    const data = { buffer: audioBuffer, duration, peaks };
    this.instrumentalCache.set(soundId, data);
    return data;
  }

  getCachedAudio(soundId) {
    return this.bufferCache.get(soundId) || null;
  }

  getCachedInstrumental(soundId) {
    return this.instrumentalCache.get(soundId) || null;
  }

  removeCachedAudio(soundId) {
    this.bufferCache.delete(soundId);
    this.instrumentalCache.delete(soundId);
  }

  isPlaying(soundId) {
    const play = this.activePlays.get(soundId);
    return !!play && play.state === 'playing';
  }

  isPaused(soundId) {
    const play = this.activePlays.get(soundId);
    return !!play && play.state === 'paused';
  }

  isPausing(soundId) {
    const play = this.activePlays.get(soundId);
    return !!play && play.state === 'pausing';
  }

  isFadingOut(soundId) {
    const play = this.activePlays.get(soundId);
    return !!play && play.state === 'fading_out';
  }

  getPlaybackTime(soundId) {
    const play = this.activePlays.get(soundId);
    if (!play) return 0;
    if (play.state === 'paused') {
      return play.pausedAt;
    }
    const elapsed = this.ctx.currentTime - play.startedAt + play.offset;
    if (play.loop && play.duration > 0) {
      return elapsed % play.duration;
    }
    return Math.min(elapsed, play.duration);
  }

  /**
   * Play sound with complete stage concurrency safety
   */
  async play(sound, options = {}) {
    this.ensureContext();

    // Prevent rapid double triggers within 120ms
    const nowMs = performance.now();
    const lastTime = this._lastToggleTime.get(sound.id) || 0;
    if (nowMs - lastTime < 120) {
      return false;
    }
    this._lastToggleTime.set(sound.id, nowMs);

    const cached = this.bufferCache.get(sound.id);
    if (!cached || !cached.buffer) {
      console.warn('Audio buffer not loaded for sound:', sound.id);
      return false;
    }

    // 1. Check existing instance of this exact sound
    const existing = this.activePlays.get(sound.id);
    if (existing) {
      if (existing.state === 'paused') {
        this.resume(sound.id, sound.fadeIn || 0);
        return true;
      }
      if (existing.state === 'playing') {
        // Toggle stop
        this.stop(sound.id, sound.fadeOut !== undefined ? sound.fadeOut : 1.5);
        return false;
      }
      if (existing.state === 'fading_out') {
        // Already fading out, force stop immediately so we can cleanly restart
        this._forceKillInstance(existing);
        this.activePlays.delete(sound.id);
      }
    }

    // 2. SOLO / MUTUAL EXCLUSION CHECK:
    // If this sound is solo, fade out and stop ALL other sounds!
    const isSolo = sound.playMode === 'solo' || (sound.playMode === 'inherit' && options.setPlayMode === 'solo');
    if (isSolo) {
      for (const [otherId, play] of Array.from(this.activePlays.entries())) {
        if (otherId !== sound.id) {
          const fadeOutTime = (play.sound && play.sound.fadeOut !== undefined) ? play.sound.fadeOut : 1.5;
          this.stop(otherId, fadeOutTime);
        }
      }
    }

    const now = this.ctx.currentTime;
    const isKaraokeActive = !!sound.isKaraoke;
    const instCached = this.instrumentalCache.get(sound.id);

    // Main source (original track)
    const source = this.ctx.createBufferSource();
    source.buffer = cached.buffer;
    source.loop = !!sound.loop;

    const originalGain = this.ctx.createGain();
    originalGain.gain.setValueAtTime(isKaraokeActive && instCached ? 0.0 : 1.0, now);
    source.connect(originalGain);

    // Instrumental source (if available)
    let instSource = null;
    let instGain = null;
    if (instCached && instCached.buffer) {
      instSource = this.ctx.createBufferSource();
      instSource.buffer = instCached.buffer;
      instSource.loop = !!sound.loop;

      instGain = this.ctx.createGain();
      instGain.gain.setValueAtTime(isKaraokeActive ? 1.0 : 0.0, now);
      instSource.connect(instGain);
    }

    const masterSoundGain = this.ctx.createGain();
    const targetGain = (sound.volume !== undefined ? sound.volume : 1.0);
    const fadeInDuration = (sound.fadeIn !== undefined ? sound.fadeIn : 0);

    if (fadeInDuration > 0.05) {
      masterSoundGain.gain.setValueAtTime(0.0001, now);
      masterSoundGain.gain.linearRampToValueAtTime(targetGain, now + fadeInDuration);
    } else {
      masterSoundGain.gain.setValueAtTime(targetGain, now);
    }

    originalGain.connect(masterSoundGain);
    if (instGain) {
      instGain.connect(masterSoundGain);
    }

    const eqFilters = this._createEQChain(sound);
    if (eqFilters.length > 0) {
      masterSoundGain.connect(eqFilters[0]);
      for (let i = 0; i < eqFilters.length - 1; i++) {
        eqFilters[i].connect(eqFilters[i + 1]);
      }
      eqFilters[eqFilters.length - 1].connect(this.masterGain);
    } else {
      masterSoundGain.connect(this.masterGain);
    }

    const pendingOffset = this.pendingOffsets.get(sound.id) || 0;
    this.pendingOffsets.delete(sound.id);
    const startOffset = Math.max(0, Math.min(cached.duration, (options.startOffset !== undefined ? options.startOffset : pendingOffset)));

    const instanceId = Math.random().toString(36).substr(2, 9);
    const playInstance = {
      instanceId,
      soundId: sound.id,
      sound,
      source,
      originalGain,
      instSource,
      instGain,
      masterSoundGain,
      eqFilters,
      gainNode: masterSoundGain, // for backward compatibility with volume sliders
      isKaraoke: isKaraokeActive,
      startedAt: now,
      offset: startOffset,
      duration: cached.duration,
      pausedAt: startOffset,
      state: 'playing',
      loop: !!sound.loop,
      stopTimeout: null
    };

    source.onended = () => {
      const current = this.activePlays.get(sound.id);
      if (current && current.instanceId === instanceId) {
        if (current.state === 'playing' && !current.loop) {
          this._forceKillInstance(current);
          this.activePlays.delete(sound.id);
          if (this.onStateChange) this.onStateChange(sound.id, 'stopped', 0);
          if (this.onEnded) this.onEnded(sound.id, sound);
        }
      }
    };

    source.start(0, startOffset);
    if (instSource) {
      instSource.start(0, startOffset);
    }
    this.activePlays.set(sound.id, playInstance);

    if (this.onStateChange) {
      this.onStateChange(sound.id, 'playing', startOffset);
    }

    return true;
  }

  /**
   * Seamlessly crossfade between original audio and AI instrumental beat in real-time
   */
  setKaraokeMode(soundId, isKaraoke) {
    const play = this.activePlays.get(soundId);
    if (!play) return false;

    play.isKaraoke = !!isKaraoke;
    if (play.sound) play.sound.isKaraoke = !!isKaraoke;

    const now = this.ctx.currentTime;
    const fade = 0.025; // 25ms crossfade for seamless, click-free switching

    if (play.instGain && play.originalGain) {
      play.instGain.gain.cancelScheduledValues(now);
      play.originalGain.gain.cancelScheduledValues(now);

      if (isKaraoke) {
        // Fade out original (with vocals), fade in instrumental beat
        play.originalGain.gain.setValueAtTime(play.originalGain.gain.value, now);
        play.originalGain.gain.linearRampToValueAtTime(0.0001, now + fade);

        play.instGain.gain.setValueAtTime(play.instGain.gain.value, now);
        play.instGain.gain.linearRampToValueAtTime(1.0, now + fade);
      } else {
        // Fade in original (with vocals), fade out instrumental beat
        play.instGain.gain.setValueAtTime(play.instGain.gain.value, now);
        play.instGain.gain.linearRampToValueAtTime(0.0001, now + fade);

        play.originalGain.gain.setValueAtTime(play.originalGain.gain.value, now);
        play.originalGain.gain.linearRampToValueAtTime(1.0, now + fade);
      }
      return true;
    }

    return false;
  }

  pause(soundId, fadeOutDuration = null) {
    const play = this.activePlays.get(soundId);
    if (!play || play.state !== 'playing') return;

    if (play.pauseTimeout) {
      clearTimeout(play.pauseTimeout);
      play.pauseTimeout = null;
    }
    if (play.stopTimeout) {
      clearTimeout(play.stopTimeout);
      play.stopTimeout = null;
    }

    const fade = fadeOutDuration !== null
      ? fadeOutDuration
      : ((play.sound && play.sound.fadeOut > 0.05) ? play.sound.fadeOut : 0.6);

    const now = this.ctx.currentTime;
    const elapsed = now - play.startedAt + play.offset;
    play.pausedAt = play.loop ? (elapsed % play.duration) : Math.min(elapsed, play.duration);

    if (fade > 0.05 && play.gainNode) {
      play.state = 'pausing';
      const curGain = play.gainNode.gain.value;
      play.gainNode.gain.cancelScheduledValues(now);
      play.gainNode.gain.setValueAtTime(Math.max(0.0001, curGain), now);
      play.gainNode.gain.linearRampToValueAtTime(0.0001, now + fade);

      if (this.onStateChange) {
        this.onStateChange(soundId, 'pausing', play.pausedAt);
      }

      const instanceId = play.instanceId;
      play.pauseTimeout = setTimeout(() => {
        const current = this.activePlays.get(soundId);
        if (!current || current.instanceId !== instanceId || current.state !== 'pausing') return;
        const stopElapsed = this.ctx.currentTime - current.startedAt + current.offset;
        current.pausedAt = current.loop ? (stopElapsed % current.duration) : Math.min(stopElapsed, current.duration);
        current.state = 'paused';
        current.pauseTimeout = null;
        try {
          if (current.source) {
            current.source.onended = null;
            current.source.stop();
          }
          if (current.instSource) {
            current.instSource.onended = null;
            current.instSource.stop();
          }
        } catch (e) { }
        if (this.onStateChange) {
          this.onStateChange(soundId, 'paused', current.pausedAt);
        }
      }, fade * 1000 + 20);
      return;
    }

    play.state = 'paused';
    try {
      if (play.source) {
        play.source.onended = null;
        play.source.stop();
      }
      if (play.instSource) {
        play.instSource.onended = null;
        play.instSource.stop();
      }
    } catch (e) { }

    if (this.onStateChange) {
      this.onStateChange(soundId, 'paused', play.pausedAt);
    }
  }

  resume(soundId, fadeIn = null) {
    const play = this.activePlays.get(soundId);
    if (!play) return;

    const targetFadeIn = fadeIn !== null
      ? fadeIn
      : ((play.sound && play.sound.fadeIn > 0.05) ? play.sound.fadeIn : 0.6);

    if (play.state === 'pausing') {
      if (play.pauseTimeout) {
        clearTimeout(play.pauseTimeout);
        play.pauseTimeout = null;
      }
      const now = this.ctx.currentTime;
      const targetGain = play.sound.volume !== undefined ? play.sound.volume : 1.0;
      const curGain = play.gainNode ? Math.max(0.0001, play.gainNode.gain.value) : 0.0001;
      if (play.gainNode) {
        play.gainNode.gain.cancelScheduledValues(now);
        play.gainNode.gain.setValueAtTime(curGain, now);
        play.gainNode.gain.linearRampToValueAtTime(targetGain, now + targetFadeIn);
      }
      play.state = 'playing';
      if (this.onStateChange) {
        this.onStateChange(soundId, 'playing', this.getPlaybackTime(soundId));
      }
      return;
    }

    if (play.state !== 'paused') return;

    const cached = this.bufferCache.get(soundId);
    if (!cached) return;

    const now = this.ctx.currentTime;
    const isKaraokeActive = !!play.isKaraoke;
    const instCached = this.instrumentalCache.get(soundId);

    const source = this.ctx.createBufferSource();
    source.buffer = cached.buffer;
    source.loop = play.loop;

    const originalGain = this.ctx.createGain();
    originalGain.gain.setValueAtTime(isKaraokeActive && instCached ? 0.0 : 1.0, now);
    source.connect(originalGain);

    let instSource = null;
    let instGain = null;
    if (instCached && instCached.buffer) {
      instSource = this.ctx.createBufferSource();
      instSource.buffer = instCached.buffer;
      instSource.loop = play.loop;

      instGain = this.ctx.createGain();
      instGain.gain.setValueAtTime(isKaraokeActive ? 1.0 : 0.0, now);
      instSource.connect(instGain);
    }

    const masterSoundGain = this.ctx.createGain();
    const targetGain = play.sound.volume !== undefined ? play.sound.volume : 1.0;

    if (targetFadeIn > 0.05) {
      masterSoundGain.gain.setValueAtTime(0.0001, now);
      masterSoundGain.gain.linearRampToValueAtTime(targetGain, now + targetFadeIn);
    } else {
      masterSoundGain.gain.setValueAtTime(targetGain, now);
    }

    originalGain.connect(masterSoundGain);
    if (instGain) instGain.connect(masterSoundGain);
    masterSoundGain.connect(this.masterGain);

    play.source = source;
    play.originalGain = originalGain;
    play.instSource = instSource;
    play.instGain = instGain;
    play.masterSoundGain = masterSoundGain;
    play.gainNode = masterSoundGain;
    play.startedAt = now;
    play.offset = play.pausedAt;
    play.state = 'playing';

    const instanceId = play.instanceId;
    source.onended = () => {
      const current = this.activePlays.get(soundId);
      if (current && current.instanceId === instanceId) {
        if (current.state === 'playing' && !current.loop) {
          this._forceKillInstance(current);
          this.activePlays.delete(soundId);
          if (this.onStateChange) this.onStateChange(soundId, 'stopped', 0);
          if (this.onEnded) this.onEnded(soundId, play.sound);
        }
      }
    };

    source.start(0, play.pausedAt);
    if (instSource) {
      instSource.start(0, play.pausedAt);
    }

    if (this.onStateChange) {
      this.onStateChange(soundId, 'playing', play.pausedAt);
    }
  }

  /**
   * Stop sound with guaranteed termination and no orphaned audio
   */
  stop(soundId, fadeOutDuration = 0) {
    const play = this.activePlays.get(soundId);
    if (!play) return;

    if (play.stopTimeout) {
      clearTimeout(play.stopTimeout);
      play.stopTimeout = null;
    }

    const now = this.ctx.currentTime;

    if (fadeOutDuration > 0.05 && play.state !== 'paused') {
      play.state = 'fading_out';
      if (this.onStateChange) this.onStateChange(soundId, 'fading_out', this.getPlaybackTime(soundId));

      const currentGain = play.gainNode.gain.value;
      play.gainNode.gain.cancelScheduledValues(now);
      play.gainNode.gain.setValueAtTime(currentGain, now);
      play.gainNode.gain.linearRampToValueAtTime(0.0001, now + fadeOutDuration);

      // Hardware-scheduled stop on source node
      try {
        play.source.stop(now + fadeOutDuration);
      } catch (e) { }

      const instanceId = play.instanceId;
      play.stopTimeout = setTimeout(() => {
        // ONLY delete if this is STILL the active instance!
        const current = this.activePlays.get(soundId);
        if (current && current.instanceId === instanceId) {
          this._forceKillInstance(current);
          this.activePlays.delete(soundId);
          if (this.onStateChange) this.onStateChange(soundId, 'stopped', 0);
        }
      }, fadeOutDuration * 1000 + 40);
    } else {
      this._forceKillInstance(play);
      this.activePlays.delete(soundId);
      if (this.onStateChange) this.onStateChange(soundId, 'stopped', 0);
    }
  }

  _forceKillInstance(play) {
    if (play.stopTimeout) {
      clearTimeout(play.stopTimeout);
      play.stopTimeout = null;
    }
    try {
      if (play.source) {
        play.source.onended = null;
        play.source.stop(0);
        play.source.disconnect();
      }
    } catch (e) { }
    try {
      if (play.instSource) {
        play.instSource.onended = null;
        play.instSource.stop(0);
        play.instSource.disconnect();
      }
    } catch (e) { }
    try {
      if (play.originalGain) play.originalGain.disconnect();
      if (play.instGain) play.instGain.disconnect();
      if (play.masterSoundGain) play.masterSoundGain.disconnect();
      if (Array.isArray(play.eqFilters)) {
        for (const f of play.eqFilters) {
          f.disconnect();
        }
      }
    } catch (e) { }
  }

  _createEQChain(sound) {
    if (!this.ctx) return [];
    const freqs = [60, 150, 400, 1000, 2500, 5000, 10000, 16000];
    const gains = Array.isArray(sound.eqGains) ? sound.eqGains : [];
    const enabled = sound.eqEnabled !== false;
    const now = this.ctx.currentTime;
    return freqs.map((freq, idx) => {
      const filter = this.ctx.createBiquadFilter();
      if (idx === 0) {
        filter.type = 'lowshelf';
        filter.Q.setValueAtTime(0.7, now);
      } else if (idx === freqs.length - 1) {
        filter.type = 'highshelf';
        filter.Q.setValueAtTime(0.7, now);
      } else {
        filter.type = 'peaking';
        filter.Q.setValueAtTime(1.4, now);
      }
      filter.frequency.setValueAtTime(freq, now);
      const raw = typeof gains[idx] === 'number' ? gains[idx] : 0;
      const clamped = enabled ? Math.max(-12, Math.min(12, raw)) : 0;
      filter.gain.setValueAtTime(clamped, now);
      return filter;
    });
  }

  updateTrackEQ(soundId, eqGains, eqEnabled = true) {
    const play = this.activePlays.get(soundId);
    if (!play || !this.ctx || !Array.isArray(play.eqFilters)) return;
    const now = this.ctx.currentTime;
    const gains = Array.isArray(eqGains) ? eqGains : [];
    play.eqFilters.forEach((filter, idx) => {
      const raw = typeof gains[idx] === 'number' ? gains[idx] : 0;
      const clamped = eqEnabled ? Math.max(-12, Math.min(12, raw)) : 0;
      filter.gain.setTargetAtTime(clamped, now, 0.015);
    });
  }

  /**
   * Emergency Stage Controls: Fade All
   */
  fadeAll(duration = 2.0) {
    this.ensureContext();
    for (const [id, play] of Array.from(this.activePlays.entries())) {
      if (play.state === 'playing') {
        this.stop(id, duration);
      }
    }
  }

  /**
   * Emergency Stage Controls: Stop All
   */
  stopAll() {
    this.ensureContext();
    for (const [id, play] of Array.from(this.activePlays.entries())) {
      this._forceKillInstance(play);
    }
    this.activePlays.clear();
    if (this.onStateChange) {
      // triggers UI update
    }
  }

  /**
   * Pause All
   */
  pauseAll() {
    this.ensureContext();
    let hasPlaying = false;
    for (const [id, play] of this.activePlays.entries()) {
      if (play.state === 'playing') {
        hasPlaying = true;
        this.pause(id);
      }
    }
    if (!hasPlaying) {
      for (const [id, play] of this.activePlays.entries()) {
        if (play.state === 'paused' || play.state === 'pausing') {
          this.resume(id);
        }
      }
    }
  }

  /**
   * Seek sound to exact position in seconds
   */
  seek(soundId, targetSeconds) {
    this.ensureContext();
    const cached = this.bufferCache.get(soundId);
    const duration = cached ? cached.duration : 0;
    const clamped = Math.max(0, duration > 0 ? Math.min(duration, targetSeconds) : targetSeconds);

    const play = this.activePlays.get(soundId);
    if (play) {
      const wasPlaying = play.state === 'playing';
      const wasPaused = play.state === 'paused';

      // Cleanly stop existing sources without firing onended
      try {
        if (play.source) {
          play.source.onended = null;
          play.source.stop(0);
          play.source.disconnect();
        }
      } catch (e) { }
      try {
        if (play.instSource) {
          play.instSource.onended = null;
          play.instSource.stop(0);
          play.instSource.disconnect();
        }
      } catch (e) { }

      if (play.stopTimeout) {
        clearTimeout(play.stopTimeout);
        play.stopTimeout = null;
      }

      if (wasPaused) {
        play.pausedAt = clamped;
        play.offset = clamped;
        if (this.onStateChange) this.onStateChange(soundId, 'paused', clamped);
        return clamped;
      }

      if (wasPlaying && cached && cached.buffer) {
        const now = this.ctx.currentTime;
        const source = this.ctx.createBufferSource();
        source.buffer = cached.buffer;
        source.loop = play.loop;

        source.connect(play.originalGain);
        play.source = source;

        const instCached = this.instrumentalCache.get(soundId);
        let instSource = null;
        if (instCached && instCached.buffer && play.instGain) {
          instSource = this.ctx.createBufferSource();
          instSource.buffer = instCached.buffer;
          instSource.loop = play.loop;
          instSource.connect(play.instGain);
          play.instSource = instSource;
        }

        play.startedAt = now;
        play.offset = clamped;
        play.pausedAt = clamped;
        play.state = 'playing';

        const instanceId = play.instanceId;
        source.onended = () => {
          const current = this.activePlays.get(soundId);
          if (current && current.instanceId === instanceId) {
            if (current.state === 'playing' && !current.loop) {
              this._forceKillInstance(current);
              this.activePlays.delete(soundId);
              if (this.onStateChange) this.onStateChange(soundId, 'stopped', 0);
              if (this.onEnded) this.onEnded(soundId, play.sound);
            }
          }
        };

        source.start(0, clamped);
        if (instSource) {
          instSource.start(0, clamped);
        }

        if (this.onStateChange) this.onStateChange(soundId, 'playing', clamped);
        return clamped;
      }
    } else {
      // Store pending offset for next time sound is played
      this.pendingOffsets.set(soundId, clamped);
    }

    return clamped;
  }

  getPendingOffset(soundId) {
    return this.pendingOffsets.get(soundId) || 0;
  }

  getSoundDuration(soundId) {
    const cached = this.bufferCache.get(soundId);
    if (cached) return cached.duration;
    const play = this.activePlays.get(soundId);
    return play ? play.duration : 0;
  }

  /**
   * Enumerate Audio Output Devices via native Tauri CoreAudio or browser fallback
   */
  async getAudioOutputDevices() {
    // 1. Try Tauri CoreAudio native API first (shows exact names: Loa MacBook, Tai nghe, AirPods, etc.)
    try {
      let tauriDevices = null;
      if (window.__TAURI__?.core?.invoke) {
        tauriDevices = await window.__TAURI__.core.invoke('get_audio_output_devices');
      } else if (window.__TAURI_INTERNALS__?.invoke) {
        tauriDevices = await window.__TAURI_INTERNALS__.invoke('get_audio_output_devices');
      } else {
        const { invoke } = await import('@tauri-apps/api/core');
        tauriDevices = await invoke('get_audio_output_devices');
      }

      if (tauriDevices && Array.isArray(tauriDevices) && tauriDevices.length > 0) {
        return tauriDevices.map(d => ({
          deviceId: String(d.id),
          id: d.id,
          uid: d.uid,
          label: d.name,
          isDefault: !!d.is_default,
          isNative: true
        }));
      }
    } catch (e) {
      // Not running in Tauri or command not available
    }

    // 2. Fallback to browser enumerateDevices
    if (navigator.mediaDevices && navigator.mediaDevices.enumerateDevices) {
      try {
        const devices = await navigator.mediaDevices.enumerateDevices();
        const outputs = devices.filter(d => d.kind === 'audiooutput');
        if (outputs.length > 0) {
          return outputs.map(d => ({
            deviceId: d.deviceId,
            id: d.deviceId,
            uid: d.deviceId,
            label: d.label || 'Audio Output Device',
            isDefault: d.deviceId === 'default',
            isNative: false
          }));
        }
      } catch (e) {
        console.warn('Could not enumerate audio devices:', e);
      }
    }

    return [{
      deviceId: 'default',
      id: 0,
      uid: 'default',
      label: 'Mặc định hệ thống',
      isDefault: true,
      isNative: false
    }];
  }

  /**
   * Set Audio Output Device via native Tauri CoreAudio or setSinkId fallback
   */
  async setOutputDevice(deviceId) {
    this.ensureContext();
    this.currentDeviceId = deviceId || 'default';

    // 1. If running in Tauri, switch OS default output device via CoreAudio
    const numId = parseInt(deviceId, 10);
    if (!isNaN(numId) && numId > 0) {
      try {
        let res = null;
        if (window.__TAURI__?.core?.invoke) {
          res = await window.__TAURI__.core.invoke('set_audio_output_device', { deviceId: numId });
        } else if (window.__TAURI_INTERNALS__?.invoke) {
          res = await window.__TAURI_INTERNALS__.invoke('set_audio_output_device', { deviceId: numId });
        } else {
          const { invoke } = await import('@tauri-apps/api/core');
          res = await invoke('set_audio_output_device', { deviceId: numId });
        }
        if (res) {
          console.log('Switched system audio output to device ID:', numId);
        }
      } catch (e) {
        console.warn('Native set_audio_output_device failed:', e);
      }
    }

    // 2. Also try WebAudio setSinkId if available
    if (this.ctx && typeof this.ctx.setSinkId === 'function') {
      try {
        await this.ctx.setSinkId(String(deviceId));
      } catch (err) {
        // Ignore fallback error
      }
    }

    return { success: true, deviceId: this.currentDeviceId };
  }

  getOutputDevice() {
    return this.currentDeviceId || 'default';
  }

  /**
   * Play a pleasant stage audio test chime through master output
   */
  playTestTone() {
    this.ensureContext();
    const now = this.ctx.currentTime;
    const osc = this.ctx.createOscillator();
    const gain = this.ctx.createGain();

    osc.type = 'sine';
    osc.frequency.setValueAtTime(587.33, now); // D5
    osc.frequency.setValueAtTime(880.00, now + 0.16); // A5

    gain.gain.setValueAtTime(0.001, now);
    gain.gain.linearRampToValueAtTime(0.25, now + 0.04);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + 0.52);

    osc.connect(gain);
    gain.connect(this.masterGain);

    osc.start(now);
    osc.stop(now + 0.55);
  }
}

export const audioEngine = new AudioEngine();

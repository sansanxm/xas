// Helper to create synthetic stage audio clips as WAV Blobs for instant testing

function writeWavHeader(samplesLength, sampleRate = 44100, numChannels = 1) {
  const buffer = new ArrayBuffer(44);
  const view = new DataView(buffer);

  // RIFF identifier
  writeString(view, 0, 'RIFF');
  // file length
  view.setUint32(4, 36 + samplesLength * 2, true);
  // RIFF type
  writeString(view, 8, 'WAVE');
  // format chunk identifier
  writeString(view, 12, 'fmt ');
  // format chunk length
  view.setUint32(16, 16, true);
  // sample format (raw PCM)
  view.setUint16(20, 1, true);
  // channel count
  view.setUint16(22, numChannels, true);
  // sample rate
  view.setUint32(24, sampleRate, true);
  // byte rate (sample rate * block align)
  view.setUint32(28, sampleRate * numChannels * 2, true);
  // block align (channel count * bytes per sample)
  view.setUint16(32, numChannels * 2, true);
  // bits per sample
  view.setUint16(34, 16, true);
  // data chunk identifier
  writeString(view, 36, 'data');
  // data chunk length
  view.setUint32(40, samplesLength * 2, true);

  return buffer;
}

function writeString(view, offset, string) {
  for (let i = 0; i < string.length; i++) {
    view.setUint8(offset + i, string.charCodeAt(i));
  }
}

function createWavBlob(channelData, sampleRate = 44100) {
  const header = writeWavHeader(channelData.length, sampleRate);
  const pcmBuffer = new Int16Array(channelData.length);
  for (let i = 0; i < channelData.length; i++) {
    let s = Math.max(-1, Math.min(1, channelData[i]));
    pcmBuffer[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
  }
  return new Blob([header, pcmBuffer], { type: 'audio/wav' });
}

// 1. Fanfare / Nhạc giới thiệu đại biểu (4s)
export function generateFanfareBlob(sampleRate = 44100) {
  const duration = 5.0;
  const numSamples = Math.floor(sampleRate * duration);
  const data = new Float32Array(numSamples);

  const notes = [
    { freq: 261.63, start: 0.0, end: 0.4 }, // C4
    { freq: 329.63, start: 0.45, end: 0.85 }, // E4
    { freq: 392.00, start: 0.9, end: 1.3 }, // G4
    { freq: 523.25, start: 1.35, end: 3.5 }, // C5 (chime out)
    { freq: 659.25, start: 1.35, end: 3.5 }, // E5
    { freq: 783.99, start: 1.35, end: 4.8 }  // G5
  ];

  for (const n of notes) {
    const startIdx = Math.floor(n.start * sampleRate);
    const endIdx = Math.floor(n.end * sampleRate);
    const noteLen = endIdx - startIdx;
    for (let i = startIdx; i < endIdx && i < numSamples; i++) {
      const t = (i - startIdx) / sampleRate;
      // harmonic rich brass-like waveform
      const env = Math.min(1, (i - startIdx) / 500) * Math.exp(-t * (n.end > 2 ? 0.7 : 1.2));
      const s = Math.sin(2 * Math.PI * n.freq * t) * 0.4 +
                Math.sin(2 * Math.PI * n.freq * 2 * t) * 0.2 +
                Math.sin(2 * Math.PI * n.freq * 3 * t) * 0.1;
      data[i] += s * env * 0.35;
    }
  }

  return createWavBlob(data, sampleRate);
}

// 2. Nhạc bước lên sân khấu (Upbeat Stinger) (6s)
export function generateUpbeatBlob(sampleRate = 44100) {
  const duration = 6.0;
  const numSamples = Math.floor(sampleRate * duration);
  const data = new Float32Array(numSamples);

  const chords = [
    { freqs: [220, 277.18, 329.63], t0: 0, t1: 1.2 },    // A major
    { freqs: [246.94, 293.66, 369.99], t0: 1.2, t1: 2.4 }, // B minor
    { freqs: [293.66, 369.99, 440.0], t0: 2.4, t1: 3.6 },  // D major
    { freqs: [440, 554.37, 659.25], t0: 3.6, t1: 5.8 }   // A octave
  ];

  for (const ch of chords) {
    const startIdx = Math.floor(ch.t0 * sampleRate);
    const endIdx = Math.floor(ch.t1 * sampleRate);
    for (let i = startIdx; i < endIdx && i < numSamples; i++) {
      const t = (i - startIdx) / sampleRate;
      const beat = (t % 0.3) < 0.15 ? 1.0 : 0.6;
      let val = 0;
      for (const f of ch.freqs) {
        val += Math.sin(2 * Math.PI * f * t) + 0.3 * Math.sin(4 * Math.PI * f * t);
      }
      const env = Math.min(1, (i - startIdx) / 1000) * (1 - (i - startIdx) / (endIdx - startIdx + 1000));
      data[i] += val * env * beat * 0.12;
    }
  }

  return createWavBlob(data, sampleRate);
}

// 3. Tiếng vỗ tay hoan nghênh (Applause) (5s)
export function generateApplauseBlob(sampleRate = 44100) {
  const duration = 5.0;
  const numSamples = Math.floor(sampleRate * duration);
  const data = new Float32Array(numSamples);

  // Filtered white noise with random claps
  let lastNoise = 0;
  for (let i = 0; i < numSamples; i++) {
    const t = i / sampleRate;
    const progress = t / duration;
    const swell = Math.sin(progress * Math.PI); // envelope swell
    // white noise
    const white = (Math.random() * 2 - 1);
    // lowpass / bandpass smoothing
    lastNoise = lastNoise * 0.7 + white * 0.3;
    // random sharp claps
    const clap = (Math.random() > 0.996) ? (Math.random() * 2 - 1) * 2.5 : 0;
    data[i] = (lastNoise * 0.3 + clap * 0.4) * swell * 0.45;
  }

  return createWavBlob(data, sampleRate);
}

// 4. Chuông báo khai mạc / Chime (3.5s)
export function generateChimeBlob(sampleRate = 44100) {
  const duration = 3.5;
  const numSamples = Math.floor(sampleRate * duration);
  const data = new Float32Array(numSamples);

  const notes = [
    { freq: 587.33, t0: 0.0 }, // D5
    { freq: 739.99, t0: 0.4 }, // F#5
    { freq: 880.00, t0: 0.8 }, // A5
    { freq: 1174.66, t0: 1.2 } // D6
  ];

  for (const n of notes) {
    const startIdx = Math.floor(n.t0 * sampleRate);
    for (let i = startIdx; i < numSamples; i++) {
      const t = (i - startIdx) / sampleRate;
      const env = Math.exp(-t * 2.0);
      const s = Math.sin(2 * Math.PI * n.freq * t) +
                0.5 * Math.sin(2 * Math.PI * n.freq * 2.76 * t) +
                0.25 * Math.sin(2 * Math.PI * n.freq * 5.4 * t);
      data[i] += s * env * 0.22;
    }
  }

  return createWavBlob(data, sampleRate);
}

// 5. Nhạc nền êm dịu (Soft Background Bed) (10s)
export function generateAmbientBlob(sampleRate = 44100) {
  const duration = 10.0;
  const numSamples = Math.floor(sampleRate * duration);
  const data = new Float32Array(numSamples);

  const freqs = [130.81, 164.81, 196.00, 246.94, 329.63]; // Cmaj9 pad

  for (let i = 0; i < numSamples; i++) {
    const t = i / sampleRate;
    const lfo = 0.8 + 0.2 * Math.sin(2 * Math.PI * 0.25 * t);
    let val = 0;
    for (let idx = 0; idx < freqs.length; idx++) {
      const f = freqs[idx];
      val += Math.sin(2 * Math.PI * f * t + idx * 0.7);
    }
    const env = Math.sin((t / duration) * Math.PI);
    data[i] = val * env * lfo * 0.1;
  }

  return createWavBlob(data, sampleRate);
}

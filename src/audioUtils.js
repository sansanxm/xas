// Audio Buffer Processing Utilities: Slicing, Middle Cutting, WAV Encoding, and Base64 conversion

/**
 * Converts an AudioBuffer into a standard 16-bit PCM WAV Blob
 */
export function audioBufferToWavBlob(audioBuffer) {
  const numChannels = audioBuffer.numberOfChannels;
  const sampleRate = audioBuffer.sampleRate;
  const format = 1; // PCM
  const bitDepth = 16;
  const bytesPerSample = bitDepth / 8;
  const blockAlign = numChannels * bytesPerSample;

  // Interleave channels if stereo or multi-channel
  const length = audioBuffer.length;
  const dataSize = length * blockAlign;
  const headerSize = 44;
  const totalSize = headerSize + dataSize;

  const arrayBuffer = new ArrayBuffer(totalSize);
  const view = new DataView(arrayBuffer);

  // Write WAV header
  writeString(view, 0, 'RIFF');
  view.setUint32(4, 36 + dataSize, true);
  writeString(view, 8, 'WAVE');
  writeString(view, 12, 'fmt ');
  view.setUint32(16, 16, true); // SubChunk1Size (16 for PCM)
  view.setUint16(20, format, true); // AudioFormat
  view.setUint16(22, numChannels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * blockAlign, true); // ByteRate
  view.setUint16(32, blockAlign, true);
  view.setUint16(34, bitDepth, true);
  writeString(view, 36, 'data');
  view.setUint32(40, dataSize, true);

  // Write PCM audio data
  const channels = [];
  for (let c = 0; c < numChannels; c++) {
    channels.push(audioBuffer.getChannelData(c));
  }

  let offset = 44;
  for (let i = 0; i < length; i++) {
    for (let c = 0; c < numChannels; c++) {
      let sample = Math.max(-1, Math.min(1, channels[c][i]));
      let intSample = sample < 0 ? sample * 0x8000 : sample * 0x7FFF;
      view.setInt16(offset, intSample, true);
      offset += 2;
    }
  }

  return new Blob([arrayBuffer], { type: 'audio/wav' });
}

function writeString(view, offset, string) {
  for (let i = 0; i < string.length; i++) {
    view.setUint8(offset + i, string.charCodeAt(i));
  }
}

/**
 * Trims start and end of an AudioBuffer (Keep between startTime and endTime)
 */
export function sliceAudioBuffer(audioCtx, sourceBuffer, startTime, endTime) {
  const sampleRate = sourceBuffer.sampleRate;
  const numChannels = sourceBuffer.numberOfChannels;

  const startSample = Math.max(0, Math.floor(startTime * sampleRate));
  const endSample = Math.min(sourceBuffer.length, Math.floor(endTime * sampleRate));
  const newLength = Math.max(1, endSample - startSample);

  const newBuffer = audioCtx.createBuffer(numChannels, newLength, sampleRate);
  for (let c = 0; c < numChannels; c++) {
    const srcData = sourceBuffer.getChannelData(c);
    const destData = newBuffer.getChannelData(c);
    destData.set(srcData.subarray(startSample, endSample));
  }

  return newBuffer;
}

/**
 * Cuts out a middle section between cutStartTime and cutEndTime,
 * then seamlessly splices the head and tail together!
 */
export function cutMiddleAudioBuffer(audioCtx, sourceBuffer, cutStartTime, cutEndTime) {
  const sampleRate = sourceBuffer.sampleRate;
  const numChannels = sourceBuffer.numberOfChannels;

  const cutStartSample = Math.max(0, Math.floor(cutStartTime * sampleRate));
  const cutEndSample = Math.min(sourceBuffer.length, Math.floor(cutEndTime * sampleRate));

  const part1Length = cutStartSample;
  const part2Length = Math.max(0, sourceBuffer.length - cutEndSample);
  const newLength = Math.max(1, part1Length + part2Length);

  const newBuffer = audioCtx.createBuffer(numChannels, newLength, sampleRate);
  for (let c = 0; c < numChannels; c++) {
    const srcData = sourceBuffer.getChannelData(c);
    const destData = newBuffer.getChannelData(c);

    // Copy head (before cut)
    if (part1Length > 0) {
      destData.set(srcData.subarray(0, cutStartSample), 0);
    }
    // Copy tail (after cut)
    if (part2Length > 0) {
      destData.set(srcData.subarray(cutEndSample), part1Length);
    }
  }

  return newBuffer;
}

/**
 * Helper to convert a Blob to Base64 data string for .xas packaging
 */
export function blobToBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onloadend = () => resolve(reader.result);
    reader.onerror = (e) => reject(e);
    reader.readAsDataURL(blob);
  });
}

/**
 * Helper to convert Base64 data string back to Blob
 */
export function base64ToBlob(base64Data) {
  const parts = base64Data.split(';base64,');
  const contentType = parts[0].split(':')[1] || 'audio/wav';
  const raw = window.atob(parts[1]);
  const rawLength = raw.length;
  const uInt8Array = new Uint8Array(rawLength);

  for (let i = 0; i < rawLength; ++i) {
    uInt8Array[i] = raw.charCodeAt(i);
  }

  return new Blob([uInt8Array], { type: contentType });
}

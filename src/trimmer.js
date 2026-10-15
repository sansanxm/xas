// Interactive Waveform Audio Trimmer with Drag & Drop Handles, Middle Cut, and Undo/Redo

import { audioEngine } from './audioEngine.js';
import {
  sliceAudioBuffer,
  cutMiddleAudioBuffer,
  audioBufferToWavBlob
} from './audioUtils.js';
import { saveAudioBlob } from './db.js';
import { t } from './i18n.js';

let currentSound = null;
let currentBuffer = null;
let onSaveCallback = null;

// History Stack for Undo / Redo
let undoStack = [];
let redoStack = [];

// Trimmer Mode: 'ends' (Cut Head & Tail) | 'middle' (Cut Middle & Splice)
let trimMode = 'ends';

// Markers (in seconds)
let startTime = 0;
let endTime = 0;

// Preview Playback Source
let previewSource = null;
let previewGain = null;
let isPreviewing = false;
let rafPlayhead = null;
let previewStartTime = 0;
let previewOffset = 0;

export function initTrimmer() {
  const modal = document.getElementById('trimmer-modal');
  if (!modal) return;

  const closeBtn = document.getElementById('trimmer-btn-close');
  const cancelBtn = document.getElementById('trim-btn-cancel') || document.getElementById('trimmer-btn-cancel');
  const saveBtn = document.getElementById('trim-btn-save-sound') || document.getElementById('trimmer-btn-save-sound');

  const tabEnds = document.getElementById('tab-trim-ends');
  const tabMiddle = document.getElementById('tab-trim-middle');

  const playAllBtn = document.getElementById('trim-btn-play-all');
  const playSelBtn = document.getElementById('trim-btn-play-selection');
  const stopBtn = document.getElementById('trim-btn-stop');

  const applyCutBtn = document.getElementById('trim-btn-apply-cut');
  const undoBtn = document.getElementById('trim-btn-undo');
  const redoBtn = document.getElementById('trim-btn-redo');

  // Close handlers
  const closeModal = () => {
    stopPreview();
    modal.style.display = 'none';
  };

  if (closeBtn) closeBtn.addEventListener('click', closeModal);
  if (cancelBtn) cancelBtn.addEventListener('click', closeModal);

  // Tab switching
  if (tabEnds) {
    tabEnds.addEventListener('click', () => {
      setTrimMode('ends');
    });
  }
  if (tabMiddle) {
    tabMiddle.addEventListener('click', () => {
      setTrimMode('middle');
    });
  }

  // Playback handlers
  if (playAllBtn) {
    playAllBtn.addEventListener('click', () => {
      if (currentBuffer) playPreview(0, currentBuffer.duration);
    });
  }
  if (playSelBtn) {
    playSelBtn.addEventListener('click', () => {
      if (!currentBuffer) return;
      if (trimMode === 'ends') {
        playPreview(startTime, endTime);
      } else {
        playMiddleCutPreview(startTime, endTime);
      }
    });
  }
  if (stopBtn) stopBtn.addEventListener('click', stopPreview);

  // Editing actions
  if (applyCutBtn) applyCutBtn.addEventListener('click', applyCut);
  if (undoBtn) undoBtn.addEventListener('click', performUndo);
  if (redoBtn) redoBtn.addEventListener('click', performRedo);

  // Save changes
  if (saveBtn) {
    saveBtn.addEventListener('click', async () => {
      if (!currentSound || !currentBuffer) return;
      stopPreview();

      // Convert trimmed buffer to standard WAV Blob
      const wavBlob = audioBufferToWavBlob(currentBuffer);
      const newPeaks = audioEngine.extractPeaks(currentBuffer);

      // Update in AudioEngine cache
      audioEngine.bufferCache.set(currentSound.id, {
        buffer: currentBuffer,
        duration: currentBuffer.duration,
        peaks: newPeaks
      });

      // Save permanently to IndexedDB
      await saveAudioBlob(currentSound.id, wavBlob);

      // Update sound model
      currentSound.duration = currentBuffer.duration;
      currentSound.peaks = newPeaks;

      closeModal();

      if (onSaveCallback) {
        onSaveCallback(currentSound);
      }
    });
  }

  setupHandleDragging();
}

export function openTrimmer(sound, onSave) {
  currentSound = sound;
  onSaveCallback = onSave;

  const cached = audioEngine.getCachedAudio(sound.id);
  if (!cached || !cached.buffer) {
    if (window.showAppAlert) {
      window.showAppAlert({
        title: 'Xiao Audio Stage',
        message: t('trimNotReadyAlert'),
        type: 'error'
      });
    } else {
      alert(t('trimNotReadyAlert'));
    }
    return;
  }

  // Clone buffer to work non-destructively
  currentBuffer = cloneAudioBuffer(cached.buffer);
  undoStack = [];
  redoStack = [];

  trimMode = 'ends';
  startTime = 0;
  endTime = currentBuffer.duration;

  const modal = document.getElementById('trimmer-modal');
  modal.style.display = 'flex';

  document.getElementById('trimmer-sound-title').textContent = t('trimmerTitle', { name: sound.name });
  document.getElementById('tab-trim-ends').classList.add('active');
  document.getElementById('tab-trim-middle').classList.remove('active');

  updateHistoryStatus();
  updateReadouts();
  requestAnimationFrame(() => {
    drawTrimmerWaveform();
    updateHandlePositions();
  });
}

function setTrimMode(mode) {
  trimMode = mode;
  document.getElementById('tab-trim-ends').classList.toggle('active', mode === 'ends');
  document.getElementById('tab-trim-middle').classList.toggle('active', mode === 'middle');

  const highlight = document.getElementById('trimmer-range-hl');
  highlight.classList.toggle('mode-cut-middle', mode === 'middle');

  const handleStartTag = document.querySelector('#handle-start .handle-tag');
  const handleEndTag = document.querySelector('#handle-end .handle-tag');

  if (mode === 'middle') {
    handleStartTag.textContent = t('handleTagCutFrom');
    handleEndTag.textContent = t('handleTagCutTo');
    // Initialize middle range to middle 40%
    startTime = currentBuffer.duration * 0.25;
    endTime = currentBuffer.duration * 0.75;
  } else {
    handleStartTag.textContent = t('handleTagStart');
    handleEndTag.textContent = t('handleTagEnd');
    startTime = 0;
    endTime = currentBuffer.duration;
  }

  updateReadouts();
  updateHandlePositions();
}

function applyCut() {
  if (!currentBuffer) return;
  stopPreview();

  // Push snapshot to undo stack
  undoStack.push(cloneAudioBuffer(currentBuffer));
  redoStack = []; // reset redo stack on new action

  let newBuffer;
  if (trimMode === 'ends') {
    // Keep between startTime and endTime
    newBuffer = sliceAudioBuffer(audioEngine.ctx, currentBuffer, startTime, endTime);
  } else {
    // Cut out between startTime and endTime, and splice head + tail!
    newBuffer = cutMiddleAudioBuffer(audioEngine.ctx, currentBuffer, startTime, endTime);
  }

  currentBuffer = newBuffer;
  startTime = 0;
  endTime = currentBuffer.duration;

  updateHistoryStatus();
  updateReadouts();
  drawTrimmerWaveform();
  updateHandlePositions();
}

function performUndo() {
  if (undoStack.length === 0) return;
  stopPreview();

  redoStack.push(cloneAudioBuffer(currentBuffer));
  currentBuffer = undoStack.pop();

  startTime = 0;
  endTime = currentBuffer.duration;

  updateHistoryStatus();
  updateReadouts();
  drawTrimmerWaveform();
  updateHandlePositions();
}

function performRedo() {
  if (redoStack.length === 0) return;
  stopPreview();

  undoStack.push(cloneAudioBuffer(currentBuffer));
  currentBuffer = redoStack.pop();

  startTime = 0;
  endTime = currentBuffer.duration;

  updateHistoryStatus();
  updateReadouts();
  drawTrimmerWaveform();
  updateHandlePositions();
}

function updateHistoryStatus() {
  const statusEl = document.getElementById('trim-history-status');
  statusEl.textContent = t('trimHistoryStatus', { u: undoStack.length, r: redoStack.length });

  document.getElementById('trim-btn-undo').disabled = undoStack.length === 0;
  document.getElementById('trim-btn-redo').disabled = redoStack.length === 0;
}

function updateReadouts() {
  const duration = currentBuffer ? currentBuffer.duration : 0;
  document.getElementById('trimmer-duration-badge').textContent = formatTime(duration);
  document.getElementById('val-trim-start').textContent = formatTime(startTime);
  document.getElementById('val-trim-end').textContent = formatTime(endTime);

  const selectedLen = Math.max(0, endTime - startTime);
  document.getElementById('val-trim-selected-len').textContent = formatTime(selectedLen);

  let resultLen = 0;
  if (trimMode === 'ends') {
    resultLen = selectedLen;
  } else {
    resultLen = Math.max(0, duration - selectedLen);
  }
  document.getElementById('val-trim-result-len').textContent = formatTime(resultLen);

  document.getElementById('handle-start-time').textContent = formatTime(startTime);
  document.getElementById('handle-end-time').textContent = formatTime(endTime);
}

function updateHandlePositions() {
  const wrap = document.getElementById('trimmer-wave-wrap');
  if (!wrap || !currentBuffer) return;

  const width = wrap.clientWidth;
  const duration = currentBuffer.duration || 1;

  const startX = (startTime / duration) * width;
  const endX = (endTime / duration) * width;

  const handleStart = document.getElementById('handle-start');
  const handleEnd = document.getElementById('handle-end');
  const highlight = document.getElementById('trimmer-range-hl');

  handleStart.style.left = `${startX}px`;
  handleEnd.style.left = `${endX}px`;

  highlight.style.left = `${startX}px`;
  highlight.style.width = `${Math.max(0, endX - startX)}px`;
}

function drawTrimmerWaveform() {
  const canvas = document.getElementById('trimmer-canvas');
  if (!canvas || !currentBuffer) return;

  const rect = canvas.getBoundingClientRect();
  const dpr = window.devicePixelRatio || 1;
  canvas.width = rect.width * dpr;
  canvas.height = rect.height * dpr;

  const ctx = canvas.getContext('2d');
  ctx.scale(dpr, dpr);
  ctx.clearRect(0, 0, rect.width, rect.height);

  const channelData = currentBuffer.getChannelData(0);
  const w = rect.width;
  const h = rect.height;
  const midY = h / 2;

  const barCount = Math.floor(w / 3.5);
  const step = Math.floor(channelData.length / barCount);
  const barWidth = 2.2;
  const gap = w / barCount;

  // Modern gradient wave on dark studio canvas
  const gradient = ctx.createLinearGradient(0, 0, 0, h);
  gradient.addColorStop(0, '#C4B5FD');
  gradient.addColorStop(0.5, '#7C3AED');
  gradient.addColorStop(1, '#C4B5FD');

  ctx.fillStyle = gradient;

  for (let i = 0; i < barCount; i++) {
    const startSample = i * step;
    let max = 0;
    for (let j = 0; j < step; j += 4) {
      const val = Math.abs(channelData[startSample + j] || 0);
      if (val > max) max = val;
    }
    const barHeight = Math.max(3, max * (h * 0.88));
    const x = i * gap;
    const y = midY - barHeight / 2;

    ctx.beginPath();
    ctx.roundRect ? ctx.roundRect(x, y, barWidth, barHeight, 1.2) : ctx.rect(x, y, barWidth, barHeight);
    ctx.fill();
  }
}

// =========================================================================
// INTERACTIVE DRAGGING ON WAVEFORM
// =========================================================================

function setupHandleDragging() {
  const wrap = document.getElementById('trimmer-wave-wrap');
  const handleStart = document.getElementById('handle-start');
  const handleEnd = document.getElementById('handle-end');

  let activeDrag = null; // 'start' | 'end' | 'middle'

  const onPointerDown = (type) => (e) => {
    e.preventDefault();
    e.stopPropagation();
    activeDrag = type;
    document.addEventListener('pointermove', onPointerMove);
    document.addEventListener('pointerup', onPointerUp);
  };

  handleStart.addEventListener('pointerdown', onPointerDown('start'));
  handleEnd.addEventListener('pointerdown', onPointerDown('end'));

  // Also clicking anywhere on waveform adjusts nearest handle!
  wrap.addEventListener('pointerdown', (e) => {
    if (e.target === handleStart || e.target === handleEnd) return;
    const rect = wrap.getBoundingClientRect();
    const clickX = e.clientX - rect.left;
    const clickTime = Math.max(0, Math.min(currentBuffer.duration, (clickX / rect.width) * currentBuffer.duration));

    // Determine if closer to start or end
    const distToStart = Math.abs(clickTime - startTime);
    const distToEnd = Math.abs(clickTime - endTime);

    if (distToStart < distToEnd) {
      startTime = Math.min(clickTime, endTime - 0.05);
      activeDrag = 'start';
    } else {
      endTime = Math.max(clickTime, startTime + 0.05);
      activeDrag = 'end';
    }

    updateReadouts();
    updateHandlePositions();
    document.addEventListener('pointermove', onPointerMove);
    document.addEventListener('pointerup', onPointerUp);
  });

  const onPointerMove = (e) => {
    if (!activeDrag || !currentBuffer) return;
    const rect = wrap.getBoundingClientRect();
    const x = Math.max(0, Math.min(rect.width, e.clientX - rect.left));
    const time = (x / rect.width) * currentBuffer.duration;

    if (activeDrag === 'start') {
      startTime = Math.max(0, Math.min(time, endTime - 0.05));
    } else if (activeDrag === 'end') {
      endTime = Math.min(currentBuffer.duration, Math.max(time, startTime + 0.05));
    }

    updateReadouts();
    updateHandlePositions();
  };

  const onPointerUp = () => {
    activeDrag = null;
    document.removeEventListener('pointermove', onPointerMove);
    document.removeEventListener('pointerup', onPointerUp);
  };
}

// =========================================================================
// PREVIEW PLAYBACK
// =========================================================================

function playPreview(startSec, endSec) {
  stopPreview();
  if (!currentBuffer) return;

  const ctx = audioEngine.ensureContext();
  previewSource = ctx.createBufferSource();
  previewSource.buffer = currentBuffer;

  previewGain = ctx.createGain();
  previewGain.gain.setValueAtTime(1.0, ctx.currentTime);

  previewSource.connect(previewGain);
  previewGain.connect(audioEngine.masterGain);

  const durationToPlay = Math.max(0.1, endSec - startSec);
  previewSource.start(0, startSec, durationToPlay);
  isPreviewing = true;
  previewStartTime = ctx.currentTime;
  previewOffset = startSec;

  const playhead = document.getElementById('trimmer-playhead');
  playhead.style.display = 'block';

  previewSource.onended = () => {
    stopPreview();
  };

  startPlayheadAnimation(durationToPlay);
}

// Simulate cut middle in audio preview (Play head -> jump over middle cut -> play tail)
function playMiddleCutPreview(cutStartSec, cutEndSec) {
  stopPreview();
  if (!currentBuffer) return;

  // Create temporary spliced buffer for accurate preview
  const spliced = cutMiddleAudioBuffer(audioEngine.ctx, currentBuffer, cutStartSec, cutEndSec);

  const ctx = audioEngine.ensureContext();
  previewSource = ctx.createBufferSource();
  previewSource.buffer = spliced;

  previewGain = ctx.createGain();
  previewGain.gain.setValueAtTime(1.0, ctx.currentTime);

  previewSource.connect(previewGain);
  previewGain.connect(audioEngine.masterGain);

  previewSource.start(0);
  isPreviewing = true;
  previewStartTime = ctx.currentTime;
  previewOffset = 0;

  previewSource.onended = () => {
    stopPreview();
  };
}

function stopPreview() {
  if (previewSource) {
    try {
      previewSource.onended = null;
      previewSource.stop(0);
      previewSource.disconnect();
      previewGain.disconnect();
    } catch (e) {}
    previewSource = null;
  }
  isPreviewing = false;
  if (rafPlayhead) cancelAnimationFrame(rafPlayhead);

  const playhead = document.getElementById('trimmer-playhead');
  if (playhead) playhead.style.display = 'none';
}

function startPlayheadAnimation(totalDuration) {
  const wrap = document.getElementById('trimmer-wave-wrap');
  const playhead = document.getElementById('trimmer-playhead');

  const update = () => {
    if (!isPreviewing || !currentBuffer) {
      if (playhead) playhead.style.display = 'none';
      return;
    }
    const elapsed = audioEngine.ctx.currentTime - previewStartTime;
    const currentAudioTime = previewOffset + elapsed;
    const progress = Math.min(1, currentAudioTime / currentBuffer.duration);

    if (playhead && wrap) {
      playhead.style.display = 'block';
      playhead.style.left = `${progress * wrap.clientWidth}px`;
    }

    if (elapsed < totalDuration) {
      rafPlayhead = requestAnimationFrame(update);
    } else {
      if (playhead) playhead.style.display = 'none';
    }
  };
  rafPlayhead = requestAnimationFrame(update);
}

function cloneAudioBuffer(audioBuffer) {
  const ctx = audioEngine.ensureContext();
  const clone = ctx.createBuffer(audioBuffer.numberOfChannels, audioBuffer.length, audioBuffer.sampleRate);
  for (let c = 0; c < audioBuffer.numberOfChannels; c++) {
    clone.getChannelData(c).set(audioBuffer.getChannelData(c));
  }
  return clone;
}

export function isTrimmerOpen() {
  const modal = document.getElementById('trimmer-modal');
  return modal && modal.style.display !== 'none' && modal.style.display !== '';
}

export function closeTrimmerModal() {
  stopPreview();
  const modal = document.getElementById('trimmer-modal');
  if (modal) modal.style.display = 'none';
}

export function handleTrimmerKeydown(e) {
  if (!isTrimmerOpen()) return false;

  // Escape to close
  if (e.key === 'Escape') {
    e.preventDefault();
    e.stopPropagation();
    closeTrimmerModal();
    return true;
  }

  // Undo (Cmd+Z or Ctrl+Z)
  if ((e.metaKey || e.ctrlKey) && !e.shiftKey && e.key.toLowerCase() === 'z') {
    e.preventDefault();
    e.stopPropagation();
    performUndo();
    return true;
  }

  // Redo (Cmd+Shift+Z or Ctrl+Shift+Z or Cmd+Y / Ctrl+Y)
  if (((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === 'z') ||
      ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'y')) {
    e.preventDefault();
    e.stopPropagation();
    performRedo();
    return true;
  }

  // Space to toggle preview playback
  if (e.code === 'Space') {
    e.preventDefault();
    e.stopPropagation();
    if (isPreviewing) {
      stopPreview();
    } else {
      if (trimMode === 'ends') {
        playPreview(startTime, endTime);
      } else {
        playMiddleCutPreview(startTime, endTime);
      }
    }
    return true;
  }

  // Intercept all other keys to prevent accidentally triggering stage cues
  return true;
}

function formatTime(seconds) {
  if (!seconds || isNaN(seconds) || seconds < 0) seconds = 0;
  const mins = Math.floor(seconds / 60);
  const secs = Math.floor(seconds % 60);
  const ms = Math.floor((seconds % 1) * 10);
  return `${mins.toString().padStart(2, '0')}:${secs.toString().padStart(2, '0')}.${ms}`;
}

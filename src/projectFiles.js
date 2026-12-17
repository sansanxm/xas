// Xiao Audio Stage Project File Manager (.xas)
// Packages Sound Sets with complete audio files & settings.
// Remembers FileSystemFileHandle for silent subsequent saves (Cmd+S).

// Map of Set ID -> FileSystemFileHandle (for File System Access API)
import { blobToBase64, base64ToBlob, audioBufferToWavBlob } from './audioUtils.js';
import { getAudioBlob, saveAudioBlob } from './db.js';
import { audioEngine } from './audioEngine.js';
import { t } from './i18n.js';

// Map of Set ID -> FileSystemFileHandle (for File System Access API)
const fileHandlesMap = new Map();

/**
 * Shows an Apple-style floating toast notification
 */
export function showToast(message, type = 'success') {
  let toast = document.getElementById('stage-toast');
  if (!toast) {
    toast = document.createElement('div');
    toast.id = 'stage-toast';
    toast.className = 'stage-toast';
    document.body.appendChild(toast);
  }

  toast.textContent = message;
  toast.className = `stage-toast visible ${type}`;

  if (toast._timer) clearTimeout(toast._timer);
  toast._timer = setTimeout(() => {
    toast.classList.remove('visible');
  }, 2600);
}

/**
 * Saves a Set to an .xas file.
 * If a fileHandle is already registered for this Set and isSaveAs is false,
 * it writes directly to the existing file silently (no dialogs).
 */
export async function saveSetToXAS(set, userSettings = {}, isSaveAs = false) {
  if (!set) {
    showToast(t('noSetSelected'), 'error');
    return false;
  }

  showToast(t('toastPackagingXas'), 'info');

  try {
    // 1. Collect all sound audio Blobs and convert to Base64
    const soundsData = [];
    for (const sound of set.sounds) {
      let audioBase64 = null;
      try {
        let blob = await getAudioBlob(sound.id);
        if (!blob) {
          // If not in IndexedDB, check if AudioEngine has buffer
          const cached = audioEngine.getCachedAudio(sound.id);
          if (cached && cached.buffer) {
            blob = audioBufferToWavBlob(cached.buffer);
            await saveAudioBlob(sound.id, blob);
          }
        }
        if (blob) {
          audioBase64 = await blobToBase64(blob);
        }
      } catch (err) {
        console.warn(`Could not package audio for ${sound.name}:`, err);
      }

      soundsData.push({
        id: sound.id,
        row: sound.row !== undefined ? sound.row : 0,
        col: sound.col !== undefined ? sound.col : 0,
        name: sound.name,
        hotkey: sound.hotkey || '',
        playMode: sound.playMode || 'solo',
        fadeIn: sound.fadeIn || 0,
        fadeOut: sound.fadeOut !== undefined ? sound.fadeOut : 1.5,
        volume: sound.volume !== undefined ? sound.volume : 1.0,
        loop: !!sound.loop,
        duration: sound.duration || 0,
        peaks: sound.peaks || [],
        color: sound.color || null,
        audioBase64: audioBase64,
        youtubeUrl: sound.youtubeUrl || null,
        eqGains: Array.isArray(sound.eqGains) ? sound.eqGains.slice(0, 8) : [0, 0, 0, 0, 0, 0, 0, 0],
        eqEnabled: sound.eqEnabled !== false
      });
    }

    // 2. Build full .xas payload
    const xasPayload = {
      format: 'XiaoAudioStage',
      fileType: 'XiaoAudioStage_Set',
      version: '1.0',
      exportedAt: new Date().toISOString(),
      userSettings: {
        triggerMode: userSettings.triggerMode || 'double',
        masterVolume: userSettings.masterVolume !== undefined ? userSettings.masterVolume : 1.0,
        currentView: userSettings.currentView || 'grid'
      },
      set: {
        id: set.id,
        name: set.name,
        color: set.color || '#8B5CF6',
        notes: set.notes || '',
        defaultPlayMode: set.defaultPlayMode || 'solo',
        defaultFadeOut: set.defaultFadeOut !== undefined ? set.defaultFadeOut : 1.5,
        sounds: soundsData
      }
    };

    const jsonString = JSON.stringify(xasPayload, null, 2);
    const cleanFileName = (set.name || 'SoundSet').trim().replace(/[/\\?%*:|"<>]/g, '_') + '.xas';

    // 3. Save via File System Access API if supported
    let handle = fileHandlesMap.get(set.id);

    if (!isSaveAs && handle) {
      // SILENT OVERWRITE: No prompt, writes directly to existing file
      try {
        const writable = await handle.createWritable();
        await writable.write(jsonString);
        await writable.close();
        set.savedFileName = handle.name;
        showToast(t('toastSavedQuick', { name: handle.name }), 'success');
        return true;
      } catch (err) {
        console.warn('Silent save failed, falling back to file picker:', err);
        // If permission lost, fall through to picker
      }
    }

    if (window.showSaveFilePicker) {
      try {
        handle = await window.showSaveFilePicker({
          suggestedName: cleanFileName,
          types: [{
            description: 'Xiao Audio Stage Set (*.xas)',
            accept: { 'application/json': ['.xas'] }
          }]
        });

        const writable = await handle.createWritable();
        await writable.write(jsonString);
        await writable.close();

        // Remember handle for silent subsequent saves!
        fileHandlesMap.set(set.id, handle);
        set.savedFileName = handle.name;

        showToast(t('toastSavedFile', { name: handle.name }), 'success');
        return true;
      } catch (err) {
        if (err.name === 'AbortError') {
          showToast(t('toastSaveCancelled'), 'info');
          return false;
        }
        console.error('File picker save failed:', err);
      }
    }

    // 4. Fallback for browsers without File System Access API
    const blob = new Blob([jsonString], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = cleanFileName;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    URL.revokeObjectURL(url);

    set.savedFileName = cleanFileName;
    showToast(t('toastDownloadedFile', { name: cleanFileName }), 'success');
    return true;
  } catch (error) {
    console.error('Lỗi khi lưu .xas:', error);
    showToast(t('toastErrorSave', { err: error.message }), 'error');
    return false;
  }
}

/**
 * Opens an .xas file and unpacks all sounds into IndexedDB & AudioEngine.
 */
export async function openSetFromXAS(file, handle = null) {
  showToast(t('toastUnpackingXas'), 'info');

  try {
    const text = await file.text();
    const data = JSON.parse(text);

    const isValidFormat = data.fileType === 'XiaoAudioStage_Set' ||
                          data.fileType === 'StageCue_Set' ||
                          data.format === 'XiaoAudioStage' ||
                          data.format === 'StageCue';

    if (!isValidFormat) {
      throw new Error('Định dạng tệp không hợp lệ! Vui lòng chọn tệp .xas chuẩn của Xiao Audio Stage.');
    }

    const importedSet = data.set;
    if (!importedSet || !Array.isArray(importedSet.sounds)) {
      throw new Error('Dữ liệu Set trong tệp .xas bị lỗi hoặc không đầy đủ.');
    }

    // Unpack all sounds: Base64 -> Blob -> IndexedDB -> AudioBuffer
    const unpackedSounds = [];
    for (const snd of importedSet.sounds) {
      if (snd.audioBase64) {
        try {
          const blob = base64ToBlob(snd.audioBase64);
          await saveAudioBlob(snd.id, blob);

          const arrayBuffer = await blob.arrayBuffer();
          const decoded = await audioEngine.loadAudioBuffer(snd.id, arrayBuffer);

          snd.duration = decoded.duration;
          snd.peaks = decoded.peaks;
        } catch (e) {
          console.warn(`Lỗi phục hồi âm thanh ${snd.name}:`, e);
        }
        // Remove Base64 string from memory immediately
        delete snd.audioBase64;
      }
      snd.eqGains = Array.isArray(snd.eqGains)
        ? Array.from({ length: 8 }, (_, i) => Math.max(-12, Math.min(12, Number(snd.eqGains[i]) || 0)))
        : [0, 0, 0, 0, 0, 0, 0, 0];
      snd.eqEnabled = snd.eqEnabled !== false;
      unpackedSounds.push(snd);
    }

    importedSet.sounds = unpackedSounds;
    importedSet.color = importedSet.color || '#8B5CF6';
    importedSet.savedFileName = file.name;

    // Associate file handle for future silent saves if available
    if (handle) {
      fileHandlesMap.set(importedSet.id, handle);
    }

    showToast(t('toastOpenedSet', { name: importedSet.name, count: unpackedSounds.length }), 'success');
    return {
      set: importedSet,
      userSettings: data.userSettings || null
    };
  } catch (error) {
    console.error('Lỗi mở tệp .xas:', error);
    showToast(t('toastErrorOpen', { err: error.message }), 'error');
    return null;
  }
}

/**
 * Triggers native Open File Picker (if available) or file input fallback.
 */
export async function promptOpenXASFile() {
  if (window.showOpenFilePicker) {
    try {
      const [handle] = await window.showOpenFilePicker({
        types: [{
          description: 'Xiao Audio Stage Set (*.xas)',
          accept: { 'application/json': ['.xas'] }
        }],
        multiple: false
      });
      const file = await handle.getFile();
      return await openSetFromXAS(file, handle);
    } catch (err) {
      if (err.name === 'AbortError') return null;
      console.warn('Native open failed, fallback to input:', err);
    }
  }

  // Fallback to hidden file input
  return new Promise((resolve) => {
    const input = document.getElementById('file-input-xas');
    if (!input) {
      resolve(null);
      return;
    }
    input.onchange = async (e) => {
      const file = e.target.files && e.target.files[0];
      if (file) {
        const res = await openSetFromXAS(file, null);
        input.value = '';
        resolve(res);
      } else {
        resolve(null);
      }
    };
    input.click();
  });
}

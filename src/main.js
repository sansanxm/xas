import './style.css';
import { audioEngine } from './audioEngine.js';
import { initDB, saveAudioBlob, getAudioBlob, deleteAudioBlob, saveInstrumentalBlob, getInstrumentalBlob, deleteInstrumentalBlob } from './db.js';
import {
  generateFanfareBlob,
  generateUpbeatBlob,
  generateApplauseBlob,
  generateChimeBlob,
  generateAmbientBlob
} from './synthDemo.js';
import {
  initTrimmer,
  openTrimmer,
  handleTrimmerKeydown,
  isTrimmerOpen
} from './trimmer.js';
import {
  saveSetToXAS,
  openSetFromXAS,
  promptOpenXASFile,
  showToast
} from './projectFiles.js';
import {
  translations,
  setLanguage,
  getLanguage,
  t
} from './i18n.js';

// Physical Keyboard Matrix Rows (Up to 10 sounds per row)
export const ROW_HOTKEYS = [
  // Hàng 1 (Phím số): 10 keys
  ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
  // Hàng 2 (Phím chữ Q->P): 10 keys
  ['Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P'],
  // Hàng 3 (Phím chữ A->L, ;): 10 keys
  ['A', 'S', 'D', 'F', 'G', 'H', 'J', 'K', 'L', ';'],
  // Hàng 4 (Phím chữ Z->M, /): 10 keys
  ['Z', 'X', 'C', 'V', 'B', 'N', 'M', ',', '.', '/']
];

export function getRowMeta(r) {
  const metaList = [
    { name: t('row1Title'), desc: t('row1Desc'), keys: ROW_HOTKEYS[0] },
    { name: t('row2Title'), desc: t('row2Desc'), keys: ROW_HOTKEYS[1] },
    { name: t('row3Title'), desc: t('row3Desc'), keys: ROW_HOTKEYS[2] },
    { name: t('row4Title'), desc: t('row4Desc'), keys: ROW_HOTKEYS[3] }
  ];
  return metaList[r] || metaList[0];
}

export const ROW_META = [
  { name: 'HÀNG 1', desc: 'Phím số 1 → 0', keys: ROW_HOTKEYS[0] },
  { name: 'HÀNG 2', desc: 'Phím chữ Q → P', keys: ROW_HOTKEYS[1] },
  { name: 'HÀNG 3', desc: 'Phím chữ A → L', keys: ROW_HOTKEYS[2] },
  { name: 'HÀNG 4', desc: 'Phím chữ Z → M', keys: ROW_HOTKEYS[3] }
];

// Stage Audio Color Palette Presets
export const COLOR_PRESETS = [
  { id: 'purple', name: 'Tím / Purple', hex: '#8B5CF6', waveLight: '#C4B5FD' },
  { id: 'blue', name: 'Xanh dương / Blue', hex: '#3B82F6', waveLight: '#93C5FD' },
  { id: 'cyan', name: 'Xanh ngọc / Cyan', hex: '#06B6D4', waveLight: '#67E8F9' },
  { id: 'emerald', name: 'Xanh lá / Green', hex: '#10B981', waveLight: '#6EE7B7' },
  { id: 'amber', name: 'Vàng cam / Amber', hex: '#F59E0B', waveLight: '#FCD34D' },
  { id: 'orange', name: 'Cam / Orange', hex: '#F97316', waveLight: '#FDBA74' },
  { id: 'rose', name: 'Đỏ hồng / Rose', hex: '#F43F5E', waveLight: '#FDA4AF' },
  { id: 'red', name: 'Đỏ / Red', hex: '#EF4444', waveLight: '#FCA5A5' },
  { id: 'slate', name: 'Xám chì / Slate', hex: '#64748B', waveLight: '#CBD5E1' }
];

export function getWaveColors(hex) {
  const defaultHex = '#8B5CF6';
  const targetHex = (hex || defaultHex).toLowerCase();
  const match = COLOR_PRESETS.find(p => p.hex.toLowerCase() === targetHex);
  if (match) return { main: match.hex, light: match.waveLight };
  return { main: hex || defaultHex, light: hex || '#C4B5FD' };
}

function renderColorPalette(containerId, currentColor, onColorSelect) {
  const container = document.getElementById(containerId);
  if (!container) return;
  container.innerHTML = '';

  const activeHex = (currentColor || '#8B5CF6').toLowerCase();

  COLOR_PRESETS.forEach(preset => {
    const swatch = document.createElement('div');
    swatch.className = 'color-swatch' + (preset.hex.toLowerCase() === activeHex ? ' active' : '');
    swatch.style.backgroundColor = preset.hex;
    swatch.title = preset.name;
    swatch.addEventListener('click', () => {
      onColorSelect(preset.hex);
    });
    container.appendChild(swatch);
  });

  // Custom Color Input Wrap
  const customWrap = document.createElement('div');
  const isCustom = !COLOR_PRESETS.some(p => p.hex.toLowerCase() === activeHex);
  customWrap.className = 'custom-color-picker-wrap' + (isCustom ? ' active' : '');
  customWrap.title = t('customColorPickerTitle');

  const colorInput = document.createElement('input');
  colorInput.type = 'color';
  colorInput.value = currentColor || '#8B5CF6';
  colorInput.addEventListener('change', (e) => {
    onColorSelect(e.target.value);
  });

  customWrap.appendChild(colorInput);
  container.appendChild(customWrap);
}

const STORAGE_KEY = 'stagecue_data_v5';
const USER_SETTINGS_KEY = 'stagecue_user_settings_v2';

// Application State
const state = {
  sets: [],
  activeSetId: null,
  selectedSoundId: null,
  selectedSoundIds: new Set(),
  currentView: 'grid',       // 'grid' | 'list'
  triggerMode: 'double',     // 'double' (default) | 'single'
  theme: 'light',            // 'light' | 'dark'
  accentColor: 'purple',     // 'purple' | 'blue' | 'green' | 'amber' | 'stealth'
  language: 'vi',            // 'vi' | 'en'
  searchFilter: '',
  audioDeviceId: 'default',
  customVocalDir: '',
  showEQPanel: true
};

// =========================================================================
// PER-TRACK 8-BAND EQ CONSTANTS & HELPERS
// =========================================================================
const EQ_BANDS_FREQ = [60, 150, 400, 1000, 2500, 5000, 10000, 16000];
const EQ_BANDS_LABELS = ['60', '150', '400', '1k', '2.5k', '5k', '10k', '16k'];
const EQ_DEFAULT_GAINS = [0, 0, 0, 0, 0, 0, 0, 0];
const EQ_PRESETS = [
  { id: 'flat', vi: 'Phẳng (Flat)', en: 'Flat', gains: [0, 0, 0, 0, 0, 0, 0, 0] },
  { id: 'live', vi: 'Sân khấu', en: 'Live Stage', gains: [3.5, 2.0, -1.5, 0.0, 2.0, 3.0, 3.5, 2.0] },
  { id: 'bass', vi: 'Tăng Bass', en: 'Bass Boost', gains: [6.5, 4.5, 1.5, 0.0, 0.5, 1.5, 2.0, 1.0] },
  { id: 'vocal', vi: 'Sáng tiếng', en: 'Vocal Bright', gains: [-2.0, -1.0, 0.5, 2.5, 4.0, 4.5, 3.5, 2.0] },
  { id: 'mc', vi: 'MC / Nói', en: 'MC / Speech', gains: [-6.0, -3.0, 1.0, 3.5, 4.5, 3.0, 1.5, -1.0] }
];

function normalizeEQGains(raw) {
  const out = [0, 0, 0, 0, 0, 0, 0, 0];
  if (!Array.isArray(raw)) return out;
  for (let i = 0; i < 8; i++) {
    const v = Number(raw[i]);
    out[i] = Number.isFinite(v) ? Math.max(-12, Math.min(12, v)) : 0;
  }
  return out;
}

function matchingEQPresetId(gains) {
  const norm = normalizeEQGains(gains);
  for (const preset of EQ_PRESETS) {
    if (norm.every((g, i) => Math.abs(g - preset.gains[i]) < 0.15)) {
      return preset.id;
    }
  }
  return 'custom';
}

function hasCustomEQ(sound) {
  if (!sound || sound.eqEnabled === false) return false;
  return normalizeEQGains(sound.eqGains).some(g => Math.abs(g) > 0.05);
}

function updateTrackEQState(soundId, mutator) {
  const set = getActiveSet();
  if (!set) return;
  const sound = set.sounds.find(s => s.id === soundId);
  if (!sound) return;
  if (!Array.isArray(sound.eqGains) || sound.eqGains.length !== 8) {
    sound.eqGains = [...EQ_DEFAULT_GAINS];
  }
  if (sound.eqEnabled === undefined) {
    sound.eqEnabled = true;
  }
  mutator(sound);
  sound.eqGains = normalizeEQGains(sound.eqGains);
  audioEngine.updateTrackEQ(sound.id, sound.eqGains, sound.eqEnabled !== false);
  saveStateToStorage();
}

// Helper to bind DOM events safely at module scope
function safeBind(id, event, handler) {
  const el = document.getElementById(id);
  if (el) el.addEventListener(event, handler);
  return el;
}

// Helper to invoke Tauri commands consistently
async function invokeTauri(cmd, args) {
  if (window.__TAURI__?.core?.invoke) {
    return window.__TAURI__.core.invoke(cmd, args);
  } else if (window.__TAURI_INTERNALS__?.invoke) {
    return window.__TAURI_INTERNALS__.invoke(cmd, args);
  } else {
    try {
      const { invoke } = await import('@tauri-apps/api/core');
      return invoke(cmd, args);
    } catch (e) {
      console.warn('Tauri invoke not available:', cmd, e);
      return null;
    }
  }
}

let cachedDefaultVocalDir = '';
async function getEffectiveVocalDir() {
  if (state.customVocalDir && state.customVocalDir.trim()) {
    return state.customVocalDir.trim();
  }
  if (!cachedDefaultVocalDir) {
    try {
      const def = await invokeTauri('get_default_vocal_dir');
      if (def) cachedDefaultVocalDir = def;
    } catch (e) {
      console.warn('Could not get default vocal dir:', e);
    }
  }
  return cachedDefaultVocalDir || '~/Library/Application Support/com.xiao.audiostage/vocal_separation_cache';
}

// Tracking Drag & Drop & Top Scrubber
let draggedSoundId = null;
let targetRowForAdd = null;
let isScrubbingTop = false;

// License State (Free: max 3 tracks in Row 1; Pro: 40 tracks across 4 rows)
const FREE_MAX_ROW1_TRACKS = 3;
let licenseEval = {
  isActivated: false,
  statusTitle: 'Bản Miễn phí (Tối đa 3 bài ở Hàng 1)',
  statusDetail: 'Dùng miễn phí tối đa 3 bài nhạc ở Hàng 1. Kích hoạt bản quyền để mở khóa đủ 4 hàng phím tắt (40 bài/set).',
  customerName: '',
  planDisplayName: 'Miễn phí',
  expiresDisplay: 'Giới hạn 3 bài (Hàng 1)',
  hardwareId: 'XAS-...',
  errorMessage: '',
  storedKey: ''
};

function isLicensed() {
  return !!licenseEval.isActivated;
}

function isRowLocked(r) {
  return !isLicensed() && r > 0;
}

function isSoundUnlocked(sound, set = getActiveSet()) {
  if (isLicensed()) return true;
  if (!sound || sound.row !== 0 || !set) return false;
  const row0 = set.sounds.filter(s => s.row === 0).sort((a, b) => a.col - b.col);
  const idx = row0.findIndex(s => s.id === sound.id);
  return idx >= 0 && idx < FREE_MAX_ROW1_TRACKS;
}

function showModalOverlay(overlayEl) {
  if (!overlayEl) return;
  overlayEl.style.display = 'flex';
  requestAnimationFrame(() => overlayEl.classList.add('active'));
}

function hideModalOverlay(overlayEl) {
  if (!overlayEl) return;
  overlayEl.classList.remove('active');
  setTimeout(() => {
    if (!overlayEl.classList.contains('active')) {
      overlayEl.style.display = 'none';
    }
  }, 180);
}

function openLicenseModal() {
  updateLicenseModalUI();
  showModalOverlay(document.getElementById('license-modal-overlay'));
  if (!licenseEval.hardwareId || licenseEval.hardwareId === 'XAS-...') {
    refreshLicenseStatus().then(() => updateLicenseModalUI());
  }
}

function updateLicenseSidebarUI() {
  const iconEl = document.getElementById('sidebar-license-icon');
  const labelEl = document.getElementById('sidebar-license-label');
  const badgeEl = document.getElementById('sidebar-license-badge');
  if (isLicensed()) {
    if (iconEl) iconEl.textContent = '🛡️';
    if (labelEl) labelEl.textContent = state.language === 'en' ? 'License: Activated' : 'Bản quyền: Đã kích hoạt';
    if (badgeEl) badgeEl.style.display = 'inline-block';
  } else {
    if (iconEl) iconEl.textContent = '🔒';
    if (labelEl) labelEl.textContent = state.language === 'en' ? 'License: Free (3 tracks)' : 'Bản quyền: Miễn phí (3 bài)';
    if (badgeEl) badgeEl.style.display = 'none';
  }
}

function updateLicenseModalUI(feedback = '', isError = false) {
  const iconEl = document.getElementById('lic-header-icon');
  const titleEl = document.getElementById('lic-status-title');
  const cardEl = document.getElementById('lic-status-card');
  const detailEl = document.getElementById('lic-status-detail');
  const metaEl = document.getElementById('lic-active-meta');
  const hwidEl = document.getElementById('lic-hwid-code');
  const keyInputEl = document.getElementById('license-key-input');
  const fbEl = document.getElementById('lic-feedback-msg');
  const deactBtn = document.getElementById('lic-btn-deactivate');

  if (iconEl) iconEl.textContent = isLicensed() ? '🛡️' : '🔐';
  if (titleEl) {
    titleEl.textContent = licenseEval.statusTitle;
    titleEl.style.color = isLicensed() ? '#10B981' : '#F59E0B';
  }
  if (cardEl) cardEl.classList.toggle('activated', isLicensed());
  if (detailEl) detailEl.textContent = licenseEval.statusDetail || '';
  if (metaEl) {
    if (isLicensed()) {
      metaEl.style.display = 'flex';
      metaEl.innerHTML = `<span>👤 ${escapeHtml(licenseEval.customerName)}</span><span>👑 ${escapeHtml(licenseEval.planDisplayName)}</span><span>⏱ ${escapeHtml(licenseEval.expiresDisplay)}</span>`;
    } else {
      metaEl.style.display = 'none';
    }
  }
  if (hwidEl) hwidEl.textContent = licenseEval.hardwareId || 'XAS-...';
  if (keyInputEl && !keyInputEl.value && licenseEval.storedKey) {
    keyInputEl.value = licenseEval.storedKey;
  }
  if (deactBtn) deactBtn.style.display = isLicensed() ? 'inline-flex' : 'none';
  if (fbEl) {
    const msg = feedback || licenseEval.errorMessage || '';
    const errFlag = feedback ? isError : !!licenseEval.errorMessage;
    fbEl.textContent = msg;
    fbEl.style.color = errFlag ? '#EF4444' : '#10B981';
  }
}

async function refreshLicenseStatus() {
  try {
    const res = await invokeTauri('get_license_status');
    if (res) licenseEval = res;
  } catch (e) {
    console.warn('License status check fallback:', e);
  }
  updateLicenseSidebarUI();
  renderCuesStage();
  renderInspector();
}

// =========================================================================
// IN-APP CENTERED MODAL DIALOGS (REPLACING NATIVE BROWSER ALERT / CONFIRM / PROMPT)
// =========================================================================

let activeDialogResolve = null;

export function openAppDialog({ type = 'alert', title = '', message = '', defaultValue = '', placeholder = '', confirmText = '', cancelText = '', danger = false, icon = 'ℹ️' }) {
  return new Promise((resolve) => {
    activeDialogResolve = resolve;

    const overlay = document.getElementById('app-dialog-overlay');
    const iconEl = document.getElementById('app-dialog-icon');
    const iconWrap = document.getElementById('app-dialog-icon-wrap');
    const titleEl = document.getElementById('app-dialog-title');
    const messageEl = document.getElementById('app-dialog-message');
    const inputWrap = document.getElementById('app-dialog-input-wrap');
    const inputEl = document.getElementById('app-dialog-input');
    const btnCancel = document.getElementById('app-dialog-btn-cancel');
    const btnConfirm = document.getElementById('app-dialog-btn-confirm');

    if (!overlay) return resolve(null);

    if (iconEl) iconEl.textContent = icon;
    if (iconWrap) iconWrap.classList.toggle('danger', !!danger);
    if (titleEl) titleEl.textContent = title;
    if (messageEl) messageEl.textContent = message;

    if (type === 'prompt') {
      if (inputWrap) inputWrap.style.display = 'block';
      if (inputEl) {
        inputEl.value = defaultValue || '';
        inputEl.placeholder = placeholder || '';
      }
    } else {
      if (inputWrap) inputWrap.style.display = 'none';
    }

    if (type === 'alert') {
      if (btnCancel) btnCancel.style.display = 'none';
    } else {
      if (btnCancel) {
        btnCancel.style.display = 'block';
        btnCancel.textContent = cancelText || t('dialogCancel') || 'Hủy';
      }
    }

    if (btnConfirm) {
      btnConfirm.textContent = confirmText || (danger ? (t('dialogDelete') || 'Xóa') : (t('dialogConfirm') || 'Xác nhận'));
      btnConfirm.classList.toggle('danger', !!danger);
    }

    overlay.style.display = 'flex';
    requestAnimationFrame(() => {
      overlay.classList.add('active');
      if (type === 'prompt' && inputEl) {
        inputEl.focus();
        inputEl.select();
      } else if (btnConfirm) {
        btnConfirm.focus();
      }
    });
  });
}

export function closeAppDialog(result) {
  if (activeDialogResolve) {
    const resolveFn = activeDialogResolve;
    activeDialogResolve = null;
    resolveFn(result);
  }
  const overlay = document.getElementById('app-dialog-overlay');
  if (overlay) {
    overlay.classList.remove('active');
    setTimeout(() => {
      overlay.style.display = 'none';
    }, 120);
  }
}

export function showAppConfirm({ title, message, confirmText, cancelText, danger = true, icon = '⚠️' }) {
  return openAppDialog({
    type: 'confirm',
    title: title || (danger ? (state.language === 'en' ? 'Confirm Deletion' : 'Xác nhận xóa') : (state.language === 'en' ? 'Confirmation' : 'Xác nhận')),
    message,
    confirmText,
    cancelText,
    danger,
    icon
  });
}

export function showAppPrompt({ title, message, defaultValue = '', placeholder = '', confirmText, cancelText, icon = '📝' }) {
  return openAppDialog({
    type: 'prompt',
    title,
    message,
    defaultValue,
    placeholder,
    confirmText,
    cancelText,
    danger: false,
    icon
  });
}

export function showAppAlert({ title, message, confirmText = 'OK', type = 'info', icon = 'ℹ️' }) {
  return openAppDialog({
    type: 'alert',
    title: title || (state.language === 'en' ? 'Notification' : 'Thông báo'),
    message,
    confirmText,
    danger: type === 'error',
    icon: type === 'error' ? '❌' : (type === 'success' ? '✅' : icon)
  });
}

window.showAppAlert = showAppAlert;
window.showAppConfirm = showAppConfirm;
window.showAppPrompt = showAppPrompt;

// =========================================================================
// INITIALIZATION & PERSISTENCE
// =========================================================================

async function initApp() {
  try {
    await initDB();
  } catch (e) {
    console.error('initDB error:', e);
  }

  try {
    loadUserSettings();
  } catch (e) {
    console.error('loadUserSettings error:', e);
  }

  try {
    loadStateFromStorage();
  } catch (e) {
    console.error('loadStateFromStorage error:', e);
  }

  try {
    initTrimmer();
  } catch (e) {
    console.error('initTrimmer error:', e);
  }

  if (state.sets.length === 0) {
    try {
      await createDefaultSetWithDemoAudio();
    } catch (e) {
      console.error('createDefaultSet error:', e);
    }
  } else {
    try {
      await loadAudioBuffersForActiveSet();
    } catch (e) {
      console.error('loadAudioBuffers error:', e);
    }
  }

  try {
    setupEventListeners();
  } catch (e) {
    console.error('setupEventListeners error:', e);
  }

  try {
    syncSettingsUI();
  } catch (e) {
    console.error('syncSettingsUI error:', e);
  }

  try {
    renderAll();
  } catch (e) {
    console.error('renderAll error:', e);
  }

  try {
    startRenderLoop();
  } catch (e) {
    console.error('startRenderLoop error:', e);
  }

  // Ensure no text field steals initial launch focus so hotkeys fire immediately
  if (document.activeElement && document.activeElement !== document.body && typeof document.activeElement.blur === 'function') {
    document.activeElement.blur();
  }

  // Silent background check for updates on GitHub (sansanxm/xas)
  setTimeout(() => {
    checkForUpdatesSilently().catch(() => { });
  }, 2500);
}

function loadUserSettings() {
  const json = localStorage.getItem(USER_SETTINGS_KEY);
  if (json) {
    try {
      const parsed = JSON.parse(json);
      if (parsed.triggerMode) state.triggerMode = parsed.triggerMode;
      if (parsed.currentView) state.currentView = parsed.currentView;
      if (parsed.theme) state.theme = parsed.theme;
      if (parsed.accentColor) state.accentColor = parsed.accentColor;
      if (parsed.language) state.language = parsed.language;
      if (parsed.audioDeviceId) {
        state.audioDeviceId = parsed.audioDeviceId;
        audioEngine.setOutputDevice(parsed.audioDeviceId);
      }
      if (parsed.customVocalDir !== undefined) {
        state.customVocalDir = parsed.customVocalDir;
      }
      if (parsed.masterVolume !== undefined) {
        audioEngine.setMasterVolume(parsed.masterVolume);
      }
      if (parsed.showEQPanel !== undefined) {
        state.showEQPanel = !!parsed.showEQPanel;
      }
    } catch (e) {
      console.warn('Failed to load user settings:', e);
    }
  }

  applyTheme(state.theme);
  applyAccentColor(state.accentColor || 'purple');
  applyLanguage(state.language);
}

function saveUserSettings() {
  const currentVol = audioEngine.masterGain ? audioEngine.masterGain.gain.value : 1.0;
  const payload = {
    triggerMode: state.triggerMode,
    currentView: state.currentView,
    theme: state.theme,
    accentColor: state.accentColor || 'purple',
    language: state.language,
    masterVolume: currentVol,
    audioDeviceId: state.audioDeviceId || 'default',
    customVocalDir: state.customVocalDir || '',
    showEQPanel: state.showEQPanel !== false
  };
  localStorage.setItem(USER_SETTINGS_KEY, JSON.stringify(payload));
}

function getUserSettingsPayload() {
  const currentVol = audioEngine.masterGain ? audioEngine.masterGain.gain.value : 1.0;
  return {
    triggerMode: state.triggerMode,
    currentView: state.currentView,
    theme: state.theme,
    accentColor: state.accentColor || 'purple',
    language: state.language,
    masterVolume: currentVol,
    audioDeviceId: state.audioDeviceId || 'default',
    customVocalDir: state.customVocalDir || '',
    showEQPanel: state.showEQPanel !== false
  };
}

export function applyTheme(theme) {
  state.theme = theme;
  if (theme === 'dark') {
    document.body.classList.add('dark-mode');
  } else {
    document.body.classList.remove('dark-mode');
  }

  const themeBtnText = document.getElementById('theme-btn-text');
  const themeIcon = document.getElementById('theme-icon');
  if (themeBtnText) {
    themeBtnText.textContent = theme === 'dark' ? (state.language === 'en' ? 'Light Mode' : 'Chế độ Sáng') : (state.language === 'en' ? 'Dark Mode' : 'Chế độ Tối');
  }
  if (themeIcon) {
    themeIcon.textContent = theme === 'dark' ? '☀' : '🌙';
  }
}

export function applyAccentColor(accent) {
  const validAccents = ['purple', 'blue', 'green', 'amber', 'stealth'];
  const chosen = validAccents.includes(accent) ? accent : 'purple';
  state.accentColor = chosen;

  // Remove existing accent classes
  validAccents.forEach(acc => {
    document.body.classList.remove(`accent-${acc}`);
    const checkEl = document.getElementById(`check-accent-${acc}`);
    if (checkEl) checkEl.style.visibility = (acc === chosen) ? 'visible' : 'hidden';
  });

  // Apply new accent class
  document.body.classList.add(`accent-${chosen}`);
}

export function applyLanguage(lang) {
  state.language = lang;
  setLanguage(lang);

  // 1. Translate all static data-i18n text content
  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const key = el.dataset.i18n;
    const translated = t(key);
    if (translated && translated !== key) {
      el.textContent = translated;
    }
  });

  // 2. Translate all placeholders
  document.querySelectorAll('[data-i18n-placeholder]').forEach((el) => {
    const key = el.dataset.i18nPlaceholder;
    const translated = t(key);
    if (translated && translated !== key) {
      el.placeholder = translated;
    }
  });

  // 3. Language Menubar Item Text
  const langBtnText = document.getElementById('lang-btn-text');
  if (langBtnText) {
    langBtnText.textContent = lang === 'vi' ? 'Ngôn ngữ: Tiếng Việt (VI)' : 'Language: English (EN)';
  }

  // 4. Theme Menubar Item Text
  const themeBtnText = document.getElementById('theme-btn-text');
  if (themeBtnText) {
    themeBtnText.textContent = state.theme === 'dark' ? (lang === 'en' ? 'Light Mode' : 'Chế độ Sáng') : (lang === 'en' ? 'Dark Mode' : 'Chế độ Tối');
  }

  // 5. View Switcher Buttons
  const btnG = document.getElementById('btn-view-grid');
  const btnL = document.getElementById('btn-view-list');
  if (btnG) btnG.textContent = lang === 'en' ? 'Grid' : 'Lưới (Grid)';
  if (btnL) btnL.textContent = lang === 'en' ? 'List' : 'Danh sách (List)';

  // 6. Notes placeholder in Set Inspector
  const notesEl = document.getElementById('insp-set-notes');
  if (notesEl) {
    notesEl.placeholder = lang === 'en'
      ? 'Enter stage cues, MC notes, run-of-show timeline...'
      : 'Nhập ghi chú cho MC, thời điểm bấm nhạc, kịch bản chương trình...';
  }

  // 7. Dynamic Keyboard Shortcuts Legend
  const legendTitle = document.getElementById('legend-title-text');
  if (legendTitle) {
    legendTitle.textContent = lang === 'en' ? 'ROW KEYBOARD SHORTCUTS GUIDE' : 'HƯỚNG DẪN PHÍM TẮT THEO HÀNG';
  }
  const legendUl = document.getElementById('legend-list-ul');
  if (legendUl) {
    if (lang === 'en') {
      legendUl.innerHTML = `
        <li><kbd>1</kbd> .. <kbd>0</kbd> : Row 1 (Up to 10 cues)</li>
        <li><kbd>Q</kbd> .. <kbd>P</kbd> : Row 2 (Up to 10 cues)</li>
        <li><kbd>A</kbd> .. <kbd>L</kbd> : Row 3 (Up to 10 cues)</li>
        <li><kbd>Z</kbd> .. <kbd>M</kbd> : Row 4 (Up to 10 cues)</li>
        <li><kbd>Space</kbd> : Pause / Resume All</li>
        <li><kbd>Esc</kbd> : Stop All (Instant silence)</li>
        <li><kbd>F</kbd> : Fade All (Smooth fade out)</li>
        <li><kbd>⌘S</kbd> : Save .xas project file</li>
        <li><kbd>Tab</kbd> : Switch Grid / List view</li>
      `;
    } else {
      legendUl.innerHTML = `
        <li><kbd>1</kbd> .. <kbd>0</kbd> : Hàng 1 (Tối đa 10 ô)</li>
        <li><kbd>Q</kbd> .. <kbd>P</kbd> : Hàng 2 (Tối đa 10 ô)</li>
        <li><kbd>A</kbd> .. <kbd>L</kbd> : Hàng 3 (Tối đa 10 ô)</li>
        <li><kbd>Z</kbd> .. <kbd>M</kbd> : Hàng 4 (Tối đa 10 ô)</li>
        <li><kbd>Space</kbd> : Tạm dừng / Tiếp tục tất cả</li>
        <li><kbd>Esc</kbd> : Stop All (Cắt âm toàn bộ)</li>
        <li><kbd>F</kbd> : Fade All (Nhỏ dần rồi tắt)</li>
        <li><kbd>⌘S</kbd> : Lưu tệp .xas</li>
        <li><kbd>Tab</kbd> : Đổi dạng Lưới / Danh sách</li>
      `;
    }
  }

  // 8. Re-render dynamic components
  renderAll();
}

function loadStateFromStorage() {
  let json = localStorage.getItem(STORAGE_KEY);
  if (!json) {
    json = localStorage.getItem('stagecue_data_v4');
  }
  if (json) {
    try {
      const parsed = JSON.parse(json);
      state.sets = (parsed.sets || []).map(s => ({
        ...s,
        color: s.color || '#8B5CF6',
        sounds: (s.sounds || []).map(snd => ({
          ...snd,
          color: snd.color || null
        }))
      }));
      state.activeSetId = parsed.activeSetId || (state.sets[0] ? state.sets[0].id : null);
      if (parsed.triggerMode) state.triggerMode = parsed.triggerMode;
    } catch (e) {
      console.error('Failed to parse localStorage data:', e);
    }
  }
}

function saveStateToStorage() {
  const payload = {
    sets: state.sets.map(s => ({
      id: s.id,
      name: s.name,
      color: s.color || '#8B5CF6',
      notes: s.notes,
      savedFileName: s.savedFileName || null,
      defaultPlayMode: s.defaultPlayMode || 'solo',
      defaultFadeOut: s.defaultFadeOut || 1.5,
      sounds: s.sounds.map(snd => ({
        id: snd.id,
        row: snd.row !== undefined ? snd.row : 0,
        col: snd.col !== undefined ? snd.col : 0,
        name: snd.name,
        color: snd.color || null,
        hotkey: snd.hotkey,
        playMode: snd.playMode || 'solo',
        fadeIn: snd.fadeIn || 0,
        fadeOut: snd.fadeOut !== undefined ? snd.fadeOut : 1.5,
        volume: snd.volume !== undefined ? snd.volume : 1.0,
        loop: !!snd.loop,
        duration: snd.duration || 0,
        peaks: snd.peaks || []
      }))
    })),
    activeSetId: state.activeSetId,
    triggerMode: state.triggerMode
  };
  localStorage.setItem(STORAGE_KEY, JSON.stringify(payload));
}

async function loadAudioBuffersForActiveSet() {
  const set = getActiveSet();
  if (!set) return;

  for (const sound of set.sounds) {
    if (!audioEngine.getCachedAudio(sound.id)) {
      try {
        const blob = await getAudioBlob(sound.id);
        if (blob) {
          const arrayBuffer = await blob.arrayBuffer();
          const decoded = await audioEngine.loadAudioBuffer(sound.id, arrayBuffer);
          if (!sound.peaks || sound.peaks.length === 0) {
            sound.peaks = decoded.peaks;
          }
          if (!sound.duration) {
            sound.duration = decoded.duration;
          }
        }
      } catch (err) {
        console.warn(`Could not load audio blob for sound ${sound.name}:`, err);
      }
    }

    // Load instrumental audio buffer if sound has been separated
    if (!audioEngine.getCachedInstrumental(sound.id)) {
      try {
        const instBlob = await getInstrumentalBlob(sound.id);
        if (instBlob) {
          const arrayBuffer = await instBlob.arrayBuffer();
          await audioEngine.loadInstrumentalBuffer(sound.id, arrayBuffer);
          sound.hasInstrumental = true;
        }
      } catch (err) {
        console.warn(`Could not load instrumental blob for ${sound.name}:`, err);
      }
    }
  }
}

// =========================================================================
// DEMO SOUNDS WITH ROWS PLACEMENT
// =========================================================================

async function createDefaultSetWithDemoAudio() {
  const defaultSet = {
    id: 'set_' + Date.now(),
    name: 'CHƯƠNG TRÌNH KHAI MẠC',
    color: '#8B5CF6',
    notes: 'Kịch bản sân khấu:\n08:00 - Chuông báo ổn định hội trường (Phím 1)\n08:05 - Nhạc bước lên sân khấu (Phím 2)\n08:10 - Nhạc giới thiệu đại biểu (Phím 3)\n08:15 - Tiếng vỗ tay hoan nghênh (Phím Q - Hàng 2)\n08:20 - Nhạc nền nhẹ khi diễn văn (Phím W - Hàng 2)',
    defaultPlayMode: 'solo',
    defaultFadeOut: 1.5,
    sounds: []
  };

  state.sets = [defaultSet];
  state.activeSetId = defaultSet.id;

  await addDemoSoundsToSet(defaultSet);
  saveStateToStorage();
}

async function addDemoSoundsToSet(set) {
  // Demonstration across Row 0 (keys 1, 2, 3) and Row 1 (keys Q, W)
  const demoDefinitions = [
    { name: '[1] Chuông báo bắt đầu sự kiện (Chime)', blob: generateChimeBlob(), row: 0, col: 0, mode: 'solo', fadeIn: 0, fadeOut: 1.0, color: '#3B82F6' },
    { name: '[2] Nhạc bước lên sân khấu (Upbeat)', blob: generateUpbeatBlob(), row: 0, col: 1, mode: 'solo', fadeIn: 0.5, fadeOut: 1.5, color: '#10B981' },
    { name: '[3] Nhạc giới thiệu đại biểu (Fanfare)', blob: generateFanfareBlob(), row: 0, col: 2, mode: 'solo', fadeIn: 0, fadeOut: 1.5, color: '#F59E0B' },
    // Placed in Row 1 (Hàng 2: Q, W)
    { name: '[Q] Tiếng vỗ tay hoan nghênh (Applause)', blob: generateApplauseBlob(), row: 1, col: 0, mode: 'overlap', fadeIn: 0, fadeOut: 2.0, color: '#F43F5E' },
    { name: '[W] Nhạc nền êm dịu kịch bản (Soft Ambient)', blob: generateAmbientBlob(), row: 1, col: 1, mode: 'solo', fadeIn: 1.5, fadeOut: 2.5, loop: true, color: '#8B5CF6' }
  ];

  for (const item of demoDefinitions) {
    const soundId = 'sound_' + Math.random().toString(36).substr(2, 9);
    await saveAudioBlob(soundId, item.blob);

    const arrayBuffer = await item.blob.arrayBuffer();
    const decoded = await audioEngine.loadAudioBuffer(soundId, arrayBuffer);

    set.sounds.push({
      id: soundId,
      row: item.row,
      col: item.col,
      name: item.name,
      color: item.color,
      hotkey: ROW_HOTKEYS[item.row][item.col] || '',
      playMode: item.mode,
      fadeIn: item.fadeIn,
      fadeOut: item.fadeOut,
      volume: 1.0,
      loop: !!item.loop,
      duration: decoded.duration,
      peaks: decoded.peaks
    });
  }

  reindexRowHotkeys(set);
}

/**
 * Re-indexes hotkeys for each row:
 * In Row 0: sounds get '1', '2', '3'... up to '0'
 * In Row 1: sounds get 'Q', 'W', 'E'... up to 'P'
 * In Row 2: sounds get 'A', 'S', 'D'... up to 'L'
 * In Row 3: sounds get 'Z', 'X', 'C'... up to 'M'
 */
function reindexRowHotkeys(set) {
  if (!set) return;
  for (let r = 0; r < 4; r++) {
    const rowSounds = set.sounds.filter(s => s.row === r).sort((a, b) => a.col - b.col);
    rowSounds.forEach((sound, idx) => {
      sound.col = idx;
      sound.hotkey = ROW_HOTKEYS[r][idx] || '';
    });
  }
}

function moveSound(soundId, targetRow, targetSoundId = null, position = 'before') {
  const set = getActiveSet();
  if (!set) return;

  const sound = set.sounds.find(s => s.id === soundId);
  if (!sound) return;

  const sourceRow = sound.row;
  const isSameRow = sourceRow === targetRow;

  if (!isLicensed() && targetRow > 0) {
    showToast(
      state.language === 'en'
        ? `Row ${targetRow + 1} is locked in Free version. Activate license to move tracks!`
        : `Hàng ${targetRow + 1} bị khóa ở bản Miễn phí. Vui lòng kích hoạt bản quyền!`,
      'error'
    );
    openLicenseModal();
    return;
  }

  // 1. Get other sounds in target row, sorted by col
  const targetSounds = set.sounds
    .filter(s => s.row === targetRow && s.id !== soundId)
    .sort((a, b) => a.col - b.col);

  const rowLimit = (!isLicensed() && targetRow === 0) ? FREE_MAX_ROW1_TRACKS : 10;

  // Check row capacity limit (max 3 for Free Row 1, max 10 for Pro)
  if (!isSameRow && targetSounds.length >= rowLimit) {
    showToast(
      !isLicensed()
        ? (state.language === 'en'
          ? 'Free version is limited to 3 tracks in Row 1. Activate Pro to unlock!'
          : 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!')
        : (state.language === 'en' ? 'Each row can contain up to 10 tracks.' : 'Mỗi hàng chỉ được chứa tối đa 10 bài hát.'),
      'error'
    );
    if (!isLicensed()) openLicenseModal();
    return;
  }

  // 2. Determine insertion index
  let insertIndex = targetSounds.length;

  if (targetSoundId && typeof targetSoundId === 'string') {
    const targetIdx = targetSounds.findIndex(s => s.id === targetSoundId);
    if (targetIdx !== -1) {
      insertIndex = position === 'after' ? targetIdx + 1 : targetIdx;
    }
  } else if (position === 'start') {
    insertIndex = 0;
  } else if (position === 'end') {
    insertIndex = targetSounds.length;
  } else if (typeof targetSoundId === 'number') {
    insertIndex = targetSoundId;
  }

  if (insertIndex < 0) insertIndex = 0;
  if (insertIndex > targetSounds.length) insertIndex = targetSounds.length;

  // 3. Update row
  sound.row = targetRow;

  // 4. Insert sound at target position
  targetSounds.splice(insertIndex, 0, sound);
  targetSounds.forEach((s, idx) => {
    s.col = idx;
  });

  // 5. If moved from another row, re-index source row cols
  if (!isSameRow) {
    const sourceSounds = set.sounds
      .filter(s => s.row === sourceRow && s.id !== soundId)
      .sort((a, b) => a.col - b.col);
    sourceSounds.forEach((s, idx) => {
      s.col = idx;
    });
  }

  // 6. Recalculate hotkeys, persist and re-render
  reindexRowHotkeys(set);
  saveStateToStorage();
  renderCuesStage();
  renderInspector();
}

function moveSoundToRowAndIndex(soundId, targetRow, targetCol) {
  moveSound(soundId, targetRow, targetCol, 'before');
}


// =========================================================================
// HELPERS
// =========================================================================

function getActiveSet() {
  return state.sets.find(s => s.id === state.activeSetId) || null;
}

function getSelectedSounds() {
  const set = getActiveSet();
  if (!set) return [];
  if (!state.selectedSoundIds || state.selectedSoundIds.size === 0) {
    if (state.selectedSoundId) {
      const s = set.sounds.find(snd => snd.id === state.selectedSoundId);
      return s ? [s] : [];
    }
    return [];
  }
  return set.sounds.filter(snd => state.selectedSoundIds.has(snd.id));
}

function getSelectedSound() {
  const sounds = getSelectedSounds();
  return sounds.length > 0 ? sounds[0] : null;
}

function selectSound(soundId, isMulti = false) {
  if (!state.selectedSoundIds) state.selectedSoundIds = new Set();

  if (isMulti) {
    // If previously there was a single selection stored only in state.selectedSoundId, ensure it's in the set
    if (state.selectedSoundIds.size === 0 && state.selectedSoundId && state.selectedSoundId !== soundId) {
      state.selectedSoundIds.add(state.selectedSoundId);
    }

    if (state.selectedSoundIds.has(soundId)) {
      state.selectedSoundIds.delete(soundId);
      state.selectedSoundId = state.selectedSoundIds.size > 0 ? Array.from(state.selectedSoundIds).pop() : null;
    } else {
      state.selectedSoundIds.add(soundId);
      state.selectedSoundId = soundId;
    }
  } else {
    state.selectedSoundIds.clear();
    if (soundId) {
      state.selectedSoundIds.add(soundId);
      state.selectedSoundId = soundId;
    } else {
      state.selectedSoundId = null;
    }
  }

  highlightSelectedTiles();
  renderInspector();
  renderTopPlayerBar();
  renderTrackEQPanel();
}

function clearSoundSelection() {
  if (state.selectedSoundIds) state.selectedSoundIds.clear();
  state.selectedSoundId = null;
  highlightSelectedTiles();
  renderInspector();
  renderTopPlayerBar();
  renderTrackEQPanel();
}

function highlightSelectedTiles() {
  const setIds = state.selectedSoundIds || new Set();
  document.querySelectorAll('.sound-tile').forEach(t => {
    t.classList.toggle('selected', setIds.has(t.dataset.soundId));
  });
  document.querySelectorAll('.cues-table tbody tr').forEach(tr => {
    tr.classList.toggle('selected', setIds.has(tr.dataset.soundId));
  });
}

function highlightSelectedTile(soundId) {
  highlightSelectedTiles();
}

async function deleteSelectedSounds() {
  const selectedSounds = getSelectedSounds();
  const set = getActiveSet();
  if (!set || selectedSounds.length === 0) return;

  let confirmOk = false;
  if (selectedSounds.length === 1) {
    const sound = selectedSounds[0];
    confirmOk = await showAppConfirm({
      title: state.language === 'en' ? 'Delete Track' : 'Xác nhận xóa bài hát',
      message: t('confirmDeleteSound', { name: sound.name }),
      confirmText: state.language === 'en' ? 'Delete Track' : 'Xóa bài này',
      cancelText: t('dialogCancel') || 'Hủy',
      danger: true,
      icon: '🗑️'
    });
  } else {
    confirmOk = await showAppConfirm({
      title: state.language === 'en' ? 'Delete Multiple Tracks' : 'Xác nhận xóa nhiều bài',
      message: state.language === 'en'
        ? `Are you sure you want to delete ${selectedSounds.length} selected tracks?`
        : `Bạn có chắc chắn muốn xóa ${selectedSounds.length} bài hát đang chọn không?`,
      confirmText: state.language === 'en' ? `Delete ${selectedSounds.length} Tracks` : `Xóa ${selectedSounds.length} bài này`,
      cancelText: t('dialogCancel') || 'Hủy',
      danger: true,
      icon: '🗑️'
    });
  }

  if (confirmOk) {
    for (const sound of selectedSounds) {
      try {
        audioEngine.stop(sound.id, 0);
      } catch (err) {
        console.warn('Error stopping sound before deletion:', err);
      }
      try {
        await deleteAudioBlob(sound.id);
      } catch (err) {
        console.warn('Error deleting audio blob:', err);
      }
      try {
        await deleteInstrumentalBlob(sound.id);
      } catch (err) {
        console.warn('Error deleting instrumental blob:', err);
      }
      try {
        audioEngine.removeCachedAudio(sound.id);
        audioEngine.removeCachedInstrumental(sound.id);
      } catch (err) {
        console.warn('Error removing cached audio:', err);
      }
      set.sounds = set.sounds.filter(s => s.id !== sound.id);
    }
    reindexRowHotkeys(set);
    clearSoundSelection();
    saveStateToStorage();
    renderAll();
  }
}

function formatTime(seconds) {
  if (!seconds || isNaN(seconds) || seconds < 0) seconds = 0;
  const mins = Math.floor(seconds / 60);
  const secs = Math.floor(seconds % 60);
  const ms = Math.floor((seconds % 1) * 10);
  return `${mins.toString().padStart(2, '0')}:${secs.toString().padStart(2, '0')}.${ms}`;
}

function syncSettingsUI() {
  const checkDouble = document.getElementById('check-trigger-double');
  const checkSingle = document.getElementById('check-trigger-single');
  if (checkDouble) checkDouble.textContent = state.triggerMode === 'double' ? '✓' : '';
  if (checkSingle) checkSingle.textContent = state.triggerMode === 'single' ? '✓' : '';

  const masterSlider = document.getElementById('master-volume-slider');
  const masterPercent = document.getElementById('master-volume-percent');
  const currentVol = audioEngine.masterGain ? audioEngine.masterGain.gain.value : 1.0;
  if (masterSlider) masterSlider.value = currentVol;
  if (masterPercent) masterPercent.textContent = Math.round(currentVol * 100) + '%';

  const btnGrid = document.getElementById('btn-view-grid');
  const btnList = document.getElementById('btn-view-list');
  if (btnGrid) btnGrid.classList.toggle('active', state.currentView === 'grid');
  if (btnList) btnList.classList.toggle('active', state.currentView === 'list');
}

// =========================================================================
// RENDERING
// =========================================================================

function renderAll() {
  renderHeader();
  renderSetsList();
  renderCuesStage();
  renderInspector();
  renderTrackEQPanel();
}

function getActiveOrSelectedSound() {
  const set = getActiveSet();
  if (!set || !set.sounds) return null;

  // 1. Check if any sound in active set is currently playing
  const playing = set.sounds.find(s => audioEngine.isPlaying(s.id));
  if (playing) return playing;

  // 2. Check if any sound is paused
  const paused = set.sounds.find(s => audioEngine.isPaused(s.id));
  if (paused) return paused;

  // 3. Check selected sound(s)
  const selected = getSelectedSound();
  if (selected) return selected;

  // 4. Default to first sound
  return set.sounds.length > 0 ? set.sounds[0] : null;
}

function renderTopPlayerBar() {
  const sound = getActiveOrSelectedSound();
  const trackIndicator = document.getElementById('top-track-indicator');
  const trackTitle = document.getElementById('top-track-title');
  const trackBadge = document.getElementById('top-track-badge');
  const btnPlay = document.getElementById('top-btn-play');
  const btnLoop = document.getElementById('top-btn-loop');
  const timeTotal = document.getElementById('top-time-total');
  const timeCurrent = document.getElementById('top-time-current');
  const seekFill = document.getElementById('top-seek-bar-fill');
  const seekThumb = document.getElementById('top-seek-bar-thumb');

  if (!sound) {
    if (trackTitle) trackTitle.textContent = t('topPlayerNoTrack');
    if (trackBadge) trackBadge.style.display = 'none';
    if (trackIndicator) {
      trackIndicator.style.backgroundColor = '#94A3B8';
      trackIndicator.classList.remove('playing');
    }
    if (btnPlay) {
      btnPlay.textContent = '▶';
      btnPlay.classList.remove('active');
    }
    if (btnLoop) btnLoop.classList.remove('active');
    if (timeTotal) timeTotal.textContent = '00:00.0';
    if (timeCurrent && !isScrubbingTop) timeCurrent.textContent = '00:00.0';
    if (seekFill && !isScrubbingTop) seekFill.style.width = '0%';
    if (seekThumb && !isScrubbingTop) seekThumb.style.left = '0%';
    return;
  }

  const isPlaying = audioEngine.isPlaying(sound.id);
  const isPaused = audioEngine.isPaused(sound.id);
  const color = sound.color || '#8B5CF6';

  if (trackTitle) {
    trackTitle.textContent = sound.name;
    trackTitle.title = sound.name;
  }

  if (trackIndicator) {
    trackIndicator.style.backgroundColor = color;
    trackIndicator.classList.toggle('playing', isPlaying);
  }

  if (trackBadge) {
    trackBadge.style.display = 'inline-block';
    trackBadge.textContent = sound.playMode === 'solo' ? 'SOLO' :
      sound.playMode === 'overlap' ? 'OVERLAP' : 'NEXT';
    trackBadge.className = `top-track-badge ${sound.playMode || 'solo'}`;
  }

  if (btnPlay) {
    btnPlay.textContent = isPlaying ? '⏹' : '▶';
    btnPlay.classList.toggle('active', isPlaying);
    btnPlay.title = isPlaying ? t('stopAll') : t('btnPlay');
  }

  if (btnLoop) {
    btnLoop.classList.toggle('active', !!sound.loop);
  }

  const btnPauseAll = document.getElementById('top-btn-pause-all');
  if (btnPauseAll) {
    let anyPaused = false;
    let anyPlaying = false;
    for (const [, p] of audioEngine.activePlays.entries()) {
      if (p.state === 'paused' || p.state === 'pausing') anyPaused = true;
      if (p.state === 'playing') anyPlaying = true;
    }
    btnPauseAll.textContent = (!anyPlaying && anyPaused) ? '▶' : '⏸';
    btnPauseAll.title = (!anyPlaying && anyPaused)
      ? (state.language === 'en' ? 'Resume (Space)' : 'Tiếp tục phát (Space)')
      : (state.language === 'en' ? 'Pause All (Space)' : 'Tạm dừng tất cả (Space)');
  }

  const duration = sound.duration || audioEngine.getSoundDuration(sound.id) || 0;
  if (timeTotal) timeTotal.textContent = formatTime(duration);

  if (!isScrubbingTop) {
    let current = 0;
    if (isPlaying || isPaused) {
      current = audioEngine.getPlaybackTime(sound.id);
    } else {
      current = audioEngine.getPendingOffset(sound.id) || 0;
    }
    if (timeCurrent) timeCurrent.textContent = formatTime(current);
    const percent = duration > 0 ? Math.min(100, Math.max(0, (current / duration) * 100)) : 0;
    if (seekFill) {
      seekFill.style.width = `${percent}%`;
      seekFill.style.background = `linear-gradient(90deg, ${color}, #06B6D4)`;
    }
    if (seekThumb) seekThumb.style.left = `${percent}%`;
  }
}

function getTrackEQTarget() {
  const selected = getSelectedSound();
  if (selected) return { sound: selected, isPlayingFallback: false };
  const set = getActiveSet();
  if (!set || !Array.isArray(set.sounds)) return { sound: null, isPlayingFallback: false };
  const active = set.sounds.find(s => audioEngine.isPlaying(s.id) || audioEngine.isPaused(s.id));
  if (active) return { sound: active, isPlayingFallback: true };
  return { sound: null, isPlayingFallback: false };
}

function buildEQCurveSvgPaths(gains, width = 700, height = 96) {
  const midY = height / 2;
  const pts = gains.map((g, i) => {
    const x = (width * i) / 7;
    const norm = Math.max(-1, Math.min(1, g / 12));
    const y = midY - norm * (height / 2);
    return { x, y };
  });
  let stroke = `M ${pts[0].x.toFixed(1)} ${pts[0].y.toFixed(1)}`;
  for (let i = 1; i < pts.length; i++) {
    const prev = pts[i - 1];
    const curr = pts[i];
    const midX = ((prev.x + curr.x) / 2).toFixed(1);
    stroke += ` C ${midX} ${prev.y.toFixed(1)}, ${midX} ${curr.y.toFixed(1)}, ${curr.x.toFixed(1)} ${curr.y.toFixed(1)}`;
  }
  const fill = `M ${pts[0].x.toFixed(1)} ${midY.toFixed(1)} L ${pts[0].x.toFixed(1)} ${pts[0].y.toFixed(1)} ` +
    stroke.slice(stroke.indexOf('C')) +
    ` L ${pts[pts.length - 1].x.toFixed(1)} ${midY.toFixed(1)} Z`;
  return { stroke, fill };
}

function renderTrackEQPanel() {
  const container = document.getElementById('track-eq-panel');
  if (!container) return;

  const isEn = state.language === 'en';
  const showPanel = state.showEQPanel !== false;
  const { sound, isPlayingFallback } = getTrackEQTarget();
  const gains = sound ? normalizeEQGains(sound.eqGains) : [...EQ_DEFAULT_GAINS];
  const eqEnabled = sound ? (sound.eqEnabled !== false) : true;
  const accent = sound ? (sound.color || '#8B5CF6') : '#8B5CF6';
  const presetId = sound ? matchingEQPresetId(gains) : 'flat';
  const hasChanges = gains.some(g => Math.abs(g) > 0.05);
  const paths = buildEQCurveSvgPaths(gains);

  const trackBadgeHtml = sound
    ? `<span class="eq-track-pill" style="background: ${accent}20; color: var(--text-main);">
         <span class="eq-track-dot" style="background: ${accent};"></span>
         ${escapeHtml(isPlayingFallback ? (isEn ? `Playing: ${sound.name}` : `Đang phát: ${sound.name}`) : sound.name)}
       </span>`
    : `<span class="eq-hint-text">${isEn ? 'Select a track to edit its EQ' : 'Chọn 1 bài nhạc để chỉnh EQ riêng'}</span>`;

  const presetsHtml = (showPanel && sound)
    ? `<div class="eq-controls-right">
         ${EQ_PRESETS.map(p => {
      const active = presetId === p.id;
      const style = active ? `style="background: ${accent}33; color: ${accent};"` : '';
      return `<button class="eq-preset-pill ${active ? 'active' : ''}" data-eq-preset="${p.id}" ${style}>${isEn ? p.en : p.vi}</button>`;
    }).join('')}
         ${presetId === 'custom' ? `<span class="eq-preset-pill active" style="background: ${accent}26; color: ${accent}; cursor: default;">${isEn ? 'Custom' : 'Tuỳ chỉnh'}</span>` : ''}
         <span class="eq-divider"></span>
         <button class="eq-bypass-btn ${eqEnabled ? '' : 'bypassed'}" id="eq-btn-bypass">${eqEnabled ? (isEn ? 'Active' : 'Đang bật') : 'Bypass'}</button>
         <button class="eq-reset-btn" id="eq-btn-reset" title="${isEn ? 'Reset track EQ to Flat (0 dB)' : 'Đưa EQ bài này về Phẳng (0 dB)'}" ${(!hasChanges && eqEnabled) ? 'disabled' : ''}>↺</button>
       </div>`
    : '';

  const fadersHtml = showPanel
    ? `<div class="eq-console-body ${!sound ? 'disabled' : (!eqEnabled ? 'bypassed' : '')}">
         <div class="eq-hardware-chassis">
           <div class="eq-db-scale">
             <span>+12</span>
             <span>+6</span>
             <span class="zero">0 dB</span>
             <span>-6</span>
             <span>-12</span>
           </div>
           <div class="eq-sliders-area" id="eq-sliders-area">
             <svg class="eq-curve-svg" viewBox="0 0 700 96" preserveAspectRatio="none">
               <defs>
                 <linearGradient id="eq-area-grad" x1="0" y1="0" x2="0" y2="1">
                   <stop offset="0%" stop-color="${eqEnabled ? accent : '#94A3B8'}" stop-opacity="0.28" />
                   <stop offset="100%" stop-color="${eqEnabled ? accent : '#94A3B8'}" stop-opacity="0.04" />
                 </linearGradient>
               </defs>
               <line class="eq-grid-line" x1="0" y1="0" x2="700" y2="0" stroke-dasharray="3 4" />
               <line class="eq-grid-line" x1="0" y1="24" x2="700" y2="24" stroke-dasharray="3 4" />
               <line class="eq-grid-line center" x1="0" y1="48" x2="700" y2="48" />
               <line class="eq-grid-line" x1="0" y1="72" x2="700" y2="72" stroke-dasharray="3 4" />
               <line class="eq-grid-line" x1="0" y1="96" x2="700" y2="96" stroke-dasharray="3 4" />
               <path id="eq-curve-fill" d="${paths.fill}" fill="url(#eq-area-grad)" />
               <path id="eq-curve-path" d="${paths.stroke}" fill="none" stroke="${eqEnabled ? accent : '#94A3B8'}" stroke-opacity="0.88" stroke-width="2" stroke-linecap="round" />
             </svg>
             ${EQ_BANDS_FREQ.map((freq, idx) => {
      const g = gains[idx];
      const pctFromTop = 50 - (g / 12) * 42;
      const fillTop = Math.min(50, pctFromTop);
      const fillHeight = Math.abs(pctFromTop - 50);
      const isChanged = Math.abs(g) > 0.05;
      const labelVal = !isChanged ? '0.0' : (g > 0 ? `+${g.toFixed(1)}` : g.toFixed(1));
      const activeCol = eqEnabled ? accent : '#94A3B8';
      const ledStyle = (eqEnabled && isChanged) ? `background: ${accent}; box-shadow: 0 0 6px ${accent};` : '';
      const fillGlow = eqEnabled ? `box-shadow: 0 0 6px ${accent}66;` : '';
      const valStyle = (isChanged && eqEnabled && sound) ? `style="color: ${accent};"` : '';
      return `
                 <div class="eq-fader-col" data-eq-band="${idx}" title="${freq} Hz (Nháy đúp đưa về 0 dB)">
                   <div class="eq-val-label" id="eq-val-${idx}" ${valStyle}>${labelVal}</div>
                   <div class="eq-fader-hit" data-eq-band="${idx}">
                     <div class="eq-fader-ticks">
                       <div class="eq-tick-row"><span></span><span></span></div>
                       <div class="eq-tick-row"><span></span><span></span></div>
                       <div class="eq-tick-row center"><span></span><span></span></div>
                       <div class="eq-tick-row"><span></span><span></span></div>
                       <div class="eq-tick-row"><span></span><span></span></div>
                     </div>
                     <div class="eq-fader-track">
                       <div class="eq-fader-fill" id="eq-fill-${idx}" style="top: ${fillTop}%; height: ${fillHeight}%; background: ${activeCol}; ${fillGlow}"></div>
                       <div class="eq-fader-cap" id="eq-thumb-${idx}" style="top: ${pctFromTop}%;">
                         <span class="eq-cap-groove"></span>
                         <span class="eq-cap-led" id="eq-led-${idx}" style="${ledStyle}"></span>
                         <span class="eq-cap-groove"></span>
                       </div>
                     </div>
                   </div>
                   <div class="eq-freq-label">${EQ_BANDS_LABELS[idx]}Hz</div>
                 </div>`;
    }).join('')}
           </div>
         </div>
       </div>`
    : '';

  container.innerHTML = `
    <div class="eq-header">
      <button class="eq-toggle-btn" id="eq-btn-collapse">
        <span style="color: ${(sound && hasCustomEQ(sound)) ? accent : 'inherit'};">🎚️</span>
        <span>EQ 8-Band</span>
        <span style="font-size: 10px; opacity: 0.65;">${showPanel ? '▼' : '▲'}</span>
      </button>
      ${trackBadgeHtml}
      ${presetsHtml}
    </div>
    ${fadersHtml}
  `;

  const collapseBtn = document.getElementById('eq-btn-collapse');
  if (collapseBtn) {
    collapseBtn.addEventListener('click', () => {
      state.showEQPanel = !(state.showEQPanel !== false);
      saveUserSettings();
      renderTrackEQPanel();
    });
  }

  if (!showPanel || !sound) return;

  container.querySelectorAll('[data-eq-preset]').forEach(btn => {
    btn.addEventListener('click', () => {
      const pid = btn.getAttribute('data-eq-preset');
      const preset = EQ_PRESETS.find(p => p.id === pid);
      if (!preset) return;
      updateTrackEQState(sound.id, (s) => {
        s.eqGains = [...preset.gains];
        s.eqEnabled = true;
      });
      renderTrackEQPanel();
      updateSoundCardEQBadge(sound.id);
    });
  });

  const bypassBtn = document.getElementById('eq-btn-bypass');
  if (bypassBtn) {
    bypassBtn.addEventListener('click', () => {
      updateTrackEQState(sound.id, (s) => {
        s.eqEnabled = !(s.eqEnabled !== false);
      });
      renderTrackEQPanel();
      updateSoundCardEQBadge(sound.id);
    });
  }

  const resetBtn = document.getElementById('eq-btn-reset');
  if (resetBtn) {
    resetBtn.addEventListener('click', () => {
      updateTrackEQState(sound.id, (s) => {
        s.eqGains = [...EQ_DEFAULT_GAINS];
        s.eqEnabled = true;
      });
      renderTrackEQPanel();
      updateSoundCardEQBadge(sound.id);
    });
  }

  container.querySelectorAll('.eq-fader-hit').forEach(hit => {
    const bandIdx = parseInt(hit.getAttribute('data-eq-band'), 10);

    const applyPointerY = (clientY) => {
      const rect = hit.getBoundingClientRect();
      const pad = 8;
      const usable = Math.max(12, rect.height - pad * 2);
      const rel = Math.max(0, Math.min(1, (clientY - rect.top - pad) / usable));
      const rawDb = (0.5 - rel) * 24;
      const stepped = Math.round(rawDb * 2) / 2;
      const snapped = Math.abs(stepped) < 0.25 ? 0 : Math.max(-12, Math.min(12, stepped));

      updateTrackEQState(sound.id, (s) => {
        s.eqGains[bandIdx] = snapped;
        if (s.eqEnabled === false) s.eqEnabled = true;
      });

      const pctFromTop = 50 - (snapped / 12) * 42;
      const fillTop = Math.min(50, pctFromTop);
      const fillHeight = Math.abs(pctFromTop - 50);
      const isChanged = Math.abs(snapped) > 0.05;
      const valEl = document.getElementById(`eq-val-${bandIdx}`);
      const fillEl = document.getElementById(`eq-fill-${bandIdx}`);
      const thumbEl = document.getElementById(`eq-thumb-${bandIdx}`);
      const ledEl = document.getElementById(`eq-led-${bandIdx}`);
      if (valEl) {
        valEl.textContent = !isChanged ? '0.0' : (snapped > 0 ? `+${snapped.toFixed(1)}` : snapped.toFixed(1));
        valEl.style.color = isChanged ? accent : '';
      }
      if (fillEl) {
        fillEl.style.top = `${fillTop}%`;
        fillEl.style.height = `${fillHeight}%`;
      }
      if (thumbEl) {
        thumbEl.style.top = `${pctFromTop}%`;
      }
      if (ledEl) {
        ledEl.style.background = isChanged ? accent : '';
        ledEl.style.boxShadow = isChanged ? `0 0 6px ${accent}` : '';
      }
      const nextPaths = buildEQCurveSvgPaths(sound.eqGains);
      const curveEl = document.getElementById('eq-curve-path');
      const fillCurveEl = document.getElementById('eq-curve-fill');
      if (curveEl) curveEl.setAttribute('d', nextPaths.stroke);
      if (fillCurveEl) fillCurveEl.setAttribute('d', nextPaths.fill);
    };

    hit.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      hit.setPointerCapture(e.pointerId);
      applyPointerY(e.clientY);

      const onMove = (mv) => applyPointerY(mv.clientY);
      const onUp = () => {
        hit.removeEventListener('pointermove', onMove);
        hit.removeEventListener('pointerup', onUp);
        hit.removeEventListener('pointercancel', onUp);
        renderTrackEQPanel();
        updateSoundCardEQBadge(sound.id);
      };
      hit.addEventListener('pointermove', onMove);
      hit.addEventListener('pointerup', onUp);
      hit.addEventListener('pointercancel', onUp);
    });

    hit.addEventListener('dblclick', () => {
      updateTrackEQState(sound.id, (s) => {
        s.eqGains[bandIdx] = 0;
      });
      renderTrackEQPanel();
      updateSoundCardEQBadge(sound.id);
    });
  });
}

function updateSoundCardEQBadge(soundId) {
  const set = getActiveSet();
  if (!set) return;
  const sound = set.sounds.find(s => s.id === soundId);
  if (!sound) return;
  const showEq = hasCustomEQ(sound);
  const tileMeta = document.querySelector(`.sound-tile[data-sound-id="${soundId}"] .tile-top-meta > div`);
  if (tileMeta) {
    let badge = tileMeta.querySelector('.tile-eq-badge');
    if (showEq && !badge) {
      badge = document.createElement('span');
      badge.className = 'tile-eq-badge';
      badge.textContent = 'EQ';
      badge.style.color = sound.color || '#8B5CF6';
      tileMeta.prepend(badge);
    } else if (!showEq && badge) {
      badge.remove();
    }
  }
  const rowCell = document.querySelector(`#row-${soundId} td:nth-child(3)`);
  if (rowCell) {
    let rowBadge = rowCell.querySelector('.tile-eq-badge');
    if (showEq && !rowBadge) {
      rowBadge = document.createElement('span');
      rowBadge.className = 'tile-eq-badge';
      rowBadge.style.marginLeft = '6px';
      rowBadge.style.verticalAlign = 'middle';
      rowBadge.textContent = 'EQ';
      rowCell.appendChild(rowBadge);
    } else if (!showEq && rowBadge) {
      rowBadge.remove();
    }
  }
}

function renderHeader() {
  const set = getActiveSet();
  const label = document.getElementById('current-set-label');
  const dot = document.getElementById('current-set-dot');
  const pill = document.getElementById('current-set-pill');
  const saveBtn = document.getElementById('btn-save-xas');

  if (set) {
    const setColor = set.color || '#8B5CF6';
    if (dot) {
      dot.style.backgroundColor = setColor;
      dot.style.boxShadow = `0 0 10px ${setColor}`;
    }
    if (pill) {
      pill.style.background = `${setColor}18`;
    }
    if (label) {
      label.textContent = set.savedFileName ? `${set.name} [${set.savedFileName}]` : set.name;
    }
    if (saveBtn) {
      if (set.savedFileName) {
        saveBtn.title = state.language === 'en'
          ? `Quick save to file ${set.savedFileName} (Shortcut: ⌘S)`
          : `Lưu nhanh vào tệp ${set.savedFileName} (Phím tắt: ⌘S)`;
      } else {
        saveBtn.title = t('saveXasTitle');
      }
    }
  } else {
    if (label) label.textContent = t('noSetSelected');
    if (dot) dot.style.backgroundColor = '#94A3B8';
    if (pill) pill.style.background = 'rgba(0, 0, 0, 0.05)';
  }

  renderTopPlayerBar();
}

function renderSetsList() {
  const listEl = document.getElementById('sets-list');
  listEl.innerHTML = '';

  const filter = state.searchFilter.toLowerCase();
  const filteredSets = state.sets.filter(s => s.name.toLowerCase().includes(filter));

  filteredSets.forEach((s) => {
    const li = document.createElement('li');
    const isActive = s.id === state.activeSetId;
    const setColor = s.color || '#8B5CF6';
    li.className = 'set-item' + (isActive ? ' active' : '');
    const fileSubtitle = s.savedFileName
      ? `<div style="font-size: 10px; color: var(--text-muted); overflow: hidden; text-overflow: ellipsis;">${escapeHtml(s.savedFileName)}</div>`
      : '';
    li.innerHTML = `
      <span style="display: flex; align-items: center; gap: 6px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; flex: 1;">
        <span class="set-color-dot" style="background-color: ${setColor}; flex-shrink: 0;"></span>
        <span style="display: flex; flex-direction: column; overflow: hidden; text-overflow: ellipsis; min-width: 0;">
          <span class="set-name-text" style="overflow: hidden; text-overflow: ellipsis;">${escapeHtml(s.name)}</span>
          ${fileSubtitle}
        </span>
      </span>
      <span class="set-shortcut-badge">${t('tracksBadge', { n: s.sounds.length })}</span>
    `;

    if (isActive) {
      li.style.borderColor = setColor;
      li.style.boxShadow = `0 0 12px ${setColor}35`;
    } else {
      li.style.borderColor = 'transparent';
      li.style.boxShadow = 'none';
    }

    li.addEventListener('click', async (e) => {
      if (e.target.classList.contains('set-rename-input')) return;
      if (state.activeSetId !== s.id) {
        state.activeSetId = s.id;
        state.selectedSoundId = null;
        state.selectedSoundIds.clear();
        saveStateToStorage();
        await loadAudioBuffersForActiveSet();
        renderAll();
      }
    });

    // Double-click to inline rename Set (matching macOS Native)
    li.addEventListener('dblclick', (e) => {
      e.stopPropagation();
      const nameSpan = li.querySelector('.set-name-text');
      if (!nameSpan) return;
      const input = document.createElement('input');
      input.type = 'text';
      input.className = 'set-rename-input';
      input.value = s.name;
      nameSpan.replaceWith(input);
      input.focus();
      input.select();

      let finished = false;
      const commit = (save) => {
        if (finished) return;
        finished = true;
        const val = input.value.trim();
        if (save && val && val !== s.name) {
          s.name = val;
          saveStateToStorage();
        }
        renderSetsList();
        renderHeader();
        renderInspector();
      };

      input.addEventListener('keydown', (ev) => {
        if (ev.key === 'Enter') {
          ev.preventDefault();
          commit(true);
        } else if (ev.key === 'Escape') {
          ev.preventDefault();
          commit(false);
        }
      });
      input.addEventListener('blur', () => commit(true));
    });

    listEl.appendChild(li);
  });
}

function renderCuesStage() {
  const set = getActiveSet();
  const gridView = document.getElementById('grid-view');
  const listView = document.getElementById('list-view');

  if (state.currentView === 'grid') {
    gridView.style.display = 'flex';
    listView.style.display = 'none';
    renderDynamicRowsView(set);
  } else {
    gridView.style.display = 'none';
    listView.style.display = 'block';
    renderListView(set);
  }
}

/**
 * DYNAMIC EXPANDING ROWS VIEW
 * Each of the 4 rows spans 100% width.
 * Tiles inside each row flex (flex: 1 1 0) to equally fill the window!
 */
function renderDynamicRowsView(set) {
  const container = document.getElementById('grid-view');
  container.innerHTML = '';
  if (!set) return;

  for (let r = 0; r < 4; r++) {
    const meta = getRowMeta(r);
    const rowSounds = set.sounds.filter(s => s.row === r).sort((a, b) => a.col - b.col);
    const rowLocked = isRowLocked(r);

    const rowCard = document.createElement('div');
    rowCard.className = 'stage-row-card' + (rowLocked ? ' row-locked' : '');
    rowCard.dataset.row = r;

    const countLabel = (!isLicensed() && r === 0)
      ? `${rowSounds.length} / ${FREE_MAX_ROW1_TRACKS} Miễn phí`
      : t('tracksBadge', { n: `${rowSounds.length} / 10` });
    const rowAtFreeCap = !isLicensed() && r === 0 && rowSounds.length >= FREE_MAX_ROW1_TRACKS;
    const addLabel = rowLocked
      ? (state.language === 'en' ? `🔒 Unlock ${meta.name}` : `🔒 Mở khóa ${meta.name}`)
      : (rowAtFreeCap
        ? (state.language === 'en' ? '🔒 Unlock more slots' : '🔒 Mở khóa thêm ô')
        : `${t('addTrackBtn')} (${meta.name})`);

    const lockBadgeHtml = rowLocked
      ? `<span class="stage-row-locked-badge">${state.language === 'en' ? '🔒 Locked • Pro' : '🔒 Đã khóa • Bản Pro'}</span>`
      : '';

    // Row Header
    const rowHeader = document.createElement('div');
    rowHeader.className = 'stage-row-header';
    rowHeader.innerHTML = `
      <div class="stage-row-title-wrap">
        <span class="stage-row-title">${meta.name}</span>
        <span class="stage-row-key-hint">${meta.desc}</span>
        <span class="stage-row-count">${countLabel}</span>
        ${lockBadgeHtml}
      </div>
      <div class="stage-row-actions">
        ${!rowLocked ? `<button class="stage-row-yt-btn" data-row="${r}" title="Nhúng link YouTube">▶ YouTube</button>` : ''}
        <button class="stage-row-add-btn" data-row="${r}">${addLabel}</button>
      </div>
    `;

    // Row Track (Flex container: tiles stretch to fill the full window width)
    const rowTrack = document.createElement('div');
    rowTrack.className = 'stage-row-track';
    rowTrack.dataset.row = r;

    if (rowSounds.length === 0) {
      // Empty Row Drop Zone
      const emptyZone = document.createElement('div');
      emptyZone.className = 'stage-row-empty-dropzone' + (rowLocked ? ' locked-row' : '');
      emptyZone.dataset.row = r;
      const emptyLabel = rowLocked
        ? (state.language === 'en'
          ? `${meta.name} is locked in Free plan (3 tracks max in Row 1) — Click to activate Pro`
          : `${meta.name} bị khóa ở bản Miễn phí (chỉ dùng 3 bài Hàng 1) — Nhấn để kích hoạt Pro`)
        : (state.language === 'en'
          ? `Drag & drop audio files into ${meta.name} (${meta.desc})`
          : `Kéo thả nhạc vào ${meta.name} (${meta.desc})`);
      emptyZone.innerHTML = `
        <span class="dropzone-plus">${rowLocked ? '🔒' : '+'}</span>
        <span class="dropzone-label">${emptyLabel}</span>
      `;

      emptyZone.addEventListener('click', () => {
        if (isRowLocked(r)) {
          openLicenseModal();
          return;
        }
        if (!isLicensed() && r === 0 && rowSounds.length >= FREE_MAX_ROW1_TRACKS) {
          openLicenseModal();
          return;
        }
        targetRowForAdd = r;
        document.getElementById('file-input-audio').click();
      });

      emptyZone.addEventListener('dragover', (e) => {
        if (!draggedSoundId && !e.dataTransfer.types.includes('Files')) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        emptyZone.classList.add('drag-over');
      });

      emptyZone.addEventListener('dragleave', () => {
        emptyZone.classList.remove('drag-over');
      });

      emptyZone.addEventListener('drop', (e) => {
        emptyZone.classList.remove('drag-over');
        if (draggedSoundId) {
          e.preventDefault();
          e.stopPropagation();
          moveSound(draggedSoundId, r, null, 'start');
        }
      });

      rowTrack.appendChild(emptyZone);
    } else {
      // Row Track drop listener: permits dropping into the row or to the right of tiles
      rowTrack.addEventListener('dragover', (e) => {
        if (!draggedSoundId) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        rowCard.classList.add('drag-over-row');
      });

      rowTrack.addEventListener('dragleave', (e) => {
        if (!rowTrack.contains(e.relatedTarget)) {
          rowCard.classList.remove('drag-over-row');
        }
      });

      rowTrack.addEventListener('drop', (e) => {
        rowCard.classList.remove('drag-over-row');
        if (!draggedSoundId) return;
        if (e.target === rowTrack) {
          e.preventDefault();
          e.stopPropagation();
          moveSound(draggedSoundId, r, null, 'end');
        }
      });

      // Render Sound Tiles in this row
      rowSounds.forEach((sound, colIdx) => {
        const soundColor = sound.color || '#8B5CF6';
        const isPlaying = audioEngine.isPlaying(sound.id);
        const isPaused = audioEngine.isPaused(sound.id);
        const isSelected = state.selectedSoundIds ? state.selectedSoundIds.has(sound.id) : (state.selectedSoundId === sound.id);
        const unlocked = isSoundUnlocked(sound, set);

        const tile = document.createElement('div');
        tile.className = 'sound-tile' +
          (isSelected ? ' selected' : '') +
          (isPlaying ? ' playing' : '') +
          (isPaused ? ' paused' : '') +
          (!unlocked ? ' tile-locked' : '');
        tile.id = `tile-${sound.id}`;
        tile.setAttribute('draggable', unlocked ? 'true' : 'false');
        tile.dataset.soundId = sound.id;
        tile.dataset.row = r;
        tile.dataset.col = colIdx;
        tile.style.setProperty('--tile-custom-color', soundColor);

        const modeLabel = sound.playMode === 'solo' ? 'SOLO' :
          sound.playMode === 'overlap' ? 'OVERLAP' : 'NEXT';
        const modeClass = sound.playMode === 'solo' ? 'solo' : 'overlap';
        const hotkey = ROW_HOTKEYS[r][colIdx] || '';

        const hasInst = !!audioEngine.getCachedInstrumental(sound.id) || !!sound.hasInstrumental;
        const eqBadgeHtml = hasCustomEQ(sound) ? `<span class="tile-eq-badge" style="color: ${soundColor};" title="EQ đã tuỳ chỉnh">EQ</span>` : '';
        const ytBadgeHtml = sound.youtubeUrl ? `<span class="tile-yt-badge" title="${escapeHtml(sound.youtubeUrl)}">YT</span>` : '';
        const karaokeBadgeHtml = hasInst ? `<span class="tile-karaoke-badge ${sound.isKaraoke ? 'active' : ''}" title="${sound.isKaraoke ? 'Đang phát Beat (Karaoke)' : 'Có sẵn Beat AI'}">${sound.isKaraoke ? 'KAO' : 'BEAT'}</span>` : '';

        tile.innerHTML = `
          <div class="tile-top-meta">
            <span class="tile-key-badge">${hotkey}</span>
            <div style="display: flex; align-items: center; gap: 4px;">
              ${eqBadgeHtml}
              ${ytBadgeHtml}
              ${karaokeBadgeHtml}
              <button class="tile-play-btn" data-action="quick-play" title="Phát ngay">${!unlocked ? '🔒' : (isPlaying ? '⏹' : '▶')}</button>
            </div>
          </div>
          <div class="tile-title" title="${escapeHtml(sound.name)}">${escapeHtml(sound.name)}</div>
          <div class="tile-wave-container" id="wave-container-${sound.id}">
            <canvas class="tile-waveform-canvas" id="canvas-${sound.id}"></canvas>
            <div class="tile-wave-progress-overlay" id="overlay-${sound.id}"></div>
            <div class="tile-playhead" id="playhead-${sound.id}"></div>
          </div>
          <div class="tile-footer">
            <span class="tile-mode-pill ${modeClass}">${modeLabel}</span>
            <span class="tile-time" id="time-${sound.id}">${formatTime(sound.duration)}</span>
          </div>
          ${!unlocked ? '<div class="tile-lock-overlay"><span>🔒</span><span>Bản Pro</span></div>' : ''}
        `;

        // Mousedown handler to prevent WebKit from hijacking Command / Ctrl / Shift click into a drag session!
        tile.addEventListener('mousedown', (e) => {
          if (e.target.dataset.action === 'quick-play') return;
          const isMulti = e.metaKey || e.ctrlKey || e.shiftKey;
          if (isMulti) {
            tile.draggable = false;
            tile.setAttribute('draggable', 'false');
            selectSound(sound.id, true);
          } else {
            tile.draggable = true;
            tile.setAttribute('draggable', 'true');
          }
        });

        tile.addEventListener('mouseup', () => {
          tile.draggable = true;
          tile.setAttribute('draggable', 'true');
        });

        // Click to select
        tile.addEventListener('click', (e) => {
          if (e.target.dataset.action === 'quick-play') {
            e.stopPropagation();
            selectSound(sound.id, false);
            toggleSoundPlayback(sound);
            return;
          }

          const isMulti = e.metaKey || e.ctrlKey || e.shiftKey;
          if (!isMulti) {
            selectSound(sound.id, false);
            if (state.triggerMode === 'single') {
              toggleSoundPlayback(sound);
            }
          }
        });

        // Double click to play
        tile.addEventListener('dblclick', (e) => {
          e.preventDefault();
          selectSound(sound.id, false);
          toggleSoundPlayback(sound);
        });

        // Drag & drop tile within or between rows
        tile.addEventListener('dragstart', (e) => {
          draggedSoundId = sound.id;
          e.dataTransfer.effectAllowed = 'move';
          try {
            e.dataTransfer.setData('text/plain', sound.id);
            e.dataTransfer.setData('application/x-stage-sound', sound.id);
          } catch (err) { }
          setTimeout(() => {
            if (draggedSoundId === sound.id) {
              tile.classList.add('dragging');
            }
          }, 0);
        });

        tile.addEventListener('dragend', () => {
          draggedSoundId = null;
          document.querySelectorAll('.sound-tile').forEach(el => {
            el.classList.remove('dragging', 'drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
          });
          document.querySelectorAll('.stage-row-card').forEach(el => {
            el.classList.remove('drag-over-row');
          });
          document.querySelectorAll('.stage-row-empty-dropzone').forEach(el => {
            el.classList.remove('drag-over');
          });
        });

        tile.addEventListener('dragover', (e) => {
          if (!draggedSoundId) return;
          e.preventDefault();
          e.stopPropagation();
          e.dataTransfer.dropEffect = 'move';

          document.querySelectorAll('.sound-tile').forEach(el => {
            if (el !== tile) {
              el.classList.remove('drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
            }
          });

          if (draggedSoundId === sound.id) {
            tile.classList.remove('drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
            return;
          }

          const rect = tile.getBoundingClientRect();
          const mid = rect.left + rect.width / 2;
          const isBefore = e.clientX < mid;
          tile.classList.remove('drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
          if (isBefore) {
            tile.classList.add('drag-over-left', 'yield-right');
          } else {
            tile.classList.add('drag-over-right', 'yield-left');
          }

          // Nhường vị trí cho các thẻ lân cận trong cùng hàng
          const siblings = Array.from(rowTrack.querySelectorAll('.sound-tile'));
          const dragEl = document.getElementById(`tile-${draggedSoundId}`);
          const srcIdx = dragEl && dragEl.parentElement === rowTrack ? siblings.indexOf(dragEl) : -1;
          const tgtIdx = siblings.indexOf(tile);

          if (srcIdx === -1) {
            // Kéo từ hàng khác sang: đẩy các thẻ từ vị trí chèn trở đi sang phải
            const shiftStart = isBefore ? tgtIdx : tgtIdx + 1;
            siblings.forEach((sib, i) => {
              if (i >= shiftStart && sib !== tile) sib.classList.add('yield-right');
            });
          } else if (srcIdx < tgtIdx) {
            const shiftEnd = isBefore ? tgtIdx - 1 : tgtIdx;
            siblings.forEach((sib, i) => {
              if (i > srcIdx && i <= shiftEnd && sib !== tile) sib.classList.add('yield-left');
            });
          } else if (srcIdx > tgtIdx) {
            const shiftStart = isBefore ? tgtIdx : tgtIdx + 1;
            siblings.forEach((sib, i) => {
              if (i >= shiftStart && i < srcIdx && sib !== tile) sib.classList.add('yield-right');
            });
          }
        });

        tile.addEventListener('dragleave', (e) => {
          if (!tile.contains(e.relatedTarget)) {
            tile.classList.remove('drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
          }
        });

        tile.addEventListener('drop', (e) => {
          document.querySelectorAll('.sound-tile').forEach(el => {
            el.classList.remove('drag-over-left', 'drag-over-right', 'yield-left', 'yield-right');
          });
          if (!draggedSoundId || draggedSoundId === sound.id) return;
          e.preventDefault();
          e.stopPropagation();

          const rect = tile.getBoundingClientRect();
          const position = e.clientX >= (rect.left + rect.width / 2) ? 'after' : 'before';

          moveSound(draggedSoundId, r, sound.id, position);
        });

        rowTrack.appendChild(tile);

        requestAnimationFrame(() => {
          drawWaveform(sound.id, sound.peaks, sound.color);
        });
      });

      if (r === 0 && !isLicensed()) {
        const lockedCard = document.createElement('div');
        lockedCard.className = 'stage-slot-locked-card';
        lockedCard.innerHTML = `
          <span style="font-size: 18px;">🔒</span>
          <strong style="font-size: 12px;">${state.language === 'en' ? 'Slots 4–10 Locked' : 'Ô 4–10 bị khóa'}</strong>
          <span style="font-size: 11px; color: var(--text-secondary);">${state.language === 'en' ? 'Activate Pro to unlock' : 'Kích hoạt Pro để mở'}</span>
        `;
        lockedCard.addEventListener('click', () => openLicenseModal());
        rowTrack.appendChild(lockedCard);
      }
    }

    // Row card drop fallback (e.g. dropped on card header or empty row margins)
    rowCard.addEventListener('dragover', (e) => {
      if (!draggedSoundId) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = 'move';
    });

    rowCard.addEventListener('dragleave', (e) => {
      if (!rowCard.contains(e.relatedTarget)) {
        rowCard.classList.remove('drag-over-row');
      }
    });

    rowCard.addEventListener('drop', (e) => {
      rowCard.classList.remove('drag-over-row');
      if (!draggedSoundId) return;
      if (e.target === rowCard || e.target === rowHeader || rowHeader.contains(e.target)) {
        e.preventDefault();
        e.stopPropagation();
        moveSound(draggedSoundId, r, null, 'end');
      }
    });

    // YouTube button handler
    const ytRowBtn = rowHeader.querySelector('.stage-row-yt-btn');
    if (ytRowBtn) {
      ytRowBtn.addEventListener('click', () => openYouTubeModal(r));
    }

    // Add button handler
    rowHeader.querySelector('.stage-row-add-btn').addEventListener('click', () => {
      if (isRowLocked(r)) {
        openLicenseModal();
        return;
      }
      if (!isLicensed() && r === 0 && rowSounds.length >= FREE_MAX_ROW1_TRACKS) {
        showToast(
          state.language === 'en'
            ? 'Free version allows max 3 tracks in Row 1. Activate Pro to unlock!'
            : 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!',
          'error'
        );
        openLicenseModal();
        return;
      }
      targetRowForAdd = r;
      document.getElementById('file-input-audio').click();
    });

    rowCard.appendChild(rowHeader);
    rowCard.appendChild(rowTrack);
    container.appendChild(rowCard);
  }
}

function drawWaveform(soundId, peaks, colorHex = '#8B5CF6') {
  const canvas = document.getElementById(`canvas-${soundId}`);
  if (!canvas) return;

  const rect = canvas.getBoundingClientRect();
  if (rect.width === 0 || rect.height === 0) return;

  const dpr = window.devicePixelRatio || 1;
  canvas.width = rect.width * dpr;
  canvas.height = rect.height * dpr;

  const ctx = canvas.getContext('2d');
  ctx.scale(dpr, dpr);
  ctx.clearRect(0, 0, rect.width, rect.height);

  if (!peaks || peaks.length === 0) {
    ctx.strokeStyle = '#CBD5E1';
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(0, rect.height / 2);
    ctx.lineTo(rect.width, rect.height / 2);
    ctx.stroke();
    return;
  }

  const w = rect.width;
  const h = rect.height;
  const midY = h / 2;
  const barCount = Math.min(peaks.length, Math.floor(w / 3));
  const step = peaks.length / barCount;
  const gap = w / barCount;
  const barWidth = Math.max(1.5, gap * 0.72);

  const colors = getWaveColors(colorHex);
  const gradient = ctx.createLinearGradient(0, 0, 0, h);
  gradient.addColorStop(0, colors.light);
  gradient.addColorStop(0.5, colors.main);
  gradient.addColorStop(1, colors.light);

  ctx.fillStyle = gradient;

  for (let i = 0; i < barCount; i++) {
    const peakIdx = Math.floor(i * step);
    const amp = peaks[peakIdx] || 0.05;
    const barHeight = Math.max(3, amp * (h * 0.84));
    const x = i * gap;
    const y = midY - barHeight / 2;

    ctx.beginPath();
    ctx.roundRect ? ctx.roundRect(x, y, barWidth, barHeight, 1.5) : ctx.rect(x, y, barWidth, barHeight);
    ctx.fill();
  }
}

function renderListView(set) {
  const tbody = document.getElementById('list-table-body');
  tbody.innerHTML = '';
  if (!set) return;

  // Sort by row then col
  const sorted = [...set.sounds].sort((a, b) => {
    if (a.row !== b.row) return a.row - b.row;
    return a.col - b.col;
  });

  sorted.forEach((sound) => {
    const soundColor = sound.color || '#8B5CF6';
    const isPlaying = audioEngine.isPlaying(sound.id);
    const isPaused = audioEngine.isPaused(sound.id);
    const isSelected = state.selectedSoundIds ? state.selectedSoundIds.has(sound.id) : (state.selectedSoundId === sound.id);

    const tr = document.createElement('tr');
    tr.className = (isSelected ? 'selected ' : '') + (isPlaying ? 'playing ' : '');
    tr.id = `row-${sound.id}`;
    tr.dataset.soundId = sound.id;
    tr.style.borderLeft = `4px solid ${soundColor}`;

    const statusClass = isPlaying ? 'playing' : (isPaused ? 'paused' : '');
    const modeDesc = sound.playMode === 'solo' ? t('modeSolo') :
      sound.playMode === 'overlap' ? t('modeOverlap') : t('modeNext');
    const playBtnText = isPlaying ? t('btnStop') : t('btnPlay');
    const trimBtnText = t('btnTrim');

    const eqPill = hasCustomEQ(sound) ? ` <span class="tile-eq-badge" style="margin-left: 6px; vertical-align: middle;">EQ</span>` : '';
    tr.innerHTML = `
      <td><span class="tile-key-badge">${sound.hotkey || '-'}</span></td>
      <td><span class="status-dot ${statusClass}"></span></td>
      <td style="font-weight: 800; font-size: 14px;">
        <span class="set-color-dot" style="background-color: ${soundColor}; display: inline-block; vertical-align: middle; margin-right: 6px;"></span>
        ${escapeHtml(sound.name)}${eqPill}
      </td>
      <td style="font-weight: 600;">${modeDesc}</td>
      <td style="font-family: var(--font-mono); font-weight: 700;">${sound.fadeIn}s / ${sound.fadeOut}s</td>
      <td style="font-family: var(--font-mono); font-weight: 700;">${formatTime(sound.duration)}</td>
      <td>
        <button class="stage-btn" data-action="toggle" style="padding: 4px 10px; font-size: 12px;">
          ${playBtnText}
        </button>
        <button class="stage-btn stage-btn-primary" data-action="trim" style="padding: 4px 9px; font-size: 12px; margin-left: 5px;">
          ${trimBtnText}
        </button>
      </td>
    `;

    tr.addEventListener('click', (e) => {
      if (e.target.dataset.action === 'toggle') {
        selectSound(sound.id, false);
        toggleSoundPlayback(sound);
        return;
      }
      if (e.target.dataset.action === 'trim') {
        selectSound(sound.id, false);
        openTrimmer(sound, (updatedSound) => {
          saveStateToStorage();
          renderCuesStage();
          renderInspector();
          showToast(t('toastTrimSuccess', { name: updatedSound.name }), 'success');
        });
        return;
      }
      const isMulti = e.metaKey || e.ctrlKey || e.shiftKey;
      selectSound(sound.id, isMulti);
    });

    tr.addEventListener('dblclick', () => {
      selectSound(sound.id, false);
      toggleSoundPlayback(sound);
    });

    tbody.appendChild(tr);
  });
}

function renderInspector() {
  const soundInspector = document.getElementById('sound-inspector');
  const batchInspector = document.getElementById('batch-inspector');
  const setInspector = document.getElementById('set-inspector');
  const selectedSounds = getSelectedSounds();
  const set = getActiveSet();

  if (selectedSounds.length > 1) {
    if (soundInspector) soundInspector.style.display = 'none';
    if (setInspector) setInspector.style.display = 'none';
    if (batchInspector) {
      batchInspector.style.display = 'flex';
      const count = selectedSounds.length;
      const countBadge = state.language === 'en' ? `${count} tracks` : `${count} bài`;
      const titleText = state.language === 'en' ? `Batch Customization` : `Tùy chỉnh nhiều bài`;
      const deleteText = state.language === 'en' ? `🗑️ Delete ${count} Selected Tracks (Delete key)` : `🗑️ Xóa ${count} bài đã chọn (Phím Delete)`;

      document.getElementById('batch-inspector-title').textContent = titleText;
      document.getElementById('batch-sound-count-badge').textContent = countBadge;
      const batchDeleteBtn = document.getElementById('batch-btn-delete');
      if (batchDeleteBtn) batchDeleteBtn.textContent = deleteText;

      // Render Batch Sound Color Palette
      renderColorPalette('batch-sound-colors', selectedSounds[0]?.color || '#8B5CF6', (newColor) => {
        selectedSounds.forEach(s => s.color = newColor);
        saveStateToStorage();
        renderCuesStage();
        renderInspector();
      });

      // Synchronize common values if identical
      const firstRow = selectedSounds[0].row;
      const allSameRow = selectedSounds.every(s => s.row === firstRow);
      document.getElementById('batch-sound-row').value = allSameRow ? String(firstRow) : '';

      const firstMode = selectedSounds[0].playMode;
      const allSameMode = selectedSounds.every(s => s.playMode === firstMode);
      document.getElementById('batch-sound-mode').value = allSameMode ? firstMode : '';

      const firstFadeOut = selectedSounds[0].fadeOut !== undefined ? selectedSounds[0].fadeOut : 1.5;
      document.getElementById('batch-sound-fadeout').value = firstFadeOut;
      document.getElementById('batch-fadeout-val').textContent = firstFadeOut.toFixed(1) + 's';

      const firstVolume = selectedSounds[0].volume !== undefined ? selectedSounds[0].volume : 1.0;
      document.getElementById('batch-sound-volume').value = firstVolume;
      document.getElementById('batch-volume-val').textContent = Math.round(firstVolume * 100) + '%';
    }
  } else if (selectedSounds.length === 1) {
    const sound = selectedSounds[0];
    if (batchInspector) batchInspector.style.display = 'none';
    if (setInspector) setInspector.style.display = 'none';
    if (soundInspector) soundInspector.style.display = 'flex';

    const keyLabel = state.language === 'en' ? `Key ${sound.hotkey}` : `Phím ${sound.hotkey}`;
    const unassignedLabel = state.language === 'en' ? 'Unassigned' : 'Chưa gán';
    document.getElementById('insp-sound-key-badge').textContent = sound.hotkey ? keyLabel : unassignedLabel;
    document.getElementById('insp-sound-name').value = sound.name;
    const inspRowEl = document.getElementById('insp-sound-row');
    inspRowEl.value = sound.row !== undefined ? String(sound.row) : '0';
    Array.from(inspRowEl.options).forEach((opt) => {
      const rVal = parseInt(opt.value, 10);
      const locked = !isLicensed() && rVal > 0;
      const baseText = opt.textContent.replace(' 🔒', '');
      opt.textContent = locked ? `${baseText} 🔒` : baseText;
    });
    document.getElementById('insp-sound-mode').value = sound.playMode || 'solo';

    // Render Sound Color Palette
    renderColorPalette('insp-sound-colors', sound.color || '#8B5CF6', (newColor) => {
      sound.color = newColor;
      saveStateToStorage();
      renderCuesStage();
      renderInspector();
    });

    document.getElementById('insp-sound-fadein').value = sound.fadeIn || 0;
    document.getElementById('insp-fadein-val').textContent = (sound.fadeIn || 0).toFixed(1) + 's';

    document.getElementById('insp-sound-fadeout').value = sound.fadeOut !== undefined ? sound.fadeOut : 1.5;
    document.getElementById('insp-fadeout-val').textContent = (sound.fadeOut !== undefined ? sound.fadeOut : 1.5).toFixed(1) + 's';

    document.getElementById('insp-sound-volume').value = sound.volume !== undefined ? sound.volume : 1.0;
    document.getElementById('insp-volume-val').textContent = Math.round((sound.volume !== undefined ? sound.volume : 1.0) * 100) + '%';

    document.getElementById('insp-sound-loop').checked = !!sound.loop;

    // Render Karaoke AI status & switch
    const hasInst = !!audioEngine.getCachedInstrumental(sound.id) || !!sound.hasInstrumental;
    const karaokeToggle = document.getElementById('insp-sound-karaoke');
    const karaokeToggleWrap = document.getElementById('karaoke-toggle-wrap');
    const karaokeSepBtn = document.getElementById('btn-separate-vocals');
    const karaokeDot = document.getElementById('karaoke-dot');
    const karaokeStatusText = document.getElementById('karaoke-status-text');

    if (karaokeToggle) {
      karaokeToggle.checked = !!sound.isKaraoke;
      karaokeToggle.disabled = !hasInst;
    }
    if (karaokeToggleWrap) {
      karaokeToggleWrap.style.opacity = hasInst ? '1' : '0.5';
    }
    if (karaokeDot) {
      karaokeDot.className = 'karaoke-dot' + (sound.isSeparating ? ' processing' : (hasInst ? ' ready' : ''));
    }
    if (karaokeStatusText) {
      karaokeStatusText.textContent = sound.isSeparating
        ? t('inspKaraokeProcessing')
        : (hasInst ? t('inspKaraokeReady') : t('inspKaraokeNotSeparated'));
    }
    if (karaokeSepBtn) {
      karaokeSepBtn.disabled = !!sound.isSeparating;
      karaokeSepBtn.textContent = sound.isSeparating
        ? t('inspKaraokeProcessing')
        : (hasInst ? '🔄 ' + (state.language === 'en' ? 'Re-separate Beat AI' : 'Tách lại Beat AI') : t('inspKaraokeSeparateBtn'));
    }

    // Update vocal folder display
    const folderDisplay = document.getElementById('karaoke-folder-display');
    if (folderDisplay) {
      getEffectiveVocalDir().then(dir => {
        if (folderDisplay) folderDisplay.textContent = dir;
      });
    }

    const playBtn = document.getElementById('insp-btn-play');
    if (playBtn) playBtn.textContent = audioEngine.isPlaying(sound.id) ? t('btnStop') : t('btnTestPlay');
  } else if (set) {
    if (soundInspector) soundInspector.style.display = 'none';
    if (batchInspector) batchInspector.style.display = 'none';
    if (setInspector) setInspector.style.display = 'flex';

    document.getElementById('insp-set-name').value = set.name;
    document.getElementById('insp-set-default-mode').value = set.defaultPlayMode || 'solo';
    document.getElementById('insp-set-default-fadeout').value = set.defaultFadeOut || 1.5;
    document.getElementById('insp-set-fadeout-val').textContent = (set.defaultFadeOut || 1.5).toFixed(1) + 's';
    document.getElementById('insp-set-notes').value = set.notes || '';

    // Render Set Color Palette
    renderColorPalette('insp-set-colors', set.color || '#8B5CF6', (newColor) => {
      set.color = newColor;
      saveStateToStorage();
      renderHeader();
      renderSetsList();
      renderInspector();
    });
  }
}

// =========================================================================
// PLAYBACK LOGIC & ACTIONS
// =========================================================================

async function toggleSoundPlayback(sound) {
  const set = getActiveSet();
  if (!isSoundUnlocked(sound, set)) {
    showToast(
      state.language === 'en'
        ? 'This track is locked in Free version (3 tracks max in Row 1). Activate Pro to unlock!'
        : 'Ô nhạc này bị khóa ở bản Miễn phí (chỉ dùng 3 bài Hàng 1). Kích hoạt bản quyền để mở khóa!',
      'error'
    );
    openLicenseModal();
    return;
  }
  if (audioEngine.isPlaying(sound.id) || audioEngine.isFadingOut(sound.id)) {
    audioEngine.stop(sound.id, sound.fadeOut !== undefined ? sound.fadeOut : 1.5);
  } else {
    await audioEngine.play(sound, { setPlayMode: set ? set.defaultPlayMode : 'solo' });
  }
  updateTilePlaybackUI(sound.id);
}

function updateTilePlaybackUI(soundId) {
  const isPlaying = audioEngine.isPlaying(soundId);
  const isPaused = audioEngine.isPaused(soundId);

  const tile = document.getElementById(`tile-${soundId}`);
  if (tile) {
    tile.classList.toggle('playing', isPlaying);
    tile.classList.toggle('paused', isPaused);
    const playhead = document.getElementById(`playhead-${soundId}`);
    if (playhead) playhead.style.display = isPlaying ? 'block' : 'none';
    const playBtn = tile.querySelector('.tile-play-btn');
    if (playBtn) playBtn.textContent = isPlaying ? '⏹' : '▶';
  }

  const row = document.getElementById(`row-${soundId}`);
  if (row) {
    row.classList.toggle('playing', isPlaying);
    const btn = row.querySelector('[data-action="toggle"]');
    if (btn) btn.textContent = isPlaying ? 'Dừng' : 'Phát';
  }

  const sound = getSelectedSound();
  if (sound && sound.id === soundId) {
    const playBtn = document.getElementById('insp-btn-play');
    if (playBtn) playBtn.textContent = isPlaying ? 'Dừng bài' : 'Phát thử';
  }
}

audioEngine.onEnded = (soundId, sound) => {
  updateTilePlaybackUI(soundId);
  renderTopPlayerBar();

  if (sound && sound.playMode === 'next') {
    const set = getActiveSet();
    if (set) {
      const sorted = [...set.sounds].sort((a, b) => {
        if (a.row !== b.row) return a.row - b.row;
        return a.col - b.col;
      });
      const idx = sorted.findIndex(s => s.id === soundId);
      if (idx !== -1 && idx + 1 < sorted.length) {
        toggleSoundPlayback(sorted[idx + 1]);
      }
    }
  }
};

audioEngine.onStateChange = (soundId) => {
  updateTilePlaybackUI(soundId);
  renderTopPlayerBar();
  renderTrackEQPanel();
};

// =========================================================================
// REAL-TIME ANIMATION LOOP (VU METER + PLAYHEAD + TIME + TOP SCRUBBER)
// =========================================================================

function startRenderLoop() {
  const vuLeft = document.getElementById('vu-left');
  const vuRight = document.getElementById('vu-right');
  let lastTickMs = 0;
  let wasIdle = true;

  function loop(nowMs) {
    if (nowMs - lastTickMs < 85) {
      requestAnimationFrame(loop);
      return;
    }
    lastTickMs = nowMs;

    const hasActive = audioEngine.activePlays.size > 0;
    if (!hasActive) {
      if (!wasIdle) {
        wasIdle = true;
        if (vuLeft && vuRight) {
          vuLeft.style.width = '0%';
          vuRight.style.width = '0%';
        }
      }
      requestAnimationFrame(loop);
      return;
    }
    wasIdle = false;

    // 1. Update VU Meters
    const levels = audioEngine.getVULevels();
    if (vuLeft && vuRight) {
      vuLeft.style.width = `${Math.min(100, levels.left * 100)}%`;
      vuRight.style.width = `${Math.min(100, levels.right * 100)}%`;
    }

    // 2. Update active playing tiles
    const set = getActiveSet();
    if (set) {
      for (const sound of set.sounds) {
        const playingNow = audioEngine.isPlaying(sound.id) || audioEngine.isPausing(sound.id);
        const pausedNow = audioEngine.isPaused(sound.id);
        if (playingNow || pausedNow) {
          const current = audioEngine.getPlaybackTime(sound.id);
          const duration = sound.duration || 1;
          const progressPercent = Math.min(100, (current / duration) * 100);

          const overlay = document.getElementById(`overlay-${sound.id}`);
          if (overlay) overlay.style.width = `${progressPercent}%`;

          const playhead = document.getElementById(`playhead-${sound.id}`);
          if (playhead) {
            if (playhead.style.display !== 'block') playhead.style.display = 'block';
            playhead.style.left = `${progressPercent}%`;
          }

          const timeLabel = document.getElementById(`time-${sound.id}`);
          if (timeLabel && playingNow) {
            const remaining = Math.max(0, duration - current);
            const nextText = formatTime(remaining);
            if (timeLabel.textContent !== nextText) timeLabel.textContent = nextText;
          }
        }
      }
    }

    // 3. Update Top Player Bar Scrubber in real-time
    const activeSound = getActiveOrSelectedSound();
    if (activeSound && !isScrubbingTop) {
      const isPlaying = audioEngine.isPlaying(activeSound.id) || audioEngine.isPausing(activeSound.id);
      const isPaused = audioEngine.isPaused(activeSound.id);
      const duration = activeSound.duration || audioEngine.getSoundDuration(activeSound.id) || 1;

      let current = 0;
      if (isPlaying || isPaused) {
        current = audioEngine.getPlaybackTime(activeSound.id);
      } else {
        current = audioEngine.getPendingOffset(activeSound.id) || 0;
      }

      const topCurrent = document.getElementById('top-time-current');
      const nextTopText = formatTime(current);
      if (topCurrent && topCurrent.textContent !== nextTopText) topCurrent.textContent = nextTopText;

      const progressPercent = duration > 0 ? Math.min(100, Math.max(0, (current / duration) * 100)) : 0;
      const seekFill = document.getElementById('top-seek-bar-fill');
      if (seekFill) seekFill.style.width = `${progressPercent}%`;

      const seekThumb = document.getElementById('top-seek-bar-thumb');
      if (seekThumb) seekThumb.style.left = `${progressPercent}%`;
    }

    requestAnimationFrame(loop);
  }

  requestAnimationFrame(loop);
}

// =========================================================================
// EVENT LISTENERS & KEYBOARD MATRIX
// =========================================================================

function setupEventListeners() {
  // Theme Toggle (Dark / Light)
  // =========================================================================
  // APPLICATION MENUBAR INTERACTIONS
  // =========================================================================
  const menubarItems = document.querySelectorAll('.menubar-item');
  menubarItems.forEach(item => {
    const btn = item.querySelector('.menubar-btn');
    if (btn) {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        const isOpen = item.classList.contains('active');
        menubarItems.forEach(i => i.classList.remove('active'));
        if (!isOpen) {
          item.classList.add('active');
        }
      });

      btn.addEventListener('mouseenter', () => {
        const anyOpen = Array.from(menubarItems).some(i => i.classList.contains('active'));
        if (anyOpen) {
          menubarItems.forEach(i => i.classList.remove('active'));
          item.classList.add('active');
        }
      });
    }
  });

  // Close menubar dropdowns on clicking outside or selecting action
  document.addEventListener('click', (e) => {
    if (!e.target.closest('.menubar-item')) {
      menubarItems.forEach(i => i.classList.remove('active'));
    }
  });

  document.querySelectorAll('.menu-action-item').forEach(el => {
    el.addEventListener('click', () => {
      menubarItems.forEach(i => i.classList.remove('active'));
    });
  });

  // Menubar Action Bindings
  safeBind('menu-trigger-double', 'click', () => {
    state.triggerMode = 'double';
    syncSettingsUI();
    saveUserSettings();
    saveStateToStorage();
  });

  safeBind('menu-trigger-single', 'click', () => {
    state.triggerMode = 'single';
    syncSettingsUI();
    saveUserSettings();
    saveStateToStorage();
  });

  safeBind('menu-view-grid-action', 'click', () => {
    state.currentView = 'grid';
    saveUserSettings();
    syncSettingsUI();
    renderCuesStage();
  });

  safeBind('menu-view-list-action', 'click', () => {
    state.currentView = 'list';
    saveUserSettings();
    syncSettingsUI();
    renderCuesStage();
  });

  safeBind('menu-toggle-sets-action', 'click', () => {
    const panel = document.getElementById('sets-panel');
    if (panel) {
      panel.classList.toggle('hidden');
      setTimeout(() => window.dispatchEvent(new Event('resize')), 220);
    }
  });

  safeBind('menu-toggle-inspector-action', 'click', () => {
    const panel = document.getElementById('inspector-panel');
    if (panel) {
      panel.classList.toggle('hidden');
      setTimeout(() => window.dispatchEvent(new Event('resize')), 220);
    }
  });

  safeBind('menu-pause-all-action', 'click', () => {
    audioEngine.pauseAll();
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('menu-stop-all-action', 'click', () => {
    audioEngine.stopAll(0);
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('menu-fade-all-action', 'click', () => {
    audioEngine.fadeAll(2.0);
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('menu-item-add-audio', 'click', () => {
    const set = getActiveSet();
    if (!isLicensed() && set) {
      const r0Count = set.sounds.filter(s => s.row === 0).length;
      if (r0Count >= FREE_MAX_ROW1_TRACKS) {
        showToast(
          state.language === 'en'
            ? 'Free version allows max 3 tracks in Row 1. Activate Pro to unlock!'
            : 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!',
          'error'
        );
        openLicenseModal();
        return;
      }
    }
    targetRowForAdd = !isLicensed() ? 0 : null;
    const fileInputAudio = document.getElementById('file-input-audio');
    if (fileInputAudio) fileInputAudio.click();
  });

  safeBind('menu-item-demo-audio', 'click', async () => {
    const set = getActiveSet();
    if (set) {
      await addDemoSoundsToSet(set);
      saveStateToStorage();
      renderCuesStage();
      renderSetsList();
    }
  });

  // =========================================================================
  // IN-APP CENTERED MODAL DIALOG BUTTON BINDINGS
  // =========================================================================
  const dialogCancelBtn = document.getElementById('app-dialog-btn-cancel');
  if (dialogCancelBtn) {
    dialogCancelBtn.addEventListener('click', () => closeAppDialog(null));
  }

  const dialogConfirmBtn = document.getElementById('app-dialog-btn-confirm');
  if (dialogConfirmBtn) {
    dialogConfirmBtn.addEventListener('click', () => {
      const inputWrap = document.getElementById('app-dialog-input-wrap');
      const inputEl = document.getElementById('app-dialog-input');
      if (inputWrap && inputWrap.style.display !== 'none' && inputEl) {
        closeAppDialog(inputEl.value.trim());
      } else {
        closeAppDialog(true);
      }
    });
  }

  const dialogOverlay = document.getElementById('app-dialog-overlay');
  if (dialogOverlay) {
    dialogOverlay.addEventListener('click', (e) => {
      if (e.target === dialogOverlay) {
        closeAppDialog(null);
      }
    });
  }

  const dialogInput = document.getElementById('app-dialog-input');
  if (dialogInput) {
    dialogInput.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        closeAppDialog(dialogInput.value.trim());
      } else if (e.key === 'Escape') {
        e.preventDefault();
        closeAppDialog(null);
      }
    });
  }

  // Theme Toggle (Dark / Light)
  safeBind('btn-toggle-theme', 'click', () => {
    state.theme = state.theme === 'dark' ? 'light' : 'dark';
    applyTheme(state.theme);
    saveUserSettings();
  });

  // Accent Color Theme Switcher
  document.querySelectorAll('[data-action="set-accent"]').forEach(item => {
    item.addEventListener('click', () => {
      const accent = item.dataset.accent;
      if (accent) {
        applyAccentColor(accent);
        saveUserSettings();
        // Close menu
        document.querySelectorAll('.menubar-item').forEach(m => m.classList.remove('active'));
      }
    });
  });

  // Language Switcher (Vietnamese / English)
  safeBind('btn-toggle-lang', 'click', () => {
    state.language = state.language === 'vi' ? 'en' : 'vi';
    applyLanguage(state.language);
    saveUserSettings();
  });

  // Master Volume
  const masterSlider = document.getElementById('master-volume-slider');
  const masterPercent = document.getElementById('master-volume-percent');
  if (masterSlider) {
    masterSlider.addEventListener('input', (e) => {
      const val = parseFloat(e.target.value);
      audioEngine.setMasterVolume(val);
      if (masterPercent) masterPercent.textContent = Math.round(val * 100) + '%';
      saveUserSettings();
    });
  }

  // Handle window resizing: Re-render waveforms
  window.addEventListener('resize', () => {
    const set = getActiveSet();
    if (set && state.currentView === 'grid') {
      requestAnimationFrame(() => {
        set.sounds.forEach(s => drawWaveform(s.id, s.peaks, s.color));
      });
    }
  });

  // Emergency Live Controls
  safeBind('btn-pause-all', 'click', () => {
    audioEngine.pauseAll();
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('btn-stop-all', 'click', () => {
    audioEngine.stopAll(0);
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('btn-fade-all', 'click', () => {
    audioEngine.fadeAll(2.0);
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  // =========================================================================
  // .XAS PROJECT FILE ACTIONS (SAVE / OPEN / RE-SAVE WITHOUT PROMPTING)
  // =========================================================================
  safeBind('btn-save-xas', 'click', async () => {
    const set = getActiveSet();
    if (!set) return;
    const success = await saveSetToXAS(set, getUserSettingsPayload(), false);
    if (success) {
      saveStateToStorage();
      renderHeader();
    }
  });

  safeBind('btn-save-as-xas', 'click', async () => {
    const set = getActiveSet();
    if (!set) return;
    const success = await saveSetToXAS(set, getUserSettingsPayload(), true);
    if (success) {
      saveStateToStorage();
      renderHeader();
    }
  });

  safeBind('btn-open-xas', 'click', async () => {
    const result = await promptOpenXASFile();
    if (result && result.set) {
      applyOpenedSet(result.set, result.userSettings);
    }
  });

  safeBind('file-input-xas', 'change', async (e) => {
    const file = e.target.files && e.target.files[0];
    if (file) {
      const result = await openSetFromXAS(file, null);
      if (result && result.set) {
        applyOpenedSet(result.set, result.userSettings);
      }
      e.target.value = '';
    }
  });

  // Set Search
  safeBind('search-sets-input', 'input', (e) => {
    state.searchFilter = e.target.value;
    renderSetsList();
  });

  // New Set (Beautiful In-App Centered Prompt)
  safeBind('btn-new-set', 'click', async () => {
    const name = await showAppPrompt({
      title: t('newSetPrompt') || 'Tạo Set sự kiện mới',
      message: state.language === 'en' ? 'Enter a name for your stage event set:' : 'Nhập tên cho Set sự kiện của bạn:',
      defaultValue: t('defaultNewSetName') || 'SET MỚI',
      placeholder: state.language === 'en' ? 'e.g., Opening Gala, Concert...' : 'Ví dụ: Khai mạc, Gala Dinner, Chung kết...',
      confirmText: state.language === 'en' ? '+ Create Set' : '+ Tạo Set',
      icon: '✨'
    });

    if (name && name.trim()) {
      const newSet = {
        id: 'set_' + Date.now(),
        name: name.trim(),
        color: '#8B5CF6',
        notes: '',
        defaultPlayMode: 'solo',
        defaultFadeOut: 1.5,
        sounds: []
      };
      state.sets.push(newSet);
      state.activeSetId = newSet.id;
      state.selectedSoundId = null;
      saveStateToStorage();
      renderAll();
    }
  });

  // Delete Set (Beautiful In-App Centered Confirm & Alert)
  safeBind('btn-delete-set', 'click', async () => {
    if (state.sets.length <= 1) {
      await showAppAlert({
        title: state.language === 'en' ? 'Cannot Delete Set' : 'Không thể xóa Set',
        message: t('deleteSetMinAlert') || 'Phải giữ lại ít nhất một Set sự kiện.',
        type: 'error',
        icon: '⚠️'
      });
      return;
    }
    const set = getActiveSet();
    if (!set) return;

    const ok = await showAppConfirm({
      title: state.language === 'en' ? 'Delete Event Set' : 'Xác nhận xóa Set',
      message: t('deleteSetConfirm', { name: set.name }) || `Bạn có chắc muốn xóa Set "${set.name}" không?`,
      confirmText: state.language === 'en' ? 'Delete Permanently' : 'Xóa vĩnh viễn',
      cancelText: t('dialogCancel') || 'Hủy',
      danger: true,
      icon: '🗑️'
    });

    if (ok) {
      for (const sound of set.sounds) {
        await deleteAudioBlob(sound.id);
        audioEngine.removeCachedAudio(sound.id);
      }
      state.sets = state.sets.filter(s => s.id !== set.id);
      state.activeSetId = state.sets[0].id;
      state.selectedSoundId = null;
      saveStateToStorage();
      await loadAudioBuffersForActiveSet();
      renderAll();
    }
  });

  // View Switcher (Grid / List)
  safeBind('btn-view-grid', 'click', () => {
    state.currentView = 'grid';
    saveUserSettings();
    syncSettingsUI();
    renderCuesStage();
  });

  safeBind('btn-view-list', 'click', () => {
    state.currentView = 'list';
    saveUserSettings();
    syncSettingsUI();
    renderCuesStage();
  });

  // Toggle Panels
  safeBind('btn-toggle-sets', 'click', () => {
    const panel = document.getElementById('sets-panel');
    if (panel) {
      panel.classList.toggle('hidden');
      setTimeout(() => window.dispatchEvent(new Event('resize')), 220);
    }
  });

  safeBind('btn-toggle-inspector', 'click', () => {
    const panel = document.getElementById('inspector-panel');
    if (panel) {
      panel.classList.toggle('hidden');
      setTimeout(() => window.dispatchEvent(new Event('resize')), 220);
    }
  });

  // Add Sound File (Picker)
  const fileInputAudio = document.getElementById('file-input-audio');
  safeBind('btn-add-audio-file', 'click', () => {
    const set = getActiveSet();
    if (!isLicensed() && set) {
      const r0Count = set.sounds.filter(s => s.row === 0).length;
      if (r0Count >= FREE_MAX_ROW1_TRACKS) {
        showToast(
          state.language === 'en'
            ? 'Free version allows max 3 tracks in Row 1. Activate Pro to unlock!'
            : 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!',
          'error'
        );
        openLicenseModal();
        return;
      }
    }
    targetRowForAdd = !isLicensed() ? 0 : null; // next available row
    if (fileInputAudio) fileInputAudio.click();
  });

  if (fileInputAudio) {
    fileInputAudio.addEventListener('change', async (e) => {
      if (e.target.files && e.target.files.length > 0) {
        const files = Array.from(e.target.files);
        await handleImportAudioFiles(files, targetRowForAdd);
        fileInputAudio.value = '';
        targetRowForAdd = null;
      }
    });
  }

  // Add Demo Sounds button
  safeBind('btn-demo-sounds', 'click', async () => {
    const set = getActiveSet();
    if (set) {
      await addDemoSoundsToSet(set);
      saveStateToStorage();
      renderCuesStage();
      renderSetsList();
    }
  });

  // Drag and Drop Audio Files from Finder / File Explorer onto Stage
  const cuesStage = document.getElementById('cues-stage');
  const dropOverlay = document.getElementById('drop-overlay');

  if (cuesStage && dropOverlay) {
    ['dragenter', 'dragover'].forEach(eventName => {
      cuesStage.addEventListener(eventName, (e) => {
        if (draggedSoundId) {
          e.preventDefault();
          e.dataTransfer.dropEffect = 'move';
          return;
        }
        if (e.dataTransfer.types.includes('Files')) {
          e.preventDefault();
          e.stopPropagation();
          dropOverlay.classList.add('active');
        }
      });
    });

    ['dragleave', 'drop'].forEach(eventName => {
      cuesStage.addEventListener(eventName, (e) => {
        if (e.target === dropOverlay || eventName === 'drop') {
          e.preventDefault();
          e.stopPropagation();
          dropOverlay.classList.remove('active');
        }
      });
    });

    cuesStage.addEventListener('drop', async (e) => {
      if (e.dataTransfer.files && e.dataTransfer.files.length > 0) {
        const files = Array.from(e.dataTransfer.files);

        // Check if user dropped an .xas project file!
        const xasFile = files.find(f => f.name.toLowerCase().endsWith('.xas') || f.name.toLowerCase().endsWith('.json'));
        if (xasFile) {
          const result = await openSetFromXAS(xasFile, null);
          if (result && result.set) {
            applyOpenedSet(result.set, result.userSettings);
          }
          return;
        }

        // Otherwise handle audio files
        const audioFiles = files.filter(f =>
          f.type.startsWith('audio/') || /\.(mp3|wav|flac|m4a|aac|ogg)$/i.test(f.name)
        );
        if (audioFiles.length > 0) {
          await handleImportAudioFiles(audioFiles, null);
        }
      }
    });
  }

  // Inspector: Sound changes
  safeBind('insp-sound-name', 'input', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.name = e.target.value;
      saveStateToStorage();
      renderCuesStage();
    }
  });

  // Move sound to different row via dropdown
  safeBind('insp-sound-row', 'change', (e) => {
    const sound = getSelectedSound();
    const set = getActiveSet();
    if (sound && set) {
      const targetRow = parseInt(e.target.value, 10);
      if (sound.row !== targetRow) {
        if (!isLicensed() && targetRow > 0) {
          e.target.value = String(sound.row);
        }
        moveSound(sound.id, targetRow, null, 'end');
      }
    }
  });

  // Inspector: Open Audio Trimmer Modal
  safeBind('insp-btn-open-trim', 'click', () => {
    const sound = getSelectedSound();
    if (!sound) {
      showToast(t('selectSoundFirstAlert'), 'error');
      return;
    }
    // Stop playing on stage to avoid acoustic overlap
    audioEngine.stop(sound.id, 0);
    updateTilePlaybackUI(sound.id);

    openTrimmer(sound, (updatedSound) => {
      saveStateToStorage();
      renderCuesStage();
      renderInspector();
      showToast(t('toastTrimSuccess', { name: updatedSound.name }), 'success');
    });
  });

  safeBind('insp-sound-mode', 'change', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.playMode = e.target.value;
      saveStateToStorage();
      renderCuesStage();
    }
  });

  safeBind('insp-sound-fadein', 'input', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.fadeIn = parseFloat(e.target.value);
      const valEl = document.getElementById('insp-fadein-val');
      if (valEl) valEl.textContent = sound.fadeIn.toFixed(1) + 's';
      saveStateToStorage();
    }
  });

  safeBind('insp-sound-fadeout', 'input', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.fadeOut = parseFloat(e.target.value);
      const valEl = document.getElementById('insp-fadeout-val');
      if (valEl) valEl.textContent = sound.fadeOut.toFixed(1) + 's';
      saveStateToStorage();
    }
  });

  safeBind('insp-sound-volume', 'input', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.volume = parseFloat(e.target.value);
      const valEl = document.getElementById('insp-volume-val');
      if (valEl) valEl.textContent = Math.round(sound.volume * 100) + '%';
      saveStateToStorage();
    }
  });

  safeBind('insp-sound-loop', 'change', (e) => {
    const sound = getSelectedSound();
    if (sound) {
      sound.loop = e.target.checked;
      saveStateToStorage();
    }
  });

  // Inspector: Karaoke toggle switch
  safeBind('insp-sound-karaoke', 'change', (e) => {
    const sound = getSelectedSound();
    if (!sound) return;
    sound.isKaraoke = e.target.checked;
    audioEngine.setKaraokeMode(sound.id, sound.isKaraoke);
    saveStateToStorage();
    renderCuesStage();
  });

  // Inspector: Trigger AI Vocal Separation via Demucs sidecar
  safeBind('btn-separate-vocals', 'click', async () => {
    const sound = getSelectedSound();
    if (!sound || sound.isSeparating) return;

    try {
      sound.isSeparating = true;
      renderInspector();
      showToast(t('toastSeparatingStarted', { name: sound.name }), 'info');

      // 1. Get original sound blob from IndexedDB
      const soundBlob = await getAudioBlob(sound.id);
      if (!soundBlob) {
        throw new Error(state.language === 'en' ? 'Original audio blob not found' : 'Không tìm thấy dữ liệu âm thanh gốc');
      }

      // 2. Clean track name to use as safe filename for separated stems
      const rawName = (sound.name || `track_${sound.id}`).trim();
      const sanitizedName = rawName.replace(/[/\\?%*:|"<>]/g, '_');
      const tempFilename = `${sanitizedName}_temp.wav`;

      const arrayBuf = await soundBlob.arrayBuffer();
      const bytes = Array.from(new Uint8Array(arrayBuf));
      const tempAudioPath = await invokeTauri('save_temp_audio_file', {
        filename: tempFilename,
        data: bytes
      });

      // 3. Call Demucs AI engine with custom directory if set
      const sepResult = await invokeTauri('separate_vocals', {
        audioPath: tempAudioPath,
        customDir: state.customVocalDir ? state.customVocalDir.trim() : null
      });

      if (!sepResult || !sepResult.success || !sepResult.instrumental_path) {
        throw new Error(sepResult?.error || (state.language === 'en' ? 'Separation failed' : 'Không tách được beat'));
      }

      // 4. Read back instrumental file bytes
      const instBytes = await invokeTauri('read_binary_file', {
        filePath: sepResult.instrumental_path
      });

      const instUint8 = new Uint8Array(instBytes);
      const instBuffer = instUint8.buffer.slice(instUint8.byteOffset, instUint8.byteOffset + instUint8.byteLength);
      const instBlob = new Blob([instBuffer], { type: 'audio/wav' });

      // 5. Store in IndexedDB and load into audioEngine
      await saveInstrumentalBlob(sound.id, instBlob);
      await audioEngine.loadInstrumentalBuffer(sound.id, instBuffer);

      sound.hasInstrumental = true;
      sound.isSeparating = false;
      saveStateToStorage();
      renderInspector();
      renderCuesStage();

      showToast(t('toastSeparatingSuccess', { name: sound.name }), 'success');
    } catch (err) {
      console.error('Demucs separation error:', err);
      sound.isSeparating = false;
      renderInspector();
      showToast(t('toastSeparatingError', { error: err.message || err }), 'error');
    }
  });

  // Karaoke custom folder actions
  safeBind('btn-open-vocal-folder', 'click', async () => {
    try {
      const dir = await getEffectiveVocalDir();
      await invokeTauri('open_directory', { path: dir });
    } catch (e) {
      showToast('Không thể mở thư mục: ' + (e.message || e), 'error');
    }
  });

  safeBind('karaoke-folder-display', 'click', async () => {
    try {
      const dir = await getEffectiveVocalDir();
      await invokeTauri('open_directory', { path: dir });
    } catch (e) {
      showToast('Không thể mở thư mục: ' + (e.message || e), 'error');
    }
  });

  safeBind('btn-change-vocal-folder', 'click', async () => {
    try {
      const chosen = await invokeTauri('choose_vocal_folder');
      if (chosen) {
        state.customVocalDir = chosen;
        saveUserSettings();
        const display = document.getElementById('karaoke-folder-display');
        if (display) display.textContent = chosen;
        showToast((state.language === 'en' ? 'Vocal folder updated: ' : 'Đã cập nhật thư mục lưu: ') + chosen, 'success');
      }
    } catch (e) {
      console.error('Choose folder error:', e);
      showToast('Lỗi chọn thư mục: ' + (e.message || e), 'error');
    }
  });

  safeBind('btn-reset-vocal-folder', 'click', async () => {
    state.customVocalDir = '';
    saveUserSettings();
    const dir = await getEffectiveVocalDir();
    const display = document.getElementById('karaoke-folder-display');
    if (display) display.textContent = dir;
    showToast(state.language === 'en' ? 'Reset to default storage folder' : 'Đã khôi phục về thư mục lưu mặc định', 'info');
  });

  safeBind('insp-btn-play', 'click', () => {
    const sound = getSelectedSound();
    if (sound) toggleSoundPlayback(sound);
  });

  safeBind('insp-btn-delete', 'click', async () => {
    await deleteSelectedSounds();
  });

  safeBind('batch-btn-delete', 'click', async () => {
    await deleteSelectedSounds();
  });

  safeBind('batch-sound-row', 'change', (e) => {
    const targetRow = parseInt(e.target.value, 10);
    if (isNaN(targetRow)) return;
    const sounds = getSelectedSounds();
    const set = getActiveSet();
    if (sounds.length > 0 && set) {
      sounds.forEach(s => {
        if (s.row !== targetRow) {
          moveSound(s.id, targetRow, null, 'end');
        }
      });
    }
  });

  safeBind('batch-sound-mode', 'change', (e) => {
    const val = e.target.value;
    if (!val) return;
    const sounds = getSelectedSounds();
    if (sounds.length > 0) {
      sounds.forEach(s => s.playMode = val);
      saveStateToStorage();
      renderCuesStage();
      renderInspector();
    }
  });

  const batchFadeout = document.getElementById('batch-sound-fadeout');
  const batchFadeoutVal = document.getElementById('batch-fadeout-val');
  if (batchFadeout) {
    batchFadeout.addEventListener('input', (e) => {
      const val = parseFloat(e.target.value);
      if (batchFadeoutVal) batchFadeoutVal.textContent = val.toFixed(1) + 's';
      const sounds = getSelectedSounds();
      sounds.forEach(s => s.fadeOut = val);
      saveStateToStorage();
    });
  }

  const batchVolume = document.getElementById('batch-sound-volume');
  const batchVolumeVal = document.getElementById('batch-volume-val');
  if (batchVolume) {
    batchVolume.addEventListener('input', (e) => {
      const val = parseFloat(e.target.value);
      if (batchVolumeVal) batchVolumeVal.textContent = Math.round(val * 100) + '%';
      const sounds = getSelectedSounds();
      sounds.forEach(s => s.volume = val);
      saveStateToStorage();
    });
  }

  if (cuesStage) {
    cuesStage.addEventListener('click', (e) => {
      if (e.target.closest('.sound-tile') || e.target.closest('button') || e.target.closest('tr') || e.target.closest('input') || e.target.closest('#track-eq-panel')) {
        return;
      }
      clearSoundSelection();
    });
  }

  // Inspector: Set changes
  safeBind('insp-set-name', 'input', (e) => {
    const set = getActiveSet();
    if (set) {
      set.name = e.target.value;
      saveStateToStorage();
      renderHeader();
      renderSetsList();
    }
  });

  safeBind('insp-set-default-mode', 'change', (e) => {
    const set = getActiveSet();
    if (set) {
      set.defaultPlayMode = e.target.value;
      saveStateToStorage();
    }
  });

  safeBind('insp-set-default-fadeout', 'input', (e) => {
    const set = getActiveSet();
    if (set) {
      set.defaultFadeOut = parseFloat(e.target.value);
      const valEl = document.getElementById('insp-set-fadeout-val');
      if (valEl) valEl.textContent = set.defaultFadeOut.toFixed(1) + 's';
      saveStateToStorage();
    }
  });

  safeBind('insp-set-notes', 'input', (e) => {
    const set = getActiveSet();
    if (set) {
      set.notes = e.target.value;
      saveStateToStorage();
    }
  });

  // =========================================================================
  // TOP PLAYER BAR & LIVE AUDIO SCRUBBER INTERACTIONS
  // =========================================================================
  const seekWrapper = document.getElementById('top-seek-bar-wrapper');
  const seekHoverHint = document.getElementById('top-seek-hover-hint');
  const seekFill = document.getElementById('top-seek-bar-fill');
  const seekThumb = document.getElementById('top-seek-bar-thumb');
  const timeCurrent = document.getElementById('top-time-current');

  const handleSeekFromEvent = (e, commit = false) => {
    const activeSound = getActiveOrSelectedSound();
    if (!activeSound || !seekWrapper) return;
    const duration = activeSound.duration || audioEngine.getSoundDuration(activeSound.id) || 1;
    const rect = seekWrapper.getBoundingClientRect();
    const clientX = e.clientX !== undefined ? e.clientX : (e.touches && e.touches[0] ? e.touches[0].clientX : 0);
    const clampedX = Math.max(rect.left, Math.min(rect.right, clientX));
    const ratio = Math.max(0, Math.min(1, (clampedX - rect.left) / rect.width));
    const targetSeconds = ratio * duration;

    // Visual update
    if (seekFill) seekFill.style.width = `${ratio * 100}%`;
    if (seekThumb) seekThumb.style.left = `${ratio * 100}%`;
    if (timeCurrent) timeCurrent.textContent = formatTime(targetSeconds);

    if (commit) {
      audioEngine.seek(activeSound.id, targetSeconds);
    }
  };

  if (seekWrapper) {
    seekWrapper.addEventListener('mousemove', (e) => {
      const activeSound = getActiveOrSelectedSound();
      if (!activeSound || !seekHoverHint) return;
      const duration = activeSound.duration || audioEngine.getSoundDuration(activeSound.id) || 1;
      const rect = seekWrapper.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const hoverSec = ratio * duration;
      seekHoverHint.textContent = formatTime(hoverSec);
      seekHoverHint.style.left = `${ratio * 100}%`;
      seekHoverHint.style.display = 'block';
    });

    seekWrapper.addEventListener('mouseleave', () => {
      if (seekHoverHint) seekHoverHint.style.display = 'none';
    });

    seekWrapper.addEventListener('mousedown', (e) => {
      e.preventDefault();
      isScrubbingTop = true;
      seekWrapper.classList.add('scrubbing');
      handleSeekFromEvent(e, true);
    });
  }

  window.addEventListener('mousemove', (e) => {
    if (isScrubbingTop) {
      handleSeekFromEvent(e, false);
    }
  });

  window.addEventListener('mouseup', (e) => {
    if (isScrubbingTop) {
      handleSeekFromEvent(e, true);
      isScrubbingTop = false;
      if (seekWrapper) seekWrapper.classList.remove('scrubbing');
    }
    // Restore draggable to true on all tiles after any mouseup
    document.querySelectorAll('.sound-tile').forEach(t => {
      t.draggable = true;
      t.setAttribute('draggable', 'true');
    });
  });

  // Top player quick control buttons
  safeBind('top-btn-play', 'click', () => {
    const sound = getActiveOrSelectedSound();
    if (sound) {
      toggleSoundPlayback(sound);
      renderTopPlayerBar();
    }
  });

  safeBind('top-btn-rw', 'click', () => {
    const sound = getActiveOrSelectedSound();
    if (sound) {
      const current = audioEngine.getPlaybackTime(sound.id) || audioEngine.getPendingOffset(sound.id) || 0;
      audioEngine.seek(sound.id, Math.max(0, current - 5));
      renderTopPlayerBar();
    }
  });

  safeBind('top-btn-ff', 'click', () => {
    const sound = getActiveOrSelectedSound();
    if (sound) {
      const duration = sound.duration || audioEngine.getSoundDuration(sound.id) || 0;
      const current = audioEngine.getPlaybackTime(sound.id) || audioEngine.getPendingOffset(sound.id) || 0;
      audioEngine.seek(sound.id, Math.min(duration, current + 5));
      renderTopPlayerBar();
    }
  });

  safeBind('top-btn-loop', 'click', () => {
    const sound = getActiveOrSelectedSound();
    if (sound) {
      sound.loop = !sound.loop;
      saveStateToStorage();
      renderTopPlayerBar();
      renderInspector();
    }
  });

  safeBind('top-btn-pause-all', 'click', () => {
    audioEngine.pauseAll();
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('top-btn-fade-all', 'click', () => {
    audioEngine.fadeAll(2.0);
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  safeBind('top-btn-stop-all', 'click', () => {
    audioEngine.stopAll();
    const set = getActiveSet();
    if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
  });

  // Sidebar Utility Stack: Update Checker, Shortcuts Guide, System Settings
  setupSidebarUtilityModals();

  safeBind('top-player-track', 'click', () => {
    const sound = getActiveOrSelectedSound();
    if (sound) {
      selectSound(sound.id, false);
      const tile = document.getElementById(`tile-${sound.id}`);
      if (tile) {
        tile.scrollIntoView({ behavior: 'smooth', block: 'center' });
      }
    }
  });

  // =========================================================================
  // AUDIO OUTPUT DEVICE SELECTION MODAL
  // =========================================================================
  const deviceModalOverlay = document.getElementById('audio-device-modal-overlay');
  const devicesListEl = document.getElementById('audio-devices-list');
  let tempSelectedDeviceId = 'default';
  const deviceDropdownEl = document.getElementById('header-device-dropdown');
  const quickDeviceListEl = document.getElementById('header-quick-device-list');

  const getDeviceIcon = (label, isDefault = false) => {
    const l = (label || '').toLowerCase();
    if (l.includes('headphone') || l.includes('tai nghe') || l.includes('airpod') || l.includes('earpod') || l.includes('buds')) {
      return '🎧';
    }
    if (l.includes('soundcard') || l.includes('interface') || l.includes('scarlett') || l.includes('focusrite') || l.includes('loopback') || l.includes('behringer') || l.includes('motu') || l.includes('universal audio')) {
      return '🎛️';
    }
    if (l.includes('tv') || l.includes('display') || l.includes('hdmi') || l.includes('màn hình')) {
      return '📺';
    }
    return '🔊';
  };

  const updateAudioDeviceLabel = async () => {
    const btnText = document.getElementById('current-device-name');
    const btnIcon = document.getElementById('current-device-icon');
    if (!btnText) return;

    const devices = await audioEngine.getAudioOutputDevices();
    let currentId = state.audioDeviceId || audioEngine.getOutputDevice() || 'default';

    // If currentId is 'default', find whichever device has isDefault: true
    let activeDev = null;
    if (currentId === 'default' || !currentId) {
      activeDev = devices.find(d => d.isDefault) || devices[0];
    } else {
      activeDev = devices.find(d => String(d.deviceId) === String(currentId));
      if (!activeDev) {
        activeDev = devices.find(d => d.isDefault) || devices[0];
      }
    }

    if (activeDev) {
      btnText.textContent = activeDev.label || t('defaultDevice');
      if (btnIcon) btnIcon.textContent = getDeviceIcon(activeDev.label, activeDev.isDefault);
    } else {
      btnText.textContent = t('defaultDevice');
      if (btnIcon) btnIcon.textContent = '🔊';
    }
  };

  const renderQuickDeviceDropdown = async () => {
    if (!quickDeviceListEl) return;
    quickDeviceListEl.innerHTML = `<div style="padding: 12px; text-align: center; font-size: 11px; color: var(--text-muted);">${state.language === 'en' ? 'Scanning macOS audio devices...' : 'Đang quét thiết bị macOS...'}</div>`;

    const devices = await audioEngine.getAudioOutputDevices();
    quickDeviceListEl.innerHTML = '';

    const currentId = state.audioDeviceId || audioEngine.getOutputDevice() || 'default';

    devices.forEach((dev) => {
      const isSelected = (String(dev.deviceId) === String(currentId)) || (currentId === 'default' && dev.isDefault);
      const icon = getDeviceIcon(dev.label, dev.isDefault);

      const item = document.createElement('div');
      item.className = 'header-device-item' + (isSelected ? ' active' : '');
      item.dataset.deviceId = dev.deviceId;

      item.innerHTML = `
        <div class="header-device-item-left">
          <span style="font-size: 15px; flex-shrink: 0;">${icon}</span>
          <span class="header-device-item-name">${escapeHtml(dev.label)}</span>
        </div>
        ${isSelected ? '<span class="header-device-check">✓</span>' : ''}
      `;

      item.addEventListener('click', async (e) => {
        e.stopPropagation();
        state.audioDeviceId = dev.deviceId;
        await audioEngine.setOutputDevice(dev.deviceId);
        saveUserSettings();
        updateAudioDeviceLabel();
        if (deviceDropdownEl) deviceDropdownEl.classList.remove('show');
        showToast(t('deviceApplied', { name: dev.label }), 'success');
      });

      quickDeviceListEl.appendChild(item);
    });
  };

  // Toggle quick device dropdown on button click
  safeBind('btn-audio-device', 'click', (e) => {
    e.stopPropagation();
    if (!deviceDropdownEl) return;
    const isShown = deviceDropdownEl.classList.contains('show');
    if (!isShown) {
      deviceDropdownEl.classList.add('show');
      renderQuickDeviceDropdown();
    } else {
      deviceDropdownEl.classList.remove('show');
    }
  });

  // Quick test chime in dropdown
  safeBind('btn-quick-test-chime', 'click', (e) => {
    e.stopPropagation();
    audioEngine.playTestTone();
  });

  // Click outside to close dropdown
  document.addEventListener('click', (e) => {
    if (deviceDropdownEl && deviceDropdownEl.classList.contains('show')) {
      if (!e.target.closest('#header-device-wrap')) {
        deviceDropdownEl.classList.remove('show');
      }
    }
  });

  const renderDeviceOptionsList = (devices) => {
    if (!devicesListEl) return;
    devicesListEl.innerHTML = '';

    devices.forEach((dev) => {
      const isSelected = String(dev.deviceId) === String(tempSelectedDeviceId) ||
        (tempSelectedDeviceId === 'default' && dev.isDefault);
      const item = document.createElement('div');
      item.className = 'audio-device-option' + (isSelected ? ' active' : '');
      item.dataset.deviceId = dev.deviceId;

      const icon = getDeviceIcon(dev.label, dev.isDefault);

      item.innerHTML = `
        <div class="device-item-left">
          <span class="device-item-icon">${icon}</span>
          <span class="device-item-title">${escapeHtml(dev.label)}</span>
        </div>
        ${isSelected ? `<span class="device-item-active-tag">${state.language === 'en' ? '✓ Selected' : '✓ Đang chọn'}</span>` : ''}
      `;

      item.addEventListener('click', () => {
        tempSelectedDeviceId = dev.deviceId;
        renderDeviceOptionsList(devices);
      });

      devicesListEl.appendChild(item);
    });
  };

  const openAudioDeviceModal = async () => {
    if (deviceDropdownEl) deviceDropdownEl.classList.remove('show');
    if (!deviceModalOverlay || !devicesListEl) return;
    tempSelectedDeviceId = state.audioDeviceId || audioEngine.getOutputDevice() || 'default';
    devicesListEl.innerHTML = `<div style="padding: 16px; text-align: center; color: var(--text-secondary);">${state.language === 'en' ? 'Scanning output devices...' : 'Đang tìm kiếm thiết bị...'}</div>`;
    showModalOverlay(deviceModalOverlay);

    const devices = await audioEngine.getAudioOutputDevices();
    renderDeviceOptionsList(devices);
  };

  safeBind('btn-open-device-modal', 'click', (e) => {
    e.stopPropagation();
    openAudioDeviceModal();
  });

  safeBind('menu-audio-device-action', 'click', () => {
    openAudioDeviceModal();
  });

  safeBind('btn-close-device-modal', 'click', () => {
    hideModalOverlay(deviceModalOverlay);
  });

  safeBind('btn-test-audio-device', 'click', () => {
    audioEngine.playTestTone();
  });

  safeBind('btn-save-device-modal', 'click', async () => {
    hideModalOverlay(deviceModalOverlay);
    state.audioDeviceId = tempSelectedDeviceId;
    await audioEngine.setOutputDevice(tempSelectedDeviceId);
    saveUserSettings();
    updateAudioDeviceLabel();
    showToast(t('deviceApplied', { name: tempSelectedDeviceId }), 'success');
  });

  // Initialize audio device label on boot
  updateAudioDeviceLabel();

  // =========================================================================
  // GLOBAL STAGE KEYBOARD MATRIX WITH REPEAT PREVENTION & MODAL ISOLATION
  // =========================================================================
  window.addEventListener('keydown', async (e) => {
    // Dialog isolation: Enter confirms, Escape cancels
    const dialogOverlay = document.getElementById('app-dialog-overlay');
    if (dialogOverlay && dialogOverlay.classList.contains('active')) {
      if (e.key === 'Escape') {
        e.preventDefault();
        closeAppDialog(null);
        return;
      }
      if (e.key === 'Enter') {
        e.preventDefault();
        const inputWrap = document.getElementById('app-dialog-input-wrap');
        const inputEl = document.getElementById('app-dialog-input');
        if (inputWrap && inputWrap.style.display !== 'none' && inputEl) {
          closeAppDialog(inputEl.value.trim());
        } else {
          closeAppDialog(true);
        }
        return;
      }
      return;
    }

    // Audio Device Modal: Escape closes
    if (deviceModalOverlay && deviceModalOverlay.style.display !== 'none') {
      if (e.key === 'Escape') {
        e.preventDefault();
        deviceModalOverlay.style.display = 'none';
        return;
      }
    }

    // 0. If Trimmer modal is open, let trimmer handle shortcuts (Undo/Redo, Space preview, Esc close)
    if (handleTrimmerKeydown(e)) {
      return;
    }

    // 1. Prevent key repeat bugs (holding a key won't spawn orphan audio nodes)
    if (e.repeat) return;

    // 2. Ignore if typing in text inputs or textareas
    const tag = e.target.tagName.toLowerCase();
    if (tag === 'input' || tag === 'textarea' || tag === 'select') {
      return;
    }

    // 2.1 Delete or Backspace key to delete selected sound(s)
    if (e.key === 'Delete' || e.key === 'Backspace') {
      const selected = getSelectedSounds();
      if (selected.length > 0) {
        e.preventDefault();
        await deleteSelectedSounds();
        return;
      }
    }

    // 2.2 Cmd+A / Ctrl+A: Select all tracks in active set
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'a') {
      e.preventDefault();
      const set = getActiveSet();
      if (set && set.sounds.length > 0) {
        state.selectedSoundIds = new Set(set.sounds.map(s => s.id));
        state.selectedSoundId = set.sounds[0].id;
        highlightSelectedTiles();
        renderInspector();
      }
      return;
    }

    // 2.3 ArrowLeft / ArrowRight: Seek -5s / +5s on active sound
    if (e.key === 'ArrowLeft' && !e.metaKey && !e.ctrlKey) {
      const sound = getActiveOrSelectedSound();
      if (sound) {
        e.preventDefault();
        const current = audioEngine.getPlaybackTime(sound.id) || audioEngine.getPendingOffset(sound.id) || 0;
        audioEngine.seek(sound.id, Math.max(0, current - 5));
        renderTopPlayerBar();
        return;
      }
    }
    if (e.key === 'ArrowRight' && !e.metaKey && !e.ctrlKey) {
      const sound = getActiveOrSelectedSound();
      if (sound) {
        e.preventDefault();
        const duration = sound.duration || audioEngine.getSoundDuration(sound.id) || 0;
        const current = audioEngine.getPlaybackTime(sound.id) || audioEngine.getPendingOffset(sound.id) || 0;
        audioEngine.seek(sound.id, Math.min(duration, current + 5));
        renderTopPlayerBar();
        return;
      }
    }

    // 3. Quick Save .xas: Cmd+S or Ctrl+S (Silent save to existing file!)
    if ((e.metaKey || e.ctrlKey) && !e.shiftKey && e.key.toLowerCase() === 's') {
      e.preventDefault();
      const set = getActiveSet();
      if (set) {
        const success = await saveSetToXAS(set, getUserSettingsPayload(), false);
        if (success) {
          saveStateToStorage();
          renderHeader();
        }
      }
      return;
    }

    // 4. Save As .xas: Cmd+Shift+S or Ctrl+Shift+S
    if ((e.metaKey || e.ctrlKey) && e.shiftKey && e.key.toLowerCase() === 's') {
      e.preventDefault();
      const set = getActiveSet();
      if (set) {
        const success = await saveSetToXAS(set, getUserSettingsPayload(), true);
        if (success) {
          saveStateToStorage();
          renderHeader();
        }
      }
      return;
    }

    // 2.9 Cmd+Q / Ctrl+Q: Quit Application
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'q') {
      e.preventDefault();
      try {
        await invokeTauri('exit_app');
      } catch (err) {
        console.warn('Quit error:', err);
        window.close();
      }
      return;
    }

    // 5. Open .xas: Cmd+O or Ctrl+O
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'o') {
      e.preventDefault();
      const result = await promptOpenXASFile();
      if (result && result.set) {
        applyOpenedSet(result.set, result.userSettings);
      }
      return;
    }

    // 6. Escape -> Exit Fullscreen if in fullscreen, otherwise Stop All
    if (e.key === 'Escape') {
      let isFull = !!document.fullscreenElement;
      if (!isFull) {
        try {
          isFull = !!(await invokeTauri('is_fullscreen'));
        } catch {
          isFull = false;
        }
      }
      if (isFull) {
        e.preventDefault();
        try {
          if (document.fullscreenElement) {
            await document.exitFullscreen();
          } else {
            await invokeTauri('set_fullscreen', { fullscreen: false });
          }
        } catch (err) {
          console.warn('Exit fullscreen error:', err);
        }
        return;
      }

      e.preventDefault();
      audioEngine.stopAll();
      const set = getActiveSet();
      if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
      return;
    }

    // 7. Space -> Pause All
    if (e.code === 'Space') {
      e.preventDefault();
      audioEngine.pauseAll();
      const set = getActiveSet();
      if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
      return;
    }

    // 8. 'f' or 'F' -> Fade All
    if (e.key.toLowerCase() === 'f' && !e.metaKey && !e.ctrlKey && !e.altKey) {
      e.preventDefault();
      audioEngine.fadeAll(2.0);
      const set = getActiveSet();
      if (set) set.sounds.forEach(s => updateTilePlaybackUI(s.id));
      return;
    }

    // 9. Tab -> Toggle View
    if (e.key === 'Tab') {
      e.preventDefault();
      state.currentView = state.currentView === 'grid' ? 'list' : 'grid';
      document.getElementById('btn-view-grid').classList.toggle('active', state.currentView === 'grid');
      document.getElementById('btn-view-list').classList.toggle('active', state.currentView === 'list');
      saveUserSettings();
      renderCuesStage();
      return;
    }

    // 10. Match Key in Physical Keyboard Matrix Rows
    const key = e.key.toUpperCase();
    const set = getActiveSet();
    if (set) {
      for (let r = 0; r < 4; r++) {
        const col = ROW_HOTKEYS[r].indexOf(key);
        if (col !== -1) {
          const matchSound = set.sounds.find(s => s.row === r && s.col === col);
          if (matchSound) {
            e.preventDefault();
            state.selectedSoundIds = new Set([matchSound.id]);
            state.selectedSoundId = matchSound.id;
            renderInspector();
            highlightSelectedTiles();
            toggleSoundPlayback(matchSound);
            return;
          }
        }
      }
    }
  });
}

function applyOpenedSet(importedSet, userSettings) {
  // If userSettings present, restore them
  if (userSettings) {
    if (userSettings.triggerMode) state.triggerMode = userSettings.triggerMode;
    if (userSettings.currentView) state.currentView = userSettings.currentView;
    if (userSettings.theme) {
      state.theme = userSettings.theme;
      applyTheme(state.theme);
    }
    if (userSettings.accentColor) {
      state.accentColor = userSettings.accentColor;
      applyAccentColor(state.accentColor);
    }
    if (userSettings.language) {
      state.language = userSettings.language;
      applyLanguage(state.language);
    }
    if (userSettings.masterVolume !== undefined) {
      audioEngine.setMasterVolume(userSettings.masterVolume);
    }
    syncSettingsUI();
    saveUserSettings();
  }

  // Check if a Set with this id exists in state
  const existingIdx = state.sets.findIndex(s => s.id === importedSet.id);
  if (existingIdx !== -1) {
    state.sets[existingIdx] = importedSet;
  } else {
    state.sets.push(importedSet);
  }

  state.activeSetId = importedSet.id;
  state.selectedSoundId = null;
  reindexRowHotkeys(importedSet);
  saveStateToStorage();
  renderAll();
}

// =========================================================================
// AUDIO IMPORT
// =========================================================================

async function handleImportAudioFiles(files, targetRow = null) {
  const set = getActiveSet();
  if (!set) return;

  if (!isLicensed() && targetRow !== null && targetRow > 0) {
    showToast(
      state.language === 'en'
        ? `Row ${targetRow + 1} is locked in Free version. Activate Pro to unlock!`
        : `Hàng ${targetRow + 1} bị khóa ở bản Miễn phí. Vui lòng kích hoạt bản quyền!`,
      'error'
    );
    openLicenseModal();
    return;
  }

  let filesToImport = files;
  if (!isLicensed()) {
    const existingR0 = set.sounds.filter(s => s.row === 0).length;
    const avail = Math.max(0, FREE_MAX_ROW1_TRACKS - existingR0);
    if (avail <= 0) {
      showToast(
        state.language === 'en'
          ? 'Free version allows max 3 tracks in Row 1. Activate Pro to unlock!'
          : 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!',
        'error'
      );
      openLicenseModal();
      return;
    }
    if (files.length > avail) {
      filesToImport = files.slice(0, avail);
      showToast(
        state.language === 'en'
          ? `Added ${avail} track(s) (Free limit: 3 tracks in Row 1). Activate Pro for more!`
          : `Chỉ thêm được ${avail} bài (Bản miễn phí tối đa 3 bài Hàng 1). Kích hoạt Pro để thêm tiếp!`,
        'info'
      );
      openLicenseModal();
    }
  }

  for (const file of filesToImport) {
    try {
      const soundId = 'sound_' + Math.random().toString(36).substr(2, 9);
      await saveAudioBlob(soundId, file);

      const arrayBuffer = await file.arrayBuffer();
      const decoded = await audioEngine.loadAudioBuffer(soundId, arrayBuffer);
      const cleanName = file.name.replace(/\.[^/.]+$/, '');

      // Determine which row to put this sound in
      let chosenRow = targetRow !== null ? targetRow : 0;
      if (!isLicensed()) {
        chosenRow = 0;
      } else if (targetRow === null) {
        // Find first row that has fewer than 10 sounds
        for (let r = 0; r < 4; r++) {
          const count = set.sounds.filter(s => s.row === r).length;
          if (count < 10) {
            chosenRow = r;
            break;
          }
        }
      }

      const existingInRow = set.sounds.filter(s => s.row === chosenRow).length;

      set.sounds.push({
        id: soundId,
        row: chosenRow,
        col: existingInRow,
        name: cleanName,
        hotkey: ROW_HOTKEYS[chosenRow][existingInRow] || '',
        playMode: set.defaultPlayMode || 'solo',
        fadeIn: 1.0,
        fadeOut: set.defaultFadeOut || 1.5,
        volume: 1.0,
        loop: false,
        duration: decoded.duration,
        peaks: decoded.peaks
      });

      reindexRowHotkeys(set);
    } catch (err) {
      console.error(`Error importing file:`, err);
      await showAppAlert({
        title: state.language === 'en' ? 'Import Failed' : 'Lỗi nạp file',
        message: (state.language === 'en' ? `Could not load file ` : `Không thể nạp file `) + file.name,
        type: 'error'
      });
    }
  }

  saveStateToStorage();
  renderCuesStage();
  renderSetsList();
}

function escapeHtml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

// =========================================================================
// GITHUB AUTO-UPDATER & XIAO SYSTEM UTILITY MODALS (WINDOWS + CROSS-PLATFORM)
// =========================================================================

const APP_VERSION = '2.2.11';
const GITHUB_MANIFEST_URL = 'https://raw.githubusercontent.com/sansanxm/xas/main/version.json';
const GITHUB_RELEASES_API = 'https://api.github.com/repos/sansanxm/xas/releases/latest';
const GITHUB_RELEASES_PAGE = 'https://github.com/sansanxm/xas/releases';

function compareSemver(a, b) {
  const pa = String(a || '').replace(/^v/i, '').split('-')[0].split('.').map(n => parseInt(n, 10) || 0);
  const pb = String(b || '').replace(/^v/i, '').split('-')[0].split('.').map(n => parseInt(n, 10) || 0);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i++) {
    const va = pa[i] || 0;
    const vb = pb[i] || 0;
    if (va !== vb) return va > vb ? 1 : -1;
  }
  return 0;
}

async function fetchGitHubUpdateManifest() {
  const bustUrl = `${GITHUB_MANIFEST_URL}?t=${Date.now()}`;
  let cachedManifest = null;
  try {
    let rawText = null;
    try {
      rawText = await invokeTauri('fetch_github_manifest', { url: bustUrl });
    } catch {
      const resp = await fetch(bustUrl, { cache: 'no-store' });
      if (resp.ok) rawText = await resp.text();
    }
    if (rawText) {
      const parsed = JSON.parse(rawText);
      if (parsed && parsed.version) {
        cachedManifest = parsed;
        if (compareSemver(parsed.version, APP_VERSION) > 0) {
          return parsed;
        }
      }
    }
  } catch (e) {
    console.warn('version.json fetch fallback:', e);
  }

  let apiText = null;
  try {
    apiText = await invokeTauri('fetch_github_manifest', { url: GITHUB_RELEASES_API });
  } catch {
    const resp = await fetch(GITHUB_RELEASES_API, { cache: 'no-store' });
    if (resp.ok) apiText = await resp.text();
  }
  if (!apiText) {
    if (cachedManifest) return cachedManifest;
    throw new Error('Không thể kết nối tới GitHub (sansanxm/xas).');
  }

  const rel = JSON.parse(apiText);
  const tag = String(rel.tag_name || '').replace(/^v/i, '').trim();
  const assets = Array.isArray(rel.assets) ? rel.assets : [];
  const winAsset = assets.find(a => /\.(exe|msi)$/i.test(a.name || ''));
  const apiManifest = {
    version: tag,
    release_date: rel.published_at ? String(rel.published_at).slice(0, 10) : '',
    notes: rel.body || '',
    win_setup_url: winAsset ? winAsset.browser_download_url : '',
    win_sha256: '',
    release_page_url: rel.html_url || GITHUB_RELEASES_PAGE
  };
  if (cachedManifest && compareSemver(cachedManifest.version, apiManifest.version) >= 0) {
    return cachedManifest;
  }
  return apiManifest;
}

let latestUpdateManifest = null;

async function checkForUpdatesSilently() {
  try {
    const m = await fetchGitHubUpdateManifest();
    if (m && m.version && compareSemver(m.version, APP_VERSION) > 0) {
      latestUpdateManifest = m;
      const badge = document.getElementById('sidebar-update-badge');
      if (badge) {
        badge.textContent = `v${m.version}`;
        badge.style.display = 'inline-block';
      }
      showToast(
        state.language === 'en'
          ? `New update v${m.version} available on GitHub!`
          : `Có bản cập nhật mới v${m.version} trên GitHub!`,
        'info'
      );
    }
  } catch {
    // Ignore silent background failure
  }
}

function setupSidebarUtilityModals() {
  const updateOverlay = document.getElementById('update-modal-overlay');
  const statusEl = document.getElementById('update-modal-status');
  const dateEl = document.getElementById('update-modal-date');
  const notesEl = document.getElementById('update-modal-notes');
  const progressWrap = document.getElementById('update-modal-progress-wrap');
  const progressText = document.getElementById('update-modal-progress-text');
  const installBtn = document.getElementById('btn-install-win-update');
  const githubBtn = document.getElementById('btn-open-github-releases');

  const runUpdateCheck = async () => {
    if (statusEl) {
      statusEl.textContent = state.language === 'en' ? 'Checking GitHub (sansanxm/xas)...' : 'Đang kiểm tra bản mới từ GitHub (sansanxm/xas)...';
      statusEl.style.color = 'var(--text-main)';
    }
    if (dateEl) dateEl.style.display = 'none';
    if (notesEl) notesEl.style.display = 'none';
    if (installBtn) installBtn.style.display = 'none';
    if (progressWrap) progressWrap.style.display = 'none';

    try {
      const m = await fetchGitHubUpdateManifest();
      latestUpdateManifest = m;
      const isNewer = m && m.version && compareSemver(m.version, APP_VERSION) > 0;
      if (isNewer) {
        if (statusEl) {
          statusEl.textContent = state.language === 'en'
            ? `🎉 New version available: v${m.version}`
            : `🎉 Đã có phiên bản mới: v${m.version}`;
          statusEl.style.color = 'var(--accent-purple)';
        }
        if (dateEl && m.release_date) {
          dateEl.textContent = (state.language === 'en' ? 'Release date: ' : 'Ngày phát hành: ') + m.release_date;
          dateEl.style.display = 'block';
        }
        if (notesEl && m.notes) {
          notesEl.textContent = m.notes;
          notesEl.style.display = 'block';
        }
        if (installBtn && m.win_setup_url) {
          installBtn.style.display = 'inline-flex';
        }
      } else {
        if (statusEl) {
          statusEl.textContent = state.language === 'en'
            ? `✓ You are using the latest version (v${APP_VERSION}).`
            : `✓ Bạn đang dùng phiên bản mới nhất (v${APP_VERSION}).`;
        }
      }
    } catch (err) {
      if (statusEl) {
        statusEl.textContent = `Phiên bản hiện tại: v${APP_VERSION} (${err.message || err})`;
      }
    }
  };

  safeBind('btn-check-updates', 'click', () => {
    showModalOverlay(updateOverlay);
    runUpdateCheck();
  });
  safeBind('btn-close-update-modal', 'click', () => hideModalOverlay(updateOverlay));
  safeBind('btn-done-update-modal', 'click', () => hideModalOverlay(updateOverlay));
  safeBind('btn-recheck-updates', 'click', () => runUpdateCheck());

  safeBind('btn-open-github-releases', 'click', async () => {
    const url = (latestUpdateManifest && latestUpdateManifest.release_page_url) || GITHUB_RELEASES_PAGE;
    try {
      await invokeTauri('open_external_url', { url });
    } catch {
      window.open(url, '_blank');
    }
  });

  safeBind('btn-install-win-update', 'click', async () => {
    if (!latestUpdateManifest || !latestUpdateManifest.win_setup_url) return;
    if (progressWrap) progressWrap.style.display = 'block';
    if (progressText) {
      progressText.textContent = state.language === 'en'
        ? 'Downloading & verifying SHA-256...'
        : 'Đang tải bộ cài & xác thực SHA-256...';
    }
    if (installBtn) installBtn.disabled = true;
    try {
      await invokeTauri('download_and_launch_windows_update', {
        url: latestUpdateManifest.win_setup_url,
        expectedSha256: latestUpdateManifest.win_sha256 || ''
      });
    } catch (err) {
      if (installBtn) installBtn.disabled = false;
      if (progressWrap) progressWrap.style.display = 'none';
      showToast((state.language === 'en' ? 'Update failed: ' : 'Lỗi cập nhật: ') + (err.message || err), 'error');
    }
  });

  // Shortcuts Modal
  const shortcutsOverlay = document.getElementById('shortcuts-modal-overlay');
  safeBind('btn-shortcuts-guide', 'click', () => showModalOverlay(shortcutsOverlay));
  safeBind('btn-close-shortcuts-modal', 'click', () => hideModalOverlay(shortcutsOverlay));
  safeBind('btn-done-shortcuts-modal', 'click', () => hideModalOverlay(shortcutsOverlay));

  // System Settings Modal
  const sysOverlay = document.getElementById('system-settings-modal-overlay');
  const sysTrigger = document.getElementById('sys-trigger-mode');
  const sysTheme = document.getElementById('sys-theme-mode');
  const sysAccent = document.getElementById('sys-accent-color');
  const sysLang = document.getElementById('sys-language');
  const sysVocalDir = document.getElementById('sys-vocal-dir');

  safeBind('btn-system-settings', 'click', async () => {
    if (sysTrigger) sysTrigger.value = state.triggerMode || 'double';
    if (sysTheme) sysTheme.value = state.theme || 'light';
    if (sysAccent) sysAccent.value = state.accentColor || 'purple';
    if (sysLang) sysLang.value = state.language || 'vi';
    showModalOverlay(sysOverlay);
    if (sysVocalDir) sysVocalDir.value = await getEffectiveVocalDir();
  });
  safeBind('btn-close-sys-settings', 'click', () => hideModalOverlay(sysOverlay));
  safeBind('btn-done-sys-settings', 'click', () => hideModalOverlay(sysOverlay));

  if (sysTrigger) {
    sysTrigger.addEventListener('change', (e) => {
      state.triggerMode = e.target.value;
      saveUserSettings();
      syncSettingsUI();
    });
  }
  if (sysTheme) {
    sysTheme.addEventListener('change', (e) => {
      applyTheme(e.target.value);
      saveUserSettings();
      syncSettingsUI();
    });
  }
  if (sysAccent) {
    sysAccent.addEventListener('change', (e) => {
      applyAccentColor(e.target.value);
      saveUserSettings();
      syncSettingsUI();
    });
  }
  if (sysLang) {
    sysLang.addEventListener('change', (e) => {
      applyLanguage(e.target.value);
      saveUserSettings();
      syncSettingsUI();
    });
  }
  safeBind('sys-btn-change-vocal-dir', 'click', async () => {
    const chosen = await invokeTauri('choose_vocal_folder');
    if (chosen) {
      state.customVocalDir = chosen;
      saveUserSettings();
      if (sysVocalDir) sysVocalDir.value = chosen;
      const inspDisplay = document.getElementById('karaoke-folder-display');
      if (inspDisplay) inspDisplay.textContent = chosen;
    }
  });
  safeBind('sys-btn-audio-devices', 'click', () => {
    hideModalOverlay(sysOverlay);
    const openBtn = document.getElementById('btn-open-device-modal');
    if (openBtn) openBtn.click();
  });

  // License Modal Wiring
  const licOverlay = document.getElementById('license-modal-overlay');
  safeBind('btn-license-status', 'click', () => openLicenseModal());
  safeBind('btn-close-license-modal', 'click', () => hideModalOverlay(licOverlay));
  safeBind('lic-btn-close', 'click', () => hideModalOverlay(licOverlay));

  safeBind('menu-item-embed-youtube', 'click', () => {
    openYouTubeModal(0);
  });

  // Backdrop click dismissal for all utility modals
  [updateOverlay, shortcutsOverlay, sysOverlay, licOverlay, document.getElementById('audio-device-modal-overlay'), document.getElementById('youtube-modal-overlay')].forEach((ov) => {
    if (!ov) return;
    ov.addEventListener('click', (e) => {
      if (e.target === ov) hideModalOverlay(ov);
    });
  });
  safeBind('lic-btn-copy-hwid', 'click', async () => {
    try { await navigator.clipboard.writeText(licenseEval.hardwareId || ''); } catch { }
    updateLicenseModalUI(state.language === 'en' ? 'Copied Hardware ID!' : 'Đã sao chép Mã máy!', false);
  });
  safeBind('lic-btn-copy-phone', 'click', async () => {
    try { await navigator.clipboard.writeText('0971986343'); } catch { }
    updateLicenseModalUI('Đã sao chép SĐT 0971986343!', false);
  });
  safeBind('lic-btn-copy-email', 'click', async () => {
    try { await navigator.clipboard.writeText('seosanxm@gmail.com'); } catch { }
    updateLicenseModalUI('Đã sao chép Email seosanxm@gmail.com!', false);
  });
  safeBind('lic-btn-paste-key', 'click', async () => {
    try {
      const clip = await navigator.clipboard.readText();
      const input = document.getElementById('license-key-input');
      if (input && clip) input.value = clip;
    } catch { }
  });
  safeBind('lic-btn-activate', 'click', async () => {
    const input = document.getElementById('license-key-input');
    const rawKey = input ? input.value.trim() : '';
    if (!rawKey) {
      updateLicenseModalUI('Vui lòng dán mã kích hoạt XAS1...', true);
      return;
    }
    try {
      const res = await invokeTauri('activate_license_key', { licenseKey: rawKey });
      if (res && res.evaluation) {
        licenseEval = res.evaluation;
      }
      updateLicenseSidebarUI();
      renderCuesStage();
      renderInspector();
      updateLicenseModalUI(res.message || '', !res.ok);
      if (res.ok) showToast(res.message, 'success');
    } catch (err) {
      updateLicenseModalUI('Lỗi kích hoạt: ' + (err.message || err), true);
    }
  });
  safeBind('lic-btn-deactivate', 'click', async () => {
    try {
      const res = await invokeTauri('deactivate_license_key');
      if (res) licenseEval = res;
      const input = document.getElementById('license-key-input');
      if (input) input.value = '';
      updateLicenseSidebarUI();
      renderCuesStage();
      renderInspector();
      updateLicenseModalUI('Đã gỡ bản quyền khỏi thiết bị này.', false);
    } catch (err) {
      updateLicenseModalUI('Lỗi: ' + (err.message || err), true);
    }
  });

  // Load RSA-2048 license status on startup
  refreshLicenseStatus();
}

// =========================================================================
// YOUTUBE LINK EMBEDDING (AUTO-DOWNLOAD M4A INTO CACHED SOUND TILE)
// =========================================================================

function parseYouTubeLinks(rawText) {
  const tokens = String(rawText || '')
    .split(/\s+/)
    .map(s => s.replace(/^[ ,;"'<>]+|[ ,;"'<>]+$/g, ''))
    .filter(Boolean);
  const re = /^https?:\/\/(www\.|m\.|music\.)?(youtube\.com\/(watch\?.*v=|shorts\/|live\/|embed\/)|youtu\.be\/)[A-Za-z0-9_-]{8,16}/i;
  const out = [];
  for (const t of tokens) {
    if (re.test(t) && !out.includes(t)) out.push(t);
  }
  return out;
}

function openYouTubeModal(row = 0) {
  const set = getActiveSet();
  if (!set) return;
  if (!isLicensed() && row > 0) {
    openLicenseModal();
    return;
  }
  const existing = set.sounds.filter(s => s.row === row).length;
  const limit = !isLicensed() ? FREE_MAX_ROW1_TRACKS : 10;
  if (existing >= limit) {
    showToast(
      !isLicensed()
        ? 'Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!'
        : `Hàng ${row + 1} đã đầy tối đa 10 bài.`,
      'error'
    );
    if (!isLicensed()) openLicenseModal();
    return;
  }

  const rowSelect = document.getElementById('yt-target-row');
  if (rowSelect) {
    rowSelect.value = String(row);
    Array.from(rowSelect.options).forEach((opt) => {
      const rVal = parseInt(opt.value, 10);
      const locked = !isLicensed() && rVal > 0;
      const base = opt.textContent.replace(' 🔒', '');
      opt.textContent = locked ? `${base} 🔒` : base;
    });
  }
  const statusEl = document.getElementById('yt-status-msg');
  const errEl = document.getElementById('yt-error-msg');
  if (statusEl) statusEl.textContent = '';
  if (errEl) errEl.textContent = '';
  showModalOverlay(document.getElementById('youtube-modal-overlay'));
}

(function bindYouTubeModalEvents() {
  const ytOverlay = document.getElementById('youtube-modal-overlay');
  const ytInput = document.getElementById('yt-url-input');
  const ytRowSel = document.getElementById('yt-target-row');
  const ytStatus = document.getElementById('yt-status-msg');
  const ytError = document.getElementById('yt-error-msg');
  const ytBtnImport = document.getElementById('yt-btn-import');

  document.getElementById('btn-close-yt-modal')?.addEventListener('click', () => hideModalOverlay(ytOverlay));
  document.getElementById('yt-btn-cancel')?.addEventListener('click', () => hideModalOverlay(ytOverlay));

  document.getElementById('yt-btn-paste')?.addEventListener('click', async () => {
    try {
      const clip = await navigator.clipboard.readText();
      if (ytInput && clip) {
        ytInput.value = ytInput.value.trim() ? `${ytInput.value.trim()}\n${clip}` : clip;
      }
    } catch { }
  });

  ytBtnImport?.addEventListener('click', async () => {
    const set = getActiveSet();
    if (!set) return;

    const chosenRow = ytRowSel ? parseInt(ytRowSel.value, 10) : 0;
    if (!isLicensed() && chosenRow > 0) {
      hideModalOverlay(ytOverlay);
      openLicenseModal();
      return;
    }

    const links = parseYouTubeLinks(ytInput ? ytInput.value : '');
    if (links.length === 0) {
      if (ytError) ytError.textContent = 'Vui lòng dán ít nhất 1 link YouTube hợp lệ (youtube.com hoặc youtu.be).';
      return;
    }

    const currentCount = set.sounds.filter(s => s.row === chosenRow).length;
    const limit = !isLicensed() ? FREE_MAX_ROW1_TRACKS : 10;
    const avail = Math.max(0, limit - currentCount);
    if (avail <= 0) {
      if (ytError) ytError.textContent = `Hàng ${chosenRow + 1} đã đủ giới hạn bài.`;
      if (!isLicensed()) openLicenseModal();
      return;
    }

    const queue = links.slice(0, avail);
    if (ytBtnImport) ytBtnImport.disabled = true;
    if (ytError) ytError.textContent = '';

    let added = 0;
    const errors = [];

    for (let i = 0; i < queue.length; i++) {
      const link = queue[i];
      if (ytStatus) ytStatus.textContent = `[${i + 1}/${queue.length}] Đang tải & rút trích âm thanh từ YouTube (lần đầu sẽ tự cài yt-dlp)...`;
      try {
        const res = await invokeTauri('import_youtube_audio', { url: link });
        const bytes = await invokeTauri('read_binary_file', { filePath: res.filePath });
        const uint8 = new Uint8Array(bytes);
        const buf = uint8.buffer.slice(uint8.byteOffset, uint8.byteOffset + uint8.byteLength);
        const lowerPath = String(res.filePath || '').toLowerCase();
        const mime = lowerPath.endsWith('.webm') ? 'audio/webm' : 'audio/mp4';
        const blob = new Blob([buf], { type: mime });

        const soundId = 'sound_' + Math.random().toString(36).substr(2, 9);
        await saveAudioBlob(soundId, blob);
        const decoded = await audioEngine.loadAudioBuffer(soundId, buf.slice(0));

        const existingInRow = set.sounds.filter(s => s.row === chosenRow).length;
        set.sounds.push({
          id: soundId,
          row: chosenRow,
          col: existingInRow,
          name: res.title || `YouTube (${res.videoId})`,
          hotkey: ROW_HOTKEYS[chosenRow][existingInRow] || '',
          playMode: set.defaultPlayMode || 'solo',
          fadeIn: 1.0,
          fadeOut: set.defaultFadeOut || 1.5,
          volume: 1.0,
          loop: false,
          duration: decoded.duration,
          peaks: decoded.peaks,
          color: set.color || '#8B5CF6',
          youtubeUrl: res.sourceUrl
        });
        reindexRowHotkeys(set);
        added++;
      } catch (err) {
        errors.push(err?.message || String(err));
      }
    }

    if (ytBtnImport) ytBtnImport.disabled = false;

    if (added > 0) {
      saveStateToStorage();
      renderCuesStage();
      renderSetsList();
      renderInspector();
      showToast(`Đã nhúng ${added} bài nhạc từ YouTube vào Hàng ${chosenRow + 1}!`, 'success');
    }

    if (errors.length > 0) {
      if (ytError) ytError.textContent = errors.join(' | ');
      if (ytStatus) ytStatus.textContent = '';
    } else {
      if (ytInput) ytInput.value = '';
      hideModalOverlay(ytOverlay);
    }
  });
})();

if (document.readyState === 'loading') {
  window.addEventListener('DOMContentLoaded', initApp);
} else {
  initApp();
}

// IndexedDB storage for sound files and app state

const DB_NAME = 'StageCueDB';
const DB_VERSION = 1;
const STORE_BLOBS = 'audio_blobs';

let dbInstance = null;

export async function initDB() {
  if (dbInstance) return dbInstance;
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = (e) => {
      const db = e.target.result;
      if (!db.objectStoreNames.contains(STORE_BLOBS)) {
        db.createObjectStore(STORE_BLOBS);
      }
    };
    request.onsuccess = (e) => {
      dbInstance = e.target.result;
      resolve(dbInstance);
    };
    request.onerror = (e) => {
      console.error('IndexedDB error:', e);
      reject(e);
    };
  });
}

export async function saveAudioBlob(soundId, blob) {
  const db = await initDB();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE_BLOBS, 'readwrite');
    const store = tx.objectStore(STORE_BLOBS);
    const req = store.put(blob, soundId);
    req.onsuccess = () => resolve();
    req.onerror = (e) => reject(e);
  });
}

export async function getAudioBlob(soundId) {
  const db = await initDB();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE_BLOBS, 'readonly');
    const store = tx.objectStore(STORE_BLOBS);
    const req = store.get(soundId);
    req.onsuccess = (e) => resolve(e.target.result || null);
    req.onerror = (e) => reject(e);
  });
}

export async function deleteAudioBlob(soundId) {
  const db = await initDB();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE_BLOBS, 'readwrite');
    const store = tx.objectStore(STORE_BLOBS);
    const req = store.delete(soundId);
    req.onsuccess = () => resolve();
    req.onerror = (e) => reject(e);
  });
}

export async function saveInstrumentalBlob(soundId, blob) {
  return saveAudioBlob(soundId + '_inst', blob);
}

export async function getInstrumentalBlob(soundId) {
  return getAudioBlob(soundId + '_inst');
}

export async function deleteInstrumentalBlob(soundId) {
  return deleteAudioBlob(soundId + '_inst');
}

import type { FirebaseApp } from 'firebase/app';
import { ensureInitialized, fetchAndActivate, getRemoteConfig, getString, isSupported } from 'firebase/remote-config';
import { CLOUD_FALLBACK_MODEL, SEARCH_GROUNDING_MODEL } from './firebaseConfig';

const storageKey = 'firebaseCloudModels';
const defaults = {
  ai_checkout_model: CLOUD_FALLBACK_MODEL,
  ai_search_model: SEARCH_GROUNDING_MODEL,
};
type ModelKey = keyof typeof defaults;

export function resolveModel(value: unknown, fallback: string): string {
  const candidate = typeof value === 'string' ? value.trim() : '';
  return /^gemini-[a-z0-9][a-z0-9.-]{0,79}$/.test(candidate) ? candidate : fallback;
}

export async function getCloudModel(key: ModelKey): Promise<string> {
  try {
    const cached = await chrome.storage.local.get(storageKey);
    return resolveModel(cached[storageKey]?.[key], defaults[key]);
  } catch {
    return defaults[key];
  }
}

// The browser SDK needs a window when fetching. The MV3 worker reads the
// activated model names from shared extension storage.
export async function refreshCloudModels(app: FirebaseApp): Promise<void> {
  try {
    if (!(await isSupported())) return;
    const config = getRemoteConfig(app);
    config.settings.fetchTimeoutMillis = 5_000;
    config.settings.minimumFetchIntervalMillis = 3_600_000;
    config.defaultConfig = defaults;
    await ensureInitialized(config);
    await cacheModels();
    await fetchAndActivate(config);
    await cacheModels();

    async function cacheModels() {
      await chrome.storage.local.set({
        [storageKey]: {
          ai_checkout_model: getString(config, 'ai_checkout_model'),
          ai_search_model: getString(config, 'ai_search_model'),
        },
      });
    }
  } catch (error) {
    console.warn('SpendPause could not refresh AI model configuration.', error);
  }
}

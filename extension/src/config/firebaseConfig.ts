declare const __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__: string;
declare const __SPENDPAUSE_IS_DEV__: boolean;

export const FIREBASE_CONFIG = {
  projectId: 'spendpause-gh',
  appId: '1:2192585264:web:fc3f3db65208f991b5f3f5',
  storageBucket: 'spendpause-gh.firebasestorage.app',
  apiKey: 'AIzaSyD3zzSg0laI3ju_J8mB-cFpCW9GEEvXUNk',
  authDomain: 'spendpause-gh.firebaseapp.com',
  messagingSenderId: '2192585264',
} as const;

export const CLOUD_FALLBACK_MODEL = 'gemini-3.5-flash-lite';
export const SEARCH_GROUNDING_MODEL = 'gemini-3.5-flash-lite';

export function getAppCheckDebugToken(): string | boolean | null {
  if (typeof __SPENDPAUSE_IS_DEV__ !== 'undefined' && !__SPENDPAUSE_IS_DEV__) {
    return null;
  }
  if (
    typeof __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__ !== 'undefined' &&
    __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__.length > 0
  ) {
    return __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__;
  }
  // Auto-generate a debug token in dev consoles when none was pre-configured.
  return true;
}

declare const __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__: string;
declare const __SPENDPAUSE_IS_DEV__: boolean;

export const FIREBASE_CONFIG = {
  projectId: 'fb-ailogic26vrt-3233',
  appId: '1:906318528266:web:c1c6757fa392896c4a84f3',
  storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
  apiKey: 'AIzaSyDaDmK3XmHOrjmSbUuYs117Fg-C-vC57ls',
  authDomain: 'fb-ailogic26vrt-3233.firebaseapp.com',
  messagingSenderId: '906318528266',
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

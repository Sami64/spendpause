import {
  getAuth,
  signInWithEmailAndPassword,
  createUserWithEmailAndPassword,
  signOut as firebaseSignOut,
  type User,
} from 'firebase/auth';
import {
  getFirestore,
  doc,
  getDoc,
  setDoc,
  collection,
  getDocs,
  query,
  orderBy,
  limit,
} from 'firebase/firestore';
import { ensureFirebaseRuntime } from '../ai/hybridAiService';
import type {
  BudgetSummarySync,
  ExtensionPreferences,
  PausedPurchaseItem,
} from '../core/types';

const STORAGE_KEYS = {
  BUDGET_SUMMARY: 'spendpause_budget_summary',
  PAUSED_ITEMS: 'spendpause_paused_items',
  PENDING_PAUSED_QUEUE: 'spendpause_pending_paused_queue',
  PREFS: 'spendpause_prefs',
  AUTH_PROFILE: 'spendpause_auth_profile',
} as const;

export interface StoredAuthProfile {
  uid: string;
  email: string | null;
}

export async function getPreferences(): Promise<ExtensionPreferences> {
  const stored = await chrome.storage.local.get(STORAGE_KEYS.PREFS);
  const raw = stored[STORAGE_KEYS.PREFS] as Partial<ExtensionPreferences> | undefined;
  return {
    cloudFallbackOptIn: raw?.cloudFallbackOptIn ?? false,
    enabledOrigins: Array.isArray(raw?.enabledOrigins)
      ? raw.enabledOrigins
      : ['http://localhost', 'http://127.0.0.1'],
    disabledOrigins: Array.isArray(raw?.disabledOrigins)
      ? raw.disabledOrigins
      : [],
  };
}

export async function savePreferences(
  patch: Partial<ExtensionPreferences>
): Promise<ExtensionPreferences> {
  const current = await getPreferences();
  const next: ExtensionPreferences = {
    cloudFallbackOptIn: patch.cloudFallbackOptIn ?? current.cloudFallbackOptIn,
    enabledOrigins: patch.enabledOrigins ?? current.enabledOrigins,
    disabledOrigins: patch.disabledOrigins ?? current.disabledOrigins,
  };
  await chrome.storage.local.set({ [STORAGE_KEYS.PREFS]: next });
  return next;
}

export async function isOriginEnabled(origin: string): Promise<boolean> {
  const prefs = await getPreferences();
  if (prefs.disabledOrigins.includes(origin)) {
    return false;
  }
  return prefs.enabledOrigins.some(
    (allowed) => origin === allowed || origin.startsWith(`${allowed}:`)
  );
}

export async function setOriginEnabled(
  origin: string,
  enabled: boolean
): Promise<ExtensionPreferences> {
  const prefs = await getPreferences();
  const enabledSet = new Set(prefs.enabledOrigins);
  const disabledSet = new Set(prefs.disabledOrigins);
  if (enabled) {
    enabledSet.add(origin);
    disabledSet.delete(origin);
  } else {
    enabledSet.delete(origin);
    disabledSet.add(origin);
  }
  return savePreferences({
    enabledOrigins: Array.from(enabledSet),
    disabledOrigins: Array.from(disabledSet),
  });
}

export async function getCachedBudgetSummary(): Promise<BudgetSummarySync | null> {
  const stored = await chrome.storage.local.get(STORAGE_KEYS.BUDGET_SUMMARY);
  return (stored[STORAGE_KEYS.BUDGET_SUMMARY] as BudgetSummarySync | undefined) ?? null;
}

export async function setCachedBudgetSummary(
  summary: BudgetSummarySync | null
): Promise<void> {
  if (!summary) {
    await chrome.storage.local.remove(STORAGE_KEYS.BUDGET_SUMMARY);
  } else {
    await chrome.storage.local.set({ [STORAGE_KEYS.BUDGET_SUMMARY]: summary });
  }
}

export async function getCachedPausedItems(): Promise<PausedPurchaseItem[]> {
  const stored = await chrome.storage.local.get(STORAGE_KEYS.PAUSED_ITEMS);
  const items = stored[STORAGE_KEYS.PAUSED_ITEMS];
  return Array.isArray(items) ? (items as PausedPurchaseItem[]) : [];
}

export async function getStoredAuthProfile(): Promise<StoredAuthProfile | null> {
  const stored = await chrome.storage.local.get(STORAGE_KEYS.AUTH_PROFILE);
  return (stored[STORAGE_KEYS.AUTH_PROFILE] as StoredAuthProfile | undefined) ?? null;
}

export async function clearSyncedCache(): Promise<void> {
  await chrome.storage.local.remove([
    STORAGE_KEYS.BUDGET_SUMMARY,
    STORAGE_KEYS.PAUSED_ITEMS,
    STORAGE_KEYS.PENDING_PAUSED_QUEUE,
  ]);
}

export async function signInWithEmail(
  email: string,
  password: string,
  createAccount = false
): Promise<StoredAuthProfile> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);

  // If switching accounts, wipe previous account's cached summary immediately.
  const prevProfile = await getStoredAuthProfile();
  const cred = createAccount
    ? await createUserWithEmailAndPassword(auth, email, password)
    : await signInWithEmailAndPassword(auth, email, password);

  const user: User = cred.user;
  const profile: StoredAuthProfile = { uid: user.uid, email: user.email };
  if (prevProfile && prevProfile.uid !== user.uid) {
    await clearSyncedCache();
  }
  await chrome.storage.local.set({ [STORAGE_KEYS.AUTH_PROFILE]: profile });
  await refreshBudgetSummaryFromFirestore();
  return profile;
}

export async function signOutAccount(): Promise<void> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);
  await firebaseSignOut(auth);
  await chrome.storage.local.remove(STORAGE_KEYS.AUTH_PROFILE);
  await clearSyncedCache();
}

export async function refreshBudgetSummaryFromFirestore(): Promise<BudgetSummarySync | null> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);
  const uid = auth.currentUser?.uid;
  if (!uid) {
    return getCachedBudgetSummary();
  }

  const db = getFirestore(app);
  const summaryRef = doc(db, 'users', uid, 'sync', 'budgetSummary');
  const snap = await getDoc(summaryRef);

  if (!snap.exists()) {
    // Either never shared or revoked and deleted -> clear stale cache
    await setCachedBudgetSummary(null);
    return null;
  }

  const remote = snap.data() as BudgetSummarySync;
  if (!remote.sharingEnabled) {
    // Confirmed revocation -> clear cached budget values and store revoked marker
    await setCachedBudgetSummary({
      ownerUid: remote.ownerUid,
      sharingEnabled: false,
      revision: remote.revision,
      currency: remote.currency,
      trackedBalanceMinor: null,
      upcomingBillsTotalMinor: 0,
      projectedAfterBillsMinor: null,
      categories: [],
      updatedAt: remote.updatedAt,
    });
    return getCachedBudgetSummary();
  }

  // Preserve newer revision if local cache somehow has a newer one
  const local = await getCachedBudgetSummary();
  if (local && local.ownerUid === remote.ownerUid && local.revision > remote.revision) {
    return local;
  }

  await setCachedBudgetSummary(remote);
  await flushPendingPausedItems();
  await refreshPausedItemsFromFirestore();
  return remote;
}

export async function refreshPausedItemsFromFirestore(): Promise<PausedPurchaseItem[]> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);
  const uid = auth.currentUser?.uid;
  if (!uid) {
    return getCachedPausedItems();
  }

  const db = getFirestore(app);
  const q = query(
    collection(db, 'users', uid, 'pausedItems'),
    orderBy('updatedAt', 'desc'),
    limit(50)
  );
  const snap = await getDocs(q);
  const items: PausedPurchaseItem[] = snap.docs.map(
    (d) => d.data() as PausedPurchaseItem
  );
  await chrome.storage.local.set({ [STORAGE_KEYS.PAUSED_ITEMS]: items });
  return items;
}

export async function savePausedPurchaseItem(
  item: Omit<PausedPurchaseItem, 'ownerUid'>
): Promise<{ saved: PausedPurchaseItem; synced: boolean }> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);
  await auth.authStateReady();
  const storedProfile = await getStoredAuthProfile();
  const ownerUid = auth.currentUser?.uid ?? storedProfile?.uid ?? 'local-unpaired';

  const fullItem: PausedPurchaseItem = {
    ...item,
    ownerUid,
  };

  // Always save locally first so the user sees immediate confirmation
  const existing = await getCachedPausedItems();
  const nextList = [
    fullItem,
    ...existing.filter((entry) => entry.id !== fullItem.id),
  ];
  await chrome.storage.local.set({ [STORAGE_KEYS.PAUSED_ITEMS]: nextList });

  if (!auth.currentUser) {
    await enqueuePendingPausedItem(fullItem);
    return { saved: fullItem, synced: false };
  }

  try {
    const db = getFirestore(app);
    await setDoc(
      doc(db, 'users', auth.currentUser.uid, 'pausedItems', fullItem.id),
      fullItem
    );
    return { saved: fullItem, synced: true };
  } catch {
    await enqueuePendingPausedItem(fullItem);
    return { saved: fullItem, synced: false };
  }
}

async function enqueuePendingPausedItem(item: PausedPurchaseItem): Promise<void> {
  const stored = await chrome.storage.local.get(STORAGE_KEYS.PENDING_PAUSED_QUEUE);
  const queueItems = Array.isArray(stored[STORAGE_KEYS.PENDING_PAUSED_QUEUE])
    ? (stored[STORAGE_KEYS.PENDING_PAUSED_QUEUE] as PausedPurchaseItem[])
    : [];
  const next = [item, ...queueItems.filter((i) => i.id !== item.id)];
  await chrome.storage.local.set({ [STORAGE_KEYS.PENDING_PAUSED_QUEUE]: next });
}

export async function flushPendingPausedItems(): Promise<number> {
  const { app } = ensureFirebaseRuntime();
  const auth = getAuth(app);
  if (!auth.currentUser) return 0;

  const stored = await chrome.storage.local.get(STORAGE_KEYS.PENDING_PAUSED_QUEUE);
  const queueItems = Array.isArray(stored[STORAGE_KEYS.PENDING_PAUSED_QUEUE])
    ? (stored[STORAGE_KEYS.PENDING_PAUSED_QUEUE] as PausedPurchaseItem[])
    : [];
  if (queueItems.length === 0) return 0;

  const db = getFirestore(app);
  const remaining: PausedPurchaseItem[] = [];
  let flushed = 0;

  for (const item of queueItems) {
    const syncedItem: PausedPurchaseItem = {
      ...item,
      ownerUid: auth.currentUser.uid,
    };
    try {
      await setDoc(
        doc(db, 'users', auth.currentUser.uid, 'pausedItems', syncedItem.id),
        syncedItem
      );
      flushed += 1;
    } catch {
      remaining.push(item);
    }
  }

  await chrome.storage.local.set({ [STORAGE_KEYS.PENDING_PAUSED_QUEUE]: remaining });
  return flushed;
}

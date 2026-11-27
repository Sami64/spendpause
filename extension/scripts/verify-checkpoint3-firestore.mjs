import { initializeApp } from 'firebase/app';
import { getAuth, signInAnonymously, deleteUser } from 'firebase/auth';
import { getFirestore, doc, setDoc, getDoc, deleteDoc } from 'firebase/firestore';

const firebaseConfig = {
  projectId: 'fb-ailogic26vrt-3233',
  appId: '1:906318528266:web:c1c6757fa392896c4a84f3',
  storageBucket: 'fb-ailogic26vrt-3233.firebasestorage.app',
  apiKey: 'AIzaSyDaDmK3XmHOrjmSbUuYs117Fg-C-vC57ls',
  authDomain: 'fb-ailogic26vrt-3233.firebaseapp.com',
  messagingSenderId: '906318528266',
};

const app = initializeApp(firebaseConfig);
const auth = getAuth(app);
const db = getFirestore(app);

console.log('1. Signing in temporary test user via Firebase Auth...');
const cred = await signInAnonymously(auth);
const uid = cred.user.uid;
console.log('   Signed in uid:', uid);

const summaryRef = doc(db, 'users', uid, 'sync', 'budgetSummary');
const pausedRef = doc(db, 'users', uid, 'pausedItems', 'pause_verify_1');

try {
  console.log('2. Writing valid opt-in budgetSummary (GH₵620, rev 1)...');
  await setDoc(summaryRef, {
    ownerUid: uid,
    sharingEnabled: true,
    revision: 1,
    currency: 'GHS',
    trackedBalanceMinor: 62000,
    upcomingBillsTotalMinor: 0,
    projectedAfterBillsMinor: 62000,
    categories: [
      {
        id: 'shopping',
        name: 'Shopping',
        period: 'monthly',
        periodKey: '2026-11',
        spentMinor: 22000,
        limitMinor: 25000,
      },
    ],
    updatedAt: new Date().toISOString(),
  });
  const snap = await getDoc(summaryRef);
  if (!snap.exists() || snap.data().trackedBalanceMinor !== 62000) {
    throw new Error('Failed to read back budgetSummary');
  }
  console.log('   budgetSummary write & read verified: trackedBalanceMinor =', snap.data().trackedBalanceMinor);

  console.log('3. Writing valid pausedItem (GH₵100 Studio Lite Wireless Earbuds)...');
  const nowIso = new Date().toISOString();
  const remindIso = new Date(Date.now() + 24 * 3600 * 1000).toISOString();
  await setDoc(pausedRef, {
    id: 'pause_verify_1',
    ownerUid: uid,
    title: 'Studio Lite Wireless Earbuds',
    merchant: 'SpendPause Market',
    amountMinor: 10000,
    currency: 'GHS',
    category: 'Shopping',
    status: 'waiting',
    sourceClient: 'chrome',
    inferenceSource: 'IN_CLOUD',
    modelName: 'gemini-3.5-flash-lite',
    productUrl: 'http://localhost:8787/checkout.html',
    createdAt: nowIso,
    remindAt: remindIso,
    updatedAt: nowIso,
  });
  const pSnap = await getDoc(pausedRef);
  if (!pSnap.exists() || pSnap.data().amountMinor !== 10000) {
    throw new Error('Failed to read back pausedItem');
  }
  console.log('   pausedItem write & read verified:', pSnap.data().title, pSnap.data().status);

  console.log('4. Verifying monotonic revision rule rejects stale revision (rev 0 < rev 1)...');
  let staleRejected = false;
  try {
    await setDoc(summaryRef, {
      ownerUid: uid,
      sharingEnabled: true,
      revision: 0,
      currency: 'GHS',
      trackedBalanceMinor: 70000,
      upcomingBillsTotalMinor: 0,
      projectedAfterBillsMinor: 70000,
      categories: [],
      updatedAt: new Date().toISOString(),
    });
  } catch (err) {
    staleRejected = String(err.code || err.message).includes('permission-denied');
  }
  if (!staleRejected) throw new Error('Expected stale revision to be rejected by rules');
  console.log('   Stale revision properly rejected (permission-denied).');

  console.log('5. Verifying local-only ledger isolation denies users/{uid}/accounts and transactions...');
  let ledgerDenied = false;
  try {
    await setDoc(doc(db, 'users', uid, 'accounts', 'acc_bank'), { balance: 55000 });
  } catch (err) {
    ledgerDenied = String(err.code || err.message).includes('permission-denied');
  }
  if (!ledgerDenied) throw new Error('Expected accounts collection to be denied');
  console.log('   Disallowed local-only accounts write properly denied (permission-denied).');

  console.log('6. Verifying cross-user isolation denies writing to another user path...');
  let crossUserDenied = false;
  try {
    await setDoc(doc(db, 'users', 'different_user_uid', 'sync', 'budgetSummary'), {
      ownerUid: 'different_user_uid',
      sharingEnabled: true,
      revision: 1,
      currency: 'GHS',
      trackedBalanceMinor: 100,
      upcomingBillsTotalMinor: 0,
      projectedAfterBillsMinor: 100,
      categories: [],
      updatedAt: new Date().toISOString(),
    });
  } catch (err) {
    crossUserDenied = String(err.code || err.message).includes('permission-denied');
  }
  if (!crossUserDenied) throw new Error('Expected cross-user write to be denied');
  console.log('   Cross-user access properly denied (permission-denied).');

  console.log('7. Verifying revocation update (sharingEnabled=false, rev 2)...');
  await setDoc(summaryRef, {
    ownerUid: uid,
    sharingEnabled: false,
    revision: 2,
    currency: 'GHS',
    trackedBalanceMinor: null,
    upcomingBillsTotalMinor: 0,
    projectedAfterBillsMinor: null,
    categories: [],
    updatedAt: new Date().toISOString(),
  });
  const revSnap = await getDoc(summaryRef);
  if (revSnap.data().sharingEnabled !== false || revSnap.data().trackedBalanceMinor !== null) {
    throw new Error('Revocation update failed');
  }
  console.log('   Revocation verified.');
} finally {
  await deleteDoc(summaryRef).catch(() => {});
  await deleteDoc(pausedRef).catch(() => {});
  await deleteUser(cred.user).catch(() => {});
}

console.log('ALL CHECKPOINT 3 LIVE FIRESTORE AUTH + OWNER-SCOPED RULES CHECKS PASSED!');
process.exit(0);

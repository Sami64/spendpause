import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../domain/models.dart';

abstract class SpendPauseSyncGateway {
  String? get currentUid;
  String? get currentEmail;
  bool get isSignedIn;

  Future<({String uid, String? email})> signIn({
    required String email,
    required String password,
    bool createAccount = false,
  });

  Future<void> signOut();

  Future<void> publishBudgetSummary(Map<String, Object?> payload);

  Future<void> revokeBudgetSummary({
    required int nextRevision,
    required String currency,
  });

  Future<void> pushPausedItem(PausedPurchase item);

  Future<List<PausedPurchase>> pullPausedItems();
}

class FirebaseSpendPauseSyncGateway implements SpendPauseSyncGateway {
  FirebaseSpendPauseSyncGateway({
    this.auth,
    this.firestore,
  });

  final FirebaseAuth? auth;
  final FirebaseFirestore? firestore;

  FirebaseAuth get _resolvedAuth => auth ?? FirebaseAuth.instance;
  FirebaseFirestore get _resolvedDb => firestore ?? FirebaseFirestore.instance;

  @override
  String? get currentUid {
    try {
      return _resolvedAuth.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  @override
  String? get currentEmail {
    try {
      return _resolvedAuth.currentUser?.email;
    } catch (_) {
      return null;
    }
  }

  @override
  bool get isSignedIn => currentUid != null;

  @override
  Future<({String uid, String? email})> signIn({
    required String email,
    required String password,
    bool createAccount = false,
  }) async {
    final cred = createAccount
        ? await _resolvedAuth.createUserWithEmailAndPassword(
            email: email.trim(),
            password: password,
          )
        : await _resolvedAuth.signInWithEmailAndPassword(
            email: email.trim(),
            password: password,
          );
    final user = cred.user!;
    return (uid: user.uid, email: user.email);
  }

  @override
  Future<void> signOut() async {
    await _resolvedAuth.signOut();
  }

  @override
  Future<void> publishBudgetSummary(Map<String, Object?> payload) async {
    final uid = currentUid;
    if (uid == null) return;
    final ref = _resolvedDb
        .collection('users')
        .doc(uid)
        .collection('sync')
        .doc('budgetSummary');

    // Preserve newer revision if another device wrote a higher revision
    final existing = await ref.get();
    final remoteRevision = (existing.data()?['revision'] as num?)?.toInt() ?? 0;
    final localRevision = (payload['revision'] as num?)?.toInt() ?? 1;
    final safePayload = Map<String, Object?>.from(payload);
    if (localRevision <= remoteRevision) {
      safePayload['revision'] = remoteRevision + 1;
    }
    safePayload['ownerUid'] = uid;
    await ref.set(safePayload);
  }

  @override
  Future<void> revokeBudgetSummary({
    required int nextRevision,
    required String currency,
  }) async {
    final uid = currentUid;
    if (uid == null) return;
    final ref = _resolvedDb
        .collection('users')
        .doc(uid)
        .collection('sync')
        .doc('budgetSummary');
    await ref.set({
      'ownerUid': uid,
      'sharingEnabled': false,
      'revision': nextRevision,
      'currency': currency.toUpperCase(),
      'trackedBalanceMinor': null,
      'upcomingBillsTotalMinor': 0,
      'projectedAfterBillsMinor': null,
      'categories': <Map<String, Object?>>[],
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  @override
  Future<void> pushPausedItem(PausedPurchase item) async {
    final uid = currentUid;
    if (uid == null) return;
    final owned = item.copyWith(ownerUid: uid);
    await _resolvedDb
        .collection('users')
        .doc(uid)
        .collection('pausedItems')
        .doc(owned.id)
        .set(owned.toFirestoreMap());
  }

  @override
  Future<List<PausedPurchase>> pullPausedItems() async {
    final uid = currentUid;
    if (uid == null) return const [];
    final snap = await _resolvedDb
        .collection('users')
        .doc(uid)
        .collection('pausedItems')
        .orderBy('updatedAt', descending: true)
        .limit(50)
        .get();

    return snap.docs
        .map((doc) => PausedPurchase.fromFirestoreMap(doc.data()))
        .toList();
  }
}

/// Offline / test-safe no-op sync gateway so mobile tests run without network.
class NoopSyncGateway implements SpendPauseSyncGateway {
  String? _uid;
  String? _email;
  Map<String, Object?>? lastPublishedSummary;
  final Map<String, PausedPurchase> remotePaused = {};

  @override
  String? get currentUid => _uid;

  @override
  String? get currentEmail => _email;

  @override
  bool get isSignedIn => _uid != null;

  @override
  Future<({String uid, String? email})> signIn({
    required String email,
    required String password,
    bool createAccount = false,
  }) async {
    _uid = 'test_${email.hashCode.abs()}';
    _email = email;
    return (uid: _uid!, email: _email);
  }

  @override
  Future<void> signOut() async {
    _uid = null;
    _email = null;
  }

  @override
  Future<void> publishBudgetSummary(Map<String, Object?> payload) async {
    lastPublishedSummary = Map<String, Object?>.from(payload);
  }

  @override
  Future<void> revokeBudgetSummary({
    required int nextRevision,
    required String currency,
  }) async {
    lastPublishedSummary = {
      'ownerUid': _uid ?? '',
      'sharingEnabled': false,
      'revision': nextRevision,
      'currency': currency,
      'trackedBalanceMinor': null,
      'upcomingBillsTotalMinor': 0,
      'projectedAfterBillsMinor': null,
      'categories': <Map<String, Object?>>[],
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
  }

  @override
  Future<void> pushPausedItem(PausedPurchase item) async {
    remotePaused[item.id] = item;
  }

  @override
  Future<List<PausedPurchase>> pullPausedItems() async {
    return remotePaused.values.toList();
  }
}

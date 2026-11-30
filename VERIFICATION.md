> The results below were recorded against the hackathon Firebase project. The app now targets the personal project, `spendpause-gh`. Re-run cloud inference, App Check, and sync checks there before distributing judge builds.

# SpendPause Verification Status & Evidence

This document records verified runtime checks, automated test outputs, and remaining checks that require interactive browser steps, physical mobile hardware, or Firebase billing/provider upgrades.

## Platform Readiness Matrix

| Platform / Target | SDK & Model Configuration | App Check | On-Device Offline Check | Cloud Fallback Online Check | Status |
|---|---|---|---|---|---|
| **Chrome Extension (Desktop)** | `firebase` v12.11 (`@firebase/ai` v2.16.0) · Local: Chrome 158 Prompt API (`gemini-nano`) · Cloud: `gemini-3.5-flash-lite` | Registered Debug Token (private, gitignored) — **Verified active (`Active (debug)`) + enforced on `fb-ailogic26vrt-3233`** | **Verified in Chrome 158 Side Panel** (`Prompt API / Nano: available (offline ready)` · `Inference Source: On-device AI (ON_DEVICE · gemini-nano)` · `Studio Lite Wireless Earbuds`, `GH₵100 (GHS)` → `GH₵520 after purchase`) | **Verified live** (`InferenceMode.PREFER_ON_DEVICE` -> `inferenceSource: in_cloud`, `amountMinor: 10000`, `GHS`, `Shopping`, GH₵620 -> GH₵520 + Google Search grounding `Find a cheaper option`) | **Qualifying platform verified** (on-device Gemini Nano, cloud fallback + App Check, Search grounding, live sample store checkout card & `Wait 24 hours` sync) |
| **Android (Flutter + Kotlin)** | Firebase BoM `35.2.0`, `firebase-ai:18.2.0`, `firebase-ai-ondevice:16.0.0-beta08` · Local: AICore `OnDeviceModelOption.PREVIEW` (Gemini Nano 4) · Cloud: `gemini-3.5-flash-lite` | `DebugAppCheckProviderFactory` (debug) / Play Integrity (release) | **Pending physical supported Android device** (Pixel 9+ with AICore Developer Preview enrolled) | **Pending physical Android device or emulator** with registered Android debug token | `flutter analyze` 0 issues, **22/22 Flutter tests pass** (Android device compilation/runtime check skipped — no Android hardware attached) |
| **iOS (Flutter + Swift)** | `FirebaseAILogic` via FlutterFire SPM (`firebase_ai` / `firebase-ios-sdk`) · Local: `FirebaseAI.SystemLanguageModel.default` (Apple Foundation Models) + Apple Vision OCR + `ShareExtension.appex` · Cloud: `gemini-3.5-flash-lite` | `AppCheckDebugProviderFactory` / `AppleDebugProvider` (`DEBUG` or `--dart-define=SPENDPAUSE_APP_CHECK_DEBUG=true`) / `AppAttestProvider` (release) | **Verified live on physical iPhone 16 (`charles`, `iPhone17,3`)**: iOS Share Extension + Apple Vision OCR + `spendpause://share` handoff, opt-in notifications, pairing/sync, `Paused` tab Chrome sync, and offline `Check a purchase` (`GH₵100 fixture`) | **Pending Firebase Console registration** of `charles`'s iOS App Check debug token UUID (Personal Team Release build uses `AppAttest`, which requires paid Apple Developer Program and returns HTTP 400 `FAILED_PRECONDITION` until debug token is added) | **Physical iPhone (`charles`) core flows verified**; `flutter analyze` 0 issues, **22/22 Flutter tests pass** |

---

## Checkpoint-by-Checkpoint Verification Evidence

### Checkpoint 0 — Prove the Firebase runtime
- **Project**: `fb-ailogic26vrt-3233` (`Firebase AI Logic 3-3233`, Project Number `906318528266`, hackathon account `devstar3233@gcplab.me`).
- **Registered Apps (configured via `flutterfire configure`)**:
  - Web / Chrome Extension: `1:906318528266:web:c1c6757fa392896c4a84f3`
  - Android: `1:906318528266:android:268c24e67b0a093e4a84f3` (`com.spendpause.app`)
  - iOS: `1:906318528266:ios:fa0d78369c6607764a84f3` (`com.spendpause.app`)
- **Backend & Rules Verification on `fb-ailogic26vrt-3233`**:
  - Deployed Firebase Auth (`anonymous`, `email/password`) and Cloud Firestore (`(default)`, `STANDARD` edition, `nam5`) with strict owner-scoped `firestore.rules` & `firestore.indexes.json`.
  - **Live Auth + Firestore Rules (`node extension/scripts/verify-checkpoint3-firestore.mjs`)**: **7/7 passed** on `fb-ailogic26vrt-3233`.
  - **Live Firebase AI Logic + App Check + Google Search Grounding (`fb-ailogic26vrt-3233`)**:
    - App Check debug token exchange: `App Check token issued: true`
    - `PREFER_ON_DEVICE` cloud fallback (`gemini-3.5-flash-lite`): `inferenceSource: in_cloud`, `amountMinor: 10000`, `GHS`, `Shopping`, GH₵620 → **GH₵520**
    - Google Search grounding (`gemini-3.5-flash-lite` + `tools: [{ googleSearch: {} }]`): **918 chars, 4 grounded web source chunks, `searchEntryPoint.renderedContent: true`**!
- **Live Verification (`node extension/scripts/verify-checkpoint0.mjs`)**:
  ```text
  1. Verifying Firebase App Check token exchange...
     App Check token issued: true
  2. Testing PREFER_ON_DEVICE automatic cloud fallback (local LanguageModel unavailable)...
     inferenceSource: in_cloud (expected: in_cloud)
     parsed JSON: {"productTitle":"Studio Lite Wireless Earbuds","merchantName":"SpendPause Market","currency":"GHS","suggestedCategory":"Shopping","confidence":0.99,"amountMinor":10000}
     budget check (GH₵620 - GH₵100): 520 GHS
  ```
- **Privacy Guard Verification**:
  - Verified `@firebase/ai` v2.16 skips `ChromeAdapter` when `globalThis.LanguageModel` is absent; added explicit local-readiness guard in `extension/src/ai/hybridAiService.ts` so `ONLY_ON_DEVICE` / cloud opt-out NEVER triggers a network call.
- **Chrome 158 On-Device Gemini Nano Evidence (2026-11-24)**:
  - Browser: Google Chrome `158.0.8127.36` on macOS 27.2.1 (arm64), unpacked extension `extension/dist/` (`SpendPause 1.0.0`).
  - Side Panel diagnostics: `Prompt API / Nano: available (offline ready)`, `App Check: Active (debug)`.
  - GH₵100 fixture result against GH₵620 tracked summary:
    - Product: `Studio Lite Wireless Earbuds`
    - Parsed Amount: `GH₵100 (GHS)`
    - Inference Source: **`On-device AI (ON_DEVICE · gemini-nano)`**
    - Budget Impact: **`GH₵520 after purchase`** (matches cloud fallback math identically).
- **Pending / Remaining Device Checks**:
  - [x] Chrome 158 offline check verified in Side Panel (`ON_DEVICE · gemini-nano`, `GH₵520 after purchase`).
  - [ ] Physical Android (Nano 4 AICore) offline + online fallback capture.
  - [ ] Register `charles`'s printed iOS App Check debug token UUID in Firebase Console (`fb-ailogic26vrt-3233` → iOS app `1:906318528266:ios:fa0d78369c6607764a84f3` → **Manage debug tokens**) to enable live iOS cloud fallback + `Find a cheaper option` on `charles`.

### Checkpoint 1 — Account setup and spending record (`mobile/`)
- **Automated Verification (`cd mobile && flutter analyze && flutter test`)**:
  - `flutter analyze`: **0 issues found**.
  - **22/22 Flutter tests pass**, including `checkpoint1_ledger_test.dart` (**3/3**), `onboarding_receipt_import_test.dart` (**1/1**), & `onboarding_bills_limits_test.dart` (**1/1**) — verifying opening balances (Bank GH₵550 + MoMo GH₵100 + Cash GH₵50 = **GH₵700 tracked**, empty transaction history), **None right now** / optional upcoming bills, optional category limits, optional payday (`1–31`), and optional receipt import during onboarding setup, real SQLite (`sqflite_common_ffi`) persistence across database close & reopen, spending-only mode transitioning cleanly once balances exist, multi-currency separation (GHS vs USD never summed), income, refunds, transfers preserving total with separate fees, edited confirmed entries, and balance reconciliation.

### Checkpoint 2 — Mobile actions on Android and iPhone (`mobile/`)
- **Automated Verification (`checkpoint2_mobile_actions_test.dart`, `pending_drafts_queue_test.dart`, `receipt_ocr_fallback_test.dart`, `share_sheet_handoff_test.dart`)**:
  - Verified GH₵80 receipt draft keeps tracked balance at **GH₵700** until confirmed, updates once to **GH₵620** upon confirmation, idempotent retry prevents double-debit, duplicate email receipt attaches without debiting again (`attachedReceiptHashes.length == 2`, balance stays **GH₵620**), **Pending Receipt Drafts Queue** (`Review & confirm` + `Discard`), GH₵100 purchase check projects **GH₵520** and keeps **GH₵620** while paused, source provenance badges (`Processed on this device` vs `Entered manually`, `On-device AI` vs `Cloud fallback`), and cloud-eligible sanitizer strips balances/cards/emails.
- **Physical Device Verification (`charles`, iPhone 16)**:
  - [x] **iOS Share Sheet (`ShareExtension.appex`) + Apple Vision OCR + `spendpause://share` handoff** verified live on physical `charles` (cold start & warm resume into SpendPause review flow).
  - [x] **Offline `Check a purchase` (`GH₵100 fixture`)** verified live on physical `charles`.
  - [ ] Physical Android device check (Gemini Nano 4 multimodal + Android Share Intent + Kotlin notifications — not yet compiled/tested on Android hardware).

### Checkpoint 3 — Pairing and automatic Chrome checkout (`firebase/`, `extension/`)
- **Live Firestore Auth & Owner-Scoped Rules Verification (`node extension/scripts/verify-checkpoint3-firestore.mjs`)**:
  - Deployed `firebase/firestore.rules`, `firebase/firestore.indexes.json`, and Firebase Auth (`email/password`, `anonymous`) to `fb-ailogic26vrt-3233`.
  - Verified live (**7/7 passed**):
    1. Valid `users/{uid}/sync/budgetSummary` write/read (`trackedBalanceMinor = 62000`): **ALLOWED**.
    2. Valid `users/{uid}/pausedItems/{id}` write/read (`GH₵100 Studio Lite Wireless Earbuds`, `waiting`): **ALLOWED**.
    3. Stale revision overwrite (`rev 0 < rev 1`): **DENIED (`permission-denied`)**.
    4. Disallowed local-only ledger path (`users/{uid}/accounts/acc_bank`): **DENIED (`permission-denied`)**.
    5. Cross-user write (`users/different_user_uid/...`): **DENIED (`permission-denied`)**.
    6. Revocation (`sharingEnabled: false`, `trackedBalanceMinor: null`, `rev 2`): **ALLOWED**.
- **Live Cross-Platform Walkthrough (`charles` ↔ Chrome Extension)**:
  - Verified live pairing between **iPhone 16 (`charles`)** and unpacked Chrome Extension (`extension/dist/`) against `http://127.0.0.1:8787/checkout.html`: opt-in budget summary sync, live automatic checkout card (`Enable & check this store`), **`Wait 24 hours`** sync appearing under `charles`'s **Paused** tab (`Sync Chrome items`), and **`Find a cheaper option`** in Chrome Side Panel.
- **Extension Unit & Build Verification (`cd extension && npm run typecheck && npm test && npm run build`)**:
  - `tsc --noEmit`: **0 errors**.
  - `vitest run`: **8/8 passed** (`tests/core.test.ts` — GHS minor units, range rejection, allowlist sanitizer, GH₵620 -> GH₵520 projection, GH₵220/GH₵250 + GH₵60 -> GH₵30 over limit, stale >24h / revoked / currency mismatch handling).
  - Unpacked MV3 build generated at `extension/dist/` with real PNG icons (`16x16`, `48x48`, `128x128`) and branded sample store fixtures at `fixtures/sample-store/` (`product.html`, `checkout.html`, `ambiguous-checkout.html`).

### Checkpoint 4 — Bills, budgets, and spending review (`mobile/`)
- **Automated & Device Verification (`checkpoint4_bills_budgets_review_test.dart`, `notifications_opt_in_test.dart`)**:
  - Verified GH₵220 Shopping against GH₵250 monthly limit shows **GH₵30 remaining**, GH₵60 checkout projects **GH₵30 over**, GH₵300 bill against GH₵585 tracked projects **GH₵285 remaining**, marking paid atomically leaves **GH₵285 tracked** and closes the obligation, and December month rollover carries forward **GH₵285** beginning balance while resetting Shopping spent to **GH₵0** and unlocking prior-period comparison.
  - Opt-in local phone notifications (category limit 80%/100%+ alerts, upcoming bill reminders + cancel-on-paid, 24h pause reminders + cancel-on-bought/dismiss, `sendTestNotification`) verified in `notifications_opt_in_test.dart` and deployed to `charles` via `UserNotifications`; Android `SpendPauseNotificationReceiver.kt` implementation awaits Android hardware testing.

### Checkpoint 5 — Online alternatives and optional inbox import (`mobile/`, `extension/`)
- **Verification**:
  - `Find a cheaper option` invokes a separate Firebase cloud Gemini request (`gemini-3.5-flash-lite`) with Google Search grounding (`tools: [{ googleSearch: {} }]` / `Tool.googleSearch()` / `.googleSearch()`), displays `Online search` badge, source links, and Search Suggestions (`renderedContent`), and shows a clear retry state on error.
  - Live grounding verified against `fb-ailogic26vrt-3233` via both `node extension/scripts/verify-checkpoint0.mjs` (`searchEntryPoint: true`, 3–4 grounded chunks) and the live Chrome Side Panel (`Find a cheaper option`). Retry UX verified live on `charles` prior to iOS debug token registration.
  - Shared/pasted receipt review and iOS `ShareExtension` receipt/URL capture verified; paused items support `waiting`, `bought`, `dismissed` statuses and explicit goal set-aside contributions. Note: optional email connection toggle (`settings_pairing_screen.dart`) currently persists connection state/address locally (full Gmail OAuth inbox fetch not yet wired).

### Checkpoint 6 — Integrated build & packaging
- **Integrated Verification**:
  - `cd mobile && flutter analyze && flutter test`: **0 issues**, **22/22 passed** (`checkpoint3_5_sync_search_widget_test.dart`, `pending_drafts_queue_test.dart`, `notifications_opt_in_test.dart`, `share_sheet_handoff_test.dart`, etc.).
  - `cd extension && npm run typecheck && npm test`: **0 errors**, **8/8 passed**.
  - Live Chrome Extension ↔ `charles` walkthrough completed against `fixtures/sample-store/`.
- **Packaging**:
  - Open-source MIT [LICENSE](LICENSE), reproducible setup [README.md](README.md), shared [contracts/](contracts/), fictional [fixtures/](fixtures/), and `.gitignore` verified so zero debug tokens are tracked in git.

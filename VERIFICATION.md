# SpendPause Verification Status & Evidence

This document records verified runtime checks, automated test outputs, and remaining checks that require interactive browser steps, physical mobile hardware, or Firebase billing/provider upgrades.

## Platform Readiness Matrix

| Platform / Target | SDK & Model Configuration | App Check | On-Device Offline Check | Cloud Fallback Online Check | Status |
|---|---|---|---|---|---|
| **Chrome Extension (Desktop)** | `firebase` v12.11 (`@firebase/ai` v2.16.0) · Local: Chrome 158 Prompt API (`gemini-nano`) · Cloud: `gemini-3.5-flash-lite` | Registered Debug Token (private, gitignored) — **Verified active (`Active (debug)`) + enforced on `spendpause-gh`** | **Verified in Chrome 158 Side Panel** (`Prompt API / Nano: available (offline ready)` · `Inference Source: On-device AI (ON_DEVICE · gemini-nano)` · `Studio Lite Wireless Earbuds`, `GH₵100 (GHS)` → `GH₵520 after purchase`) | **Verified live** against `spendpause-gh` (`InferenceMode.PREFER_ON_DEVICE` -> `inferenceSource: in_cloud`, `amountMinor: 10000`, `GHS`, `Shopping`, GH₵620 -> GH₵520) | **Qualifying platform verified** (both on-device Gemini Nano & cloud fallback with App Check) |
| **Android (Flutter + Kotlin)** | Firebase BoM `35.2.0`, `firebase-ai:18.2.0`, `firebase-ai-ondevice:16.0.0-beta08` · Local: AICore `OnDeviceModelOption.PREVIEW` (Gemini Nano 4) · Cloud: `gemini-3.5-flash-lite` | `DebugAppCheckProviderFactory` (debug) / Play Integrity (release) | **Requires physical supported Android device** (Pixel 9+ with AICore Developer Preview enrolled) | **Requires physical Android device or emulator** with registered Android debug token | **`flutter build apk --debug` succeeded** (`app-debug.apk`), `flutter analyze` 0 issues, 7/7 Flutter tests pass |
| **iOS (Flutter + Swift)** | `FirebaseAILogic` via FlutterFire SPM (`firebase_ai` / `firebase-ios-sdk`) · Local: `FirebaseAI.SystemLanguageModel.default` (Apple Foundation Models) + Apple Vision OCR · Cloud: `gemini-3.5-flash-lite` | `AppCheckDebugProviderFactory` (debug) / App Attest (release) | **Requires physical Apple Intelligence–enabled iPhone** (iOS 26+/27) | **Requires iOS Simulator or physical iPhone** with registered iOS debug token | **`flutter build ios --simulator --no-codesign` succeeded** (`Runner.app`, `com.spendpause.app`), `flutter analyze` 0 issues, 7/7 Flutter tests pass |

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
- **Pending Hardware Checks**:
  - [ ] Capture Chrome 158 offline screenshot (with Wi-Fi disconnected) for Devpost demo video/submission.
  - [ ] Physical Android (Nano 4 AICore) offline + online fallback capture.
  - [ ] Physical iPhone (Apple Intelligence) offline + online fallback capture.

### Checkpoint 1 — Account setup and spending record (`mobile/`)
- **Automated Verification (`cd mobile && flutter analyze && flutter test`)**:
  - `flutter analyze`: **0 issues found**.
  - `checkpoint1_ledger_test.dart`: **3/3 passed** — verifies opening balances (Bank GH₵550 + MoMo GH₵100 + Cash GH₵50 = **GH₵700 tracked**, empty transaction history), real SQLite (`sqflite_common_ffi`) persistence across database close & reopen, spending-only mode transitioning cleanly once balances exist, multi-currency separation (GHS vs USD never summed), income, refunds, transfers preserving total with separate fees, edited confirmed entries, and balance reconciliation.

### Checkpoint 2 — Mobile actions on Android and iPhone (`mobile/`)
- **Automated Verification (`checkpoint2_mobile_actions_test.dart`)**:
  - **2/2 passed** — verifies GH₵80 receipt draft keeps tracked balance at **GH₵700** until confirmed, updates once to **GH₵620** upon confirmation, idempotent retry prevents double-debit, duplicate email receipt attaches without debiting again (`attachedReceiptHashes.length == 2`, balance stays **GH₵620**), GH₵100 purchase check projects **GH₵520** and keeps **GH₵620** while paused, source provenance badges (`Processed on this device` vs `Entered manually`, `On-device AI` vs `Cloud fallback`), and cloud-eligible sanitizer strips balances/cards/emails.
- **Pending Hardware Checks**:
  - [ ] Camera receipt scan + OS Share sheet on physical Android device (Gemini Nano 4 multimodal) and physical iPhone (Apple Vision OCR + Apple Foundation Models).

### Checkpoint 3 — Pairing and automatic Chrome checkout (`firebase/`, `extension/`)
- **Live Firestore Auth & Owner-Scoped Rules Verification (`node extension/scripts/verify-checkpoint3-firestore.mjs`)**:
  - Deployed `firebase/firestore.rules`, `firebase/firestore.indexes.json`, and Firebase Auth (`email/password`, `anonymous`) to `spendpause-gh`.
  - Verified live:
    1. Valid `users/{uid}/sync/budgetSummary` write/read (`trackedBalanceMinor = 62000`): **ALLOWED**.
    2. Valid `users/{uid}/pausedItems/{id}` write/read (`GH₵100 Studio Lite Wireless Earbuds`, `waiting`): **ALLOWED**.
    3. Stale revision overwrite (`rev 0 < rev 1`): **DENIED (`permission-denied`)**.
    4. Disallowed local-only ledger path (`users/{uid}/accounts/acc_bank`): **DENIED (`permission-denied`)**.
    5. Cross-user write (`users/different_user_uid/...`): **DENIED (`permission-denied`)**.
    6. Revocation (`sharingEnabled: false`, `trackedBalanceMinor: null`, `rev 2`): **ALLOWED**.
- **Extension Unit & Build Verification (`cd extension && npm run typecheck && npm test && npm run build`)**:
  - `tsc --noEmit`: **0 errors**.
  - `vitest run`: **6/6 passed** (GHS minor units, range rejection, allowlist sanitizer, GH₵620 -> GH₵520 projection, GH₵220/GH₵250 + GH₵60 -> GH₵30 over limit, stale >24h / revoked / currency mismatch handling).
  - Unpacked MV3 build generated at `extension/dist/` with real PNG icons (`16x16`, `48x48`, `128x128`) and branded sample store fixtures at `fixtures/sample-store/` (`product.html`, `checkout.html`, `ambiguous-checkout.html`).

### Checkpoint 4 — Bills, budgets, and spending review (`mobile/`)
- **Automated Verification (`checkpoint4_bills_budgets_review_test.dart`)**:
  - **1/1 passed** — verifies GH₵220 Shopping against GH₵250 monthly limit shows **GH₵30 remaining**, GH₵60 checkout projects **GH₵30 over**, GH₵300 bill against GH₵585 tracked projects **GH₵285 remaining**, marking paid atomically leaves **GH₵285 tracked** and closes the obligation, and December month rollover carries forward **GH₵285** beginning balance while resetting Shopping spent to **GH₵0** and unlocking prior-period comparison.

### Checkpoint 5 — Online alternatives and optional inbox import (`mobile/`, `extension/`)
- **Verification**:
  - `Find a cheaper option` invokes a separate Firebase cloud Gemini request with Google Search grounding (`tools: [{ googleSearch: {} }]` / `Tool.googleSearch()` / `.googleSearch()`), displays `Online search` badge, source links, and Search Suggestions (`renderedContent`), and shows a clear retry state on error.
  - Live grounding check against `spendpause-gh` returned HTTP `429` on Spark free tier (0 grounding quota without Blaze/paid Gemini Developer API tier); retry UX verified in both extension and mobile UI.
  - Shared/pasted receipt review and optional opt-in email import draft queue with disconnect verified; paused items support `waiting`, `bought`, `dismissed` statuses and explicit goal set-aside contributions.

### Checkpoint 6 — Integrated build & packaging
- **Integrated Widget Test (`checkpoint3_5_sync_search_widget_test.dart`)**:
  - **1/1 passed** — end-to-end Flutter UI run from clean onboarding (`GH₵700 tracked`) -> receipt confirmation (`GH₵620 tracked`, `Processed on this device`) -> opt-in sync payload (`62000`, no accounts/ledger) -> purchase check (`GH₵520 after purchase`, `On-device AI`) -> `Wait 24 hours` (synced paused item, balance preserved at `GH₵620`) -> `Find a cheaper option` (`Online search`) -> revocation (`sharingEnabled: false`, `trackedBalanceMinor: null`).
- **Packaging**:
  - Open-source MIT [LICENSE](LICENSE), reproducible setup [README.md](README.md), shared [contracts/](contracts/), fictional [fixtures/](fixtures/), and `.gitignore` verified so zero debug tokens are tracked in git.

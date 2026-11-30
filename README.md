# SpendPause

**SpendPause** is a local-first spending tracker and pre-purchase pause assistant across **Android**, **iOS**, and **Desktop Chrome**, powered by **Firebase AI Logic** hybrid inference (on-device AI with opt-in cloud fallback protected by **Firebase App Check**).

## What SpendPause Does

- **Private Local Ledger (`mobile/`)**: Tracks confirmed balances (Bank, MoMo, Cash — or spending-only mode), receipts, upcoming bills, weekly/monthly category limits, transfers with separate fees, and period reviews in an on-device SQLite database.
- **Receipt & Alert Drafts**: Android tries Gemini Nano on the receipt photo through Firebase AI Logic. Cloud Gemini handles the photo when local inference can’t read it and the user gives permission for that scan. On iOS, photos require cloud permission and pasted text uses Apple Foundation Models when available. Import photos from inside SpendPause if the share extension cannot transfer the image through an App Group. The draft shows the inference source and model. Balances update after confirmation.
- **Hybrid Pre-Purchase Check (Mobile + Chrome Extension)**:
  - Mobile **Check a purchase** and the Desktop Chrome **automatic checkout card** (`extension/`) prefer on-device inference (**Gemini Nano** on Chrome/Android, **Apple Foundation Models** on iOS) and automatically fall back to **Firebase AI Logic cloud Gemini (`gemini-3.5-flash-lite`)** with **App Check** when opted in and when the payload passes the strict product/price allowlist.
  - Every card displays the **actual SDK-reported inference source**: `On-device AI`, `Cloud fallback`, or `Entered manually`.
  - Tapping **Wait 24 hours** saves the paused item across Chrome and mobile while keeping the tracked balance unchanged.
- **Online Alternatives (`Find a cheaper option`)**: Runs a separate Firebase cloud Gemini request with **Google Search grounding**, displaying required source links, Google Search Suggestions, and a clear retry state when unavailable.
- **Privacy-First Pairing (`firebase/`)**: Uses Firebase Authentication and owner-scoped Cloud Firestore rules (`firestore.rules`) to sync **only** the opt-in budget summary and paused-item status. Individual accounts and the transaction ledger never leave the phone.

## Repository Structure

| Path | Description |
|---|---|
| `mobile/` | Flutter app (`lib/` domain, SQLite ledger, UI) + Kotlin Android hybrid adapter (`android/`) + Swift iOS hybrid adapter (`ios/`). |
| `extension/` | TypeScript Chrome Manifest V3 extension (content script checkout card, side panel, service worker, Firebase AI Logic + App Check + Firestore sync). |
| `contracts/` | Shared JSON Schema (`spendpause.schema.json`) and canonical integer minor-unit / period-rollover / allowlist rules (`rules.md`). |
| `firebase/` | Firebase CLI config (`firebase.json`, `.firebaserc`), owner-scoped `firestore.rules`, `firestore.indexes.json`, and App Check setup instructions. |
| `fixtures/` | Branded SpendPause sample store (`sample-store/`), fictional receipts (`receipts.json`), and expected balance timeline (`expected-timeline.json`). |
| `VERIFICATION.md` | Up-to-date verification table with live evidence and any pending physical-device checks. |

## Quickstart & Reproducible Verification

### 1. Chrome Extension (Unpacked Build + Sample Store)
```bash
cd extension
npm install
npm run typecheck
npm test
npm run build
```
1. Register a Firebase App Check debug token for the Web app (`1:906318528266:web:c1c6757fa392896c4a84f3`) in Firebase Console (`fb-ailogic26vrt-3233`, **App Check > Apps > Manage debug tokens**) and place it in gitignored `firebase/debug-tokens.local.json`:
   ```json
   { "debugToken": "<YOUR_DEBUG_UUID>" }
   ```
   Then re-run `npm run build` inside `extension/`. (Never commit debug tokens; `npm run build:release` strips debug mode.)
2. Open `chrome://extensions`, enable **Developer mode**, and click **Load unpacked** -> select `extension/dist/`.
3. Serve the fictional sample store locally:
   ```bash
   python3 -m http.server 8787 --directory fixtures/sample-store
   ```
   Open `http://localhost:8787/checkout.html` (and compare against `product.html` and `ambiguous-checkout.html`).
4. To verify **on-device Gemini Nano offline**:
   - In Chrome 139+, enable `chrome://flags/#prompt-api-for-gemini-nano-multimodal-input` and restart Chrome.
   - Click the SpendPause icon to open the Side Panel, click **Prepare on-device model**, wait for readiness, disconnect the network, and click **Run GH₵100 fixture**.
   - Confirm the rendered badge shows **`On-device AI`** (`on_device`) and **`GH₵520 after purchase`** (from the GH₵620 fixture).
5. To verify **automatic cloud fallback with App Check**:
   ```bash
   node extension/scripts/verify-checkpoint0.mjs
   ```
6. To verify **live Firebase Auth + Owner-Scoped Firestore Rules**:
   ```bash
   node extension/scripts/verify-checkpoint3-firestore.mjs
   ```

### 2. Flutter Mobile App (Android & iOS)
```bash
cd mobile
flutter pub get
flutter analyze
flutter test
```
- **Android**: `mobile/android/app/google-services.json` is configured for `com.spendpause.app` on project `fb-ailogic26vrt-3233`. Register the debug App Check token printed by `DebugAppCheckProvider` in Logcat when running on a physical Android device or emulator. For Gemini Nano 4 preview on supported Pixel devices, ensure AICore Developer Preview enrollment is active.
- **iOS**: `mobile/ios/Runner/GoogleService-Info.plist` is configured for `com.spendpause.app`. Add `-FIRDebugEnabled` to the Xcode scheme, register the printed App Check debug token, and run on an Apple Intelligence–enabled iPhone (iOS 26+/27) to verify Apple Foundation Models for receipt text.

## License

MIT — see [LICENSE](LICENSE).

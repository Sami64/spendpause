# SpendPause Firebase Backend & App Check Setup

Project ID: **`spendpause-gh`** (Project Number: `2192585264`)

## 1. Registered Clients
- **Web / Chrome Extension**: `1:2192585264:web:fc3f3db65208f991b5f3f5`
- **Android**: `1:2192585264:android:8856ad09cc888343b5f3f5` (`com.spendpause.app`)
- **iOS**: `1:2192585264:ios:3e2e62962da54825b5f3f5` (`com.spendpause.app`)

## 2. Enabled Services
- **Firebase AI Logic (Gemini Developer API)**:
  - Cloud fallback model: `gemini-3.5-flash-lite` (hybrid fallback & Google Search grounding).
  - On-device models:
    - Chrome Desktop (v139+): Gemini Nano via Chrome Prompt API (`firebase/ai` `InferenceMode.PREFER_ON_DEVICE` / `ONLY_ON_DEVICE`).
    - Android: Gemini Nano 4 via AICore (`OnDeviceModelOption.PREVIEW`).
    - iOS: Apple Foundation Models (`FirebaseAI.SystemLanguageModel.default`) + Apple Vision on-device OCR.
- **Firebase Authentication**: Email/Password and Anonymous providers deployed via `firebase.json`.
- **Cloud Firestore (`(default)`)**:
  - Owner-scoped security rules in `firestore.rules` (only `users/{uid}/sync/budgetSummary` and `users/{uid}/pausedItems/{itemId}` are allowed; individual accounts and transaction ledgers remain strictly on the phone).

## 3. Firebase App Check (Required for Cloud Inference)

Verify Firebase AI Logic App Check enforcement on the personal project before distribution. Debug tokens registered on the hackathon project must be replaced with tokens registered on this project. **Never commit App Check debug tokens to git.**

### Chrome Extension (Local Development & Judging)
1. In the Firebase Console (`spendpause-gh`), open **App Check > Apps > Web app (`1:2192585264:web:fc3f3db65208f991b5f3f5`) > Manage debug tokens**.
2. Generate or register a debug UUID token.
3. Either:
   - Place it in gitignored `firebase/debug-tokens.local.json`:
     ```json
     { "debugToken": "<YOUR_REGISTERED_UUID>" }
     ```
   - Or pass `APP_CHECK_DEBUG_TOKEN=<YOUR_REGISTERED_UUID> npm run build` inside `extension/`.
4. Release builds (`npm run build:release`) exclude all debug tokens and require a production `CustomProvider` attestation broker.

### Android (Debug Build)
- To reuse a token across installs, create or register it under **App Check > Apps > Android app > Manage debug tokens**. Add it as `androidDebugToken` in the gitignored `firebase/debug-tokens.local.json`, alongside the existing Chrome `debugToken` key:
  ```json
  {
    "debugToken": "<EXISTING_CHROME_UUID>",
    "androidDebugToken": "<REGISTERED_ANDROID_UUID>"
  }
  ```
- Rebuild the Android debug app after changing the token. If the Android key is absent or empty, Firebase uses the install's generated debug token. Android profile and release builds use Play Integrity.
- Keep debug APKs containing a reusable token private.

### iOS (Debug Build)
- Register a token under **App Check > Apps > iOS app > Manage debug tokens** and set `iosDebugToken` in the gitignored `firebase/debug-tokens.local.json`. Rebuild the iOS debug app to pick it up.
- An explicit `SPENDPAUSE_APP_CHECK_DEBUG_TOKEN` Dart define takes precedence in Flutter. With neither value set, the debug provider uses its existing generated token.
- Xcode includes the local JSON token only in the Runner debug bundle. Keep debug builds containing a reusable token private.

## 4. Reproducible Deployment Commands
```bash
cd firebase
npx -y firebase-tools@latest deploy --only auth --project spendpause-gh
npx -y firebase-tools@latest deploy --only firestore --project spendpause-gh
```

### Model configuration

The Remote Config template defines `ai_checkout_model`, `ai_receipt_model`,
`ai_search_model`, and `ai_coach_model`. Use Gemini model IDs supported by
Firebase AI Logic for the selected capability. The search model needs Google
Search grounding. The coach model needs function calling and streaming.

Mobile fetches model names on launch. Chrome refreshes its checkout and search
model names when the side panel opens and shares those values with its service
worker. Both clients use built-in defaults before a successful fetch. On-device
models remain selected by the platform runtime.

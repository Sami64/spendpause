# SpendPause Firebase Backend & App Check Setup

Project ID: **`spendpause-gh`**

## 1. Registered Clients
- **Web / Chrome Extension**: `1:2192585264:web:fc3f3db65208f991b5f3f5`
- **Android**: `1:2192585264:android:8856ad09cc888343b5f3f5` (`com.spendpause.app`)
- **iOS**: `1:2192585264:ios:3e2e62962da54825b5f3f5` (`com.spendpause.app`)

## 2. Enabled Services
- **Firebase AI Logic (Gemini Developer API)**:
  - Enabled APIs: `firebasevertexai.googleapis.com`, `generativelanguage.googleapis.com`.
  - Cloud fallback model: `gemini-3.5-flash-lite` (hybrid fallback & Google Search grounding).
  - On-device models:
    - Chrome Desktop (v139+): Gemini Nano via Chrome Prompt API (`firebase/ai` `InferenceMode.PREFER_ON_DEVICE` / `ONLY_ON_DEVICE`).
    - Android: Gemini Nano 4 via AICore (`OnDeviceModelOption.PREVIEW` / `PREVIEW_FAST`).
    - iOS: Apple Foundation Models (`FirebaseAI.SystemLanguageModel.default`) + Apple Vision on-device OCR.
- **Firebase Authentication**: Email/Password and Anonymous providers deployed via `firebase.json`.
- **Cloud Firestore (Standard Edition, `us-central1`)**:
  - Owner-scoped security rules in `firestore.rules` (only `users/{uid}/sync/budgetSummary` and `users/{uid}/pausedItems/{itemId}` are allowed; individual accounts and transaction ledgers remain strictly on the phone).

## 3. Firebase App Check (Required for Cloud Inference)

Firebase App Check is enforced for Firebase AI Logic. **Never commit App Check debug tokens to git.**

### Chrome Extension (Local Development & Judging)
1. In the Firebase Console, open **App Check > Apps > SpendPause Chrome Extension > Manage debug tokens**.
2. Generate or register a debug UUID token.
3. Either:
   - Place it in gitignored `firebase/debug-tokens.local.json`:
     ```json
     { "debugToken": "<YOUR_REGISTERED_UUID>" }
     ```
   - Or pass `APP_CHECK_DEBUG_TOKEN=<YOUR_REGISTERED_UUID> npm run build` inside `extension/`.
4. Release builds (`npm run build:release`) exclude all debug tokens and require a production `CustomProvider` attestation broker.

### Android (Debug Build)
- `MainActivity.kt` installs `DebugAppCheckProviderFactory.getInstance()` in `BuildConfig.DEBUG` builds and `PlayIntegrityAppCheckProviderFactory.getInstance()` in release builds.
- Launch the debug build, copy the `DebugAppCheckProvider` UUID from Logcat, and register it under **App Check > Apps > SpendPause Android > Manage debug tokens**.

### iOS (Debug Build)
- `AppDelegate.swift` sets `AppCheckDebugProviderFactory()` before `FirebaseApp.configure()` in `#if DEBUG` builds and `AppAttestProviderFactory` in release builds.
- Add `-FIRDebugEnabled` to the Xcode Run scheme, copy the printed UUID from the Xcode console, and register it under **App Check > Apps > SpendPause iOS > Manage debug tokens**.

## 4. Reproducible Deployment Commands
```bash
cd firebase
npx -y firebase-tools@latest deploy --only auth --project spendpause-gh
npx -y firebase-tools@latest deploy --only firestore --project spendpause-gh
```

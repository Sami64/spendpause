# SpendPause build plan

## Product target

SpendPause tracks confirmed spending on Android and iPhone. The mobile app checks a price tag or checkout screenshot before payment. The desktop Chrome extension automatically shows the same check beside the order total on enabled checkout sites. A user can start with spending history and add balances, upcoming bills, category limits, and receipt imports when useful. Payday is optional.

Target all three clients. Establish a qualifying local-and-cloud implementation on at least one of them first, then verify the remaining clients independently. The official deadline is **November 30, 2026 at 10 p.m. in Ghana**. Aim to finish the build and clean-install checks by November 28. [Devpost requirements and schedule](https://firebasehybridaihackathon.devpost.com/)

### What the user sees across the product

| User action | App reaction | Visible result |
|---|---|---|
| Finishes signup with balances and selects **None right now** for bills | Saves opening balances locally and opens Home | **GH₵700 tracked** and the options to log or check a purchase |
| Opens a receipt draft and confirms the payment | Validates and records the amount against the selected account | The transaction appears once and the tracked balance becomes **GH₵620** |
| Reaches a GH₵100 checkout on an enabled Chrome site | Recognizes checkout, reads the order summary, and checks the shared budget locally | Automatic card beside the total with **GH₵520 after purchase** and the inference source |
| Taps **Wait 24 hours** | Stores the paused item for mobile review | The phone shows the saved item and the balance remains **GH₵620** |
| Sets a category limit after seeing their spending | Recalculates the category and updates the opt-in summary for Chrome | The home screen shows the amount remaining, and the checkout card uses it on the next check |
| Marks a bill paid | Records the payment and clears the upcoming obligation | The tracked balance updates and the bill appears in history |

## Where each part goes

| Location | Responsibility |
|---|---|
| `mobile/` | Flutter onboarding, account and transaction history, receipt review, purchase check, bills, limits, paused purchases, and weekly or monthly review. A local database owns the financial record. |
| `mobile/android/` | Kotlin adapter for Firebase AI Logic and Gemini Nano 4. Accept a receipt or price-tag image with a text prompt on supported hardware. Accept screenshots and shared text into the review flow. |
| `mobile/ios/` | Swift adapter for Firebase AI Logic and Apple Foundation Models on an Apple Intelligence–enabled device. Use Apple Vision on-device to read photos or screenshots, then give the extracted text to the model. Finish processing in the app when the user opens the imported draft. |
| `extension/` | TypeScript Chrome extension. A content script on user-enabled stores detects checkout locally and renders an automatic card. The extension runtime invokes Firebase AI Logic through its JavaScript SDK, validates the extracted order total, and calculates the budget impact in the browser. The detailed budget view lives in the extension UI. |
| `contracts/` | Shared field definitions and sample cases for purchase drafts, budget summaries, and the calculation rules. Keep amounts in integer minor units with a currency and define the period boundary used for weekly and monthly totals. |
| `firebase/` | App Check configuration and deployment instructions. Firebase Authentication identifies paired clients. Firestore syncs opt-in budget summaries and saved-item status with owner-scoped rules. Individual accounts and the transaction ledger remain on the phone. |
| `fixtures/` | Fictional receipts, a branded SpendPause sample store, checkout variations, and an expected-balance timeline for repeatable checks. |

Platform references. [Android hybrid](https://firebase.google.com/docs/ai-logic/hybrid/android/get-started) · [iOS hybrid](https://firebase.google.com/docs/ai-logic/hybrid/ios/get-started) · [Chrome hybrid](https://firebase.google.com/docs/ai-logic/hybrid/web/get-started) · [Apple Vision text recognition](https://developer.apple.com/documentation/vision/recognizing-text-in-images) · [Chrome content scripts](https://developer.chrome.com/docs/extensions/develop/concepts/content-scripts)

## Firebase AI Logic and visible evidence

| User action | Execution path | Where the result identifies the path |
|---|---|---|
| Scan a private receipt or import a bank, MoMo, or email message | Local-only interpretation. Return a draft with merchant, amount, currency, and suggested category. The user reviews the amount and selects the payment account. Provide manual entry if local processing is unavailable. | At the bottom of the mobile draft, show **Processed on this device** when verified or **Entered manually** for the manual path. |
| Check a purchase on mobile or reach an enabled Chrome checkout | Prefer on-device inference for a sanitized purchase description. Enable automatic Firebase fallback when the user has opted in and the request contains only product and price fields suitable for cloud processing. Keep account data and the budget calculation local to the client. | On the purchase-impact result in mobile and in the Chrome checkout card, show **On-device AI** or **Cloud fallback** from the actual SDK result. Show an editable total when extraction is uncertain. |
| Tap **Find a cheaper option** | Run a separate Firebase cloud Gemini request with Google Search grounding, using the product description as input. Render the grounded result with required links and Search Suggestions. | Label this result **Online search** in the results view. |

Use the SDK's reported inference source or model metadata for result labels. The chosen preference, connection state, and platform alone are insufficient evidence. Validate currency, amount, and suggested category before rendering or saving. Private inputs use their own local-only request configuration. Cloud-eligible inputs use an allowlist before SDK invocation because the fallback can send the same request to the cloud. Store actual spending only when the user confirms payment. A checkout estimate or a paused purchase leaves the ledger balance unchanged. [Web inference modes and source](https://firebase.google.com/docs/ai-logic/hybrid/web/configuration-options) · [Android inference modes and source](https://firebase.google.com/docs/ai-logic/hybrid/android/configuration-options) · [iOS model reporting](https://firebase.google.com/docs/ai-logic/hybrid/ios/configuration-options) · [Google Search grounding](https://firebase.google.com/docs/ai-logic/grounding-google-search) · [Gemini API terms](https://ai.google.dev/gemini-api/terms)

## Implementation sequence

Each checkpoint specifies the work, its normal entry point, and what the user should see. Establish one qualifying platform in checkpoint 0 while the mobile and Chrome work proceeds. Keep a short status table in the repository with evidence for completed checks and the device or credentials needed for any pending checks.

### 0. Prove the Firebase runtime

1. Create the project skeleton, register Android, iOS, and Web clients as applicable, enable Firebase AI Logic against the intended Firebase project, and configure App Check for cloud inference. Document the development/debug setup and keep debug credentials private.
2. Hook an example GHS checkout summary into the actual `Check a purchase` screen or the unpacked extension's checkout detection flow. Invoke Firebase AI Logic from the client and render the parsed product, amount, currency, and actual inference source. Android uses Kotlin. iOS uses Swift. Chrome uses the JavaScript SDK from a context verified in the extension runtime.
3. Prepare the local model online and verify device readiness. On supported Android, confirm AICore is actually running Nano 4, accounting for preview enrollment and the default model selection. On Chrome, verify model readiness in the extension and the installed Nano version on the chosen browser. On iPhone, verify Apple Foundation Models through Firebase on a device with Apple Intelligence enabled.
4. Repeat the same input with the network disconnected and the local model ready. Then run it online on a client where the local model is genuinely unavailable, with cloud fallback permitted and App Check active. Use the same local-first request path both times. Capture the actual model/source and successful response in the release verification notes.

**Complete when** at least one target has genuine local inference and automatic cloud fallback through Firebase. The budget result matches in both runs. Each additional platform gets its own evidence before being claimed as qualifying. Also test cloud opt-out, a failed or unavailable model, and a manually supplied total. [Android model selection](https://firebase.google.com/docs/ai-logic/hybrid/android/configuration-options) · [AICore preview](https://developers.google.com/ml-kit/genai/aicore-dev-preview) · [App Check](https://firebase.google.com/docs/ai-logic/app-check)

### 1. Build account setup and the spending record

1. In `mobile/`, build **Create account**, then **Add an account** with editable bank, MoMo, and cash opening balances. Let the user skip balances and start tracking spending. Offer **None right now** for upcoming bills. Offer optional category limits and receipt imports. Keep payday and a planning horizon optional.
2. Create the local records for accounts, transactions, obligations, limits, and saved purchase checks. Opening balances, confirmed income, confirmed payments, refunds, and corrections update balances. A transfer between tracked accounts changes the two balances and preserves the total, with any fee logged separately. Use minor units and currency. When amounts use different currencies, show them separately until there is a supported conversion.
3. Build **Home** and **Transactions**. Show the tracked total, recent confirmed spending, and **Log a transaction** and **Check a purchase**. Give the user a clear way to edit a confirmed entry or reconcile an account balance. Derive totals from the same ledger after changes.

**Complete when** a new user can skip bills, limits, and imports, enter GH₵550 bank, GH₵100 MoMo, and GH₵50 cash, and land on a home screen with GH₵700 tracked and an empty transaction history. The spending-only path shows the amounts logged as expenses and adds a balance view once opening balances exist. Test persistence after restarting the app and arithmetic on income, refunds, transfers, and edited entries.

### 2. Build the two mobile actions on Android and iPhone

1. **Log a transaction** accepts a receipt photo, pasted SMS or email text, shared content, or manual input. Native adapters call Firebase for local interpretation. Show an editable draft with the amount, date, suggested category, and account picker. A user reviews and confirms it before it affects balances. When a later receipt or alert matches a saved payment, offer to attach it to that entry. Check idempotency on retries and repeated imports.
2. **Check a purchase** accepts a shelf photo, checkout screenshot, pasted description, or entered amount. Process private images locally. A cloud-eligible purchase check uses an allowlisted product and price description with fallback consent. The result previews what the purchase would leave, with the relevant bill or category-limit impact if configured. The user can correct the total, pause, continue, or find alternatives.
3. Wire camera and share/paste handling on both mobile platforms. On iOS, use Vision for image text and Firebase for interpretation through Apple Foundation Models. On supported Android hardware, pass the image and prompt to Firebase for Nano interpretation. For unreadable amounts, a denied camera permission, or unavailable private inference, offer manual entry.

**Complete when** a receipt draft for GH₵80 leaves the tracked balance at GH₵700 until confirmation, then updates it once to GH₵620. A duplicate import can be attached without debiting again. A GH₵100 purchase check projects GH₵520 and preserves GH₵620 while the item is pending. On each phone, verify capture, draft, correction, source label, and manual entry.

### 3. Build pairing and automatic Chrome checkout

1. In `firebase/`, use Auth for the same account on phone and Chrome. Ask the user to share the budget summary when pairing. Sync currency, update time, relevant tracked or available amount, optional category totals and limits, and saved-item status. Keep detailed records on the phone. Use owner-scoped Firestore rules, support revoking access, and clear cached summary data on sign-out or confirmed revocation. Retry pending sync after reconnect and preserve the newer revision.
2. In `extension/`, ask for store access when the shopper enables automatic checks. Detect a genuine checkout using local page signals and extract only its visible order summary. Build against the sample store and several checkout structures. Re-evaluate after shipping, discount, or cart changes, and make one check per materially changed cart. Keep the card out of payment fields and allow dismissal.
3. Use Firebase AI Logic to interpret sanitized purchase details and calculate impact with the consented budget summary. Render the card beside the order total. If the checkout is recognized and the total is unclear, ask the shopper to enter it. Show the last update time and clearly distinguish old or missing budget information from a current projection.
4. **Wait 24 hours** creates a saved item visible on the phone and leaves balances unchanged. **Continue** dismisses the card. The user later confirms payment against the actual account. **Find a cheaper option** hands off to the online search flow in checkpoint 5.

**Complete when** a GH₵620 phone snapshot produces a GH₵520 projection automatically at a GH₵100 checkout. A changed total recalculates the card. Pausing appears on mobile after sync. A confirmed payment updates the tracked balance once. Verify a regular product page, an enabled checkout, a disabled store, an ambiguous total, stale or revoked sharing, and a different signed-in account.

### 4. Build bills, budgets, and spending review

1. Let users add an upcoming bill anytime with an amount and due date. Show the tracked balance separately from the projection after the selected upcoming bills. Marking a bill paid records a debit and closes the obligation in one operation. Display factual shortfalls based on entered data.
2. Let users add a category limit from the spending screen and choose the period. Compute spending, period comparisons, and threshold alerts from confirmed records on-device. Firebase can suggest the category from source text. Initial insights show totals and counts. Add comparisons once enough relevant recorded periods exist. Make phone notifications opt-in.
3. Build weekly and monthly review with beginning balance, confirmed inflows, ordinary expenses, bills paid, and closing tracked balance. Carry account balances forward and start the new period's category totals at zero.

**Complete when** GH₵220 in shopping against a GH₵250 monthly limit shows GH₵30 remaining. A GH₵60 checkout projects GH₵30 over the limit. A GH₵300 bill shows GH₵285 projected remaining from GH₵585 tracked. Paying it leaves GH₵285 tracked and closes the due item. Verify both month rollover and the no-bills, no-limit path.

### 5. Build online alternatives and optional inbox import

1. Add **Find a cheaper option** to the preview and saved-item screens. On tap, send the product description to Firebase cloud Gemini with Google Search grounding. Render the associated sources and Search Suggestions. Keep the payment flow separate. The checkout total still comes from the user's selected offer and confirmation. Show a clear retry state when search is unavailable.
2. Build receipt review through user-selected sharing and pasting on both phones. Add an optional connected email source behind an explicit opt-in after confirming the provider's read scopes and release requirements. Queue received receipts as drafts for review, support disconnect, and match confirmed payments across receipt sources. Leave Android automatic SMS as a follow-on subject to Play review.
3. Give paused purchases a visible status, including waiting, bought, or dismissed. If the product tracks goal contributions, record actual amounts the user identifies as set aside. Keep deferred purchase amounts visible in the paused-item list.

**Complete when** tapping search shows sourced options or a clear retry state. A saved or imported receipt is reviewable, editable, and matchable to an existing purchase. The shared mobile import flow remains available if the inbox connection is unavailable. [Google Search grounding](https://firebase.google.com/docs/ai-logic/grounding-google-search) · [Gmail OAuth scopes](https://developers.google.com/workspace/gmail/api/auth/scopes) · [Google Play SMS permission policy](https://support.google.com/googleplay/android-developer/answer/10208820)

### 6. Verify the integrated build and package it

1. Run a clean installation of each claimed client. Start with a new account and walk through mobile receipt confirmation, pairing, an automatic checkout card, a paused item, an actual payment, a spending limit, a paid bill, and month-end review. Use fictional fixtures.
2. Keep the test evidence next to the setup instructions. Record device and OS, SDK, local model, cloud model, App Check status, and actual inference source for each path. Use brief logs or a screenshot of the result with fictional data. Test handoffs under offline and stale-sync conditions as well as normal use.
3. Provide a public source repository with the required open-source license, reproducible platform setup, fixture input, and runtime integration notes. Use the official rules for the submission checklist. Keep release evidence honest about any device or provider checks still pending.

**Complete when** someone using the repository instructions can reproduce a qualifying Firebase hybrid check and the product's core mobile-to-Chrome flow. [Official rules](https://firebasehybridaihackathon.devpost.com/rules)

## How to verify the competition requirement

Devpost asks for a working Firebase AI Logic integration and specifies Gemini Nano 4 on Android and Chrome or Apple Foundation Models on iOS. At least one qualifying platform is required. App Check is required, and registered debug tokens are allowed for submissions. Keep debug tokens private and give reviewers reproducible setup instructions. The on-screen source label is our way to make the real behaviour clear. [Devpost requirements](https://firebasehybridaihackathon.devpost.com/) · [Official rules](https://firebasehybridaihackathon.devpost.com/rules) · [App Check debug provider](https://firebase.google.com/docs/app-check/web/debug-provider)

- [x] On a supported device, disconnect the network and run the purchase fixture. Capture the output, the verified on-device source, and the model evidence.
- [x] On the same platform with no local model available, enable approved fallback and run the same fixture online. Confirm the cloud result arrives through Firebase AI Logic with App Check and carries the actual cloud source.
- [x] Verify local-only receipt handling, a sanitized checkout fallback payload, and identical expected budget maths for both paths.
- [x] Run the product path from a clean install through mobile confirmation, opt-in sync, and the automatic checkout card. Use fictional store and account data.
- [x] Publish the source repository with an open-source license, setup instructions, test fixtures, and a description of the runtime Firebase integration.

## Antigravity handoff

Open the project in Antigravity and use the Firebase plugin or install the project skills with `npx skills add firebase/agent-skills --agent=antigravity`. Use `firebase-basics` and `firebase-ai-logic-basics` for checkpoint 0, then `firebase-auth-basics`, `firebase-firestore-standard`, and `firestore-security-rules-auditor` for pairing and sync. The contest encourages these tools. The runtime integration and the tested user flow determine whether the build meets the technical requirement. [Firebase Agent Skills](https://firebase.google.com/docs/ai-assistance/agent-skills) · [Devpost requirements](https://firebasehybridaihackathon.devpost.com/)

> Implement this plan in checkpoint order using the Firebase Agent Skills and the linked platform guides. Follow the stated user-visible results. After each checkpoint, report what changed, what you ran, and the outcome. Record genuine external blockers with the exact unverified check and keep independent work moving. Finish by running the integrated acceptance checks and documenting the platform-specific model and App Check evidence.

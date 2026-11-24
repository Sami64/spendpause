# SpendPause Shared Contracts & Calculation Rules

This document defines the canonical data contracts shared across `mobile/` (Dart/Kotlin/Swift), `extension/` (TypeScript), and `firebase/` (Firestore summary sync & security rules).

## 1. Money Representation

- All monetary values MUST be stored and calculated as **integer minor units** (`amountMinor: int`, e.g., `70000` = `GH₵700.00`, `10000` = `GH₵100.00`).
- Every monetary field pairs with an ISO 4217 currency code (`currency: string`, default `"GHS"`).
- Standard exponent is 2 (`100` minor units per major unit) for `GHS`, `USD`, `EUR`, `GBP`.
- **Multi-currency rule**: Never sum amounts with different currency codes. Display each currency group separately until an explicit conversion rate is supported.

## 2. Period Boundaries

- **Monthly period**: Local calendar month, `[YYYY-MM-01T00:00:00, nextMonth-01T00:00:00)`.
  - Period key format: `YYYY-MM` (e.g. `2026-11`).
- **Weekly period**: ISO 8601 week starting Monday `00:00:00` local time, `[Monday 00:00:00, next Monday 00:00:00)`.
  - Period key format: `YYYY-Www` (e.g. `2026-W47`).
- **Rollover rule**:
  - Account balances carry forward into the next period unchanged (`openingBalanceMinor` of period `N+1` == `closingBalanceMinor` of period `N`).
  - Category spending totals reset to `0` at the start of each new period.

## 3. Ledger Arithmetic

- Only **confirmed** transactions modify tracked account balances.
  - `expense`: subtracts `amountMinor` from `accountId`.
  - `bill_payment`: subtracts `amountMinor` from `accountId` and marks linked `obligationId` as `paid` atomically.
  - `income`: adds `amountMinor` to `accountId`.
  - `refund`: adds `amountMinor` to `accountId`.
  - `transfer`: subtracts `amountMinor` from `accountId` and adds `amountMinor` to `toAccountId` (net tracked total unchanged). Any `feeMinor` is logged as a separate `expense` or deducted explicitly from `accountId` so total balance decreases only by the fee.
  - `adjustment` / `reconciliation`: adjusts `accountId` by signed `deltaMinor` (positive or negative) to match real-world balance.
- **Unconfirmed drafts** (`receipt_draft`), **checkout checks**, and **paused items** (`waiting`, `dismissed`) NEVER mutate tracked account balances.
- **Duplicate / idempotency rule**: Every imported draft carries a `sourceHash` / `importFingerprint`. Matching an existing confirmed transaction within amount + merchant + date window offers **Attach receipt to existing transaction** without debiting the account a second time.

## 4. Inference Sources & Privacy Allowlist

| User action | Allowed inference mode | Visible UI label (from actual SDK response) |
|---|---|---|
| Receipt scan / SMS / MoMo / email import | `ONLY_ON_DEVICE` (private local-only) | `Processed on this device` (verified local) or `Entered manually` (manual fallback) |
| Purchase check (mobile or Chrome checkout) | `PREFER_ON_DEVICE` (when cloud fallback opted-in AND payload passes allowlist) or `ONLY_ON_DEVICE` (when cloud fallback opted-out) | `On-device AI` (when SDK reports `ON_DEVICE` / `apple-foundation-models-system-language-model`) or `Cloud fallback` (when SDK reports `IN_CLOUD` / Gemini cloud model name) |
| Find a cheaper option | `ONLY_IN_CLOUD` with Google Search grounding | `Online search` (with required Search Suggestions `renderedContent` and source links) |

### Cloud-Eligible Purchase Check Allowlist
Before invoking Firebase AI Logic with cloud fallback enabled, strip everything except:
- `productTitle` (string, max 160 chars, redacted for emails/phones/account numbers/card digits)
- `merchantName` (string, max 80 chars, store display name only)
- `subtotalMinor` (optional int)
- `shippingMinor` (optional int)
- `discountMinor` (optional int)
- `totalMinor` (optional int)
- `currency` (3-letter ISO code)
- `visiblePriceText` (sanitized summary lines, max 400 chars, stripped of PII/payment/address fields)

NEVER include account balances, transaction history, bank/MoMo numbers, billing addresses, card fields, email addresses, or private receipts in a cloud-eligible prompt.

## 5. Opt-In Synced Budget Summary (`users/{uid}/sync/budgetSummary`)

Synced to Firestore ONLY when the user opts into pairing/sharing:
- `ownerUid`: string (must equal `request.auth.uid`)
- `sharingEnabled`: boolean
- `revision`: int (monotonically increasing; newer revision wins on reconnect)
- `currency`: string (e.g. `"GHS"`)
- `trackedBalanceMinor`: int (nullable if user is on spending-only mode)
- `upcomingBillsTotalMinor`: int
- `projectedAfterBillsMinor`: int (nullable if spending-only)
- `categories`: array of `{ id, name, period, spentMinor, limitMinor }` (max 32 items)
- `updatedAt`: timestamp / ISO-8601 string

Individual accounts and the full transaction ledger NEVER leave the mobile device.

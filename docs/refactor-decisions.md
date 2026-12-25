# Untangling decision log

Started 2026-11-16. Scope: application structure, redundant comments, and implementation-coupled tests. Preserve the offline vault, stored formats, receipt review, local submission history, and explicit portal confirmations. No live portal or installed-app data is used.

## Baseline and coverage

**Observed:** checkout has no commits; all project files are untracked. Co-change history is unavailable. Installed Dart 3.8.1 / Flutter cache is available. Locked package resolution succeeded offline using the existing cache. The initial `flutter test --no-pub` run passed 26 tests on macOS ARM64. Some passing tests inspect source strings rather than behavior.

**Code-backed inventory:** all Dart modules under `lib/`, every existing test, Android startup/manifest/build wiring, and package/check configuration were inspected. Native code is only the Flutter activity; native plugin implementations and generated build output are outside this refactor. Findings below describe the starting code, not verified runtime failures.

## Redesign, then problems

### Give backup data one compatibility contract

The database owns persistent rows; a backup snapshot owns supported versions and collection names. Both export and restore must cross that same interface before any restore writes. Keep SQLCipher schema v3, IVB1 archives, IVF1 receipt encryption, old versions, staged receipt writes, transactional replacement, and integrity checks.

- **Hidden link:** `VaultDatabase.exportData` emits schema 3; `BackupService.restoreEncryptedBackup` independently accepts only 1/2; `VaultDatabase.importData` accepts 1/2/3.
- **Hidden link:** backup archive code and database code exchange untyped maps and repeat collection names.
- **Needless link:** publicly accessible raw `VaultDatabase.database` exposes SQL details with no external caller.
- **Hidden link:** legacy expense status conversion is duplicated in `models.dart` and backup import.
- **Special cases retained:** legacy versions/statuses and tracking-reference cleanup are data compatibility requirements; receipt staging, rollback cleanup, and post-commit best-effort cleanup protect existing data.

### Make temporary upload ownership explicit

Receipt preparation owns the decrypted source until the awaited copy/compression finishes. A prepared batch owns every upload copy, cleans partial preparation on failure, and exposes one disposal operation. Callers still decide how long a share or portal interaction needs those files.

- **Hidden link:** `ReceiptService.prepareForUpload` returns copy/compression futures from a `try` whose `finally` deletes their input before the operation necessarily completes.
- **Hidden link:** expense sharing, submission sharing, and portal upload repeat preparation/deletion protocols; partial batches and unmounting need consistent ownership.
- **Surplus:** `ReceiptService.importFile` only unwraps `importAndExtract`, with no callers.
- **Needless link:** metadata fingerprinting lives in the platform/encryption-heavy receipt module despite requiring no file access.
- **Special cases retained:** image/PDF compression ladders, upload size cap, unsupported image failures, missing receipt errors, legacy plaintext reads, OCR fallback, limited OCR pages, recognizer disposal. These follow actual format/platform limits, not arbitrary caller differences.

### Centralize submission recording and protect loaded state

One state mutation records a new submission, resolves selected receipts, validates positive whole-rupee amount, one benefit and the selected total, creates its identity, persists, and reloads. Detaching is a separate operation, preserving historical amounts and dates. Expose loaded collections read-only; tests exercise loading/mutations through an in-memory database implementation rather than assigning state internals.

- **Hidden link:** the submission form owns the same-benefit and total checks while the quick mark and portal paths only cross partial validation in `AppState.saveSubmission`.
- **Needless link:** three screens construct the same local submission record and assign identity independently.
- **Special case:** `saveSubmission` bypasses validation for any existing ID to support a detach operation which already has its own entrypoint. Replace the general save/update interface with explicit recording and detaching semantics.
- **Needless link:** public mutable state lists and public database/backup collaborators let callers bypass reload/notification/validation.
- **Surplus:** `createBackup` repeats `_run` error/notification logic because `_run` returns only void. Make the existing operation wrapper return its action result instead of adding another wrapper.
- No mixed-benefit or excessive-amount runtime bypass was reproduced in the original UI; centralized checks remove the hidden contract rather than claiming an observed exploit.

### Put financial-year and invoice identity rules beside their domain data

Use one financial-year calculation for seeding, rollover, default benefit dates, and expense filtering. Keep custom benefit dates and the current fallback when no active benefits exist. Use an invoice identity for duplicate queries, so incomplete capture does not fabricate a persisted Expense. Keep fingerprint encoding stable.

- **Hidden link:** April/March year arithmetic and March 15 deadline are copied in state initialization, rollover, benefit editing, and expense filtering.
- **Needless link:** `_duplicateCandidate` fabricates benefit/status/timestamps/claim amount only because duplicate matching takes a complete Expense.
- **Hidden link:** fingerprint generation and metadata comparison use related invoice identity rules spread across form, receipt module, and state.
- **Special cases retained:** meal-named default benefit is existing product behavior; case/spacing/punctuation normalization, file-hash matches, same-day totals and historical fingerprint matches are intentional duplicate signals.
- Wall-clock reads for timestamps and date-picker limits are not themselves defects. Inject time where financial-year behavior needs deterministic verification, not a repository-wide clock framework.

### Separate capture policy from widget plumbing

A capture draft owns imported/removed attachments, review suggestions and whether asynchronous extraction may replace edited values. The widget renders fields, asks for duplicate confirmation, and performs navigation. Preserve grouped amount protection, manually edited dates, existing invoice numbers, confidence messages, cancellation, and cleanup after save/cancel.

- **Hidden link:** `_importPaths` snapshots three controller strings that `_applyExtraction` must later interpret consistently.
- **Needless link:** OCR application policy requires a live widget and controllers to test.
- **Hidden link:** `_newAttachments`, `_removedAttachments`, `_saved`, disposal, import completion after unmount, and save completion jointly determine which receipt files survive.
- **Special case retained:** duplicate acknowledgement suppresses repeated warnings for the same saved receipt during one form session. This is a user decision, not a persistence constraint.

### Give the portal one protocol and one session owner

Keep portal-specific knowledge in the Razorpay module. Share field lookup/value comparison JavaScript between fill and explicit submit, define message names once, and represent readiness/submission progress through a session interface. The widget retains confirmations, rendering, WebView calls and persistence effects. Remove unused forwarding aliases. Execute generated JavaScript against a synthetic offline document instead of searching script text.

- **Hidden link:** fill/submit duplicate DOM lookup, scope discovery and exact-value checks.
- **Hidden link:** generated JavaScript and the screen repeat message strings without one protocol definition.
- **Needless link:** screen flags and raw message parsing encode the portal transition contract in presentation code.
- **Surplus:** `RazorpayAutomationScript.build` forwards to `buildFill` only for a test.
- **Special cases retained:** portal benefit-name mapping, DOM fallbacks, three-second polling, attachment watcher timeout and final value/proof/button checks address the external portal's asynchronous interface. Do not remove them without evidence that the portal no longer needs them.
- Local `submit_clicked` records a click, not portal acceptance. Preserve that limitation and explicit user approval; do not invent approval detection.

### Make incoming-share deduplication follow the active intake lifetime

Keep the share queue with navigation ownership. Suppress repeated paths while queued/open; release them when that intake closes, so a later deliberate share is possible.

- **Special case / hidden timing link:** `HomeShell._handleSharedFiles` expires seen paths after five seconds independent of whether the form is still open. The lifetime, not an arbitrary delay, defines a duplicate delivery.
- Loading and queued navigation guards remain: opening a receipt editor requires loaded benefit data and one active intake at a time.

### Remove implementation-coupled tests last; retain external reasons in comments

- `duplicate_warning_flow_test.dart` reads private method source instead of exercising the duplicate prompt and user decision.
- `razorpay_no_auto_submit_test.dart` reads switch/onPressed text; several script tests assert substrings instead of executing generated JavaScript.
- Keep parser, money, cipher, duplicate matching and stored-model behavior checks; improve coverage at the changed interfaces. Do not remove behavioral safety merely to accommodate a refactor.
- Remove generated/template explanations and comments restating operations. Keep comments explaining external plugin requirements, persistent-format compatibility, and cleanup/error precedence that code alone cannot communicate.

## Completion record

**Code-backed implementation:** one typed backup contract; batch-owned temporary uploads; immutable loaded records and centralized submission validation; pure expense identity/financial-year rules; capture-owned draft lifetime; typed portal/session events; and intake-lifetime deduplication. Every caller migrated; obsolete forwarding methods and unused direct dependencies removed.

Independent storage/state and interaction reviews identified the corrections below. Behavioral tests replace the source-text assertions. Dated commands, failures, corrections and final results belong to the [check ledger](repository-baseline.md#refactor-checks-2026-11-16), not this design record.

**Retained cases:** stored-format/status compatibility, whole-rupee claims, financial-year rollover, portal label mapping and proof-readiness polling, upload size/compression limits, and best-effort post-commit file cleanup. These encode current data or external requirements, not speculative extension points.

**Unknown:** native SQLCipher/plugin behavior after integration, process-death recovery and live portal acceptance. No installed vault, customer receipt, live integration or Git history was changed. Existing product questions remain in the [baseline](repository-baseline.md#owner-decisions-code-choices-intent-unknown); this refactor does not choose new reimbursement rules.

## Additional inventory decisions

- Pass the benefit display name to `ExpenseTile`: it only needs that value, not the mutable application coordinator. This removes an unnecessary presentation-to-state link.
- Remove unused direct `cupertino_icons` and `cross_file` declarations. No Dart file imports either; `XFile` is consumed through the existing `share_plus` export. Cross-file remains a transitive dependency where required.
- Keep Android plugin ordering/signing and platform metadata explanations where they describe external tool requirements. Remove generated YAML tutorials, obsolete application-ID TODOs and comments that merely name the adjacent setting.

## Review corrections

- **Hidden commit link:** `AppState.saveExpense` commits before reloading. A failed reload must not make `ExpenseDraft` discard receipts that are already referenced by the database. Introduce an explicit committed-mutation failure contract, shared by state, capture ownership and portal recording. Continue surfacing the failure; do not confuse it with a rejected write or add a caller-specific callback.
- **Hidden delete link:** deleting receipt files before deleting the expense row can destroy proof when the database rejects deletion. Delete the row first; failures in subsequent refresh/cleanup must report that the data change committed.
- **Hidden state link:** a committed change followed by a failed reload leaves old validation inputs. State marks those records stale, blocks further record mutations and provides an explicit refresh action; no refresh error is silently suppressed.
- **Needless mutability:** `Expense.attachments` and `Submission.expenseIds` retained caller-owned lists. Their constructors now own unmodifiable snapshots, so loaded state cannot be changed through a nested list.
- **Partial capture:** a later import failure must not prevent already-retained receipts from receiving status/suggestion finalization. Retain successful imports, finalize them, and surface the original failure.
- **Late sharing:** a dismissed submission sheet must not launch a share operation when preparation finishes. Its prepared batch is still disposed.
- **Surplus portal option:** remove the unused `autoStart` branch; preparation retains the existing automatic confirmation prompt, never automatic filling or submission.
- **Format failure policy:** a missing backup collection is not an empty collection, and a truncated IVF1 envelope is not a legacy clear receipt. Reject malformed formats before destructive restore or accidental cleartext fallback. Preserve complete version-1/2/3 archives and headerless legacy receipts.
- Repeated relationship scans in database loading were noted but not changed: no structural ownership issue or performance measurement justified an optimization.
- **Dependency direction:** extraction/import outcome types must not make capture policy import platform file/OCR implementations. Move those data contracts to `expenses/invoice_extraction.dart`; parser, native extraction and receipt import depend on that shared result, with no forwarding exports.
- **Post-commit deletion:** cleanup and refresh must both run even if either fails; otherwise deleting a row can orphan receipt bytes.
- **External-action freshness:** block portal entry while loaded records are stale and recheck after the final confirmation, before Add Request. A persistence-only freshness gate is too late for an irreversible portal click.
- **Idle intake scheduling:** incoming shares register navigation for the next frame, but registering a callback does not request that frame. Request a visual update explicitly so delivery does not depend on unrelated rendering; retain the real idle-intake widget regression.

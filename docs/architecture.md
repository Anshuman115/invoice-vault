# App internals reference

Invoice Vault keeps receipt records on an Android device. It helps an employee prepare and track reimbursement requests. Razorpay remains a separate website: Invoice Vault is not the employer's approval system. [Starting page](README.md) covers the app at a distance; this page holds the storage layout, integration mechanics, and detail tables. Check history and findings live in [repository-baseline.md](repository-baseline.md).

Unless a paragraph says otherwise, behavior below is **Code-backed**: the source shows it, and it was not exercised on a device in this run. The [check ledger](repository-baseline.md#check-ledger) lists what was actually run.

## Terms

No repository glossary exists. Terms below follow [models.dart](../lib/core/models.dart):

- **Benefit:** an allowance for a type of expense, such as food, fuel, or internet.
- **Financial year:** the date range assigned to a benefit. The default range is April through March.
- **Expense:** a local record of a purchase, its invoice total, and its claim amount (here called `eligibleAmount`).
- **Claim / eligible amount:** the part of the invoice total that the employee wants to claim. New claims use whole rupees.
- **Receipt:** the image or PDF used as proof of an expense.
- **Attachment:** the app's record of a receipt file: path, size, MIME type, SHA-256, expense ID.
- **Submission:** a local record of an amount, date, description, and linked expenses. It is not proof of employer approval.

FBP means flexible benefit plan. OCR means optical character recognition: reading text from an image. A WebView is a browser displayed inside the app.

## Module graph

```mermaid
flowchart TB
    FORM[ExpenseFormScreen] -->|imports / suggestions / receipt lifetime| DRAFT[ExpenseDraft]
    DRAFT -->|importReceipt callback| RS[ReceiptService]
    RS -->|extractBytes| IEX[InvoiceExtractionService]
    IEX -->|parse| PARSER[InvoiceTextParser]
    FORM -->|saveExpense / findDuplicates| APP[AppState]
    TABS[Other tabs and forms] -->|queries / mutations| APP
    APP -->|record and link transactions| DB[VaultDatabase]
    APP -->|createBackup / restoreBackup| BS[BackupService]
    BS -->|exportData / importData| DB
    DB -->|encode / decode| SNAP[BackupSnapshot]
    BS -->|encode / decode| SNAP
    BS -->|readDecryptedBytes / storeRestoredBytes| RS
    PORTAL[RazorpayAutomationScreen] -->|confirmation / typed events| SESSION[RazorpaySession]
    PORTAL -->|buildFill / buildSubmit| SCRIPT[RazorpayAutomationScript]
    PORTAL -->|prepareUploads| RS
    PORTAL -->|runJavaScript / InvoiceVault channel| WEB[Platform WebView]
    PORTAL -->|recordSubmission| APP
```

Arrows name direct calls or injected callbacks, not network requests. Sources: [capture draft](../lib/expenses/expense_draft.dart), [state](../lib/core/app_state.dart), [database](../lib/core/database.dart), [snapshot](../lib/core/backup_snapshot.dart), [receipts](../lib/services/receipt_service.dart), [backup](../lib/services/backup_service.dart), [extraction](../lib/services/invoice_extraction_service.dart), [parser](../lib/services/invoice_text_parser.dart), [portal screen](../lib/screens/razorpay_automation_screen.dart), [session](../lib/services/razorpay_session.dart), [scripts](../lib/services/razorpay_automation.dart).

`AppState` publishes read-only loaded collections through `ChangeNotifier`. Its generic `_run` returns results, records errors, rethrows failures and notifies listeners. Screens do not access its database or backup implementation directly.

`ExpenseDraft` consumes stable [extraction/import outcomes](../lib/expenses/invoice_extraction.dart), not native OCR/file implementations. After persistence commits, `CommittedMutationException` distinguishes failed follow-up work from a rejected write. Failed refresh sets `needsRefresh`, blocks stale-dependent changes and exposes a refresh action.

`MainActivity` ([android/app/src/main/kotlin/com/invoicevault/MainActivity.kt](../android/app/src/main/kotlin/com/invoicevault/MainActivity.kt)) extends `FlutterActivity` and copies receipts shared from Android's Files app into the cache, because `receive_sharing_intent` otherwise returns a `/storage` path the app cannot read. Flutter plugins provide the other Android functions. The [Android manifest](../android/app/src/main/AndroidManifest.xml) declares `CAMERA` and `INTERNET` and an exported `singleTask` launcher that accepts `ACTION_SEND`/`SEND_MULTIPLE` for `image/*` and for `application/pdf`.

## Storage

### Database: `invoice_vault.db`

`VaultDatabase._open` ([database.dart](../lib/core/database.dart)) opens `invoice_vault.db` in the app's *support* directory via `getApplicationSupportDirectory()`. Format version is **3**. Tables: `benefits`, `expenses`, `attachments`, `submissions`, `submission_expenses`. `PRAGMA foreign_keys = ON` is set at open. `attachments.expense_id → expenses.id`, and both `submission_expenses` foreign keys, carry `ON DELETE CASCADE`; `expenses.benefit_id → benefits.id` has no cascade rule.

- Database password: a random 32-byte value generated at `Random.secure()`, stored in secure-storage under **`invoice_vault_db_key`**. No key values were read during this work.
- One upgrade path exists at old→v3: it drops a submissions-tracking index, marks submission-linked expenses `submitted`, and maps legacy status values (`uploading`, `submissionUncertain`, `rejected`) to `ready` or `missingProof` by attachment presence.
- A database transaction groups inserts/updates/deletes into one operation; on failure the transaction rolls back. Receipt-file writes are deliberately separate from DB transactions.

### Receipt files: `receipts/<uuid>.ivf`

`ReceiptService.importAndExtract` ([receipt_service.dart](../lib/services/receipt_service.dart)) writes each new receipt under `receipts/<uuid>.ivf` in the app *documents* directory. It records original filename, MIME type, clear-file size, and SHA-256 (content fingerprint; used for duplicates and integrity checks).

- New files: AES-256-GCM, 12-byte nonce + 16-byte tag + ciphertext, prepended by magic header **`IVF1`**.
- Attachment key: a separate random 32-byte value stored under **`invoice_vault_attachment_key`** (cached in memory once read).
- `_decryptFileBytes` also treats any file without the `IVF1` header — or under 32 bytes — as legacy **clear** bytes. New imports are encrypted; this does not prove every file on an existing device is encrypted.

### Other state

| Item | Where | Notes |
| --- | --- | --- |
| Selected theme | secure-storage key `invoice_vault_theme` | values: `system` / `light` / `dark` |
| Backups | `backups/` in app documents dir | contain record tables + receipt bytes; do **not** contain theme, WebView sign-in, or device keys |
| Screen state, loaded lists, duplicate confirmations, automation flags | memory | |
| Sign-in for Razorpay | platform WebView | no app code found that stores or reads credentials |
| OCR + upload + sharing temporaries | OS temp dir | unencrypted while they exist; code requests deletion in `finally` |
| App-shared receipts (share sheet) | native share, arriving via `receive_sharing_intent` | repeated paths are suppressed while queued or open, then released when the intake closes |

No background worker, work queue, or push channel exists in the inspected source. All asynchronization is plain Dart `async`/`await`, an incoming Android share, and periodic `Timer` pollers (3 s screen checks; the script's internal 500 ms watcher up to 60 s).

## Data flow: capture and save an expense

The starting page shows the journey as a diagram; here are the code-level details.

**Entry:** [ExpenseFormScreen](../lib/screens/expense_form_screen.dart). The user photographs, picks files, or shares from another app.

1. `_takePhoto` (`image_picker`, `imageQuality: 95`), `_pickFiles` (`file_picker`, custom extensions `pdf jpg jpeg png webp heic`), or `initialPaths` (shared receipt) supply paths to `_importPaths`.
2. `_importPaths` delegates to `ExpenseDraft.importPaths`, which calls the injected `ReceiptService.importAndExtract` per path. Receipt import checks the source exists, encrypts bytes, deletes the source if it is a copy in the app's own cache, computes SHA-256, builds the attachment, then attempts text extraction.
3. `InvoiceExtractionService.extractBytes` picks PDF vs image processing. PDF: text from up to **12 pages** via `pdfrx` structured text; if that yields a date and total, return suggestions directly; otherwise OCR (**ML Kit `TextRecognizer`, latin script**) of rendered page images for up to **3 pages** at 1.5–3.0 scale. Image path: OCR on the whole file via `InputImage.fromFilePath`.
4. `InvoiceTextParser.parse` scores labelled lines. Amount labels: `grand total` 100, `total payable`/`amount payable` 99, `invoice total` 98, `total amount` 97, `order total` 96, `net amount` 94, `amount paid` 92; a bare `total` prefix is 80; a currency-only amount (no label) scores 55% confidence. Excluded amount lines: `subtotal`, `sub total`, `discount`, `you saved`, `savings`, `total tax`, `tax total`, `cgst/sgst/igst`, `shipping`, `delivery fee`, `round off`. Date labels: `invoice date` 100, `bill date` 96, `order date` 92, generic `date:` 82; `due date` / `delivery date` / `ship date` excluded. Accepted date windows: **now − 5 years … now + 31 days**.
5. `ExpenseDraft._applyExtraction` avoids overwriting edits made while import is pending:
   - **Amount** fills only if total *and eligible* fields are unchanged. **Date** fills only for a new expense whose date was not manually edited. **Invoice number** fills only if unchanged and either new or previously empty. The widget keeps its controllers synchronized with draft values.
   - `claimAmountFromInvoice` = `totalAmount.floorToDouble()` (paise dropped, no rounding up).
6. `_warnAboutDuplicates` calls `AppState.findDuplicates` on import and save using [ExpenseIdentity](../lib/core/expense_identity.dart), without fabricating a stored Expense. A warning offers Cancel or Add anyway; acknowledgement suppresses repeated warnings for that saved receipt in this form session. `ExpenseIdentity.matches` preserves file-hash, normalized merchant/invoice, same-day total and historical fingerprint signals. Its fingerprint encoding remains merchant | `yyyy-MM-dd` | amount to two decimals | invoice number, SHA-256 of the normalized pipe-joined string.
7. `_save` requires a name, a benefit, positive amounts, and a whole-rupee claim not exceeding the total. Without attachments it forces status `missingProof`. `AppState.saveExpense` re-checks: locked expense (already submitted or submitted-linked) is refused, amounts non-negative, claim whole-rupees and ≤ total.
8. `VaultDatabase.saveExpense` inserts or updates the expense row and replaces its attachment rows within one transaction. The receipt files already exist outside that transaction. `AppState` then reloads records and `notifyListeners` propagates changes.

**Cleanup and failures:** `ExpenseDraft.persist` transfers ownership of imported receipts after a successful save, then deletes removed attachments. `dispose` discards unsaved imports; an import completing after disposal deletes its result. Disposal during an in-flight save defers cleanup until persistence settles, so a committing write does not lose its receipts. Cleanup errors do not mask the primary outcome. Process-death recovery remains **Unknown**: startup does not sweep orphaned receipt files.

Partial imports finalize successful receipts and their suggestions even if a later file fails. Committed-mutation failures transfer receipt ownership before surfacing the warning; ordinary write failures leave ownership with the draft.

Deletion of a submission-linked expense is blocked. Otherwise the database row is deleted first; refresh and all receipt cleanup are then attempted independently. Failure is reported as a committed mutation, never as a rejected database deletion.

**Observed (2026-10-30):** the invoice parser read a synthetic invoice total ₹1,100.75, invoice date 29 October 2026, invoice number SYN-042 in the direct-Dart probe. **Code-backed only:** the form would then suggest a ₹1,100 claim and a status of Ready.

## Data flow: mark Submitted, undo the mark

**Entries:** `ExpensesScreen._markAsSubmitted` (per expense) and [SubmissionFormScreen](../lib/screens/submissions_screen.dart) `_save` (groups multiple Ready expenses). This is local bookkeeping only.

1. The user picks one or more Ready expenses and enters an amount; quick mark and portal recording use the same state action.
2. `AppState.recordSubmission` resolves selected IDs, rejects already-submitted expenses, requires one benefit and a positive whole-rupee amount no larger than selected claims, assigns an ID, persists and reloads. Repeating an already-recorded ID is idempotent. Historical detachment uses a separate action rather than bypassing new-record checks.
3. `VaultDatabase.saveSubmission` persists the submission and its links in a transaction, then calls `_syncExpenseStatus` per affected expense: any remaining submission link → `submitted`; else `ready` if attachments exist, `missingProof` otherwise.
4. `AppState.isExpenseLocked` returns true for an expense with a submission link or status `submitted`. The forms read this; `AppState.saveExpense` refuses to modify such an expense.
5. `SubmissionDetailsSheet._detachReceipts` ("Undo submitted mark") calls `AppState.detachSubmissionReceipts` — keeps the submission row (amount/date/description) but empties `expenseIds`, then `_syncExpenseStatus` re-derives the expense statuses. Razorpay is not involved.
6. `AppState.deleteSubmission` re-syncs statuses. The details sheet only exposes Detach — there is no delete-submission button on the UI in the inspected source.

**Progress math:** `AppState.submittedForMonth` filters expenses by *benefit id + status submitted + purchase date month* and sums their **`eligibleAmount`** — not `Submission.requestedAmount`, and keyed to the purchase month, not the submitted month. `DashboardScreen` uses it for the per-benefit `_BenefitMonthCard` and its own month hero. The traced save path does not enforce benefit limits or deadlines. _Owner decision needed: [Owner decisions](repository-baseline.md#owner-decisions-code-choices-intent-unknown)._

## Data flow: auto-fill the Razorpay portal

**Entry:** `ExpenseFormScreen` → `FilledButton` "Save and fill Razorpay form", or `ExpensesScreen` upload button on a Ready expense with attachments. Both open `RazorpayAutomationScreen`.

On `initState` the screen runs `_configureController` and `_prepareFiles` un-sequenced (no await ordering imposed). The live portal starts loading before any user confirmation.

1. `ReceiptService.prepareUploads` returns a `PreparedUploadBatch` owning a unique temporary directory. Each file is decrypted and its copy/compression **awaited** before the decrypted source is deleted. Files at most 4,900,000 bytes are copied; larger images use width/quality ladders and PDFs are rebuilt from page images until under the cap or preparation fails. Partial preparation disposes the entire batch. Sharing callers dispose after sharing; the portal disposes after closing (or immediately if preparation completes after unmount).
2. `_configureController` enables unrestricted JavaScript, adds a JavaScript channel `InvoiceVault` (Dart receives `JavaScriptMessage`), sets a `NavigationDelegate` allowing only hosts equal to `payroll.razorpay.com` or ending in `.razorpay.com`, and installs `setOnShowFileSelector`, returning the prepared file URIs when the portal opens a file picker.
3. `_confirmAndStart` re-validates the whole-rupee claim and asks the user to confirm, then `_startAutomation` runs a 3-second `Timer.periodic` poller and immediately invokes `_runAutomation`, which runs `RazorpayAutomationScript.buildFill` once page load progress reaches 1 and after every further page finish.
4. `buildFill` runs a script in the page: it exits with `login_required` if any password input exists and the body text mentions "login". It looks for an element whose normalized text is exactly `"upload new reimbursement for tax exemption"` and takes its nearest form (or the closest enclosing element holding ≥3 inputs) as scope. If no scope is found, it clicks a visible link/button whose text contains "flexible benefits" (dispatching `navigating`), or fails with `form_not_found`. Inside that scope it locates: the Flexible Benefit `select`, the `amount` number input, the `description` textarea, and the `input[type=file]`. It dispatches native setters and `input`/`change`/`blur` events, picks the matching benefit option by `portalBenefitName` name mapping (`Meal / Food` → `Meal / Food Vouchers`, etc.), and dispatches `filled`. Then it clicks the file input so the portal opens a picker; Android's selector callback supplies the app's prepared receipt copies.
5. An in-page watcher (500 ms, up to 120 checks) waits for proof, then verifies exact values and button availability. Ready is a review state, never an automatic submit action.
6. `RazorpayPortalEvent.parse` rejects malformed/unknown messages. [RazorpaySession](../lib/services/razorpay_session.dart) owns confirmation, fill, ready, submit and recording transitions; messages include an operation ID so stale events cannot advance a different attempt. Fill and submit share DOM lookup/value-check helpers in the script builder.
7. The visible Submit to Razorpay button requires a second confirmation. Record freshness is checked before and after confirmation, before any submit script. `buildSubmit` rechecks values, proof and button availability, clicks Add Request, and sends `submit_clicked`; the session allows local recording only in its submitting phase. The screen passes a stable submission ID to `AppState.recordSubmission`. **No portal acknowledgement is awaited.** [Meaning of Submitted](repository-baseline.md#priority-2-decide-what-submitted-means) remains an owner decision.

**Failure paths:** `_stopWithError` stops filling and displays the message. JavaScript exceptions surface in the status line. A rejected local save after a portal click can leave the portal request without a local record. A committed local save with failed refresh is instead shown as saved with a refresh warning, with no second submission attempt.

**Unknown:** actual portal sign-in, attachment acceptance, portal markup compatibility, or what the portal shows after Add Request (including true success/rejection UI). No live portal action was exercised in this work.

## Data flow: backup and restore

**Entry:** [SettingsScreen](../lib/screens/settings_screen.dart) `_exportBackup` / `_restoreBackup`.

**Create:** password ≥8 chars, confirmed. `AppState.createBackup` → `BackupService.createEncryptedBackup`:
- `database.exportData` reads all five tables transactionally into a typed `BackupSnapshot`; encoding includes `schemaVersion: 3` and `exportedAt`.
- Every attachment row is read through `receiptService.readDecryptedBytes`, its clear length and SHA-256 verified, and the bytes archived as `receipts/<id><original extension>` next to a `data.json`.
- Missing or damaged proof aborts the backup (nothing is written).
- `BackupCipher` (PBKDF2-HMAC-SHA256, 150000 iterations, 256-bit key, 12-byte nonce, 16-byte tag) encrypts the ZIP; output is `IVB1` magic + salt + nonce + tag + ciphertext written to `backups/invoice-vault-<timestamp>.ivb`.
- Settings shares the file via the OS share sheet. The local `.ivb` copy remains.

**Restore:** file picker for `.ivb`, password, replace-data confirmation. `BackupService.restoreEncryptedBackup`:
1. Verifies `IVB1` magic and minimum length; `BackupCipher.decrypt` wrong-password failures become `FormatException('Incorrect password or damaged backup')`.
2. ZIP-decrypts with verification and requires `data.json`.
3. `BackupSnapshot.fromMap` owns the version gate: versions 1, 2 and 3 are accepted; export emits 3. All five collections must be explicit lists; missing/null metadata is rejected rather than interpreted as an empty vault.
4. For an accepted version: for each attachment decode `receipts/<id><ext>`, verify clear length and SHA-256; any mismatch or missing entry aborts before any local changes.
5. Stages each receipt through `receiptService.storeRestoredBytes` under a fresh random filename in `receipts/`, encrypted with the destination device's key. Attachment IDs and original filenames remain metadata, not writable destination paths. Any failure deletes staged files and rethrows.
6. `VaultDatabase.importData` replaces all five tables transactionally from the typed snapshot and restored attachment paths. Legacy status decoding is shared with stored models; descriptions retain their original stored text until display decoding.
7. On success, obsolete previous receipt files are deleted (best-effort).

**Unknown:** crash recovery during restore still requires a native-device check. Isolated synthetic backup and receipt checks, when run, are recorded in the [check ledger](repository-baseline.md#check-ledger); they do not exercise SQLCipher's native transaction implementation.

### Backup format at a glance

| Offset | Field |
| --- | --- |
| 0–3 | ASCII `IVB1` |
| 4… | AES-GCM ciphertext with 16-byte salt for PBKDF2 and 12-byte nonce, then 16-byte GCM tag (structure from `BackupCipher.encrypt`) |

The envelope and encryption parameters are unchanged by the refactor. Version compatibility and typed rows live in [BackupSnapshot](../lib/core/backup_snapshot.dart), rather than separate restore gates.

## Verification limits

Native SQLCipher, OCR, PDF rendering, Android intents, WebView sign-in and remote portal behavior require a disposable Android target. Offline tests do not establish those integrations. Current check results and unreviewed areas live in the [evidence record](repository-baseline.md).

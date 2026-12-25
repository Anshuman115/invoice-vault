# Evidence record: repository baseline

Read [the starting page](README.md) first; this file records what was verified there and what was not.

It separates code inspection from successful execution. Check history is dated; a check on this page is not a re-run of the app.

- **2026-10-30** — original repository discovery and component probe (direct Dart).
- **2026-10-31** — language rewrite of the documentation only; no application checks were repeated.
- **2026-11-16** — structural refactor and behavioral-test rewrite; current results are recorded below without replacing discovery history.
- **2026-12-25** — first public release; the signed release build was checked on an Android emulator.

## Repository state at record time

**Observed 2026-10-31:** `git status --short --branch` reported `No commits yet on main`; `git rev-parse --verify HEAD` failed (exit 128). All tracked-able content (`README.md`, `docs/`, `lib/`, `android/`, `test/`, configs, `pubspec.lock`) is untracked. There is no Git revision to cite; the file tree itself was treated as the snapshot.

**Code-backed:** [pubspec.yaml](../pubspec.yaml) declares `version: 1.1.0+3`, `sdk: ^3.8.1`. [main.dart](../lib/main.dart) starts the Flutter app. Android is the only platform project found; [MainActivity.kt](../android/app/src/main/kotlin/com/invoicevault/MainActivity.kt) is the concrete activity (empty boilerplate Kotlin package dirs aside).

The discovery inventory found no other platform project, companion repo, CI definition, repository agent instructions (AGENTS.md/CLAUDE.md), glossary, architecture decision records, or planning tracker. `docs/` was empty before 2026-10-30 discovery.

## Coverage ledger

"Traced" means **Code-backed**: the source path was followed statically, not executed. Column 4 records what stopped runtime verification, when it stopped.

| Area | Source entry anchor | Status | Missing prerequisite / limit |
| --- | --- | --- | --- |
| Start app, receive shares | [main.dart](../lib/main.dart) `main`, `HomeShell._handleSharedFiles`, `_drainSharedFiles`; [AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml) | Traced 2026-10-30 | Android execution; no disposable test environment established |
| Load data, financial-year rollover, theme | [app_state.dart](../lib/core/app_state.dart) `initialize`, `_seedBenefits`, `_ensureCurrentFinancialYear`, `setThemePreference`; [database.dart](../lib/core/database.dart) `_open` | Traced 2026-10-30 | Real database/secure storage not opened |
| Capture, edit, duplicate warnings | [expense_form_screen.dart](../lib/screens/expense_form_screen.dart) `_importPaths`, `_applyExtraction`, `_save`, `_warnAboutDuplicates`; [receipt_service.dart](../lib/services/receipt_service.dart) `importAndExtract` | Traced 2026-10-30 | Camera, picker, encrypted writes, DB save not run |
| Text suggestions, record conversion | [invoice_text_parser.dart](../lib/services/invoice_text_parser.dart) `parse`; `InvoiceExtractionResult.merge`; [models.dart](../lib/core/models.dart) map methods | **Exercised (2026-10-30 component probe) + traced** | PDF, image, and screen code paths not included |
| PDF, OCR, upload file prep | [invoice_extraction_service.dart](../lib/services/invoice_extraction_service.dart) `_extractPdf`, `_extractImage`; [receipt_service.dart](../lib/services/receipt_service.dart) `prepareForUpload`, compression | Traced 2026-10-30 | Native libs and a synthetic receipt store needed |
| Mark Submitted / undo | [submissions_screen.dart](../lib/screens/submissions_screen.dart) `_save`, `SubmissionDetailsSheet._detachReceipts`; [expenses_screen.dart](../lib/screens/expenses_screen.dart) `_markAsSubmitted`; `AppState`, database methods | Traced 2026-10-30 | DB status changes and Android controls not run |
| Benefits and progress | [dashboard_screen.dart](../lib/screens/dashboard_screen.dart) `build`, `_BenefitMonthCard`; [benefit_form_screen.dart](../lib/screens/benefit_form_screen.dart); [app_state.dart](../lib/core/app_state.dart) `submittedForMonth` | Traced 2026-10-30 | Date/amount rules need owner decisions (see below) |
| Razorpay form automation | [razorpay_automation_screen.dart](../lib/screens/razorpay_automation_screen.dart); [razorpay_automation.dart](../lib/services/razorpay_automation.dart) `buildFill`, `buildSubmit` | Traced 2026-10-30 | Live portal excluded by policy; needs simulated portal + disposable device |
| Backup and restore | [settings_screen.dart](../lib/screens/settings_screen.dart) `_exportBackup`/`_restoreBackup`; [backup_service.dart](../lib/services/backup_service.dart); database `exportData`/`importData` | Traced 2026-10-30; **one Code-backed defect (finding 1)** | Full create/restore blocked |
| Expense search, receipt display | [expenses_screen.dart](../lib/screens/expenses_screen.dart) filters; [expense_tile.dart](../lib/widgets/expense_tile.dart) | Partially traced 2026-10-31 | Filter boundaries, tile accessibility not reviewed |
| Tests and build setup | 8 files in [test/](../test/); pubspec, analysis options, Gradle, manifest | Read 2026-10-30 | Suite and builds not run; see below |
| Dependency/plugin internals | Plugin source, ML Kit, SQLCipher, WebView, secure storage | **Unreviewed** | Imports do not prove plugin behavior or security properties |

### Refactor coverage (2026-11-16)

**Code-backed:** financial-year defaults are shared by state/form/filter; invoice duplicate identity no longer depends on receipt-file processing; capture owns attachment lifetime; new submission validation is centralized; backup/export share `BackupSnapshot`; upload batches own temporary files; typed portal events and session transitions replace widget flags; incoming-share deduplication follows the open intake lifetime. See [decisions and remaining cases](refactor-decisions.md).

The earlier ledger describes the discovery snapshot. Native plugin behavior, process-death recovery and live Razorpay remain outside the local refactor checks.

## Check ledger

### Environment (Observed 2026-10-30)

| Item | Result |
| --- | --- |
| Host | macOS ARM64 (Darwin) |
| Dart executable | `flutter/bin/cache/dart-sdk/bin/dart` reported `3.8.1 (stable)` |
| Flutter stored version | `3.32.8` (from `flutter/bin/cache/flutter.version.json`); wrapper never run |
| Other tools | `flutter`, `java`, `adb` resolved on PATH; not run |
| Android SDK/NDK completeness | **Unknown** — no build was attempted |

### Refactor checks (2026-11-16)

**Observed:** installed Dart 3.8.1 on macOS ARM64. Commands used the installed Dart executable and cached Flutter tool snapshot with `FLUTTER_ROOT` set, analytics suppressed, and no SDK bootstrap/update.

| Command / action | Result |
| --- | --- |
| Cached Flutter tool `pub get --offline --enforce-lockfile` | Resolved existing packages from cache; no network resolution |
| Cached Flutter tool `test --no-pub` before edits | 26 tests passed, including the original source-text tests |
| Cached Flutter tool `pub get --offline` after removing unused declarations | Removed Cupertino icons; cross_file changed from direct to transitive; no package versions upgraded |
| Cached Flutter tool `pub get --offline` for the offline WebView test adapter | Promoted cached `webview_flutter_platform_interface` 2.14.0 from transitive to dev dependency; no package versions upgraded |
| Cached Flutter tool `analyze --no-pub` after integration | No issues found |
| First integrated `test --no-pub --reporter expanded` | 194 passed, 8 failed: idle share navigation, one off-screen save tap, missing file-proxy forwarding, and five portal widget setup timeouts |
| Cached Mermaid CLI with installed Chrome, synthetic temporary files | Three diagrams rendered and inspected; module graph changed to top-to-bottom for readability. Initial render lacked Puppeteer's expected Chrome; explicitly selecting installed Chrome resolved it. No browser installation or profile access |
| Focused four-file retry | 23 passed, 1 off-screen tap failure, then command timed out at 120 seconds while the portal fixture awaited real I/O under the fake clock |
| Focused capture/portal retry | 9 passed, 3 portal script-completion timeouts; capture tap corrected after pumping the scroll layout |
| Focused portal widget verification after separating dispatch from real-I/O completion | 5 tests passed |
| Final cached Flutter tool `test --no-pub --reporter expanded` | **202 tests passed** |
| Final cached Flutter tool `analyze --no-pub` | **No issues found** |
| Final documentation reference check | 112 local paths and heading anchors resolved |

**Observed coverage:** host tests exercise capture/duplicate dialogs, active-share deduplication, visible refresh recovery, draft ownership, immutable state, submission validation and financial-year rules. They use an in-memory database and mock secure storage. Receipt/backup checks use real encryption and disposable files but a snapshot database adapter, not SQLCipher. Portal tests execute generated JavaScript in Node against a synthetic document; widget checks use an offline WebView adapter with explicit script completion. No installed app database or live Razorpay connection is opened.

**Skipped / Unknown:** no Android installation, native SQLCipher migration/transaction run, camera/picker/share-sheet run, native OCR/PDF execution, live WebView/portal acceptance, or process-death recovery was exercised. No disposable Android target was established. Widget assertions cover rendered controls and navigation, not native-host visual verification. Only run-created temporary resources were removed, including a fixture left by the timed-out command.

### Release checks (2026-12-25)

**Observed:** Flutter 3.32.8 on macOS ARM64. The signed arm64 release APK ran on an Android 17 (API 37) emulator with synthetic receipts.

| Check | Result |
| --- | --- |
| `flutter analyze` | No issues found |
| `flutter test` | 203 tests passed |
| First launch | SQLCipher database opened and four benefits were seeded |
| Share from the Files app, cold and warm start | Failed at first: the form opened without the receipt. Passed after the `MainActivity` fix |
| On-device reading of three PNG receipts and one PDF | Amount, date and invoice number found in all four |
| Duplicate warning | Shown when the same receipt was shared again |
| Mark as submitted, then force-stop and reopen | Records and totals kept |
| Backup, clear all app data, restore | All four expenses and both submissions returned; the PDF receipt was listed again |
| Restore with a wrong password | Existing data unchanged |

**Not checked:** a physical phone, the arm32 APK, the camera, upgrading an older database, the live Razorpay portal, and recovery after a crash.

### Discovery commands and results (2026-10-30/31)

| # | Command / action | Target | Result |
| --- | --- | --- | --- |
| 1 | `git status --short --branch && git rev-parse HEAD && git log -1 --format=%s` | repo root | **Observed 2026-10-30 & 2026-10-31:** status OK; `rev-parse` exit 128 (no HEAD); log skipped. Not an app failure. |
| 2 | `command -v flutter dart java adb` | PATH | **Observed 2026-10-30:** all four resolved; nothing was run through them. |
| 3 | Search for package metadata, other platform dirs, CI, tracker, glossary | repo files | **Observed 2026-10-30:** `.dart_tool/package_config.json` absent; no other platform projects; no CI/tracker/glossary. |
| 4 | `mktemp -d /tmp/invoice-vault-understand.XXXXXX` | — | **Observed 2026-10-30:** created disposable dir for the probe. |
| 5 | `env HOME="$PROBE" XDG_CONFIG_HOME="$PROBE" DART_SUPPRESS_ANALYTICS=true "$DART" --version` | disposable dir; installed Dart binary | **Observed 2026-10-30:** `3.8.1 (stable)`. |
| 6 | Same env, `"$DART" "$PROBE/probe.dart"` | actual [invoice_text_parser.dart](../lib/services/invoice_text_parser.dart) + [models.dart](../lib/core/models.dart) via `file://` imports | **Observed 2026-10-30:** exit 0, ten `PASS` lines, summary quoted below. |
| 7 | Dart LSP lookup for `AppState` from [main.dart](../lib/main.dart) | source | **Observed 2026-10-30:** "No definition found" (an LSP/index limitation). Imports were followed manually instead; this did not imply the symbol was missing. |
| 8 | `flutter analyze --no-pub`, `flutter test --no-pub` | — | **Blocked, not run:** needs resolved package metadata; resolution was outside this scope. |
| 9 | `flutter pub get`, Gradle, APK builds | — | **Skipped:** would write package/build state, possibly download files. |
| 10 | `flutter run`; camera; sharing; OCR; SQLCipher; backup create/restore | — | **Blocked, not run:** need disposable Android storage + synthetic data. Default startup would touch app storage. |
| 11 | Razorpay login / fill / submit; external share of a real file | — | **Excluded by policy, never attempted.** |

The probe (temp script, since deleted) printed:

```text
10 synthetic parser/model scenarios passed; no platform plugins or external services used.
```

The ten cases (assertions made against the *real* parser and model source):

1. A labelled total was selected over subtotal/tax.
2. Invoice date chosen over due date.
3. Invoice number extracted.
4. Currency-only amount flagged for review.
5. Missing fields produced no suggestions.
6. Impossible date rejected.
7. Merge picks higher-confidence values.
8. Expense amounts/status survive map round-trip.
9. Legacy status values convert to current states.
10. Submission amount/description/links survive map round-trip.

These cover components only — not a Flutter suite pass, not an app test.

### Reported (not re-verified)

- An earlier README, dated **2026-08-02**, reported `flutter analyze` clean, `flutter test` passed and a successful ARM64 profile APK build. Not repeated; treated as historical.
- Persistent WebView sign-in for Razorpay: **Reported** by README; no code or run evidence here.
- [README](../README.md) states tax eligibility decisions stay with employee and employer — product guidance, **Reported**.
- At discovery (2026-10-30/31), duplicate-dialog and no-auto-submit tests asserted source text rather than behavior. The 2026-11-16 refactor replaces those assertions with widget, session and executed-script checks; current test files are not the historical versions.

### Startup effects and withheld commands

**Code-backed, revalidated 2026-11-16:** `flutter run` (or opening the app on a device) has these startup effects:

- creates the database encryption key in secure storage if absent; the receipt key is created later, when receipt bytes are first stored
- creates or migrates the SQLCipher database (`CREATE TABLE` / `ALTER`-type migration to v3)
- seeds four zero-limit benefits or copies last year's benefits into the current financial year
- listens for Android share intents from outside the app

Opening the Razorpay screen contacts the live `payroll.razorpay.com` and prepares unencrypted upload copies of receipts — before the user confirms anything (loading is started in `initState`).

`flutter pub get`, Gradle builds, or running the app also modify host state (package metadata, build trees). These consequences plus the policy limits above are why checks 8–11 were not run.

## Findings and next work

The following findings belong to the **2026-10-30/31 discovery snapshot**. The 2026-11-16 refactor addresses structural items; unresolved product decisions remain proposals, not a separate tracker.

### Priority 1: restore rejects the format version this app creates

**Current status, Code-backed 2026-11-16:** replaced independent version gates with [BackupSnapshot](../lib/core/backup_snapshot.dart), used by database export/import and archive restore. It accepts 1/2/3 and emits 3. The evidence below is retained as historical context.

**Code-backed** (both halves read at lines, 2026-10-30).

- `VaultDatabase.exportData` writes `'schemaVersion': 3` on every backup ([database.dart](../lib/core/database.dart)).
- `VaultDatabase.importData` accepts `schemaVersion` 1, 2, and 3 ([database.dart](../lib/core/database.dart)).
- `BackupService.restoreEncryptedBackup` accepts only 1 and 2: `if (data['schemaVersion'] != 1 && data['schemaVersion'] != 2)` throws *"Unsupported backup version"* ([backup_service.dart](../lib/services/backup_service.dart)).

**Historical effect:** a valid version-3 backup exported by the discovery snapshot was rejected by its restore gate. This was established statically, not by restoring a device backup.

**Implemented direction (2026-11-16):** one compatibility contract replaces both gates rather than adding another independently maintained condition.

**Native success check still needed:** on disposable Android storage with synthetic records, create and restore a complete backup; compare SQLCipher records and receipt bytes. Wrong-password, damaged/missing receipt and unsupported-version failures must leave original records intact. Host-level checks are listed in the current ledger above.

### Priority 2: decide what Submitted means

**Code-backed** (tracer, 2026-10-30).

- The user confirms, `buildSubmit` runs in-page final checks, clicks the portal's **Add Request** button, and immediately dispatches `submit_clicked` — before any server acknowledgement ([razorpay_automation.dart](../lib/services/razorpay_automation.dart)).
- On receiving `submit_clicked`, `_handlePortalMessage` calls `_markSubmitted`, which inserts a `Submission` and flips the expense to `submitted` ([razorpay_automation_screen.dart](../lib/screens/razorpay_automation_screen.dart)).

**Effect:** "Submitted" means *a click was triggered on the portal*, not *the portal accepted the request*.

**Owner decision required.** If submission-triggered-click is the intended meaning, record that in the README or a doc comment. If acceptance is required, identify a reliable portal success signal first, then gate `_markSubmitted` on it. Do not add auto-retry without a rule preventing duplicate remote requests.

**Proposed check:** against a simulated portal — rejection after the click, delayed acceptance, page navigation, and failed local DB save. Under an acceptance rule, the UI must not display confirmed acceptance if the portal rejected the click.

### Owner decisions (code choices; intent unknown)

### How do partial submissions count toward progress?

Code-backed: the original group form allowed `requestedAmount` below selected claims; the centralized `AppState.recordSubmission` preserves that rule. `AppState.submittedForMonth` and dashboard cards sum full `eligibleAmount` by *purchase month*, ignoring `requestedAmount` and submission date. Undo retains the submission but strips links and the expense's contribution.
Example that exposes this: submit one ₹100 expense for ₹80, then look at the dashboard card.

### How do annual limits and older months combine?

Code-backed: `_BenefitMonthCard` chooses only the *label* (`annual limit` vs `monthly limit`) from the benefit period; both compare the same single displayed month's submitted total against `benefit.limitAmount` ([dashboard_screen.dart](../lib/screens/dashboard_screen.dart)). `AppState.activeBenefits` filters by today's financial year even when the user views an older month ([app_state.dart](../lib/core/app_state.dart)). Owner to decide intended display for a two-month, two-financial-year example before any code change.

### Should Needs-review status ever be set?

Code-backed: the extraction path can set a UI warning flag on the form, but `ExpenseStatus.needsReview` is never assigned by any screen or service in the inspected source — it appears only in the enum, a status-count display, a legacy mapping branch, and the status filter tiles. Owner to confirm whether this state is vestigial or should be reachable, affecting both display and future tests.

### Privacy wording: what exactly stays encrypted?

Code-backed: new imports use IVF1 AES-GCM. `ReceiptService.prepareUploads` creates temporary cleartext owned by a prepared batch; sharing and portal callers dispose it. Process-death cleanup is not guaranteed. Legacy files without the IVF1 header remain readable as cleartext. Since 2026-12-25 the settings text says that reading, sharing and uploading make a temporary unencrypted copy.

### Is release distribution intended?

Decided 2026-12-25: signed APKs are published on GitHub Releases for sideloading. [build.gradle.kts](../android/app/build.gradle.kts) reads the release key from `android/key.properties` and uses the debug key only when that file is absent.

### Suspected issue: upload-prep deletion timing

**Historical finding (2026-10-30), runtime effect was Unknown:** `prepareForUpload` returned copy/compression futures without awaiting them before deleting the decrypted source in `finally`.

**Current status, Code-backed 2026-11-16:** private single-file preparation awaits each operation before deleting the source; the public `prepareUploads` batch owns all files and disposes partial output on failure. This removes the implicit source-lifetime contract. Native PDF rendering and process-death cleanup remain unchecked; host file checks belong in the current ledger.

## What is unchecked

The following need a safe native test environment before confidence claims can be made:

- First launch, retry, and database migration from older versions.
- Secure-storage recovery and temp-file cleanup after process death (`SIGKILL`, low memory, reboot) — cleanup calls exist but a crashed-then-restarted app has never been exercised here.
- PDF render, OCR readiness, HEIC image support, and byte fidelity of compressed receipts (can the portal actually open them?).
- Android camera, share-intent, and file-permission flows on real hardware.
- WebView sign-in persistence and long-term portal markup compatibility.
- Portal acceptance behavior after Add Request; real remote success signal.

Host test results do not settle these native/external questions. Use an owner-authorized disposable Android target and synthetic receipts; do not launch against an existing installation's data or sign into the live portal as part of an offline check.

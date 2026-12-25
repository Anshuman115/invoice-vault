# Invoice Vault

Invoice Vault is an offline Android app that helps an employee keep receipts and track reimbursement requests (Flexible Benefit Plan, or FBP). Receipt capture, review, submission bookkeeping, backups, and a Razorpay form filler all run on the device.

**Code-backed storage:** records live in SQLCipher `invoice_vault.db` in app support; receipt files in app documents `receipts/`; backups in documents `backups/`. Device encryption keys and theme preference live in secure storage. There is no application backend. Google ML Kit reads text on the device and [sends its own performance and usage metrics](https://developers.google.com/ml-kit/terms) to Google.

## Important cautions

- **Backup compatibility:** export and restore now share one versioned snapshot contract. Historical discovery found a version mismatch. A full backup and restore passed on an Android emulator on 2026-12-25; crash recovery is still unchecked. [Finding 1 history](repository-baseline.md#priority-1-restore-rejects-the-format-version-this-app-creates)
- **"Submitted" is local bookkeeping, not proof.** The Razorpay automation records the local submission when the script clicks Add Request; Razorpay acceptance is not verified. [Finding 2](repository-baseline.md#priority-2-decide-what-submitted-means)
- **Portal automation targets a live website whose markup can change.** The scripts find form fields by visible text labels; a redesign of the portal can silently disable or misdirect the fill or submit step. [Unchecked areas](repository-baseline.md#what-is-unchecked)
- **Privacy: not every stored byte is always encrypted.** New receipts are stored encrypted (IVF1); OCR, sharing and portal uploads produce **temporary unencrypted** copies; older pre-IVF1 files may remain unencrypted. Prepared upload batches own their cleanup, but cleanup after process death is not guaranteed. [Privacy decision](repository-baseline.md#privacy-wording-what-exactly-stays-encrypted)
- **Automated cleanup is not proven after a crash.** Temp copies, staged restore files, and obsolete receipt files are deleted by code, but no run has exercised the crash-then-restart path. [Unknowns](repository-baseline.md#what-is-unchecked)
- **A saved change can still need a refresh.** A failed post-commit refresh is reported explicitly, and further record changes and portal submission are blocked until records refresh. Do not repeat a remote submission to repair a local refresh.

Verification is dated in the [check ledger](repository-baseline.md#check-ledger). Host tests and analysis do not verify Android plugins or the live portal. Structural decisions and retained cases are in the [decision log](refactor-decisions.md).

## One main journey: capture a receipt

An employee shares a purchase screenshot from another app, reads the suggested details, names the benefit, and saves. This is the action that drives most of the data the app shows and automates.

```mermaid
sequenceDiagram
    autonumber
    actor Emp as Employee
    participant Src as Device share / picker
    participant Form as Expense form
    participant AppState as AppState record checks
    participant Receipts as Receipt import and extraction
    participant DB as Encrypted database

    Emp->>Src: Share image/PDF
    Src->>Form: File paths
    Form->>Receipts: Import paths through ExpenseDraft
    Receipts-->>Form: Encrypted attachment + suggestions
    Form->>AppState: Duplicate check using ExpenseIdentity
    AppState-->>Form: Duplicate list (may warn)
    Emp->>Form: Confirm name, benefit, amounts
    Form->>AppState: Save reviewed expense
    AppState->>DB: Save expense + attachments (transaction)
    DB-->>AppState: Saved
    Form-->>Emp: Done — expense now Ready
```
*Observed for the parser step (synthetic invoice, 2026-10-30); rest Code-backed. Details in [architecture.md](architecture.md#data-flow-capture-and-save-an-expense).*

The app is also a **Razorpay assistant**. Its embedded browser (WebView) uses the employee's existing portal login. Filling and submission require separate confirmations; the app records the click, not the employer's acceptance:

```mermaid
---
title: Razorpay fill and explicit submit (Code-backed, not a live-portal observation)
---
sequenceDiagram
    autonumber
    actor F as Employee
    participant W as Embedded local browser (WebView)
    participant P as Razorpay FBP site
    participant O as Invoice Vault records

    F->>W: [manual] tap 'Review and fill form'
    W->>P: Post values to portal fields
    W->>P: (their task) open file picker → app supplies receipt copy
    P-->>W: form ready
    W-->>F: 'Form filled. Review every value, then tap Submit to Razorpay.'
    F->>W: [manual] tap 'Submit to Razorpay'
    W->>P: click 'Add Request'
    alt script triggers click without throwing
        W->>O: Record local Submission
    else click throws a JavaScript exception
        W->>F: Error shown
    end
```

## Where changes belong

| You want to change | Look at | Source |
| --- | --- | --- |
| Total progress math, local submission rules | AppState queries and recording action | [app_state.dart](../lib/core/app_state.dart) |
| Invoice identity / duplicate rules; benefit year defaults | Domain modules | [expense_identity.dart](../lib/core/expense_identity.dart), [financial_year.dart](../lib/core/financial_year.dart) |
| Signature details on a form screen | One of the screens | [lib/screens/](../lib/screens/) (`expense_form_screen.dart`, `dashboard_screen.dart`, `benefit_form_screen.dart`, `submissions_screen.dart`) |
| How a suggested value is chosen | Text parser | [lib/services/invoice_text_parser.dart](../lib/services/invoice_text_parser.dart) |
| Applying suggestions and retaining/discarding imported receipts | Capture draft | [expense_draft.dart](../lib/expenses/expense_draft.dart) |
| Receipt file encryption, temp copies, prep-for-upload | ReceiptService | [lib/services/receipt_service.dart](../lib/services/receipt_service.dart) |
| Database schema, transactions, export/import | VaultDatabase | [lib/core/database.dart](../lib/core/database.dart) |
| Backup/restore, password KDF, archive layout | BackupService | [lib/services/backup_service.dart](../lib/services/backup_service.dart) |
| Backup versions and row compatibility | Shared snapshot | [backup_snapshot.dart](../lib/core/backup_snapshot.dart) |
| Webview behavior, page load, message routing | RazorpayAutomationScreen | [lib/screens/razorpay_automation_screen.dart](../lib/screens/razorpay_automation_screen.dart) |
| Form field matching, fill and click scripts | RazorpayAutomationScript | [lib/services/razorpay_automation.dart](../lib/services/razorpay_automation.dart) |

## Choose the next question

| File / anchor | Question it answers |
| --- | --- |
| [architecture.md](architecture.md) | How does an area actually work — storage layout, portal mechanics, backup format? |
| [local-development.md](local-development.md) | What does the app need to run, and which commands affect what? |
| [repository-baseline.md](repository-baseline.md#coverage-ledger) | What was checked, and what was skipped or blocked? |
| [repository-baseline.md](repository-baseline.md#findings-and-next-work) | What should be fixed next, and which owner decisions are open? |
| [repository-baseline.md](repository-baseline.md#what-is-unchecked) | What remains unverified, and what would testing it require? |
| [refactor-decisions.md](refactor-decisions.md) | Which structural problems were addressed, and which special cases remain necessary? |

Labels used throughout: **Observed** = the run performed the check; **Code-backed** = the source shows it but it wasn't run; **Reported** = the owner's or README's claim. Scope and dates: [evidence record](repository-baseline.md).

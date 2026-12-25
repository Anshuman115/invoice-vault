# Run and check the app safely

Starting Invoice Vault changes stored data. Opening its Razorpay screen contacts the live website. Use a separate test environment with synthetic receipts, never an existing installation with real records.

This guide lists what the app needs and what each command touches. Recorded results live in the [check ledger](repository-baseline.md#check-ledger); this page does not repeat them.

## Requirements

| Requirement | Source of truth | Note |
| --- | --- | --- |
| Dart SDK `^3.8.1` | [pubspec.yaml](../pubspec.yaml) `environment:` | |
| Flutter `>= 3.32.0` | [pubspec.lock](../pubspec.lock) | README's "3.32 or newer" (**Reported**) agrees with this minimum |
| Java 17 (target/source) | [android/app/build.gradle.kts](../android/app/build.gradle.kts) | Kotlin jvmTarget 17 |
| Compile SDK 36, min SDK 23 | [android/app/build.gradle.kts](../android/app/build.gradle.kts) | |
| NDK `27.0.12077973` | [android/app/build.gradle.kts](../android/app/build.gradle.kts) | |
| Gradle 8.12 | [gradle-wrapper.properties](../android/gradle/wrapper/gradle-wrapper.properties) | |
| Android Gradle Plugin 8.7.3, Kotlin 2.1.0 | [android/settings.gradle.kts](../android/settings.gradle.kts) | |
| Node.js (installed executable; no version pin) | [offline script runner](../test/support/portal_script_runner.dart) | Required for portal tests; override the executable with `INVOICE_VAULT_NODE` |

No version-manager pin (FVM or similar) exists. Release builds use the key named in `android/key.properties` (copy [key.properties.example](../android/key.properties.example)). Without that file they use the debug key, which is fine for local runs but not for distribution.

The app ID is `invoiceVault.applicationId` in [gradle.properties](../android/gradle.properties). Change it there to install your own build beside the published app.

## What startup can change

Before running anything, know what a launch does (all Code-backed):

- `main` initializes native PDF support, then `AppState.initialize` reads the secure-storage theme key and opens the SQLCipher database.
- First database open creates its encryption key (`invoice_vault_db_key`) and database if missing. The attachment key (`invoice_vault_attachment_key`) and `receipts/` directory are created when receipt bytes are first stored, not unconditionally at launch.
- An existing database is migrated to schema v3 (drops one index, rewrites some status values). There is no downgrade.
- Four benefits are seeded on first run; missing current-FY benefits are added at launch.
- `HomeShell` registers listeners for incoming Android shares; files shared into the app open as new expenses.

Opening the Razorpay screen loads `https://payroll.razorpay.com/` and prepares upload copies before confirmation. The user separately confirms filling and submitting the portal form; restore has its own replace-data confirmation.

## Configuration sources

**Code-backed:**

- Android Gradle reads `flutter.sdk` from local properties — a tool path, not an app secret.
- `path_provider` decides app-private storage locations (documents, support, temp).
- `flutter_secure_storage` holds the database key, receipt-attachment key, and theme preference.
- No `.env`, no backend URL, no feature flags. The Razorpay portal URL is a literal in [razorpay_automation_screen.dart](../lib/screens/razorpay_automation_screen.dart); login happens inside the WebView.

Normal startup has no offline portal switch or test storage setting. Tests inject an in-memory database, mock secure storage and disposable directory providers; production defaults still use native app storage. Portal script tests execute against a synthetic document using installed Node.js, without a live website.

## Commands

Inspect wrappers and hooks before executing these commands. Package resolution and builds can write host state or download artifacts; they do not by themselves install the app:

```sh
flutter pub get --offline --enforce-lockfile  # existing cached packages only
flutter analyze --no-pub
flutter test --no-pub                        # includes offline Node.js script checks
flutter build apk --debug --no-pub           # may still need uncached Android artifacts
```

Package resolution succeeded offline on 2026-11-16. Dated baseline/final results and their limits live in the [check ledger](repository-baseline.md#check-ledger); do not infer native-host success from host tests.

Avoid running with an emulator or device attached unless you've decided that's the target: `flutter run` installs and launches the app, which performs the startup changes listed above.

If a write commits but refreshing loaded records fails, the app reports that the change was saved, retains receipt ownership, and blocks further record mutations. Use the visible **Refresh records** action before another change. Do not resubmit to Razorpay to repair a local refresh failure.

## Requirements for a safe Android check

These steps describe future work; they were not performed during discovery. Do not treat them as a recipe that has been verified end-to-end.

1. Use an owner-authorized disposable emulator or test installation. No Invoice Vault records, real receipts, or signed-in accounts on it.
2. Confirm the required dependencies and Android tools are ready. Get permission before installing missing tools.
3. Use synthetic receipts and fresh storage for the database, secure storage, and backups.
4. Keep checks offline unless external access is separately authorized. The portal URL is fixed in source; stay out of the Razorpay screen without an authorized simulated portal.
5. Exercise the real screens: capture, review, save, local submission, undo. Restart the app and confirm records survive.
6. For backup changes, create and restore a complete synthetic backup; also test wrong-password and damaged-receipt failures without touching original test records.
7. Stop or remove only resources created for the check.

A passing unit suite or the parser probe would not establish that these full flows work.

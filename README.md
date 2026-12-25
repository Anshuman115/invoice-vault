<p align="center">
  <img src=".github/images/icon.png" width="96" alt="Invoice Vault icon">
</p>

<h1 align="center">Invoice Vault</h1>

<h3 align="center">An offline Android app for reimbursement receipts</h3>

<p align="center">
  <a href="https://github.com/Anshuman115/invoice-vault/releases/latest/download/invoice-vault-arm64.apk"><b>Download the APK</b></a> ·
  <a href="https://github.com/Anshuman115/invoice-vault/releases/latest">Latest release</a> ·
  <a href="docs/README.md">How it works</a>
</p>

<p align="center">
  <img src=".github/images/overview.webp" width="240" alt="Overview with the month's submitted total and progress for each benefit">
  <img src=".github/images/review.webp" width="240" alt="A receipt with its amount, date and invoice number filled in">
  <img src=".github/images/expenses.webp" width="240" alt="Expenses with Ready and Submitted receipts">
</p>

## What it does

Many Indian employers pay part of a salary as a Flexible Benefit Plan (FBP): food, fuel, internet and gift allowances that you claim with receipts. Invoice Vault keeps those receipts on your phone and tracks what you have claimed.

- **Capture:** take a photo, choose an image or PDF, or share a receipt from another app.
- **Read:** the app finds the amount, date and invoice number on the phone. You check them before saving.
- **Claim:** record the full invoice total and the whole-rupee amount you want to claim. Paise are dropped, never rounded up.
- **Track:** see each month's submitted total next to your limit for every benefit.
- **Avoid repeats:** the app warns you when a receipt looks like one you already saved.
- **Fill the Razorpay form:** the app can fill the FBP form on Razorpay Payroll and attach the receipt. It asks before it fills and again before it submits.
- **Back up:** export everything to one password-protected file and restore it on another phone.

<p align="center">
  <img src=".github/images/submitted.webp" width="240" alt="Submitted claims">
  <img src=".github/images/settings.webp" width="240" alt="Settings with benefits, encrypted backup and privacy">
  <img src=".github/images/overview-dark.webp" width="240" alt="Overview in dark mode">
</p>

## Install

1. Download [invoice-vault-arm64.apk](https://github.com/Anshuman115/invoice-vault/releases/latest/download/invoice-vault-arm64.apk) on your Android phone and open it. If an older phone says the app can't be installed, use [invoice-vault-arm32.apk](https://github.com/Anshuman115/invoice-vault/releases/latest/download/invoice-vault-arm32.apk) instead.
2. Android asks you to allow installs from your browser or file manager. Allow it, then open the APK again.
3. In **Settings**, set the limit for each benefit. You can rename, add or remove benefits to match your employer's plan.

The app needs Android 6.0 or later. Installing a newer APK over the old one keeps your data. Uninstalling deletes it, so export a backup first.

## Privacy

- There is no Invoice Vault account or server, and the app adds no analytics of its own.
- The app opens the Razorpay page only when you ask it to. Text is read on the phone by Google ML Kit, which does not send your receipts or their text to Google but does [send performance and usage metrics](https://developers.google.com/ml-kit/terms).
- Records are in an encrypted SQLCipher database. Receipt files are encrypted with AES-256-GCM. The keys stay in the phone's secure storage.
- Reading, sharing or uploading a receipt makes a temporary unencrypted copy. The app deletes it afterwards, but a crash can leave it behind until Android clears the app's cache.
- You sign in to Razorpay on its own page. The app does not store your password.
- A backup is only as strong as its password. The app cannot recover a forgotten one.

## Know before you use it

- **Submitted** means the app pressed Add Request, or you marked the receipt yourself. It does not mean Razorpay or your employer accepted the claim. Check the portal.
- The Razorpay page can change at any time, which can stop form filling. You can still upload the receipt yourself and mark it as submitted.
- You and your employer decide what is eligible for a claim or a tax exemption. The app does not.

## Development

You need Flutter 3.32.8, JDK 17, Android SDK 36, NDK 27.0.12077973 and Node.js for the portal tests.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

The app ID is `invoiceVault.applicationId` in `android/gradle.properties`. Change it to install your own build beside the published app. To sign a release build, copy `android/key.properties.example` to `android/key.properties` and fill in your own key. Without that file, release builds use the debug key.

Start with the [documentation](docs/README.md) to learn how the app works and what has been tested.

<details>
<summary>Making a release</summary>

1. Raise `version` in `pubspec.yaml` and merge to `main`.
2. Tag `main` with the same version, for example `v1.1.0`, and push the tag.

GitHub Actions then builds and publishes `invoice-vault-arm64.apk` and `invoice-vault-arm32.apk`. It needs two repository secrets, `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`, for a PKCS12 keystore with the key alias `invoice-vault`. Back up the keystore: without it, no phone can update.

</details>

## License

[Apache 2.0](LICENSE). Invoice Vault is an independent project and is not affiliated with Razorpay.

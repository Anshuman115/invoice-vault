import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/backup_snapshot.dart';
import '../core/database.dart';
import '../core/models.dart';
import 'receipt_service.dart';

class BackupService {
  BackupService(
    VaultDatabase database, {
    required ReceiptService receiptService,
    BackupCipher? cipher,
    Future<Directory> Function()? documentsDirectory,
  }) : _database = database,
       _receiptService = receiptService,
       _cipher = cipher ?? BackupCipher(),
       _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory;

  static const _magic = 'IVB1';
  final VaultDatabase _database;
  final ReceiptService _receiptService;
  final BackupCipher _cipher;
  final Future<Directory> Function() _documentsDirectory;

  Future<File> createEncryptedBackup(String password) async {
    if (password.length < 8) {
      throw const FormatException('Use at least 8 characters');
    }
    final data = await _database.exportData();
    final archive = Archive();
    archive.addFile(ArchiveFile.string('data.json', jsonEncode(data.toMap())));
    for (final attachment in data.attachments) {
      final source = File(attachment.path);
      if (!await source.exists()) {
        throw FileSystemException(
          'A stored receipt is missing. Backup was not created.',
          source.path,
        );
      }
      final clearBytes = await _receiptService.readDecryptedBytes(attachment);
      if (clearBytes.length != attachment.sizeBytes ||
          sha256.convert(clearBytes).toString() != attachment.sha256) {
        throw const FormatException(
          'A stored receipt failed integrity validation. Backup was not created.',
        );
      }
      archive.addFile(
        ArchiveFile.bytes(_receiptArchivePath(attachment), clearBytes),
      );
    }
    final zip = ZipEncoder().encodeBytes(archive);
    final encrypted = await _cipher.encrypt(zip, password);
    final output = BytesBuilder()
      ..add(ascii.encode(_magic))
      ..add(encrypted);
    final directory = await _documentsDirectory();
    final backupDir = Directory(p.join(directory.path, 'backups'));
    await backupDir.create(recursive: true);
    final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    return File(
      p.join(backupDir.path, 'invoice-vault-$timestamp.ivb'),
    ).writeAsBytes(output.takeBytes());
  }

  Future<void> restoreEncryptedBackup(String filePath, String password) async {
    final bytes = await File(filePath).readAsBytes();
    if (bytes.length < 49 ||
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != _magic) {
      throw const FormatException('This is not an Invoice Vault backup');
    }
    List<int> clear;
    try {
      clear = await _cipher.decrypt(bytes.sublist(4), password);
    } on SecretBoxAuthenticationError {
      throw const FormatException('Incorrect password or damaged backup');
    }
    final archive = ZipDecoder().decodeBytes(clear, verify: true);
    final dataFile = archive.findFile('data.json');
    if (dataFile == null) throw const FormatException('Backup data is missing');
    final decoded = jsonDecode(utf8.decode(dataFile.content));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup data has invalid fields');
    }
    final data = BackupSnapshot.fromMap(decoded);

    final clearReceipts = <String, List<int>>{};
    for (final attachment in data.attachments) {
      final id = attachment.id;
      final archived = archive.findFile(_receiptArchivePath(attachment));
      if (archived == null) {
        throw FormatException('Receipt payload $id is missing from the backup');
      }
      final clearBytes = archived.content;
      if (clearBytes.length != attachment.sizeBytes ||
          sha256.convert(clearBytes).toString() != attachment.sha256) {
        throw FormatException(
          'Receipt payload $id failed integrity validation',
        );
      }
      clearReceipts[id] = clearBytes;
    }

    final previousData = await _database.exportData();
    final previousPaths = previousData.attachments
        .map((attachment) => attachment.path)
        .toSet();
    final restoredPaths = <String, String>{};
    try {
      for (final entry in clearReceipts.entries) {
        restoredPaths[entry.key] = await _receiptService.storeRestoredBytes(
          clearBytes: entry.value,
        );
      }
      await _database.importData(data, restoredPaths);
    } catch (_) {
      for (final path in restoredPaths.values) {
        final staged = File(path);
        try {
          if (await staged.exists()) await staged.delete();
        } catch (_) {
          // Staged-file cleanup must not hide the restore error.
        }
      }
      rethrow;
    }
    for (final path in previousPaths.difference(restoredPaths.values.toSet())) {
      final previous = File(path);
      try {
        if (await previous.exists()) await previous.delete();
      } catch (_) {
        // The restored database is already active. Old-file cleanup is best effort.
      }
    }
  }

  String _receiptArchivePath(ReceiptAttachment attachment) =>
      'receipts/${attachment.id}${p.extension(attachment.originalName)}';
}

class BackupCipher {
  BackupCipher({int iterations = 150000})
    : _kdf = Pbkdf2.hmacSha256(iterations: iterations, bits: 256);

  final _cipher = AesGcm.with256bits();
  final Pbkdf2 _kdf;

  Future<Uint8List> encrypt(List<int> clear, String password) async {
    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final key = await _kdf.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final box = await _cipher.encrypt(clear, secretKey: key, nonce: nonce);
    return (BytesBuilder()
          ..add(salt)
          ..add(nonce)
          ..add(box.mac.bytes)
          ..add(box.cipherText))
        .takeBytes();
  }

  Future<List<int>> decrypt(List<int> encrypted, String password) async {
    if (encrypted.length < 45) {
      throw const FormatException('Encrypted backup data is incomplete');
    }
    final salt = encrypted.sublist(0, 16);
    final nonce = encrypted.sublist(16, 28);
    final mac = encrypted.sublist(28, 44);
    final cipherText = encrypted.sublist(44);
    final key = await _kdf.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    return _cipher.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: key,
    );
  }

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/backup_snapshot.dart';
import 'package:invoice_vault/core/database.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/services/backup_service.dart';
import 'package:invoice_vault/services/receipt_service.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = 'strong-password';
  const incomingBytes = [1, 2, 3, 4, 5];

  late Directory root;
  late Directory documents;
  late ReceiptService receipts;
  late ReceiptAttachment original;
  late _SnapshotDatabase database;
  late BackupCipher cipher;
  late BackupService backups;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('backup_service_test_');
    documents = await Directory(p.join(root.path, 'documents')).create();
    final temporary = await Directory(p.join(root.path, 'temporary')).create();
    receipts = ReceiptService(
      documentsDirectory: () async => documents,
      temporaryDirectory: () async => temporary,
    );
    original = _attachment(
      await receipts.storeRestoredBytes(clearBytes: [9, 8, 7]),
      const [9, 8, 7],
      id: 'original',
    );
    database = _SnapshotDatabase(_snapshot(original));
    cipher = BackupCipher(iterations: 1000);
    backups = BackupService(
      database,
      receiptService: receipts,
      cipher: cipher,
      documentsDirectory: () async => documents,
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<File> writeArchive(
    Map<String, Object?>? data,
    Map<String, List<int>> payloads,
  ) async {
    final archive = Archive();
    if (data != null) {
      archive.addFile(ArchiveFile.string('data.json', jsonEncode(data)));
    }
    for (final entry in payloads.entries) {
      archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
    }
    final encrypted = await cipher.encrypt(
      ZipEncoder().encodeBytes(archive),
      password,
    );
    final bytes = BytesBuilder()
      ..add(ascii.encode('IVB1'))
      ..add(encrypted);
    return File(
      p.join(root.path, 'fixture.ivb'),
    ).writeAsBytes(bytes.takeBytes());
  }

  Future<void> expectOriginalUntouched({int imports = 0}) async {
    expect(database.snapshot.attachments.single.path, original.path);
    expect(database.snapshot.attachments.single.id, 'original');
    expect(database.imports, imports);
    expect(await receipts.readDecryptedBytes(original), [9, 8, 7]);
    final stored = await Directory(p.dirname(original.path)).list().toList();
    expect(stored.map((entry) => entry.path), [original.path]);
  }

  test(
    'created encrypted backups restore schema 3 and replace receipts only on success',
    () async {
      final before = await database.exportData();

      final backup = await backups.createEncryptedBackup(password);

      expect(p.extension(backup.path), '.ivb');
      expect(
        p.isWithin(p.join(documents.path, 'backups'), backup.path),
        isTrue,
      );
      expect(
        ascii.decode((await backup.readAsBytes()).take(4).toList()),
        'IVB1',
      );
      expect(await receipts.readDecryptedBytes(original), [9, 8, 7]);

      await backups.restoreEncryptedBackup(backup.path, password);
      final restored = await database.exportData();
      final attachment = restored.attachments.single;

      expect(restored.benefits.single.toMap(), before.benefits.single.toMap());
      expect(restored.expenses.single.toMap(), before.expenses.single.toMap());
      expect(
        restored.submissions.single.toMap(),
        before.submissions.single.toMap(),
      );
      expect(restored.submissions.single.expenseIds, ['expense']);
      expect(attachment.id, original.id);
      expect(attachment.path, isNot(original.path));
      expect(await receipts.readDecryptedBytes(attachment), [9, 8, 7]);
      expect(await File(original.path).exists(), isFalse);
      expect(database.imports, 1);
    },
  );

  for (final version in [1, 2, 3]) {
    test(
      'restores schema $version with legacy statuses and raw descriptions',
      () async {
        final incoming = _attachment(
          '/previous/device/receipt.ivf',
          incomingBytes,
        );
        final data = _snapshot(incoming).toMap();
        data['schemaVersion'] = version;
        final expense =
            (data['expenses']! as List).single as Map<String, Object?>;
        expense['status'] = 'pendingApproval';
        final submission =
            (data['submissions']! as List).single as Map<String, Object?>;
        submission['status'] = 'approved';
        submission['tracking_reference'] = 'IV-A1B2C3D4E5';
        final backup = await writeArchive(data, {
          'receipts/incoming.pdf': incomingBytes,
        });

        await backups.restoreEncryptedBackup(backup.path, password);
        final restored = await database.exportData();

        expect(restored.expenses.single.status, ExpenseStatus.submitted);
        expect(
          restored.submissions.single.description,
          'Lunch [IV-A1B2C3D4E5]',
        );
        expect(restored.submissions.single.expenseIds, ['expense']);
        expect(restored.submissions.single.toMap()['status'], 'submitted');
        expect(
          await receipts.readDecryptedBytes(restored.attachments.single),
          incomingBytes,
        );
        final storedBytes = await File(
          restored.attachments.single.path,
        ).readAsBytes();
        expect(ascii.decode(storedBytes.take(4).toList()), 'IVF1');
        expect(await File(original.path).exists(), isFalse);
      },
    );
  }

  test(
    'wrong password leaves the existing database and receipt files unchanged',
    () async {
      final incoming = _attachment(
        '/previous/device/receipt.ivf',
        incomingBytes,
      );
      final backup = await writeArchive(_snapshot(incoming).toMap(), {
        'receipts/incoming.pdf': incomingBytes,
      });

      await expectLater(
        backups.restoreEncryptedBackup(backup.path, 'wrong-password'),
        throwsFormatException,
      );

      await expectOriginalUntouched();
    },
  );

  test('tampered encrypted archive leaves existing data unchanged', () async {
    final incoming = _attachment('/previous/device/receipt.ivf', incomingBytes);
    final backup = await writeArchive(_snapshot(incoming).toMap(), {
      'receipts/incoming.pdf': incomingBytes,
    });
    final bytes = await backup.readAsBytes();
    bytes[bytes.length - 1] ^= 1;
    await backup.writeAsBytes(bytes);

    await expectLater(
      backups.restoreEncryptedBackup(backup.path, password),
      throwsFormatException,
    );

    await expectOriginalUntouched();
  });

  test('missing receipt payload is rejected before any replacement', () async {
    final incoming = _attachment('/previous/device/receipt.ivf', incomingBytes);
    final backup = await writeArchive(_snapshot(incoming).toMap(), {});

    await expectLater(
      backups.restoreEncryptedBackup(backup.path, password),
      throwsFormatException,
    );

    await expectOriginalUntouched();
  });

  for (final payload in <List<int>>[
    [1, 2, 3, 4],
    [1, 2, 3, 4, 99],
  ]) {
    test(
      'receipt integrity rejects ${payload.length == 4 ? 'size' : 'hash'} mismatch before replacement',
      () async {
        final incoming = _attachment(
          '/previous/device/receipt.ivf',
          incomingBytes,
        );
        final backup = await writeArchive(_snapshot(incoming).toMap(), {
          'receipts/incoming.pdf': payload,
        });

        await expectLater(
          backups.restoreEncryptedBackup(backup.path, password),
          throwsFormatException,
        );

        await expectOriginalUntouched();
      },
    );
  }

  test('unsupported schema is rejected before staging receipt files', () async {
    final incoming = _attachment('/previous/device/receipt.ivf', incomingBytes);
    final data = _snapshot(incoming).toMap()..['schemaVersion'] = 4;
    final backup = await writeArchive(data, {
      'receipts/incoming.pdf': incomingBytes,
    });

    await expectLater(
      backups.restoreEncryptedBackup(backup.path, password),
      throwsFormatException,
    );

    await expectOriginalUntouched();
  });

  test('missing backup metadata leaves existing data unchanged', () async {
    final backup = await writeArchive(null, {
      'receipts/incoming.pdf': incomingBytes,
    });

    await expectLater(
      backups.restoreEncryptedBackup(backup.path, password),
      throwsFormatException,
    );

    await expectOriginalUntouched();
  });

  for (final version in [1, 2, 3]) {
    test(
      'schema-only version $version metadata cannot replace existing data',
      () async {
        final backup = await writeArchive({'schemaVersion': version}, {});

        await expectLater(
          backups.restoreEncryptedBackup(backup.path, password),
          throwsFormatException,
        );

        await expectOriginalUntouched();
      },
    );
  }

  test(
    'database replacement failure removes staged receipts and preserves the original error',
    () async {
      final incoming = _attachment(
        '/previous/device/receipt.ivf',
        incomingBytes,
      );
      final backup = await writeArchive(_snapshot(incoming).toMap(), {
        'receipts/incoming.pdf': incomingBytes,
      });
      database.rejectImport = true;

      await expectLater(
        backups.restoreEncryptedBackup(backup.path, password),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'replacement rejected',
          ),
        ),
      );

      await expectOriginalUntouched(imports: 1);
    },
  );

  test(
    'restored physical filenames do not incorporate backup-controlled IDs',
    () async {
      const id = 'incoming/../../outside';
      final incoming = _attachment(
        '/previous/device/receipt.ivf',
        incomingBytes,
        id: id,
      );
      final backup = await writeArchive(_snapshot(incoming).toMap(), {
        'receipts/$id.pdf': incomingBytes,
      });

      await backups.restoreEncryptedBackup(backup.path, password);
      final restored = database.snapshot.attachments.single;

      expect(restored.id, id);
      expect(
        p.isWithin(p.join(documents.path, 'receipts'), restored.path),
        isTrue,
      );
      expect(p.basename(restored.path), isNot(contains('outside')));
      expect(await receipts.readDecryptedBytes(restored), incomingBytes);
    },
  );

  test('backup creation refuses a missing stored receipt', () async {
    await File(original.path).delete();

    await expectLater(
      backups.createEncryptedBackup(password),
      throwsA(isA<FileSystemException>()),
    );

    expect(
      await Directory(p.join(documents.path, 'backups')).exists(),
      isFalse,
    );
    expect(database.imports, 0);
  });

  test(
    'backup creation validates decrypted bytes against stored integrity metadata',
    () async {
      final replacementPath = await receipts.storeRestoredBytes(
        clearBytes: [0, 0, 0],
      );
      await File(replacementPath).copy(original.path);

      await expectLater(
        backups.createEncryptedBackup(password),
        throwsFormatException,
      );

      expect(
        await Directory(p.join(documents.path, 'backups')).exists(),
        isFalse,
      );
      expect(database.imports, 0);
    },
  );

  test('backup creation enforces the existing password minimum', () async {
    await expectLater(
      backups.createEncryptedBackup('short'),
      throwsFormatException,
    );

    await expectOriginalUntouched();
  });
}

ReceiptAttachment _attachment(
  String path,
  List<int> bytes, {
  String id = 'incoming',
}) => ReceiptAttachment(
  id: id,
  expenseId: 'expense',
  path: path,
  originalName: 'invoice.pdf',
  mimeType: 'application/pdf',
  sha256: sha256.convert(bytes).toString(),
  sizeBytes: bytes.length,
);

BackupSnapshot _snapshot(ReceiptAttachment attachment) => BackupSnapshot(
  exportedAt: DateTime(2026, 7, 31, 12),
  benefits: [
    Benefit(
      id: 'food',
      name: 'Food',
      limitAmount: 1000,
      period: BenefitPeriod.monthly,
      financialYearStart: DateTime(2026, 4, 1),
      financialYearEnd: DateTime(2027, 3, 31),
      submissionDeadline: DateTime(2027, 3, 15),
    ),
  ],
  expenses: [
    Expense(
      id: 'expense',
      merchant: 'Cafe',
      purchaseDate: DateTime(2026, 7, 30),
      totalAmount: 500,
      eligibleAmount: 400,
      benefitId: 'food',
      status: ExpenseStatus.submitted,
      createdAt: DateTime(2026, 7, 30),
      updatedAt: DateTime(2026, 7, 31),
    ),
  ],
  attachments: [attachment],
  submissions: [
    Submission(
      id: 'submission',
      requestedAmount: 400,
      submittedOn: DateTime(2026, 7, 31),
      description: 'Lunch [IV-A1B2C3D4E5]',
      expenseIds: const ['expense'],
    ),
  ],
);

class _SnapshotDatabase extends VaultDatabase {
  _SnapshotDatabase(this.snapshot);

  BackupSnapshot snapshot;
  bool rejectImport = false;
  int imports = 0;

  @override
  Future<BackupSnapshot> exportData() async => snapshot;

  @override
  Future<void> importData(
    BackupSnapshot incoming,
    Map<String, String> restoredPaths,
  ) async {
    imports++;
    if (rejectImport) throw StateError('replacement rejected');
    snapshot = BackupSnapshot(
      exportedAt: incoming.exportedAt,
      benefits: incoming.benefits,
      expenses: incoming.expenses,
      attachments: incoming.attachments.map(
        (attachment) => ReceiptAttachment.fromMap({
          ...attachment.toMap(),
          'path': restoredPaths[attachment.id]!,
        }),
      ),
      submissions: incoming.submissions,
    );
  }
}

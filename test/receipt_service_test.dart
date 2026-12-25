import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/expenses/invoice_extraction.dart';
import 'package:invoice_vault/services/invoice_extraction_service.dart';
import 'package:invoice_vault/services/receipt_service.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory documents;
  late Directory temporary;
  late ReceiptService receipts;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('receipt_service_test_');
    documents = await Directory(p.join(root.path, 'documents')).create();
    temporary = await Directory(p.join(root.path, 'temporary')).create();
    receipts = ReceiptService(
      documentsDirectory: () async => documents,
      temporaryDirectory: () async => temporary,
      extractionService: _Extraction(),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<ReceiptAttachment> store(
    List<int> bytes, {
    String id = 'attachment',
    String name = 'invoice.png',
  }) async => _attachment(
    await receipts.storeRestoredBytes(clearBytes: bytes),
    bytes,
    id: id,
    name: name,
  );

  test('import removes a cached source but keeps a file elsewhere', () async {
    final cached = await File(
      p.join(temporary.path, 'shared.png'),
    ).writeAsBytes([1, 2, 3]);
    final external = await File(
      p.join(root.path, 'original.png'),
    ).writeAsBytes([4, 5, 6]);

    final result = await receipts.importAndExtract(cached.path, 'expense');
    await receipts.importAndExtract(external.path, 'expense');

    expect(await cached.exists(), isFalse);
    expect(await external.exists(), isTrue);
    expect(await receipts.readDecryptedBytes(result.attachment), [1, 2, 3]);
  });

  test(
    'import encrypts the original and preserves metadata and extraction',
    () async {
      final clear = utf8.encode('private invoice details');
      final source = await File(
        p.join(root.path, 'invoice.png'),
      ).writeAsBytes(clear);
      const suggestion = InvoiceExtractionResult(
        source: InvoiceExtractionSource.onDeviceOcr,
        invoiceNumber: ExtractedValue(
          value: 'INV-12',
          confidence: 0.9,
          evidence: 'Invoice INV-12',
        ),
      );
      receipts = ReceiptService(
        documentsDirectory: () async => documents,
        temporaryDirectory: () async => temporary,
        extractionService: _Extraction(result: suggestion),
      );

      final result = await receipts.importAndExtract(source.path, 'expense');
      final stored = await File(result.attachment.path).readAsBytes();

      expect(ascii.decode(stored.take(4).toList()), 'IVF1');
      expect(stored, isNot(equals(clear)));
      expect(await receipts.readDecryptedBytes(result.attachment), clear);
      expect(await source.readAsBytes(), clear);
      expect(result.attachment.expenseId, 'expense');
      expect(result.attachment.originalName, 'invoice.png');
      expect(result.attachment.mimeType, 'image/png');
      expect(result.attachment.sizeBytes, clear.length);
      expect(result.attachment.sha256, sha256.convert(clear).toString());
      expect(result.extraction, same(suggestion));
      expect(result.extractionWarning, isNull);
    },
  );

  test('an extraction failure does not discard an imported receipt', () async {
    final source = await File(
      p.join(root.path, 'scan.jpg'),
    ).writeAsBytes([1, 2, 3]);
    receipts = ReceiptService(
      documentsDirectory: () async => documents,
      temporaryDirectory: () async => temporary,
      extractionService: _Extraction(error: StateError('OCR unavailable')),
    );

    final result = await receipts.importAndExtract(source.path, 'expense');

    expect(await receipts.readDecryptedBytes(result.attachment), [1, 2, 3]);
    expect(result.extraction, isNull);
    expect(result.extractionWarning, isNotEmpty);
  });

  test(
    'restored bytes use independent encrypted files readable by a new instance',
    () async {
      final first = await store([1, 2, 3]);
      final second = await store([1, 2, 3]);
      final reopened = ReceiptService();

      expect(first.path, isNot(second.path));
      expect(await reopened.readDecryptedBytes(first), [1, 2, 3]);
      expect(await reopened.readDecryptedBytes(second), [1, 2, 3]);
    },
  );

  test('legacy unencrypted receipts remain readable', () async {
    final clear = utf8.encode('legacy receipt without IVF1 header');
    final source = await File(
      p.join(root.path, 'legacy.jpg'),
    ).writeAsBytes(clear);

    expect(
      await receipts.readDecryptedBytes(_attachment(source.path, clear)),
      clear,
    );
  });

  test(
    'short headerless receipts still use the legacy plaintext format',
    () async {
      final header = ascii.encode('IVF1');
      for (var length = 0; length < header.length; length++) {
        final clear = header.take(length).toList();
        final source = await File(
          p.join(root.path, 'legacy_short_$length'),
        ).writeAsBytes(clear);

        expect(
          await receipts.readDecryptedBytes(_attachment(source.path, clear)),
          clear,
        );
      }
    },
  );

  for (final length in [4, 15, 16, 31]) {
    test(
      'IVF1 receipt truncated to $length bytes is not treated as plaintext',
      () async {
        final truncated = Uint8List(length)
          ..setRange(0, 4, ascii.encode('IVF1'));
        final source = await File(
          p.join(root.path, 'truncated_$length.ivf'),
        ).writeAsBytes(truncated);

        await expectLater(
          receipts.readDecryptedBytes(_attachment(source.path, truncated)),
          throwsFormatException,
        );
      },
    );
  }

  test('authenticated receipt corruption is rejected', () async {
    final attachment = await store([1, 2, 3, 4]);
    final file = File(attachment.path);
    final bytes = await file.readAsBytes();
    bytes[bytes.length - 1] ^= 1;
    await file.writeAsBytes(bytes);

    await expectLater(
      receipts.readDecryptedBytes(attachment),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test(
    'prepared files preserve input order and survive until batch disposal',
    () async {
      final first = await store([1, 2], id: 'first', name: 'first.png');
      final second = await store([3, 4], id: 'second', name: 'second.pdf');

      final batch = await receipts.prepareUploads([first, second]);
      addTearDown(batch.dispose);

      expect(await batch.files[0].readAsBytes(), [1, 2]);
      expect(await batch.files[1].readAsBytes(), [3, 4]);
      expect(batch.files.map((file) => p.extension(file.path)), [
        '.png',
        '.pdf',
      ]);
      expect(() => batch.files.clear(), throwsUnsupportedError);
      final batchDirectory = batch.files.first.parent;
      expect(await batchDirectory.list().length, 2);

      await Future.wait([batch.dispose(), batch.dispose()]);
      await batch.dispose();

      expect(await batchDirectory.exists(), isFalse);
      expect(await receipts.readDecryptedBytes(first), [1, 2]);
      expect(await receipts.readDecryptedBytes(second), [3, 4]);
    },
  );

  test(
    'disposing one batch cannot delete another batch with the same receipt',
    () async {
      final attachment = await store([5, 6, 7]);
      final first = await receipts.prepareUploads([attachment]);
      final second = await receipts.prepareUploads([attachment]);
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      expect(
        first.files.single.parent.path,
        isNot(second.files.single.parent.path),
      );
      await first.dispose();

      expect(await second.files.single.readAsBytes(), [5, 6, 7]);
    },
  );

  test(
    'later preparation failure removes prior outputs and decrypted intermediates',
    () async {
      final first = await store([1, 2, 3]);
      final missing = _attachment(p.join(documents.path, 'missing.ivf'), [4]);

      await expectLater(
        receipts.prepareUploads([first, missing]),
        throwsA(isA<FileSystemException>()),
      );

      final remaining = await temporary
          .list(recursive: true)
          .where((entry) => entry is File)
          .toList();
      expect(remaining, isEmpty);
      expect(await receipts.readDecryptedBytes(first), [1, 2, 3]);
    },
  );

  test(
    'preparation awaits copying before deleting its decrypted source',
    () async {
      final attachment = await store([11, 12, 13]);
      final gate = _CopyGate();

      await IOOverrides.runWithIOOverrides(() async {
        final preparation = receipts.prepareUploads([attachment]);
        final source = await gate.started.future;
        final sourceStillExists = await source.exists();
        gate.release.complete();
        final batch = await preparation;
        addTearDown(batch.dispose);

        expect(sourceStillExists, isTrue);
        expect(gate.cleanupBeforeCopyCompleted, isFalse);
        expect(await batch.files.single.readAsBytes(), [11, 12, 13]);
        expect(await source.exists(), isFalse);
      }, _CopyGateOverrides(gate, temporary));
    },
  );

  test(
    'oversized images become a smaller JPEG without replacing the original',
    () async {
      final png = img.encodePng(img.Image(width: 16, height: 16));
      final padded = Uint8List(ReceiptService.maxUploadBytes + 1)
        ..setRange(0, png.length, png);
      final attachment = await store(padded);

      final batch = await receipts.prepareUploads([attachment]);
      addTearDown(batch.dispose);
      final output = batch.files.single;

      expect(p.extension(output.path), '.jpg');
      expect(
        await output.length(),
        lessThanOrEqualTo(ReceiptService.maxUploadBytes),
      );
      expect(img.decodeJpg(await output.readAsBytes()), isNotNull);
      expect(await receipts.readDecryptedBytes(attachment), padded);
    },
  );
}

ReceiptAttachment _attachment(
  String path,
  List<int> bytes, {
  String id = 'attachment',
  String name = 'invoice.png',
}) => ReceiptAttachment(
  id: id,
  expenseId: 'expense',
  path: path,
  originalName: name,
  mimeType: name.endsWith('.pdf') ? 'application/pdf' : 'image/png',
  sha256: sha256.convert(bytes).toString(),
  sizeBytes: bytes.length,
);

class _Extraction extends InvoiceExtractionService {
  _Extraction({this.result, this.error});

  final InvoiceExtractionResult? result;
  final Object? error;

  @override
  Future<InvoiceExtractionResult?> extractBytes({
    required Uint8List bytes,
    required String originalName,
    required String mimeType,
  }) async {
    if (error != null) throw error!;
    return result;
  }
}

class _CopyGate {
  final started = Completer<File>();
  final release = Completer<void>();
  bool copyCompleted = false;
  bool cleanupBeforeCopyCompleted = false;
}

class _CopyGateOverrides extends IOOverrides {
  _CopyGateOverrides(this.gate, this.directory);

  final _CopyGate gate;
  final Directory directory;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return p.isWithin(directory.path, path) ? _GatedCopyFile(file, gate) : file;
  }
}

class _GatedCopyFile implements File {
  _GatedCopyFile(this.file, this.gate);

  final File file;
  final _CopyGate gate;

  @override
  String get path => file.path;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await file.writeAsBytes(bytes, mode: mode, flush: flush);
    return this;
  }

  @override
  Future<File> copy(String newPath) async {
    gate.started.complete(file);
    await gate.release.future;
    try {
      return await file.copy(newPath);
    } finally {
      gate.copyCompleted = true;
    }
  }

  @override
  Future<int> length() => file.length();

  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();

  @override
  Future<bool> exists() {
    if (!gate.copyCompleted) gate.cleanupBeforeCopyCompleted = true;
    return file.exists();
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

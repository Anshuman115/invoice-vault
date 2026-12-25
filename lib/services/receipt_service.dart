import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:uuid/uuid.dart';

import '../core/models.dart';
import '../expenses/invoice_extraction.dart';
import 'invoice_extraction_service.dart';

class PreparedUploadBatch {
  PreparedUploadBatch._(this._directory, Iterable<File> files)
    : files = List.unmodifiable(files);

  final Directory _directory;
  final List<File> files;
  Future<void>? _disposal;

  Future<void> dispose() => _disposal ??= _removeUploadDirectory(_directory);
}

Future<void> _removeUploadDirectory(Directory directory) async {
  try {
    if (await directory.exists()) await directory.delete(recursive: true);
  } catch (_) {
    // Temporary cleanup must not hide preparation or sharing errors.
  }
}

class ReceiptService {
  ReceiptService({
    Uuid? uuid,
    FlutterSecureStorage? secureStorage,
    InvoiceExtractionService? extractionService,
    Future<Directory> Function()? documentsDirectory,
    Future<Directory> Function()? temporaryDirectory,
  }) : _uuid = uuid ?? const Uuid(),
       _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _extractionService =
           extractionService ??
           InvoiceExtractionService(temporaryDirectory: temporaryDirectory),
       _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  static const maxUploadBytes = 4_900_000;
  static const _fileMagic = 'IVF1';
  final Uuid _uuid;
  final FlutterSecureStorage _secureStorage;
  final InvoiceExtractionService _extractionService;
  final Future<Directory> Function() _documentsDirectory;
  final Future<Directory> Function() _temporaryDirectory;
  final _fileCipher = AesGcm.with256bits();
  SecretKey? _cachedFileKey;
  Future<SecretKey>? _pendingFileKey;

  Future<ReceiptImportResult> importAndExtract(
    String sourcePath,
    String expenseId,
  ) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const FileSystemException('Receipt file was not found');
    }
    final bytes = await source.readAsBytes();
    final destination = await _storeBytes(bytes);
    // Pickers and shares leave a clear copy in the app's own cache.
    if (p.isWithin((await _temporaryDirectory()).path, source.path)) {
      await _removeTemporaryFile(source);
    }
    final id = p.basenameWithoutExtension(destination.path);
    final extension = p.extension(sourcePath).toLowerCase();
    final attachment = ReceiptAttachment(
      id: id,
      expenseId: expenseId,
      path: destination.path,
      originalName: p.basename(sourcePath),
      mimeType: _mimeType(extension),
      sha256: sha256.convert(bytes).toString(),
      sizeBytes: bytes.length,
    );
    InvoiceExtractionResult? extraction;
    String? extractionWarning;
    try {
      extraction = await _extractionService.extractBytes(
        bytes: bytes,
        originalName: attachment.originalName,
        mimeType: attachment.mimeType,
      );
    } catch (_) {
      extractionWarning = 'Could not read invoice details automatically.';
    }
    return ReceiptImportResult(
      attachment: attachment,
      extraction: extraction,
      extractionWarning: extractionWarning,
    );
  }

  Future<void> deleteAttachment(ReceiptAttachment attachment) async {
    final file = File(attachment.path);
    if (await file.exists()) await file.delete();
  }

  Future<PreparedUploadBatch> prepareUploads(
    Iterable<ReceiptAttachment> attachments,
  ) async {
    final root = await _temporaryDirectory();
    final uploads = Directory(p.join(root.path, 'invoice_vault_uploads'));
    await uploads.create(recursive: true);
    final directory = await uploads.createTemp('batch_');
    final files = <File>[];
    try {
      for (final attachment in attachments) {
        files.add(await _prepareForUpload(attachment, directory));
      }
      return PreparedUploadBatch._(directory, files);
    } catch (_) {
      await _removeUploadDirectory(directory);
      rethrow;
    }
  }

  Future<File> _prepareForUpload(
    ReceiptAttachment attachment,
    Directory directory,
  ) async {
    final source = await _materializeTemporaryFile(attachment, directory);
    try {
      if (await source.length() <= maxUploadBytes) {
        return await source.copy(
          p.join(
            directory.path,
            'upload_${_uuid.v4()}_${p.basename(attachment.originalName)}',
          ),
        );
      }
      if (p.extension(attachment.originalName).toLowerCase() == '.pdf') {
        return await _compressPdf(source, directory);
      }
      return await _compressImage(source, directory);
    } finally {
      await _removeTemporaryFile(source);
    }
  }

  Future<Uint8List> readDecryptedBytes(ReceiptAttachment attachment) async {
    return _decryptFileBytes(await File(attachment.path).readAsBytes());
  }

  Future<String> storeRestoredBytes({required List<int> clearBytes}) async =>
      (await _storeBytes(clearBytes)).path;

  Future<File> _storeBytes(List<int> clearBytes) async {
    final root = await _documentsDirectory();
    final directory = Directory(p.join(root.path, 'receipts'));
    await directory.create(recursive: true);
    final target = File(p.join(directory.path, '${_uuid.v4()}.ivf'));
    try {
      return await target.writeAsBytes(await _encryptFileBytes(clearBytes));
    } catch (_) {
      await _removeTemporaryFile(target);
      rethrow;
    }
  }

  Future<File> _materializeTemporaryFile(
    ReceiptAttachment attachment,
    Directory directory,
  ) async {
    final extension = p.extension(attachment.originalName).toLowerCase();
    final file = File(
      p.join(directory.path, 'iv_clear_${_uuid.v4()}$extension'),
    );
    return file.writeAsBytes(await readDecryptedBytes(attachment));
  }

  Future<void> _removeTemporaryFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Cleanup must not replace the original file-operation error.
    }
  }

  Future<Uint8List> _encryptFileBytes(List<int> clearBytes) async {
    final nonce = Uint8List.fromList(
      List<int>.generate(12, (_) => Random.secure().nextInt(256)),
    );
    final box = await _fileCipher.encrypt(
      clearBytes,
      secretKey: await _attachmentKey(),
      nonce: nonce,
    );
    return (BytesBuilder()
          ..add(ascii.encode(_fileMagic))
          ..add(nonce)
          ..add(box.mac.bytes)
          ..add(box.cipherText))
        .takeBytes();
  }

  Future<Uint8List> _decryptFileBytes(List<int> encryptedBytes) async {
    if (encryptedBytes.length < 4 ||
        ascii.decode(encryptedBytes.sublist(0, 4), allowInvalid: true) !=
            _fileMagic) {
      return Uint8List.fromList(encryptedBytes);
    }
    if (encryptedBytes.length < 32) {
      throw const FormatException('Encrypted receipt data is incomplete');
    }
    final nonce = encryptedBytes.sublist(4, 16);
    final mac = encryptedBytes.sublist(16, 32);
    final cipherText = encryptedBytes.sublist(32);
    final clear = await _fileCipher.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: await _attachmentKey(),
    );
    return Uint8List.fromList(clear);
  }

  Future<SecretKey> _attachmentKey() async {
    if (_cachedFileKey != null) return _cachedFileKey!;
    final pending = _pendingFileKey ??= _loadAttachmentKey();
    try {
      return _cachedFileKey = await pending;
    } catch (_) {
      if (identical(_pendingFileKey, pending)) _pendingFileKey = null;
      rethrow;
    }
  }

  Future<SecretKey> _loadAttachmentKey() async {
    var encoded = await _secureStorage.read(
      key: 'invoice_vault_attachment_key',
    );
    if (encoded == null) {
      final bytes = Uint8List.fromList(
        List<int>.generate(32, (_) => Random.secure().nextInt(256)),
      );
      encoded = base64UrlEncode(bytes);
      await _secureStorage.write(
        key: 'invoice_vault_attachment_key',
        value: encoded,
      );
    }
    return SecretKey(base64Url.decode(encoded));
  }

  Future<File> _compressImage(File source, Directory outputDir) async {
    final decoded = img.decodeImage(await source.readAsBytes());
    if (decoded == null) throw const FormatException('Unsupported image');
    for (final width in [1800, 1400, 1100, 850]) {
      final resized = decoded.width > width
          ? img.copyResize(decoded, width: width)
          : decoded;
      for (final quality in [82, 68, 52, 38]) {
        final bytes = img.encodeJpg(resized, quality: quality);
        if (bytes.length <= maxUploadBytes) {
          final output = File(
            p.join(
              outputDir.path,
              'upload_${p.basenameWithoutExtension(source.path)}.jpg',
            ),
          );
          return output.writeAsBytes(bytes);
        }
      }
    }
    throw const FileSystemException('Could not reduce this image below 5 MB');
  }

  Future<File> _compressPdf(File source, Directory outputDir) async {
    final document = await rx.PdfDocument.openFile(source.path);
    try {
      for (final scale in [1.6, 1.25, 1.0, 0.8]) {
        for (final quality in [72, 58, 44]) {
          final outputPdf = pw.Document(compress: true);
          var renderFailed = false;
          for (final page in document.pages) {
            final rendered = await page.render(
              fullWidth: page.width * scale,
              fullHeight: page.height * scale,
            );
            if (rendered == null) {
              renderFailed = true;
              break;
            }
            try {
              final decoded = img.Image.fromBytes(
                width: rendered.width,
                height: rendered.height,
                bytes: rendered.pixels.buffer,
                numChannels: 4,
                order: img.ChannelOrder.bgra,
              );
              final jpeg = img.encodeJpg(decoded, quality: quality);
              outputPdf.addPage(
                pw.Page(
                  pageFormat: PdfPageFormat(page.width, page.height),
                  margin: pw.EdgeInsets.zero,
                  build: (_) => pw.Center(
                    child: pw.Image(
                      pw.MemoryImage(jpeg),
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                ),
              );
            } finally {
              rendered.dispose();
            }
          }
          if (renderFailed) continue;
          final bytes = await outputPdf.save();
          if (bytes.length <= maxUploadBytes) {
            final output = File(
              p.join(
                outputDir.path,
                'upload_${p.basenameWithoutExtension(source.path)}.pdf',
              ),
            );
            return output.writeAsBytes(bytes);
          }
        }
      }
    } finally {
      await document.dispose();
    }
    throw const FileSystemException('Could not reduce this PDF below 5 MB');
  }

  String _mimeType(String extension) => switch (extension) {
    '.pdf' => 'application/pdf',
    '.png' => 'image/png',
    '.webp' => 'image/webp',
    '.heic' => 'image/heic',
    _ => 'image/jpeg',
  };
}

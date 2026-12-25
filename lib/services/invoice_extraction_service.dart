import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:uuid/uuid.dart';

import '../expenses/invoice_extraction.dart';
import 'invoice_text_parser.dart';

class InvoiceExtractionService {
  InvoiceExtractionService({
    InvoiceTextParser? parser,
    Uuid? uuid,
    Future<Directory> Function()? temporaryDirectory,
  }) : _parser = parser ?? const InvoiceTextParser(),
       _uuid = uuid ?? const Uuid(),
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final InvoiceTextParser _parser;
  final Uuid _uuid;
  final Future<Directory> Function() _temporaryDirectory;

  Future<InvoiceExtractionResult?> extractBytes({
    required Uint8List bytes,
    required String originalName,
    required String mimeType,
  }) async {
    final isPdf =
        mimeType == 'application/pdf' ||
        p.extension(originalName).toLowerCase() == '.pdf';
    if (isPdf) return _extractPdf(bytes, originalName);
    if (mimeType.startsWith('image/')) {
      return _extractImage(bytes, originalName);
    }
    return null;
  }

  Future<InvoiceExtractionResult?> _extractPdf(
    Uint8List bytes,
    String originalName,
  ) async {
    final document = await rx.PdfDocument.openData(
      bytes,
      sourceName: 'invoice-vault:${_uuid.v4()}:$originalName',
    );
    try {
      final textBuffer = StringBuffer();
      for (final page in document.pages.take(12)) {
        final pageText = await page.loadStructuredText();
        if (pageText.fullText.trim().isNotEmpty) {
          textBuffer.writeln(pageText.fullText);
        }
      }

      final embeddedText = textBuffer.toString();
      InvoiceExtractionResult? embedded;
      if (_hasMeaningfulText(embeddedText)) {
        embedded = _parser.parse(
          embeddedText,
          source: InvoiceExtractionSource.embeddedPdfText,
        );
        if (embedded.purchaseDate != null && embedded.totalAmount != null) {
          return embedded;
        }
      }

      final ocrText = await _ocrPdfPages(document);
      if (!_hasMeaningfulText(ocrText)) return embedded;
      final ocr = _parser.parse(
        ocrText,
        source: InvoiceExtractionSource.onDeviceOcr,
      );
      return embedded == null ? ocr : embedded.merge(ocr);
    } finally {
      await document.dispose();
    }
  }

  Future<String> _ocrPdfPages(rx.PdfDocument document) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final output = StringBuffer();
    try {
      for (final page in document.pages.take(3)) {
        final scale = _renderScale(page.width, page.height);
        final rendered = await page.render(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
        );
        if (rendered == null) continue;
        try {
          final result = await recognizer.processImage(
            InputImage.fromBitmap(
              bitmap: _bgraToRgba(rendered.pixels),
              width: rendered.width,
              height: rendered.height,
            ),
          );
          if (result.text.trim().isNotEmpty) output.writeln(result.text);
        } finally {
          rendered.dispose();
        }
      }
    } finally {
      await recognizer.close();
    }
    return output.toString();
  }

  double _renderScale(double width, double height) {
    final longest = width > height ? width : height;
    if (longest <= 0) return 2;
    final scale = 2000 / longest;
    return scale.clamp(1.5, 3.0);
  }

  Uint8List _bgraToRgba(Uint8List pixels) {
    final converted = Uint8List(pixels.length);
    for (var index = 0; index + 3 < pixels.length; index += 4) {
      converted[index] = pixels[index + 2];
      converted[index + 1] = pixels[index + 1];
      converted[index + 2] = pixels[index];
      converted[index + 3] = pixels[index + 3];
    }
    return converted;
  }

  Future<InvoiceExtractionResult?> _extractImage(
    Uint8List bytes,
    String originalName,
  ) async {
    final directory = await _temporaryDirectory();
    final extension = p.extension(originalName).toLowerCase();
    final temporary = File(
      p.join(
        directory.path,
        'invoice_ocr_${_uuid.v4()}${extension.isEmpty ? '.jpg' : extension}',
      ),
    );
    TextRecognizer? recognizer;
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final result = await recognizer.processImage(
        InputImage.fromFilePath(temporary.path),
      );
      if (!_hasMeaningfulText(result.text)) return null;
      return _parser.parse(
        result.text,
        source: InvoiceExtractionSource.onDeviceOcr,
      );
    } finally {
      try {
        await recognizer?.close();
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    }
  }

  bool _hasMeaningfulText(String text) {
    return RegExp(r'[A-Za-z0-9]').allMatches(text).length >= 12;
  }
}

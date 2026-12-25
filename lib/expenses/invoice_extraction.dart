import '../core/models.dart';

enum InvoiceExtractionSource { embeddedPdfText, onDeviceOcr }

class ExtractedValue<T> {
  const ExtractedValue({
    required this.value,
    required this.confidence,
    required this.evidence,
  });

  final T value;
  final double confidence;
  final String evidence;

  bool get needsReview => confidence < 0.75;
}

class InvoiceExtractionResult {
  const InvoiceExtractionResult({
    required this.source,
    this.purchaseDate,
    this.totalAmount,
    this.invoiceNumber,
  });

  final InvoiceExtractionSource source;
  final ExtractedValue<DateTime>? purchaseDate;
  final ExtractedValue<double>? totalAmount;
  final ExtractedValue<String>? invoiceNumber;

  bool get hasSuggestions =>
      purchaseDate != null || totalAmount != null || invoiceNumber != null;

  bool get needsReview =>
      purchaseDate?.needsReview == true ||
      totalAmount?.needsReview == true ||
      invoiceNumber?.needsReview == true;

  InvoiceExtractionResult merge(InvoiceExtractionResult other) {
    return InvoiceExtractionResult(
      source: source,
      purchaseDate: _best(purchaseDate, other.purchaseDate),
      totalAmount: _best(totalAmount, other.totalAmount),
      invoiceNumber: _best(invoiceNumber, other.invoiceNumber),
    );
  }

  static ExtractedValue<T>? _best<T>(
    ExtractedValue<T>? first,
    ExtractedValue<T>? second,
  ) {
    if (first == null) return second;
    if (second == null) return first;
    return second.confidence > first.confidence ? second : first;
  }
}

class ReceiptImportResult {
  const ReceiptImportResult({
    required this.attachment,
    this.extraction,
    this.extractionWarning,
  });

  final ReceiptAttachment attachment;
  final InvoiceExtractionResult? extraction;
  final String? extractionWarning;
}

import 'dart:collection';

import '../core/models.dart';
import '../core/money.dart';
import '../core/mutation.dart';
import 'invoice_extraction.dart';

class ExpenseDraft {
  ExpenseDraft({
    required this.id,
    required DateTime purchaseDate,
    required ExpenseStatus status,
    required Future<ReceiptImportResult> Function(String path, String expenseId)
    importReceipt,
    required Future<void> Function(ReceiptAttachment attachment)
    deleteAttachment,
    Expense? expense,
  }) : purchaseDate = expense?.purchaseDate ?? purchaseDate,
       status = expense?.status ?? status,
       totalText = expense == null
           ? ''
           : expense.totalAmount.toStringAsFixed(2),
       eligibleText = expense == null
           ? ''
           : editableClaimAmount(expense.eligibleAmount),
       invoiceNumberText = expense?.invoiceNumber ?? '',
       _editingExisting = expense != null,
       _attachments = [...?expense?.attachments],
       _importReceipt = importReceipt,
       _deleteAttachment = deleteAttachment;

  final String id;
  final bool _editingExisting;
  final Future<ReceiptImportResult> Function(String, String) _importReceipt;
  final Future<void> Function(ReceiptAttachment) _deleteAttachment;
  final List<ReceiptAttachment> _attachments;
  final List<ReceiptAttachment> _newAttachments = [];
  final List<ReceiptAttachment> _removedAttachments = [];
  late final List<ReceiptAttachment> attachments = UnmodifiableListView(
    _attachments,
  );

  String totalText;
  String eligibleText;
  String invoiceNumberText;
  DateTime purchaseDate;
  ExpenseStatus status;
  String? extractionMessage;
  bool extractionNeedsReview = false;
  bool _dateEdited = false;
  bool _disposed = false;
  bool _persisting = false;

  void chooseDate(DateTime value) {
    purchaseDate = value;
    _dateEdited = true;
  }

  void removeAttachment(ReceiptAttachment attachment) {
    if (_attachments.remove(attachment)) _removedAttachments.add(attachment);
  }

  Future<bool> importPaths(Iterable<String> paths) async {
    if (_disposed) return false;
    final originalTotal = totalText;
    final originalEligible = eligibleText;
    final originalInvoiceNumber = invoiceNumberText;
    InvoiceExtractionResult? combinedExtraction;
    var extractionFailed = false;
    var importedAny = false;
    try {
      for (final path in paths) {
        if (_disposed) return false;
        final result = await _importReceipt(path, id);
        if (_disposed) {
          await _deleteAttachments([result.attachment]);
          return false;
        }
        _attachments.add(result.attachment);
        _newAttachments.add(result.attachment);
        importedAny = true;
        if (result.extraction != null) {
          combinedExtraction = combinedExtraction == null
              ? result.extraction
              : combinedExtraction.merge(result.extraction!);
        }
        extractionFailed = extractionFailed || result.extractionWarning != null;
      }
      return true;
    } finally {
      if (!_disposed && importedAny) {
        if (status == ExpenseStatus.missingProof ||
            status == ExpenseStatus.needsReview) {
          status = ExpenseStatus.ready;
        }
        _applyExtraction(
          combinedExtraction,
          originalTotal: originalTotal,
          originalEligible: originalEligible,
          originalInvoiceNumber: originalInvoiceNumber,
          extractionFailed: extractionFailed,
        );
      }
    }
  }

  Future<void> persist(Future<void> Function() save) async {
    _persisting = true;
    var committed = false;
    try {
      await save();
      committed = true;
    } on CommittedMutationException {
      committed = true;
      rethrow;
    } finally {
      if (committed) {
        _newAttachments.clear();
        final removed = List<ReceiptAttachment>.of(_removedAttachments);
        _removedAttachments.clear();
        await _deleteAttachments(removed);
      }
      _persisting = false;
      if (_disposed) await _discardImports();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    // A pending write may still commit these receipts after the editor closes.
    if (!_persisting) await _discardImports();
  }

  Future<void> _discardImports() async {
    final imported = List<ReceiptAttachment>.of(_newAttachments);
    _newAttachments.clear();
    await _deleteAttachments(imported);
  }

  Future<void> _deleteAttachments(
    Iterable<ReceiptAttachment> attachments,
  ) async {
    for (final attachment in attachments) {
      try {
        await _deleteAttachment(attachment);
      } catch (_) {
        // Cleanup must not hide an import failure or a successful database save.
      }
    }
  }

  void _applyExtraction(
    InvoiceExtractionResult? extraction, {
    required String originalTotal,
    required String originalEligible,
    required String originalInvoiceNumber,
    required bool extractionFailed,
  }) {
    if (extraction == null || !extraction.hasSuggestions) {
      extractionNeedsReview = true;
      extractionMessage = extractionFailed
          ? 'Invoice secured, but automatic reading failed'
          : 'Invoice secured. Enter the date and amount manually';
      return;
    }

    final amount = extraction.totalAmount;
    if (amount != null &&
        totalText == originalTotal &&
        eligibleText == originalEligible) {
      totalText = amount.value.toStringAsFixed(2);
      eligibleText = editableClaimAmount(claimAmountFromInvoice(amount.value));
    }
    final date = extraction.purchaseDate;
    if (date != null && !_dateEdited && !_editingExisting) {
      purchaseDate = date.value;
    }
    final invoiceNumber = extraction.invoiceNumber;
    if (invoiceNumber != null &&
        invoiceNumberText == originalInvoiceNumber &&
        (!_editingExisting || originalInvoiceNumber.isEmpty)) {
      invoiceNumberText = invoiceNumber.value;
    }

    final found = <String>[];
    if (amount != null) found.add('amount');
    if (date != null) found.add('date');
    if (invoiceNumber != null) found.add('invoice number');
    final missing = <String>[];
    if (amount == null) missing.add('amount');
    if (date == null) missing.add('date');
    extractionNeedsReview = extraction.needsReview || missing.isNotEmpty;
    if (found.isEmpty) {
      extractionMessage = 'Enter the date and amount manually';
    } else if (missing.isEmpty) {
      extractionMessage = 'Found ${found.join(', ')}';
    } else {
      extractionMessage =
          'Found ${found.join(', ')}. Enter ${missing.join(' and ')}';
    }
  }
}

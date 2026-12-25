import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/core/mutation.dart';
import 'package:invoice_vault/expenses/expense_draft.dart';
import 'package:invoice_vault/expenses/invoice_extraction.dart';

final _today = DateTime(2026, 11, 16);
final _invoiceDate = DateTime(2026, 6, 1);

ReceiptAttachment _attachment(String id) => ReceiptAttachment(
  id: id,
  expenseId: 'draft',
  path: '/receipts/$id.ivf',
  originalName: '$id.pdf',
  mimeType: 'application/pdf',
  sha256: 'hash-$id',
  sizeBytes: 100,
);

Expense _existing({String? invoiceNumber = 'ORIGINAL'}) => Expense(
  id: 'draft',
  merchant: 'Corner store',
  purchaseDate: DateTime(2026, 5, 1),
  totalAmount: 100,
  eligibleAmount: 90,
  benefitId: 'food',
  invoiceNumber: invoiceNumber,
  status: ExpenseStatus.ready,
  createdAt: _today,
  updatedAt: _today,
  attachments: [_attachment('original')],
);

InvoiceExtractionResult _extraction({
  double? amount = 175.65,
  DateTime? date,
  String? invoiceNumber = 'INV-17',
  double confidence = 0.95,
  bool includeDate = true,
}) => InvoiceExtractionResult(
  source: InvoiceExtractionSource.embeddedPdfText,
  totalAmount: amount == null
      ? null
      : ExtractedValue(
          value: amount,
          confidence: confidence,
          evidence: 'Total',
        ),
  purchaseDate: !includeDate
      ? null
      : ExtractedValue(
          value: date ?? _invoiceDate,
          confidence: confidence,
          evidence: 'Date',
        ),
  invoiceNumber: invoiceNumber == null
      ? null
      : ExtractedValue(
          value: invoiceNumber,
          confidence: confidence,
          evidence: 'Invoice',
        ),
);

ExpenseDraft _draft({
  Expense? expense,
  Future<ReceiptImportResult> Function(String, String)? importReceipt,
  Future<void> Function(ReceiptAttachment)? deleteAttachment,
}) => ExpenseDraft(
  id: 'draft',
  purchaseDate: _today,
  status: ExpenseStatus.missingProof,
  expense: expense,
  importReceipt:
      importReceipt ??
      (path, _) async => ReceiptImportResult(
        attachment: _attachment(path),
        extraction: _extraction(),
      ),
  deleteAttachment: deleteAttachment ?? (_) async {},
);

void main() {
  test(
    'imports suggestions with a whole-rupee claim and review summary',
    () async {
      final draft = _draft();

      expect(await draft.importPaths(['invoice']), isTrue);

      expect(draft.totalText, '175.65');
      expect(draft.eligibleText, '175');
      expect(draft.purchaseDate, _invoiceDate);
      expect(draft.invoiceNumberText, 'INV-17');
      expect(draft.status, ExpenseStatus.ready);
      expect(draft.extractionMessage, 'Found amount, date, invoice number');
      expect(draft.extractionNeedsReview, isFalse);
      expect(draft.attachments.single.id, 'invoice');
    },
  );

  for (final editedField in ['total', 'claim']) {
    test('editing $editedField during import protects both amounts', () async {
      final imported = Completer<ReceiptImportResult>();
      final draft = _draft(importReceipt: (_, _) => imported.future)
        ..totalText = '100.00'
        ..eligibleText = '90';
      final importing = draft.importPaths(['invoice']);
      if (editedField == 'total') {
        draft.totalText = '120.00';
      } else {
        draft.eligibleText = '80';
      }
      imported.complete(
        ReceiptImportResult(
          attachment: _attachment('invoice'),
          extraction: _extraction(),
        ),
      );
      await importing;

      expect(draft.totalText, editedField == 'total' ? '120.00' : '100.00');
      expect(draft.eligibleText, editedField == 'claim' ? '80' : '90');
    });
  }

  test('preserves an invoice number and date edited during import', () async {
    final imported = Completer<ReceiptImportResult>();
    final draft = _draft(importReceipt: (_, _) => imported.future);
    final importing = draft.importPaths(['invoice']);
    draft.invoiceNumberText = 'MANUAL';
    draft.chooseDate(DateTime(2026, 7, 2));
    imported.complete(
      ReceiptImportResult(
        attachment: _attachment('invoice'),
        extraction: _extraction(),
      ),
    );
    await importing;

    expect(draft.invoiceNumberText, 'MANUAL');
    expect(draft.purchaseDate, DateTime(2026, 7, 2));
  });

  test('keeps a manually chosen date across later imports', () async {
    final draft = _draft()..chooseDate(DateTime(2026, 8, 3));

    await draft.importPaths(['invoice']);

    expect(draft.purchaseDate, DateTime(2026, 8, 3));
  });

  test('existing expense keeps its date and nonempty invoice number', () async {
    final draft = _draft(expense: _existing());

    await draft.importPaths(['invoice']);

    expect(draft.purchaseDate, DateTime(2026, 5, 1));
    expect(draft.invoiceNumberText, 'ORIGINAL');
    expect(draft.totalText, '175.65');
    expect(draft.eligibleText, '175');
  });

  test(
    'existing expense can receive a previously missing invoice number',
    () async {
      final draft = _draft(expense: _existing(invoiceNumber: null));

      await draft.importPaths(['invoice']);

      expect(draft.invoiceNumberText, 'INV-17');
      expect(draft.purchaseDate, DateTime(2026, 5, 1));
    },
  );

  test(
    'merges the most confident suggestions across imported receipts',
    () async {
      final draft = _draft(
        importReceipt: (path, _) async => ReceiptImportResult(
          attachment: _attachment(path),
          extraction: path == 'first'
              ? _extraction(amount: 50, confidence: 0.5)
              : _extraction(invoiceNumber: null),
        ),
      );

      await draft.importPaths(['first', 'second']);

      expect(draft.totalText, '175.65');
      expect(draft.invoiceNumberText, 'INV-17');
      expect(draft.extractionNeedsReview, isTrue);
    },
  );

  for (final failed in [false, true]) {
    test(
      'requests manual entry when reading ${failed ? 'fails' : 'finds nothing'}',
      () async {
        final draft = _draft(
          importReceipt: (path, _) async => ReceiptImportResult(
            attachment: _attachment(path),
            extractionWarning: failed ? 'Reading failed' : null,
          ),
        );

        await draft.importPaths(['invoice']);

        expect(draft.extractionNeedsReview, isTrue);
        expect(
          draft.extractionMessage,
          failed
              ? 'Invoice secured, but automatic reading failed'
              : 'Invoice secured. Enter the date and amount manually',
        );
        expect(draft.totalText, isEmpty);
        expect(draft.purchaseDate, _today);
      },
    );
  }

  test(
    'explains missing suggestions and flags low-confidence values',
    () async {
      final draft = _draft(
        importReceipt: (path, _) async => ReceiptImportResult(
          attachment: _attachment(path),
          extraction: _extraction(includeDate: false, confidence: 0.6),
        ),
      );

      await draft.importPaths(['invoice']);

      expect(
        draft.extractionMessage,
        'Found amount, invoice number. Enter date',
      );
      expect(draft.extractionNeedsReview, isTrue);
      expect(draft.totalText, '175.65');
    },
  );

  test(
    'cancel cleans imported receipts but preserves removed saved receipts',
    () async {
      final deleted = <String>[];
      final original = _existing();
      final draft = _draft(
        expense: original,
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      await draft.importPaths(['kept', 'removed']);
      draft.removeAttachment(original.attachments.single);
      draft.removeAttachment(draft.attachments.last);

      await draft.dispose();
      await draft.dispose();

      expect(deleted, unorderedEquals(['kept', 'removed']));
    },
  );

  test(
    'save cleans removed receipts and transfers retained imports to the vault',
    () async {
      final deleted = <String>[];
      final original = _existing();
      final draft = _draft(
        expense: original,
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      await draft.importPaths(['kept', 'removed']);
      draft.removeAttachment(original.attachments.single);
      draft.removeAttachment(draft.attachments.last);
      List<ReceiptAttachment>? saved;

      await draft.persist(() async {
        saved = List.of(draft.attachments);
      });
      await draft.dispose();

      expect(saved!.map((item) => item.id), ['kept']);
      expect(deleted, unorderedEquals(['original', 'removed']));
    },
  );

  test(
    'failed save retains imports for retry and cancel does not delete old proof',
    () async {
      final deleted = <String>[];
      final original = _existing();
      final draft = _draft(
        expense: original,
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      await draft.importPaths(['new']);
      draft.removeAttachment(original.attachments.single);

      await expectLater(
        draft.persist(() async {
          throw StateError('Write failed');
        }),
        throwsStateError,
      );
      expect(deleted, isEmpty);
      expect(draft.attachments.single.id, 'new');

      await draft.dispose();
      expect(deleted, ['new']);
    },
  );

  for (final closeBeforeResult in [false, true]) {
    test(
      'committed reload failure preserves imported proof when closed ${closeBeforeResult ? 'before' : 'after'} the result',
      () async {
        final deleted = <String>[];
        final original = _existing();
        final draft = _draft(
          expense: original,
          deleteAttachment: (attachment) async {
            deleted.add(attachment.id);
          },
        );
        await draft.importPaths(['kept', 'removed']);
        draft.removeAttachment(original.attachments.single);
        draft.removeAttachment(draft.attachments.last);
        final result = Completer<void>();
        final failure = CommittedMutationException(StateError('Reload failed'));
        final saving = draft.persist(() => result.future);
        final reported = expectLater(saving, throwsA(same(failure)));

        if (closeBeforeResult) {
          await draft.dispose();
          expect(deleted, isEmpty);
        }
        result.completeError(failure);
        await reported;
        await draft.dispose();

        expect(deleted, unorderedEquals(['original', 'removed']));
      },
    );
  }

  test(
    'closing during a successful write preserves its receipts until commit',
    () async {
      final deleted = <String>[];
      final original = _existing();
      final draft = _draft(
        expense: original,
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      await draft.importPaths(['new']);
      draft.removeAttachment(original.attachments.single);
      final commit = Completer<void>();
      final saving = draft.persist(() => commit.future);

      await draft.dispose();
      expect(deleted, isEmpty);
      commit.complete();
      await saving;

      expect(deleted, ['original']);
    },
  );

  test(
    'closing during a failed write cleans imports after failure, not old proof',
    () async {
      final deleted = <String>[];
      final draft = _draft(
        expense: _existing(),
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      await draft.importPaths(['new']);
      final commit = Completer<void>();
      final saving = draft.persist(() => commit.future);
      final failed = expectLater(saving, throwsStateError);

      await draft.dispose();
      expect(deleted, isEmpty);
      commit.completeError(StateError('Write failed'));
      await failed;

      expect(deleted, ['new']);
    },
  );

  test(
    'closing during import cleans earlier and late receipts and stops the batch',
    () async {
      final deleted = <String>[];
      final lateReceipt = Completer<ReceiptImportResult>();
      final secondStarted = Completer<void>();
      final paths = <String>[];
      final draft = _draft(
        importReceipt: (path, _) async {
          paths.add(path);
          if (path == 'late') {
            secondStarted.complete();
            return lateReceipt.future;
          }
          return ReceiptImportResult(attachment: _attachment(path));
        },
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );
      final importing = draft.importPaths(['first', 'late', 'never']);
      await secondStarted.future;

      await draft.dispose();
      lateReceipt.complete(
        ReceiptImportResult(attachment: _attachment('late')),
      );

      expect(await importing, isFalse);
      expect(paths, ['first', 'late']);
      expect(deleted, unorderedEquals(['first', 'late']));
    },
  );

  test(
    'partial import finalizes successful suggestions and cleans them on cancel',
    () async {
      final deleted = <String>[];
      final failure = StateError('Import failed');
      final draft = _draft(
        importReceipt: (path, _) async {
          if (path == 'bad') throw failure;
          return ReceiptImportResult(
            attachment: _attachment(path),
            extraction: _extraction(),
          );
        },
        deleteAttachment: (attachment) async {
          deleted.add(attachment.id);
        },
      );

      await expectLater(
        draft.importPaths(['first', 'bad']),
        throwsA(same(failure)),
      );
      expect(draft.attachments.single.id, 'first');
      expect(draft.status, ExpenseStatus.ready);
      expect(draft.totalText, '175.65');
      expect(draft.eligibleText, '175');
      expect(draft.purchaseDate, _invoiceDate);
      expect(draft.invoiceNumberText, 'INV-17');
      expect(draft.extractionMessage, 'Found amount, date, invoice number');
      expect(deleted, isEmpty);
      await draft.dispose();

      expect(deleted, ['first']);
    },
  );

  test(
    'cleanup failure does not skip other receipts or turn a save into failure',
    () async {
      final attempted = <String>[];
      final draft = _draft(
        deleteAttachment: (attachment) async {
          attempted.add(attachment.id);
          if (attachment.id == 'first') throw StateError('Delete failed');
        },
      );
      await draft.importPaths(['first', 'second']);
      for (final attachment in List.of(draft.attachments)) {
        draft.removeAttachment(attachment);
      }

      await draft.persist(() async {});
      await draft.dispose();

      expect(attempted, ['first', 'second']);
    },
  );
}

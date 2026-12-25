import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/app_state.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/expenses/invoice_extraction.dart';
import 'package:invoice_vault/screens/expense_form_screen.dart';
import 'package:invoice_vault/services/receipt_service.dart';

import 'support/memory_vault_database.dart';

final _date = DateTime(2026, 6, 1);

final _benefit = Benefit(
  id: 'food',
  name: 'Meal / Food',
  limitAmount: 1000,
  period: BenefitPeriod.monthly,
  financialYearStart: DateTime(2026, 4, 1),
  financialYearEnd: DateTime(2027, 3, 31),
  submissionDeadline: DateTime(2027, 3, 15),
);

ReceiptAttachment _receipt(String id, String expenseId, String hash) =>
    ReceiptAttachment(
      id: id,
      expenseId: expenseId,
      path: '/synthetic/$id.ivf',
      originalName: '$id.pdf',
      mimeType: 'application/pdf',
      sha256: hash,
      sizeBytes: 100,
    );

Expense _expense(String id, {bool duplicate = false}) => Expense(
  id: id,
  merchant: duplicate ? 'Corner store' : 'Original shop',
  purchaseDate: _date,
  totalAmount: duplicate ? 175.65 : 50,
  eligibleAmount: duplicate ? 175 : 50,
  benefitId: _benefit.id,
  invoiceNumber: duplicate ? 'INV-17' : 'ORIGINAL',
  status: ExpenseStatus.ready,
  createdAt: _date,
  updatedAt: _date,
  attachments: [
    _receipt('$id-proof', id, duplicate ? 'duplicate-hash' : 'original-hash'),
  ],
);

class _CaptureReceipts extends ReceiptService {
  final List<String> deletedIds = [];
  Future<ReceiptImportResult> Function(String, String)? importResult;

  @override
  Future<ReceiptImportResult> importAndExtract(
    String sourcePath,
    String expenseId,
  ) async {
    if (importResult != null) return importResult!(sourcePath, expenseId);
    return ReceiptImportResult(
      attachment: _receipt('imported-$sourcePath', expenseId, 'duplicate-hash'),
      extraction: InvoiceExtractionResult(
        source: InvoiceExtractionSource.embeddedPdfText,
        purchaseDate: ExtractedValue(
          value: _date,
          confidence: 0.95,
          evidence: 'Date',
        ),
        totalAmount: const ExtractedValue(
          value: 175.65,
          confidence: 0.95,
          evidence: 'Total',
        ),
        invoiceNumber: const ExtractedValue(
          value: 'INV-17',
          confidence: 0.95,
          evidence: 'Invoice',
        ),
      ),
    );
  }

  @override
  Future<void> deleteAttachment(ReceiptAttachment attachment) async {
    deletedIds.add(attachment.id);
  }
}

class _CaptureFixture {
  _CaptureFixture({this.editing})
    : receipts = _CaptureReceipts(),
      database = MemoryVaultDatabase(
        benefits: [_benefit],
        expenses: [
          _expense('duplicate', duplicate: true),
          if (editing != null) editing,
        ],
      );

  final Expense? editing;
  final _CaptureReceipts receipts;
  final MemoryVaultDatabase database;
  late final AppState state = AppState(
    database: database,
    receiptService: receipts,
    now: () => _date,
  );

  Future<void> open(
    WidgetTester tester, {
    List<String> initialPaths = const ['shared.pdf'],
  }) async {
    await state.initialize();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => ExpenseFormScreen(
                    state: state,
                    expense: editing,
                    initialPaths: initialPaths,
                  ),
                ),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    // Import stays busy while the duplicate dialog awaits a decision.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<void> _fillMerchantAndSave(WidgetTester tester) async {
  final merchant = find.widgetWithText(TextFormField, 'Name / description');
  await tester.scrollUntilVisible(
    merchant,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(merchant, 'Corner store');
  final save = find.text('Save expense');
  await tester.scrollUntilVisible(
    save,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(save);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'Cancel after shared duplicate import closes and discards new proof',
    (tester) async {
      final fixture = _CaptureFixture();
      await fixture.open(tester);

      expect(find.text('Possible duplicate invoice'), findsOneWidget);
      expect(
        find.textContaining('Corner store from 1 Jun 2026'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseFormScreen), findsNothing);
      expect(find.text('Open editor'), findsOneWidget);
      expect(fixture.state.expenses.map((item) => item.id), ['duplicate']);
      expect(fixture.receipts.deletedIds, ['imported-shared.pdf']);
    },
  );

  testWidgets(
    'Add anyway stays open and save does not ask again for acknowledged duplicates',
    (tester) async {
      final fixture = _CaptureFixture();
      await fixture.open(tester);

      await tester.tap(find.text('Add anyway'));
      await tester.pumpAndSettle();
      expect(find.byType(ExpenseFormScreen), findsOneWidget);
      expect(find.text('Possible duplicate invoice'), findsNothing);
      expect(find.text('Found amount, date, invoice number'), findsOneWidget);

      await _fillMerchantAndSave(tester);
      await tester.pumpAndSettle();

      expect(find.text('Possible duplicate invoice'), findsNothing);
      expect(find.byType(ExpenseFormScreen), findsNothing);
      final saved = fixture.state.expenses.singleWhere(
        (item) => item.id != 'duplicate',
      );
      expect(saved.merchant, 'Corner store');
      expect(saved.totalAmount, 175.65);
      expect(saved.eligibleAmount, 175);
      expect(saved.attachments.single.id, 'imported-shared.pdf');
      expect(fixture.receipts.deletedIds, isEmpty);
    },
  );

  testWidgets(
    'Cancel duplicate import while editing keeps editor open and old proof safe',
    (tester) async {
      final original = _expense('editing');
      final fixture = _CaptureFixture(editing: original);
      await fixture.open(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseFormScreen), findsOneWidget);
      expect(find.text('Possible duplicate invoice'), findsNothing);
      expect(fixture.receipts.deletedIds, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(fixture.receipts.deletedIds, ['imported-shared.pdf']);
      final saved = fixture.state.expenses.singleWhere(
        (item) => item.id == 'editing',
      );
      expect(saved.attachments.single.id, original.attachments.single.id);
      expect(saved.totalAmount, 50);
    },
  );

  testWidgets(
    'Cancel at save leaves an existing duplicate expense open and unchanged',
    (tester) async {
      final original = _expense('editing', duplicate: true);
      final fixture = _CaptureFixture(editing: original);
      var writes = 0;
      fixture.database.beforeSaveExpense = (_) async {
        writes++;
      };
      await fixture.open(tester, initialPaths: const []);
      final save = find.text('Save changes');
      await tester.scrollUntilVisible(
        save,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('Possible duplicate invoice'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseFormScreen), findsOneWidget);
      expect(writes, 0);
      expect(fixture.receipts.deletedIds, isEmpty);
    },
  );

  testWidgets(
    'a partial initial import reports failure and cleans earlier proof on cancel',
    (tester) async {
      final fixture = _CaptureFixture();
      fixture.receipts.importResult = (path, expenseId) async {
        if (path == 'broken.pdf') throw StateError('Cannot import receipt');
        return ReceiptImportResult(
          attachment: _receipt('first-import', expenseId, 'unrelated-hash'),
          extraction: const InvoiceExtractionResult(
            source: InvoiceExtractionSource.embeddedPdfText,
            totalAmount: ExtractedValue(
              value: 175.65,
              confidence: 0.95,
              evidence: 'Total',
            ),
          ),
        );
      };
      await fixture.open(tester, initialPaths: ['first.pdf', 'broken.pdf']);

      expect(find.textContaining('Cannot import receipt'), findsOneWidget);
      expect(find.byType(ExpenseFormScreen), findsOneWidget);
      expect(find.text('Found amount. Enter date'), findsOneWidget);
      final total = find.widgetWithText(TextFormField, 'Invoice total');
      await tester.scrollUntilVisible(
        total,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<TextFormField>(total).controller!.text, '175.65');
      final claim = find.widgetWithText(
        TextFormField,
        'Amount to claim (whole rupees)',
      );
      await tester.scrollUntilVisible(
        claim,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<TextFormField>(claim).controller!.text, '175');
      expect(fixture.receipts.deletedIds, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(fixture.receipts.deletedIds, ['first-import']);
      expect(fixture.state.expenses.map((item) => item.id), ['duplicate']);
    },
  );

  for (final succeeds in [true, false]) {
    testWidgets(
      'closing editor during ${succeeds ? 'successful' : 'failed'} save respects receipt ownership',
      (tester) async {
        final fixture = _CaptureFixture();
        final commit = Completer<void>();
        final savingStarted = Completer<void>();
        fixture.database.beforeSaveExpense = (_) {
          savingStarted.complete();
          return commit.future;
        };
        await fixture.open(tester);
        await tester.tap(find.text('Add anyway'));
        await tester.pumpAndSettle();
        await _fillMerchantAndSave(tester);
        await tester.pump();
        expect(savingStarted.isCompleted, isTrue);

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(fixture.receipts.deletedIds, isEmpty);
        if (succeeds) {
          commit.complete();
        } else {
          commit.completeError(StateError('Write failed'));
        }
        await tester.pumpAndSettle();

        expect(
          fixture.receipts.deletedIds,
          succeeds ? isEmpty : ['imported-shared.pdf'],
        );
        expect(fixture.state.expenses.length, succeeds ? 2 : 1);
        if (succeeds) {
          final saved = fixture.state.expenses.singleWhere(
            (item) => item.id != 'duplicate',
          );
          expect(saved.attachments.single.id, 'imported-shared.pdf');
        }
      },
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/app_state.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/core/mutation.dart';
import 'package:invoice_vault/expenses/invoice_extraction.dart';
import 'package:invoice_vault/main.dart';
import 'package:invoice_vault/services/receipt_service.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'support/memory_vault_database.dart';

void main() {
  testWidgets(
    'duplicate delivery stays suppressed until the intake closes, then can be shared again',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final events = StreamController<List<SharedMediaFile>>();
      final previous = ReceiveSharingIntent.instance;
      ReceiveSharingIntent.setMockValues(
        initialMedia: [],
        mediaStream: events.stream,
      );
      addTearDown(() async {
        ReceiveSharingIntent.instance = previous;
        await events.close();
      });
      final receipts = _IntakeReceipts();
      final state = AppState(
        database: MemoryVaultDatabase(),
        receiptService: receipts,
        now: () => DateTime(2026, 6, 15),
      );
      addTearDown(state.dispose);
      await state.initialize();
      await tester.pumpWidget(InvoiceVaultApp(state: state));
      await tester.pumpAndSettle();
      final delivery = [
        SharedMediaFile(
          path: '/synthetic/receipt.pdf',
          type: SharedMediaType.file,
        ),
      ];
      events.add(delivery);
      await tester.pumpAndSettle();
      expect(find.text('Add expense'), findsOneWidget);
      expect(receipts.importedPaths, ['/synthetic/receipt.pdf']);

      await tester.pump(const Duration(seconds: 6));
      events.add(delivery);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Add expense'), findsNothing);
      expect(receipts.importedPaths, ['/synthetic/receipt.pdf']);

      events.add(delivery);
      await tester.pumpAndSettle();
      expect(find.text('Add expense'), findsOneWidget);
      expect(receipts.importedPaths, [
        '/synthetic/receipt.pdf',
        '/synthetic/receipt.pdf',
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a committed refresh failure has a visible recovery action', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final previous = ReceiveSharingIntent.instance;
    ReceiveSharingIntent.setMockValues(
      initialMedia: [],
      mediaStream: const Stream.empty(),
    );
    addTearDown(() => ReceiveSharingIntent.instance = previous);
    final db = MemoryVaultDatabase();
    final state = AppState(database: db, now: () => DateTime(2026, 6, 15));
    addTearDown(state.dispose);
    await state.initialize();
    final benefit = state.activeBenefits.first;
    final receipt = Expense(
      id: 'committed',
      merchant: 'Synthetic receipt',
      purchaseDate: DateTime(2026, 6, 1),
      totalAmount: 100,
      eligibleAmount: 100,
      benefitId: benefit.id,
      status: ExpenseStatus.ready,
      createdAt: DateTime(2026, 6, 1),
      updatedAt: DateTime(2026, 6, 1),
    );
    db.beforeSaveExpense = (_) async {
      db.beforeRead = () async => throw StateError('read unavailable');
    };
    await expectLater(
      state.saveExpense(receipt),
      throwsA(isA<CommittedMutationException>()),
    );
    await tester.pumpWidget(InvoiceVaultApp(state: state));
    await tester.pumpAndSettle();
    expect(find.textContaining('Change saved'), findsOneWidget);
    expect(find.text('Refresh records'), findsOneWidget);
    db.beforeRead = null;
    db.beforeSaveExpense = null;
    await tester.tap(find.text('Refresh records'));
    await tester.pumpAndSettle();
    expect(find.text('Refresh records'), findsNothing);
    expect(state.expenses.single.id, 'committed');
    expect(state.needsRefresh, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}

class _IntakeReceipts extends ReceiptService {
  final List<String> importedPaths = [];

  @override
  Future<ReceiptImportResult> importAndExtract(
    String sourcePath,
    String expenseId,
  ) async {
    importedPaths.add(sourcePath);
    return ReceiptImportResult(
      attachment: ReceiptAttachment(
        id: 'synthetic-${importedPaths.length}',
        expenseId: expenseId,
        path: sourcePath,
        originalName: 'receipt.pdf',
        mimeType: 'application/pdf',
        sha256: 'synthetic',
        sizeBytes: 42,
      ),
    );
  }

  @override
  Future<void> deleteAttachment(ReceiptAttachment attachment) async {}
}

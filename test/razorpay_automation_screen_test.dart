import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/app_state.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/core/mutation.dart';
import 'package:invoice_vault/screens/razorpay_automation_screen.dart';
import 'package:invoice_vault/services/receipt_service.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/memory_vault_database.dart';
import 'support/offline_webview_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Expense expense;
  late MemoryVaultDatabase database;
  late AppState state;
  late _PreparedReceipts receipts;
  late OfflineWebViewPlatform platform;
  WebViewPlatform? previousPlatform;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('portal_widget_test_');
    final source = await File(
      '${root.path}/invoice.jpg',
    ).writeAsBytes([1, 2, 3]);
    final date = DateTime(2026, 6, 1);
    final benefit = Benefit(
      id: 'food',
      name: 'Meal / Food',
      limitAmount: 10000,
      period: BenefitPeriod.annual,
      financialYearStart: DateTime(2026, 4, 1),
      financialYearEnd: DateTime(2027, 3, 31),
      submissionDeadline: DateTime(2027, 3, 15),
    );
    expense = Expense(
      id: 'receipt',
      merchant: 'Zepto',
      purchaseDate: date,
      totalAmount: 403,
      eligibleAmount: 403,
      benefitId: benefit.id,
      status: ExpenseStatus.ready,
      createdAt: date,
      updatedAt: date,
      attachments: [
        ReceiptAttachment(
          id: 'proof',
          expenseId: 'receipt',
          path: source.path,
          originalName: 'invoice.jpg',
          mimeType: 'image/jpeg',
          sha256: 'synthetic-proof',
          sizeBytes: 3,
        ),
      ],
    );
    receipts = _PreparedReceipts(
      await ReceiptService(
        temporaryDirectory: () async => root,
      ).prepareUploads(expense.attachments),
    );
    database = MemoryVaultDatabase(benefits: [benefit], expenses: [expense]);
    state = AppState(
      database: database,
      receiptService: receipts,
      now: () => DateTime(2026, 6, 15),
    );
    await state.initialize();
    previousPlatform = WebViewPlatform.instance;
    platform = OfflineWebViewPlatform();
    WebViewPlatform.instance = platform;
  });

  tearDown(() async {
    await receipts.batch.dispose();
    if (await root.exists()) await root.delete(recursive: true);
    state.dispose();
    if (previousPlatform != null) WebViewPlatform.instance = previousPlatform;
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RazorpayAutomationScreen(state: state, expense: expense),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.runAsync(receipts.batch.dispose);
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Future<void> makeStateStale(WidgetTester tester) async {
    database.beforeSaveExpense = (_) async {
      database.beforeRead = () async => throw StateError('Read unavailable');
    };
    await tester.runAsync(() async {
      await expectLater(
        state.saveExpense(expense.copyWith(merchant: 'Updated merchant')),
        throwsA(isA<CommittedMutationException>()),
      );
    });
    expect(state.needsRefresh, isTrue);
  }

  Future<void> confirmFill(WidgetTester tester) async {
    expect(find.text('Review before filling'), findsOneWidget);
    expect(platform.controller.scripts, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Fill Razorpay form'),
      ),
    );
    await tester.pump();
    await tester.runAsync(platform.controller.completeNextScript);
    await tester.pumpAndSettle();
    expect(platform.controller.scripts, hasLength(1));
    expect(find.text('Submit to Razorpay'), findsOneWidget);
  }

  testWidgets('stale records prevent the initial fill confirmation', (
    tester,
  ) async {
    await makeStateStale(tester);
    await mount(tester);

    expect(find.text('Review before filling'), findsNothing);
    expect(platform.controller.scripts, isEmpty);
    expect(find.textContaining('Refresh the app records'), findsWidgets);
    expect(state.submissions, isEmpty);
    await close(tester);
  });

  testWidgets('records becoming stale during fill review prevent execution', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('Review before filling'), findsOneWidget);
    await makeStateStale(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Fill Razorpay form'),
      ),
    );
    await tester.pumpAndSettle();

    expect(platform.controller.scripts, isEmpty);
    expect(find.textContaining('Refresh the app records'), findsWidgets);
    expect(state.submissions, isEmpty);
    await close(tester);
  });

  testWidgets('stale ready records cannot open final submit confirmation', (
    tester,
  ) async {
    await mount(tester);
    await confirmFill(tester);
    await makeStateStale(tester);
    await tester.tap(find.text('Submit to Razorpay'));
    await tester.pumpAndSettle();

    expect(find.text('Submit to Razorpay?'), findsNothing);
    expect(platform.controller.scripts, hasLength(1));
    expect(find.textContaining('Refresh the app records'), findsWidgets);
    expect(state.submissions, isEmpty);
    await close(tester);
  });

  testWidgets(
    'staleness while final confirmation is open prevents Add Request',
    (tester) async {
      await mount(tester);
      await confirmFill(tester);
      await tester.tap(find.text('Submit to Razorpay'));
      await tester.pumpAndSettle();
      expect(find.text('Submit to Razorpay?'), findsOneWidget);
      await makeStateStale(tester);
      await tester.tap(find.text('Submit now'));
      await tester.pumpAndSettle();

      expect(platform.controller.scripts, hasLength(1));
      expect(find.textContaining('Refresh the app records'), findsWidgets);
      expect(state.submissions, isEmpty);
      expect(find.text('Submission sent'), findsNothing);
      await close(tester);
    },
  );

  testWidgets('committed save with failed refresh warns without resubmitting', (
    tester,
  ) async {
    await mount(tester);
    await confirmFill(tester);
    await tester.tap(find.text('Submit to Razorpay'));
    await tester.pumpAndSettle();
    database.beforeRead = () async => throw StateError('Read unavailable');
    await tester.tap(find.text('Submit now'));
    await tester.pump();
    await tester.runAsync(platform.controller.completeNextScript);
    await tester.pumpAndSettle();

    expect(platform.controller.scripts, hasLength(2));
    expect(state.needsRefresh, isTrue);
    expect(find.text('Submission sent'), findsOneWidget);
    expect(find.textContaining('submission was saved locally'), findsOneWidget);
    expect(find.textContaining('could not be saved'), findsNothing);

    database.beforeRead = null;
    await state.refresh();
    expect(state.submissions.single.expenseIds, ['receipt']);
    expect(state.submissions.single.requestedAmount, 403);
    expect(state.expenses.single.status, ExpenseStatus.submitted);
    expect(platform.controller.scripts, hasLength(2));
    await close(tester);
  });
}

class _PreparedReceipts extends ReceiptService {
  _PreparedReceipts(this.batch);

  final PreparedUploadBatch batch;

  @override
  Future<PreparedUploadBatch> prepareUploads(
    Iterable<ReceiptAttachment> attachments,
  ) async => batch;
}

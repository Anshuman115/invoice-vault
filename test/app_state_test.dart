import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/app_state.dart';
import 'package:invoice_vault/core/expense_identity.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/core/mutation.dart';
import 'package:invoice_vault/services/receipt_service.dart';

import 'support/memory_vault_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  final benefit = Benefit(
    id: 'food',
    name: 'Meal / Food',
    limitAmount: 1000,
    period: BenefitPeriod.monthly,
    financialYearStart: DateTime(2026, 4, 1),
    financialYearEnd: DateTime(2027, 3, 31),
    submissionDeadline: DateTime(2027, 3, 15),
  );

  Expense expense({
    required String id,
    required double eligible,
    String? invoiceNumber,
    ExpenseStatus status = ExpenseStatus.ready,
    DateTime? date,
    List<ReceiptAttachment> attachments = const [],
  }) {
    final purchaseDate = date ?? DateTime(2026, 6, 1);
    return Expense(
      id: id,
      merchant: 'Zepto',
      purchaseDate: purchaseDate,
      invoiceNumber: invoiceNumber,
      totalAmount: eligible + 100,
      eligibleAmount: eligible,
      benefitId: benefit.id,
      status: status,
      duplicateFingerprint: ExpenseIdentity.fingerprintFor(
        merchant: 'Zepto',
        date: purchaseDate,
        amount: eligible + 100,
        invoiceNumber: invoiceNumber,
      ),
      createdAt: purchaseDate,
      updatedAt: purchaseDate,
      attachments: attachments,
    );
  }

  Future<AppState> stateWith(List<Expense> expenses) async {
    final state = AppState(
      database: MemoryVaultDatabase(benefits: [benefit], expenses: expenses),
      now: () => DateTime(2026, 6, 15),
    );
    addTearDown(state.dispose);
    await state.initialize();
    return state;
  }

  test('calculates submitted totals for a selected month', () async {
    final state = await stateWith([
      expense(id: 'one', eligible: 400, status: ExpenseStatus.submitted),
      expense(id: 'two', eligible: 250),
      expense(
        id: 'other-month',
        eligible: 900,
        status: ExpenseStatus.submitted,
        date: DateTime(2026, 7, 1),
      ),
    ]);

    expect(state.submittedForMonth(benefit, DateTime(2026, 6)), 400);
    expect(state.submittedForMonth(benefit, DateTime(2026, 7)), 900);
  });

  test(
    'finds exact attachment hashes and probable metadata duplicates',
    () async {
      final existing = expense(
        id: 'existing',
        eligible: 100,
        attachments: const [
          ReceiptAttachment(
            id: 'a1',
            expenseId: 'existing',
            path: '/receipt.jpg',
            originalName: 'receipt.jpg',
            mimeType: 'image/jpeg',
            sha256: 'same-hash',
            sizeBytes: 42,
          ),
        ],
      );
      final sameFile = expense(
        id: 'new',
        eligible: 200,
        attachments: const [
          ReceiptAttachment(
            id: 'a2',
            expenseId: 'new',
            path: '/copy.jpg',
            originalName: 'copy.jpg',
            mimeType: 'image/jpeg',
            sha256: 'same-hash',
            sizeBytes: 42,
          ),
        ],
      );

      final state = await stateWith([existing]);
      expect(state.findDuplicates(ExpenseIdentity.fromExpense(sameFile)), [
        existing,
      ]);
      expect(
        state.findDuplicates(ExpenseIdentity.fromExpense(existing.copyWith())),
        isEmpty,
      );
    },
  );

  test(
    'finds the same merchant invoice despite formatting or amount edits',
    () async {
      final existing = expense(
        id: 'existing',
        eligible: 100,
        invoiceNumber: 'INV-42',
      );
      final state = await stateWith([existing]);

      final candidate = expense(
        id: 'candidate',
        eligible: 350,
        invoiceNumber: 'inv 42',
      );

      expect(state.findDuplicates(ExpenseIdentity.fromExpense(candidate)), [
        existing,
      ]);
    },
  );

  test(
    'finds matching merchant date and total with different invoice text',
    () async {
      final existing = expense(
        id: 'existing',
        eligible: 100,
        invoiceNumber: 'INV-42',
      );
      final state = await stateWith([existing]);

      final candidate = expense(
        id: 'candidate',
        eligible: 100,
        invoiceNumber: 'ORDER-99',
      );

      expect(state.findDuplicates(ExpenseIdentity.fromExpense(candidate)), [
        existing,
      ]);
    },
  );

  test(
    'all submission callers share amount, selection and benefit rules',
    () async {
      final first = expense(id: 'first', eligible: 100);
      final second = expense(
        id: 'second',
        eligible: 200,
      ).copyWith(benefitId: 'fuel');
      final state = await stateWith([first, second]);
      Future<void> record(double amount, List<String> ids) =>
          state.recordSubmission(
            requestedAmount: amount,
            submittedOn: DateTime(2026, 6, 15),
            description: 'Receipts',
            expenseIds: ids,
          );
      for (final amount in [
        0.0,
        -1.0,
        1.5,
        double.nan,
        double.infinity,
        101.0,
      ]) {
        await expectLater(record(amount, ['first']), throwsFormatException);
        expect(state.submissions, isEmpty);
      }
      await expectLater(record(100, []), throwsFormatException);
      await expectLater(record(100, ['missing']), throwsFormatException);
      await expectLater(
        record(100, ['first', 'second']),
        throwsFormatException,
      );
      await record(80, ['first']);
      expect(state.submissions.single.requestedAmount, 80);
      expect(state.submissions.single.expenseIds, ['first']);
      expect(state.isExpenseLocked(state.expenseFor('first')!), isTrue);
      await expectLater(record(80, ['first']), throwsFormatException);
      await expectLater(state.saveExpense(first), throwsFormatException);
    },
  );

  test(
    'detachment retains historical amount and unlocks linked receipts',
    () async {
      final receipt = expense(
        id: 'first',
        eligible: 100,
        status: ExpenseStatus.submitted,
      );
      final submission = Submission(
        id: 'historical',
        requestedAmount: 80.25,
        submittedOn: DateTime(2025, 2, 3),
        description: 'Historical amount',
        expenseIds: [receipt.id],
      );
      final state = AppState(
        database: MemoryVaultDatabase(
          benefits: [benefit],
          expenses: [receipt],
          submissions: [submission],
        ),
        now: () => DateTime(2026, 6, 15),
      );
      addTearDown(state.dispose);
      await state.initialize();
      await state.detachSubmissionReceipts(state.submissions.single);
      expect(state.submissions.single.requestedAmount, 80.25);
      expect(state.submissions.single.submittedOn, DateTime(2025, 2, 3));
      expect(state.submissions.single.description, 'Historical amount');
      expect(state.submissions.single.expenseIds, isEmpty);
      expect(state.isExpenseLocked(state.expenseFor('first')!), isFalse);
      await state.saveExpense(
        receipt.copyWith(status: ExpenseStatus.missingProof),
      );
      expect(state.expenses.single.status, ExpenseStatus.missingProof);
    },
  );

  test(
    'duplicate portal recording identity does not change the original record',
    () async {
      final state = await stateWith([expense(id: 'first', eligible: 100)]);
      Future<void> record(double amount) => state.recordSubmission(
        id: 'one-click',
        requestedAmount: amount,
        submittedOn: DateTime(2026, 6, 15),
        description: 'Receipt',
        expenseIds: ['first'],
      );
      await record(80);
      await record(100);
      expect(state.submissions.map((item) => item.requestedAmount), [80]);
    },
  );

  test(
    'failed writes publish the error and leave loaded records unchanged',
    () async {
      final db = MemoryVaultDatabase(benefits: [benefit])
        ..beforeSaveExpense = (_) async => throw StateError('disk unavailable');
      final state = AppState(database: db, now: () => DateTime(2026, 6, 15));
      addTearDown(state.dispose);
      await state.initialize();
      var observedError = false;
      state.addListener(
        () => observedError = state.error?.contains('disk unavailable') == true,
      );
      await expectLater(
        state.saveExpense(expense(id: 'first', eligible: 100)),
        throwsStateError,
      );
      expect(state.expenses, isEmpty);
      expect(observedError, isTrue);
      db.beforeSaveExpense = null;
      await state.saveExpense(expense(id: 'first', eligible: 100));
      expect(state.error, isNull);
      expect(state.expenses.single.id, 'first');
    },
  );

  test('loaded collections cannot be changed without a mutation', () async {
    final state = await stateWith([expense(id: 'first', eligible: 100)]);
    expect(() => state.expenses.clear(), throwsUnsupportedError);
    expect(() => state.benefits.clear(), throwsUnsupportedError);
    expect(() => state.submissions.clear(), throwsUnsupportedError);
    expect(state.expenses.single.id, 'first');
  });

  test('first launch and rollover share financial-year defaults', () async {
    final db = MemoryVaultDatabase();
    var now = DateTime(2026, 3, 31, 23, 59, 59);
    final state = AppState(database: db, now: () => now);
    addTearDown(state.dispose);
    await state.initialize();
    expect(state.benefits.map((item) => item.name).toSet(), {
      'Meal / Food',
      'Fuel & Maintenance',
      'Gift Vouchers',
      'Mobile / Internet',
    });
    final meal = state.benefits.firstWhere(
      (item) => item.name == 'Meal / Food',
    );
    expect(meal.financialYearStart, DateTime(2025, 4, 1));
    expect(meal.financialYearEnd, DateTime(2026, 3, 31, 23, 59, 59));
    await state.saveBenefit(
      Benefit(
        id: meal.id,
        name: meal.name,
        limitAmount: 1250,
        period: BenefitPeriod.monthly,
        financialYearStart: meal.financialYearStart,
        financialYearEnd: meal.financialYearEnd,
        submissionDeadline: meal.submissionDeadline,
      ),
    );
    now = DateTime(2026, 4, 1);
    await state.initialize();
    final currentMeal = state.activeBenefits.firstWhere(
      (item) => item.name == 'Meal / Food',
    );
    expect(currentMeal.financialYearStart, DateTime(2026, 4, 1));
    expect(currentMeal.financialYearEnd, DateTime(2027, 3, 31, 23, 59, 59));
    expect(currentMeal.submissionDeadline, DateTime(2027, 3, 15, 23, 59, 59));
    expect(currentMeal.limitAmount, 1250);
    expect(currentMeal.period, BenefitPeriod.monthly);
    expect(
      state.benefits
          .where((item) => item.id == meal.id)
          .single
          .financialYearStart,
      DateTime(2025, 4, 1),
    );
    final count = state.benefits.length;
    await state.initialize();
    expect(state.benefits.length, count);
  });

  test(
    'committed writes report refresh failure and block stale validation until refresh',
    () async {
      final db = MemoryVaultDatabase(benefits: [benefit]);
      final state = AppState(database: db, now: () => DateTime(2026, 6, 15));
      addTearDown(state.dispose);
      await state.initialize();
      db.beforeSaveExpense = (_) async {
        db.beforeRead = () async => throw StateError('read unavailable');
      };
      await expectLater(
        state.saveExpense(expense(id: 'saved', eligible: 100)),
        throwsA(isA<CommittedMutationException>()),
      );
      expect(db.expenseRecords.single.id, 'saved');
      expect(state.needsRefresh, isTrue);
      expect(state.error, contains('Change saved'));
      await expectLater(
        state.saveExpense(expense(id: 'blocked', eligible: 100)),
        throwsStateError,
      );
      expect(db.expenseRecords.map((item) => item.id), ['saved']);
      db.beforeRead = null;
      db.beforeSaveExpense = null;
      await state.refresh();
      expect(state.needsRefresh, isFalse);
      expect(state.expenses.single.id, 'saved');
      await state.saveExpense(expense(id: 'allowed', eligible: 100));
      expect(state.expenses.map((item) => item.id).toSet(), {
        'saved',
        'allowed',
      });
    },
  );

  test(
    'rejected deletion retains receipt files; cleanup failure reports a committed deletion',
    () async {
      const attachment = ReceiptAttachment(
        id: 'proof',
        expenseId: 'one',
        path: '/synthetic/proof.pdf',
        originalName: 'proof.pdf',
        mimeType: 'application/pdf',
        sha256: 'hash',
        sizeBytes: 42,
      );
      final receipt = expense(
        id: 'one',
        eligible: 100,
        attachments: [attachment],
      );
      final db = MemoryVaultDatabase(benefits: [benefit], expenses: [receipt]);
      final files = _DeletingReceipts();
      final state = AppState(
        database: db,
        receiptService: files,
        now: () => DateTime(2026, 6, 15),
      );
      addTearDown(state.dispose);
      await state.initialize();
      db.beforeDeleteExpense = (_) async => throw StateError('delete rejected');
      await expectLater(state.deleteExpense(receipt), throwsStateError);
      expect(files.deleted, isEmpty);
      expect(state.expenses.single.id, 'one');
      db.beforeDeleteExpense = null;
      files.failure = StateError('file busy');
      await expectLater(
        state.deleteExpense(receipt),
        throwsA(isA<CommittedMutationException>()),
      );
      expect(db.expenseRecords, isEmpty);
      expect(state.expenses, isEmpty);
      expect(files.deleted, [attachment]);
      expect(state.error, contains('file busy'));
    },
  );

  test(
    'committed deletion still cleans proof when refreshing records fails',
    () async {
      const attachment = ReceiptAttachment(
        id: 'proof',
        expenseId: 'one',
        path: '/synthetic/proof.pdf',
        originalName: 'proof.pdf',
        mimeType: 'application/pdf',
        sha256: 'hash',
        sizeBytes: 42,
      );
      final receipt = expense(
        id: 'one',
        eligible: 100,
        attachments: [attachment],
      );
      final db = MemoryVaultDatabase(benefits: [benefit], expenses: [receipt]);
      final files = _DeletingReceipts();
      final state = AppState(
        database: db,
        receiptService: files,
        now: () => DateTime(2026, 6, 15),
      );
      addTearDown(state.dispose);
      await state.initialize();
      db.beforeDeleteExpense = (_) async {
        db.beforeRead = () async => throw StateError('read unavailable');
      };
      await expectLater(
        state.deleteExpense(receipt),
        throwsA(isA<CommittedMutationException>()),
      );
      expect(db.expenseRecords, isEmpty);
      expect(files.deleted, [attachment]);
      expect(state.needsRefresh, isTrue);
    },
  );

  test('record collections own their nested lists', () async {
    const attachment = ReceiptAttachment(
      id: 'proof',
      expenseId: 'one',
      path: '/synthetic/proof.pdf',
      originalName: 'proof.pdf',
      mimeType: 'application/pdf',
      sha256: 'hash',
      sizeBytes: 42,
    );
    final supplied = [attachment];
    final receipt = expense(id: 'one', eligible: 100, attachments: supplied);
    supplied.clear();
    final state = await stateWith([receipt]);
    expect(state.expenses.single.attachments, [attachment]);
    expect(
      () => state.expenses.single.attachments.clear(),
      throwsUnsupportedError,
    );
    final ids = ['one'];
    final submission = Submission(
      id: 'submission',
      requestedAmount: 100,
      submittedOn: DateTime(2026, 6, 15),
      expenseIds: ids,
    );
    ids.clear();
    expect(submission.expenseIds, ['one']);
    expect(() => submission.expenseIds.clear(), throwsUnsupportedError);
  });
}

class _DeletingReceipts extends ReceiptService {
  final List<ReceiptAttachment> deleted = [];
  Object? failure;

  @override
  Future<void> deleteAttachment(ReceiptAttachment attachment) async {
    deleted.add(attachment);
    if (failure != null) throw failure!;
  }
}

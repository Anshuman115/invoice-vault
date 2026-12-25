import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../services/backup_service.dart';
import '../services/receipt_service.dart';
import 'database.dart';
import 'expense_identity.dart';
import 'financial_year.dart';
import 'money.dart';
import 'models.dart';
import 'mutation.dart';

class AppState extends ChangeNotifier {
  AppState({
    VaultDatabase? database,
    ReceiptService? receiptService,
    FlutterSecureStorage? secureStorage,
    DateTime Function()? now,
  }) : _database = database ?? VaultDatabase(),
       receiptService = receiptService ?? ReceiptService(),
       _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _now = now ?? DateTime.now;

  final VaultDatabase _database;
  final ReceiptService receiptService;
  final FlutterSecureStorage _secureStorage;
  final DateTime Function() _now;
  late final BackupService _backupService = BackupService(
    _database,
    receiptService: receiptService,
  );
  final Uuid _uuid = const Uuid();

  bool _loading = true;
  String? _error;
  List<Benefit> _benefits = const [];
  List<Expense> _expenses = const [];
  List<Submission> _submissions = const [];
  String _themePreference = 'system';
  bool _needsRefresh = false;

  bool get loading => _loading;
  String? get error => _error;
  List<Benefit> get benefits => _benefits;
  List<Expense> get expenses => _expenses;
  List<Submission> get submissions => _submissions;
  String get themePreference => _themePreference;
  bool get needsRefresh => _needsRefresh;

  Future<void> initialize() async {
    _error = null;
    _loading = true;
    try {
      _themePreference =
          await _secureStorage.read(key: 'invoice_vault_theme') ?? 'system';
      await _reload();
      if (benefits.isEmpty) {
        await _seedBenefits();
        await _reload();
      } else {
        await _ensureCurrentFinancialYear();
        await _reload();
      }
    } catch (exception) {
      _error = exception.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() => _run(_reload);

  Future<void> setThemePreference(String value) async {
    if (!const {'system', 'light', 'dark'}.contains(value)) return;
    _themePreference = value;
    await _secureStorage.write(key: 'invoice_vault_theme', value: value);
    notifyListeners();
  }

  Future<void> _reload() async {
    final benefits = await _database.getBenefits();
    final expenses = await _database.getExpenses();
    final submissions = await _database.getSubmissions();
    _benefits = List.unmodifiable(benefits);
    _expenses = List.unmodifiable(expenses);
    _submissions = List.unmodifiable(submissions);
    _needsRefresh = false;
  }

  Future<void> _seedBenefits() async {
    final year = FinancialYear.forDate(_now());
    for (final name in [
      'Meal / Food',
      'Fuel & Maintenance',
      'Gift Vouchers',
      'Mobile / Internet',
    ]) {
      await _database.saveBenefit(
        Benefit(
          id: _uuid.v4(),
          name: name,
          limitAmount: 0,
          period: BenefitPeriod.annual,
          financialYearStart: year.start,
          financialYearEnd: year.end,
          submissionDeadline: year.submissionDeadline,
        ),
      );
    }
  }

  Future<void> _ensureCurrentFinancialYear() async {
    final now = _now();
    if (benefits.any(
      (benefit) =>
          !now.isBefore(benefit.financialYearStart) &&
          !now.isAfter(benefit.financialYearEnd),
    )) {
      return;
    }
    final latestEnd = benefits
        .map((benefit) => benefit.financialYearEnd)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    if (!latestEnd.isBefore(now)) return;
    final templates = benefits
        .where((benefit) => benefit.financialYearEnd == latestEnd)
        .toList();
    final year = FinancialYear.forDate(now);
    for (final template in templates) {
      await _database.saveBenefit(
        Benefit(
          id: _uuid.v4(),
          name: template.name,
          limitAmount: template.limitAmount,
          period: template.period,
          financialYearStart: year.start,
          financialYearEnd: year.end,
          submissionDeadline: year.submissionDeadline,
        ),
      );
    }
  }

  List<Benefit> get activeBenefits {
    final now = _now();
    final active = benefits
        .where(
          (benefit) =>
              !now.isBefore(benefit.financialYearStart) &&
              !now.isAfter(benefit.financialYearEnd),
        )
        .toList();
    return active.isEmpty ? benefits : active;
  }

  Future<void> saveBenefit(Benefit benefit) => _write(() async {
    await _database.saveBenefit(benefit);
  });

  Future<void> deleteBenefit(Benefit benefit) => _write(() async {
    if (expenses.any((expense) => expense.benefitId == benefit.id)) {
      throw StateError('This benefit is used by existing expenses');
    }
    await _database.deleteBenefit(benefit.id);
  });

  Future<void> saveExpense(Expense expense) => _write(() async {
    final existing = expenseFor(expense.id);
    if (existing != null && isExpenseLocked(existing)) {
      throw const FormatException(
        'Submitted expenses are locked. Undo the submitted mark first.',
      );
    }
    if (expense.eligibleAmount > expense.totalAmount) {
      throw const FormatException(
        'Eligible amount cannot exceed invoice total',
      );
    }
    if (expense.totalAmount < 0 || expense.eligibleAmount < 0) {
      throw const FormatException('Amounts cannot be negative');
    }
    if (!isWholeRupeeAmount(expense.eligibleAmount)) {
      throw const FormatException('Claim amount must use whole rupees');
    }
    await _database.saveExpense(expense);
  });

  Future<void> deleteExpense(Expense expense) => _run(() async {
    _requireFreshRecords();
    if (submissions.any((item) => item.expenseIds.contains(expense.id))) {
      throw const FormatException(
        'Delete the linked submission before deleting this expense.',
      );
    }
    await _database.deleteExpense(expense.id);
    await _afterCommit(() async {
      await Future.wait<void>([
        _reload(),
        for (final attachment in expense.attachments)
          receiptService.deleteAttachment(attachment),
      ]);
    });
  });

  List<Expense> findDuplicates(ExpenseIdentity candidate) =>
      expenses.where(candidate.matches).toList();

  Future<void> recordSubmission({
    String? id,
    required double requestedAmount,
    required DateTime submittedOn,
    required String description,
    required List<String> expenseIds,
  }) => _write(() async {
    if (id != null && submissions.any((item) => item.id == id)) return;
    if (expenseIds.isEmpty) {
      throw const FormatException('Select at least one expense');
    }
    if (requestedAmount <= 0 || !isWholeRupeeAmount(requestedAmount)) {
      throw const FormatException(
        'Requested amount must use positive whole rupees',
      );
    }
    final selected = <Expense>[];
    for (final expenseId in expenseIds.toSet()) {
      final expense = expenseFor(expenseId);
      if (expense == null) {
        throw const FormatException('A selected expense no longer exists');
      }
      if (isExpenseLocked(expense)) {
        throw const FormatException('A selected expense is already submitted');
      }
      selected.add(expense);
    }
    if (selected.map((item) => item.benefitId).toSet().length != 1) {
      throw const FormatException(
        'Receipts in one submission must use the same benefit.',
      );
    }
    final total = selected.fold<double>(
      0,
      (sum, item) => sum + item.eligibleAmount,
    );
    if (requestedAmount > total + 0.01) {
      throw const FormatException(
        'Submitted amount cannot exceed the selected total.',
      );
    }
    await _database.saveSubmission(
      Submission(
        id: id ?? _uuid.v4(),
        requestedAmount: requestedAmount,
        submittedOn: submittedOn,
        description: description,
        expenseIds: selected.map((item) => item.id).toList(),
      ),
    );
  });

  Future<void> detachSubmissionReceipts(Submission submission) =>
      _write(() async {
        if (submission.expenseIds.isEmpty) return;
        await _database.saveSubmission(
          Submission(
            id: submission.id,
            requestedAmount: submission.requestedAmount,
            submittedOn: submission.submittedOn,
            description: submission.description,
            expenseIds: const [],
          ),
        );
      });

  Future<void> deleteSubmission(Submission submission) => _write(() async {
    await _database.deleteSubmission(submission);
  });

  Future<File> createBackup(String password) =>
      _run(() => _backupService.createEncryptedBackup(password));

  Future<void> restoreBackup(String path, String password) => _write(() async {
    await _backupService.restoreEncryptedBackup(path, password);
  });

  Benefit? benefitFor(String id) {
    for (final benefit in benefits) {
      if (benefit.id == id) return benefit;
    }
    return null;
  }

  Expense? expenseFor(String id) {
    for (final expense in expenses) {
      if (expense.id == id) return expense;
    }
    return null;
  }

  bool isExpenseLocked(Expense expense) =>
      hasSubmissionForExpense(expense.id) ||
      expense.status == ExpenseStatus.submitted;

  bool hasSubmissionForExpense(String expenseId) =>
      submissions.any((item) => item.expenseIds.contains(expenseId));

  double submittedForMonth(Benefit benefit, DateTime month) => expenses
      .where(
        (expense) =>
            expense.benefitId == benefit.id &&
            expense.status == ExpenseStatus.submitted &&
            expense.purchaseDate.year == month.year &&
            expense.purchaseDate.month == month.month,
      )
      .fold(0, (sum, expense) => sum + expense.eligibleAmount);

  void _requireFreshRecords() {
    if (_needsRefresh) {
      throw StateError('Refresh saved records before making another change.');
    }
  }

  Future<T> _write<T>(Future<T> Function() commit) => _run(() async {
    _requireFreshRecords();
    final result = await commit();
    await _afterCommit(_reload);
    return result;
  });

  Future<void> _afterCommit(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      _needsRefresh = true;
      throw CommittedMutationException(error);
    }
  }

  Future<T> _run<T>(Future<T> Function() action) async {
    try {
      _error = null;
      return await action();
    } catch (exception) {
      _error = exception.toString();
      rethrow;
    } finally {
      notifyListeners();
    }
  }
}

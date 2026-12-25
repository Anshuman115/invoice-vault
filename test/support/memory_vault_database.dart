import 'package:invoice_vault/core/database.dart';
import 'package:invoice_vault/core/models.dart';

class MemoryVaultDatabase extends VaultDatabase {
  MemoryVaultDatabase({
    List<Benefit> benefits = const [],
    List<Expense> expenses = const [],
    List<Submission> submissions = const [],
  }) : benefitRecords = [...benefits],
       expenseRecords = [...expenses],
       submissionRecords = [...submissions];

  final List<Benefit> benefitRecords;
  final List<Expense> expenseRecords;
  final List<Submission> submissionRecords;
  Future<void> Function(Expense)? beforeSaveExpense;
  Future<void> Function()? beforeRead;
  Future<void> Function(String)? beforeDeleteExpense;

  @override
  Future<List<Benefit>> getBenefits() async {
    await beforeRead?.call();
    return [...benefitRecords];
  }

  @override
  Future<List<Expense>> getExpenses() async => [...expenseRecords];

  @override
  Future<List<Submission>> getSubmissions() async => [...submissionRecords];

  @override
  Future<void> saveBenefit(Benefit benefit) async {
    benefitRecords.removeWhere((item) => item.id == benefit.id);
    benefitRecords.add(benefit);
  }

  @override
  Future<void> deleteBenefit(String id) async {
    benefitRecords.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> saveExpense(Expense expense) async {
    await beforeSaveExpense?.call(expense);
    expenseRecords.removeWhere((item) => item.id == expense.id);
    expenseRecords.add(expense);
  }

  @override
  Future<void> deleteExpense(String id) async {
    await beforeDeleteExpense?.call(id);
    expenseRecords.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> saveSubmission(Submission submission) async {
    final previous = submissionRecords.where(
      (item) => item.id == submission.id,
    );
    final affected = {
      ...submission.expenseIds,
      ...previous.expand((item) => item.expenseIds),
    };
    submissionRecords.removeWhere((item) => item.id == submission.id);
    submissionRecords.add(submission);
    _sync(affected);
  }

  @override
  Future<void> deleteSubmission(Submission submission) async {
    final affected = {
      ...submission.expenseIds,
      ...submissionRecords
          .where((item) => item.id == submission.id)
          .expand((item) => item.expenseIds),
    };
    submissionRecords.removeWhere((item) => item.id == submission.id);
    _sync(affected);
  }

  void _sync(Set<String> affected) {
    for (var index = 0; index < expenseRecords.length; index++) {
      final expense = expenseRecords[index];
      if (!affected.contains(expense.id)) continue;
      final linked = submissionRecords.any(
        (item) => item.expenseIds.contains(expense.id),
      );
      expenseRecords[index] = expense.copyWith(
        status: linked
            ? ExpenseStatus.submitted
            : expense.attachments.isEmpty
            ? ExpenseStatus.missingProof
            : ExpenseStatus.ready,
      );
    }
  }
}

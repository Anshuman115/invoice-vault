import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/expense_identity.dart';
import 'package:invoice_vault/core/models.dart';

void main() {
  test('fingerprints retain the stored pipe-separated encoding', () {
    expect(
      ExpenseIdentity.fingerprintFor(
        merchant: '  ZEPTO  ',
        date: DateTime(2026, 6, 1, 12, 30),
        amount: 200,
        invoiceNumber: '  INV-42  ',
      ),
      '157bf547d6135f21bd85859a778f7d1925dae82259a566fc42cc256dba26b542',
    );
  });

  test('historical fingerprints still match when other metadata differs', () {
    final candidate = ExpenseIdentity(
      id: 'new',
      merchant: 'New merchant',
      purchaseDate: DateTime(2026, 6, 1),
      totalAmount: 200,
      fingerprint: 'historical-fingerprint',
    );
    final existing = Expense(
      id: 'existing',
      merchant: 'Old merchant',
      purchaseDate: DateTime(2025, 5, 1),
      totalAmount: 100,
      eligibleAmount: 100,
      benefitId: 'food',
      status: ExpenseStatus.ready,
      createdAt: DateTime(2025, 5, 1),
      updatedAt: DateTime(2025, 5, 1),
      duplicateFingerprint: 'historical-fingerprint',
    );
    expect(candidate.matches(existing), isTrue);
    expect(
      candidate.matches(existing.copyWith(duplicateFingerprint: 'other')),
      isFalse,
    );
    expect(ExpenseIdentity.fromExpense(existing).matches(existing), isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/money.dart';

void main() {
  test('invoice paise are dropped for a whole-rupee claim', () {
    expect(claimAmountFromInvoice(403.28), 403);
    expect(editableClaimAmount(403.28), '403');
  });

  test('whole-rupee validation rejects point values', () {
    expect(isWholeRupeeAmount(403), isTrue);
    expect(isWholeRupeeAmount(403.28), isFalse);
  });

  test('historical point values remain visible exactly', () {
    expect(exactMoneyAmount(403), '403');
    expect(exactMoneyAmount(403.28), '403.28');
  });

  test('currency display does not hide historical point values', () {
    expect(formatRupees(403.28), contains('403.28'));
  });
}

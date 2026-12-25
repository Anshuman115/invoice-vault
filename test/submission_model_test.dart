import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/models.dart';

void main() {
  test('submission details round-trip through a map', () {
    final submission = Submission(
      id: 'submission',
      requestedAmount: 1250,
      submittedOn: DateTime(2026, 7, 31),
      description: 'Fuel [IV-A1B2C3D4E5]',
      expenseIds: const ['expense'],
    );

    final restored = Submission.fromMap(submission.toMap(), const ['expense']);

    expect(restored.description, 'Fuel');
    expect(restored.requestedAmount, 1250);
    expect(restored.expenseIds, ['expense']);
  });
}

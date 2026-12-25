import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/services/backup_service.dart';

void main() {
  test('encrypted backup bytes round-trip with the correct password', () async {
    final cipher = BackupCipher(iterations: 1000);
    final encrypted = await cipher.encrypt([1, 2, 3, 4, 5], 'strong-password');

    final clear = await cipher.decrypt(encrypted, 'strong-password');

    expect(clear, [1, 2, 3, 4, 5]);
    expect(encrypted, isNot(equals([1, 2, 3, 4, 5])));
  });

  test('incorrect backup password is rejected', () async {
    final cipher = BackupCipher(iterations: 1000);
    final encrypted = await cipher.encrypt([9, 8, 7], 'correct-password');

    expect(
      () => cipher.decrypt(encrypted, 'wrong-password'),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });
}

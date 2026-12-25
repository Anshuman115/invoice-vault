import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<Map<String, dynamic>> executePortalScripts({
  Map<String, Object?> fixture = const {},
  required List<Map<String, Object?>> steps,
}) async {
  final process = await Process.start(
    Platform.environment['INVOICE_VAULT_NODE'] ?? 'node',
    ['test/support/portal_document.cjs'],
  );
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.write(jsonEncode({'fixture': fixture, 'steps': steps}));
  await process.stdin.close();
  final exitCode = await process.exitCode.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      process.kill();
      throw TimeoutException('Offline portal JavaScript did not finish.');
    },
  );
  final stdout = await output;
  final stderr = await errors;
  if (exitCode != 0) {
    throw StateError('Offline portal JavaScript failed ($exitCode): $stderr');
  }
  return jsonDecode(stdout) as Map<String, dynamic>;
}

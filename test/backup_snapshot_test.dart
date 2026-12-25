import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/backup_snapshot.dart';
import 'package:invoice_vault/core/models.dart';

void main() {
  for (final version in [1, 2, 3]) {
    test('schema $version restores typed records and exports schema 3', () {
      final data = _snapshotData(version: version);
      final snapshot = BackupSnapshot.fromMap(data);

      expect(snapshot.benefits.single.name, 'Food');
      expect(snapshot.expenses.single.status, ExpenseStatus.submitted);
      expect(snapshot.attachments.single.originalName, 'invoice.pdf');
      expect(snapshot.submissions.single.expenseIds, ['expense']);
      expect(snapshot.toMap(), {...data, 'schemaVersion': 3});
    });
  }

  test(
    'backup descriptions retain legacy tracking text until display decoding',
    () {
      final snapshot = BackupSnapshot.fromMap(_snapshotData());
      final submission = snapshot.submissions.single;

      expect(submission.description, 'Food [IV-A1B2C3D4E5]');
      expect(
        Submission.fromMap(
          submission.toMap(),
          submission.expenseIds,
        ).description,
        'Food',
      );
      expect(
        BackupSnapshot.fromMap(snapshot.toMap()).submissions.single.description,
        'Food [IV-A1B2C3D4E5]',
      );
    },
  );

  for (final entry in {
    'pendingApproval': ExpenseStatus.submitted,
    'approved': ExpenseStatus.submitted,
    'submitted': ExpenseStatus.submitted,
    'missingProof': ExpenseStatus.missingProof,
    'needsReview': ExpenseStatus.needsReview,
    'rejected': ExpenseStatus.ready,
    'uploading': ExpenseStatus.ready,
    'submissionUncertain': ExpenseStatus.ready,
    'unknown-old-status': ExpenseStatus.ready,
  }.entries) {
    test('legacy expense status ${entry.key} becomes ${entry.value.name}', () {
      final snapshot = BackupSnapshot.fromMap(
        _snapshotData(version: 1, status: entry.key),
      );

      expect(snapshot.expenses.single.status, entry.value);
      expect(
        (snapshot.toMap()['expenses']! as List).single['status'],
        entry.value.name,
      );
    });
  }

  test(
    'legacy submission columns are ignored and status remains submitted',
    () {
      final data = _snapshotData(version: 2);
      final row = (data['submissions']! as List).single as Map<String, Object?>;
      row['tracking_reference'] = 'IV-A1B2C3D4E5';
      row['status'] = 'pendingApproval';
      row.remove('description');

      final restored = BackupSnapshot.fromMap(data).submissions.single;

      expect(restored.description, isEmpty);
      expect(restored.toMap()['status'], 'submitted');
      expect(restored.toMap(), isNot(contains('tracking_reference')));
    },
  );

  test('snapshot collections cannot be changed by callers', () {
    final snapshot = BackupSnapshot.fromMap(_snapshotData());

    expect(() => snapshot.benefits.clear(), throwsUnsupportedError);
    expect(() => snapshot.expenses.clear(), throwsUnsupportedError);
    expect(() => snapshot.attachments.clear(), throwsUnsupportedError);
    expect(() => snapshot.submissions.clear(), throwsUnsupportedError);
    expect(
      () => snapshot.submissions.single.expenseIds.clear(),
      throwsUnsupportedError,
    );
  });

  for (final version in <Object?>[null, 0, 4, '3']) {
    test('rejects unsupported schema version $version', () {
      expect(
        () => BackupSnapshot.fromMap({
          ..._snapshotData(),
          'schemaVersion': version,
        }),
        throwsFormatException,
      );
    });
  }

  for (final version in [1, 2, 3]) {
    for (final key in [
      'benefits',
      'expenses',
      'attachments',
      'submissions',
      'submissionExpenses',
    ]) {
      test('schema $version requires an explicit $key collection', () {
        final missing = _snapshotData(version: version)..remove(key);

        expect(() => BackupSnapshot.fromMap(missing), throwsFormatException);
        expect(
          () => BackupSnapshot.fromMap({
            ..._snapshotData(version: version),
            key: null,
          }),
          throwsFormatException,
        );
      });
    }

    test('schema $version accepts explicitly empty collections', () {
      final snapshot = BackupSnapshot.fromMap({
        'schemaVersion': version,
        'benefits': [],
        'expenses': [],
        'attachments': [],
        'submissions': [],
        'submissionExpenses': [],
      });

      expect(snapshot.benefits, isEmpty);
      expect(snapshot.expenses, isEmpty);
      expect(snapshot.attachments, isEmpty);
      expect(snapshot.submissions, isEmpty);
    });
  }

  test('rejects malformed collections and field types', () {
    for (final malformed in <Map<String, Object?>>[
      {'benefits': 'not a list'},
      {
        'expenses': [7],
      },
      {
        'attachments': [
          {'id': 7},
        ],
      },
    ]) {
      expect(
        () => BackupSnapshot.fromMap({..._snapshotData(), ...malformed}),
        throwsFormatException,
      );
    }
  });

  test('rejects expense links to a nonexistent submission', () {
    expect(
      () => BackupSnapshot.fromMap({
        ..._snapshotData(),
        'submissionExpenses': [
          {'submission_id': 'missing', 'expense_id': 'expense'},
        ],
      }),
      throwsFormatException,
    );
  });
}

Map<String, Object?> _snapshotData({
  int version = 3,
  String status = 'submitted',
}) => {
  'schemaVersion': version,
  'exportedAt': '2026-07-31T12:00:00.000',
  'benefits': [
    {
      'id': 'food',
      'name': 'Food',
      'limit_amount': 1000.0,
      'period': 'monthly',
      'fy_start': '2026-04-01T00:00:00.000',
      'fy_end': '2027-03-31T00:00:00.000',
      'deadline': '2027-03-15T00:00:00.000',
    },
  ],
  'expenses': [
    {
      'id': 'expense',
      'merchant': 'Cafe',
      'purchase_date': '2026-07-30T00:00:00.000',
      'invoice_number': 'INV-12',
      'total_amount': 500.0,
      'eligible_amount': 400.0,
      'benefit_id': 'food',
      'notes': 'Lunch',
      'status': status,
      'duplicate_fingerprint': 'fingerprint',
      'created_at': '2026-07-30T12:00:00.000',
      'updated_at': '2026-07-31T12:00:00.000',
    },
  ],
  'attachments': [
    {
      'id': 'attachment',
      'expense_id': 'expense',
      'path': '/old/device/attachment.ivf',
      'original_name': 'invoice.pdf',
      'mime_type': 'application/pdf',
      'sha256': 'stored-hash',
      'size_bytes': 5,
    },
  ],
  'submissions': [
    {
      'id': 'submission',
      'requested_amount': 400.0,
      'submitted_on': '2026-07-31T12:00:00.000',
      'description': 'Food [IV-A1B2C3D4E5]',
      'status': 'submitted',
    },
  ],
  'submissionExpenses': [
    {'submission_id': 'submission', 'expense_id': 'expense'},
  ],
};

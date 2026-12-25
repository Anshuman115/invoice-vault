import 'models.dart';

class BackupSnapshot {
  BackupSnapshot({
    required this.exportedAt,
    required Iterable<Benefit> benefits,
    required Iterable<Expense> expenses,
    required Iterable<ReceiptAttachment> attachments,
    required Iterable<Submission> submissions,
  }) : benefits = List.unmodifiable(benefits),
       expenses = List.unmodifiable(expenses),
       attachments = List.unmodifiable(attachments),
       submissions = List.unmodifiable(submissions);

  static const schemaVersion = 3;
  final DateTime? exportedAt;
  final List<Benefit> benefits;
  final List<Expense> expenses;
  final List<ReceiptAttachment> attachments;
  final List<Submission> submissions;

  factory BackupSnapshot.fromMap(Map<String, Object?> data) {
    final version = data['schemaVersion'];
    if (version != 1 && version != 2 && version != schemaVersion) {
      throw const FormatException('Unsupported backup version');
    }
    try {
      final links = _rows(data, 'submissionExpenses');
      final expenseIds = <String, List<String>>{};
      for (final link in links) {
        (expenseIds[link['submission_id']! as String] ??= []).add(
          link['expense_id']! as String,
        );
      }
      final submissions = _rows(data, 'submissions').map((row) {
        final id = row['id']! as String;
        // Backup descriptions retain stored text; display decoding removes legacy tags.
        return Submission(
          id: id,
          requestedAmount: (row['requested_amount']! as num).toDouble(),
          submittedOn: DateTime.parse(row['submitted_on']! as String),
          description: (row['description'] as String?) ?? '',
          expenseIds: List.unmodifiable(expenseIds.remove(id) ?? const []),
        );
      }).toList();
      if (expenseIds.isNotEmpty) {
        throw const FormatException('Backup contains an unknown submission');
      }
      final exportedAt = data['exportedAt'] as String?;
      return BackupSnapshot(
        exportedAt: exportedAt == null ? null : DateTime.parse(exportedAt),
        benefits: _rows(data, 'benefits').map(Benefit.fromMap),
        expenses: _rows(data, 'expenses').map(Expense.fromMap),
        attachments: _rows(data, 'attachments').map(ReceiptAttachment.fromMap),
        submissions: submissions,
      );
    } on TypeError {
      throw const FormatException('Backup data has invalid fields');
    } on ArgumentError {
      throw const FormatException('Backup data has invalid fields');
    }
  }

  Map<String, Object?> toMap() => {
    'schemaVersion': schemaVersion,
    'exportedAt': exportedAt?.toIso8601String(),
    'benefits': benefits.map((item) => item.toMap()).toList(),
    'expenses': expenses.map((item) => item.toMap()).toList(),
    'attachments': attachments.map((item) => item.toMap()).toList(),
    'submissions': submissions.map((item) => item.toMap()).toList(),
    'submissionExpenses': [
      for (final submission in submissions)
        for (final expenseId in submission.expenseIds)
          {'submission_id': submission.id, 'expense_id': expenseId},
    ],
  };

  static List<Map<String, Object?>> _rows(
    Map<String, Object?> data,
    String key,
  ) {
    final rows = data[key];
    if (rows is! List) {
      throw FormatException('Backup collection $key is missing or invalid');
    }
    return rows.map((row) => Map<String, Object?>.from(row as Map)).toList();
  }
}

enum BenefitPeriod { monthly, annual }

enum ExpenseStatus { missingProof, needsReview, ready, submitted }

extension ExpenseStatusLabel on ExpenseStatus {
  String get label => switch (this) {
    ExpenseStatus.missingProof => 'Missing proof',
    ExpenseStatus.needsReview => 'Needs review',
    ExpenseStatus.ready => 'Ready to submit',
    ExpenseStatus.submitted => 'Submitted',
  };
}

class Benefit {
  const Benefit({
    required this.id,
    required this.name,
    required this.limitAmount,
    required this.period,
    required this.financialYearStart,
    required this.financialYearEnd,
    required this.submissionDeadline,
  });

  final String id;
  final String name;
  final double limitAmount;
  final BenefitPeriod period;
  final DateTime financialYearStart;
  final DateTime financialYearEnd;
  final DateTime submissionDeadline;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'limit_amount': limitAmount,
    'period': period.name,
    'fy_start': financialYearStart.toIso8601String(),
    'fy_end': financialYearEnd.toIso8601String(),
    'deadline': submissionDeadline.toIso8601String(),
  };

  factory Benefit.fromMap(Map<String, Object?> map) => Benefit(
    id: map['id']! as String,
    name: map['name']! as String,
    limitAmount: (map['limit_amount']! as num).toDouble(),
    period: BenefitPeriod.values.byName(map['period']! as String),
    financialYearStart: DateTime.parse(map['fy_start']! as String),
    financialYearEnd: DateTime.parse(map['fy_end']! as String),
    submissionDeadline: DateTime.parse(map['deadline']! as String),
  );
}

class ReceiptAttachment {
  const ReceiptAttachment({
    required this.id,
    required this.expenseId,
    required this.path,
    required this.originalName,
    required this.mimeType,
    required this.sha256,
    required this.sizeBytes,
  });

  final String id;
  final String expenseId;
  final String path;
  final String originalName;
  final String mimeType;
  final String sha256;
  final int sizeBytes;

  Map<String, Object?> toMap() => {
    'id': id,
    'expense_id': expenseId,
    'path': path,
    'original_name': originalName,
    'mime_type': mimeType,
    'sha256': sha256,
    'size_bytes': sizeBytes,
  };

  factory ReceiptAttachment.fromMap(Map<String, Object?> map) =>
      ReceiptAttachment(
        id: map['id']! as String,
        expenseId: map['expense_id']! as String,
        path: map['path']! as String,
        originalName: map['original_name']! as String,
        mimeType: map['mime_type']! as String,
        sha256: map['sha256']! as String,
        sizeBytes: map['size_bytes']! as int,
      );
}

class Expense {
  Expense({
    required this.id,
    required this.merchant,
    required this.purchaseDate,
    required this.totalAmount,
    required this.eligibleAmount,
    required this.benefitId,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.invoiceNumber,
    this.notes = '',
    this.duplicateFingerprint = '',
    List<ReceiptAttachment> attachments = const [],
  }) : attachments = List.unmodifiable(attachments);

  final String id;
  final String merchant;
  final DateTime purchaseDate;
  final String? invoiceNumber;
  final double totalAmount;
  final double eligibleAmount;
  final String benefitId;
  final String notes;
  final ExpenseStatus status;
  final String duplicateFingerprint;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ReceiptAttachment> attachments;

  Expense copyWith({
    String? merchant,
    DateTime? purchaseDate,
    String? invoiceNumber,
    double? totalAmount,
    double? eligibleAmount,
    String? benefitId,
    String? notes,
    ExpenseStatus? status,
    String? duplicateFingerprint,
    DateTime? updatedAt,
    List<ReceiptAttachment>? attachments,
  }) => Expense(
    id: id,
    merchant: merchant ?? this.merchant,
    purchaseDate: purchaseDate ?? this.purchaseDate,
    invoiceNumber: invoiceNumber ?? this.invoiceNumber,
    totalAmount: totalAmount ?? this.totalAmount,
    eligibleAmount: eligibleAmount ?? this.eligibleAmount,
    benefitId: benefitId ?? this.benefitId,
    notes: notes ?? this.notes,
    status: status ?? this.status,
    duplicateFingerprint: duplicateFingerprint ?? this.duplicateFingerprint,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    attachments: attachments ?? this.attachments,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'merchant': merchant,
    'purchase_date': purchaseDate.toIso8601String(),
    'invoice_number': invoiceNumber,
    'total_amount': totalAmount,
    'eligible_amount': eligibleAmount,
    'benefit_id': benefitId,
    'notes': notes,
    'status': status.name,
    'duplicate_fingerprint': duplicateFingerprint,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory Expense.fromMap(
    Map<String, Object?> map, {
    List<ReceiptAttachment> attachments = const [],
  }) => Expense(
    id: map['id']! as String,
    merchant: map['merchant']! as String,
    purchaseDate: DateTime.parse(map['purchase_date']! as String),
    invoiceNumber: map['invoice_number'] as String?,
    totalAmount: (map['total_amount']! as num).toDouble(),
    eligibleAmount: (map['eligible_amount']! as num).toDouble(),
    benefitId: map['benefit_id']! as String,
    notes: (map['notes'] as String?) ?? '',
    status: _expenseStatusFromStorage(map['status']! as String),
    duplicateFingerprint: (map['duplicate_fingerprint'] as String?) ?? '',
    createdAt: DateTime.parse(map['created_at']! as String),
    updatedAt: DateTime.parse(map['updated_at']! as String),
    attachments: attachments,
  );
}

class Submission {
  Submission({
    required this.id,
    required this.requestedAmount,
    required this.submittedOn,
    required List<String> expenseIds,
    this.description = '',
  }) : expenseIds = List.unmodifiable(expenseIds);

  final String id;
  final double requestedAmount;
  final DateTime submittedOn;
  final String description;
  final List<String> expenseIds;

  Map<String, Object?> toMap() => {
    'id': id,
    'requested_amount': requestedAmount,
    'submitted_on': submittedOn.toIso8601String(),
    'description': description,
    'status': 'submitted',
  };

  factory Submission.fromMap(
    Map<String, Object?> map,
    List<String> expenseIds,
  ) => Submission(
    id: map['id']! as String,
    requestedAmount: (map['requested_amount']! as num).toDouble(),
    submittedOn: DateTime.parse(map['submitted_on']! as String),
    description: ((map['description'] as String?) ?? '')
        .replaceAll(
          RegExp(r'\s*\[?IV-[A-F0-9]{10}\]?', caseSensitive: false),
          '',
        )
        .trim(),
    expenseIds: expenseIds,
  );
}

ExpenseStatus _expenseStatusFromStorage(String value) => switch (value) {
  'missingProof' => ExpenseStatus.missingProof,
  'needsReview' => ExpenseStatus.needsReview,
  'ready' ||
  'rejected' ||
  'uploading' ||
  'submissionUncertain' => ExpenseStatus.ready,
  'pendingApproval' || 'approved' || 'submitted' => ExpenseStatus.submitted,
  _ => ExpenseStatus.ready,
};

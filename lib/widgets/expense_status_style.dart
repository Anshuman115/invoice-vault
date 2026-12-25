import 'package:flutter/material.dart';

import '../core/models.dart';

extension ExpenseStatusStyle on ExpenseStatus {
  IconData get icon => switch (this) {
    ExpenseStatus.ready => Icons.upload_file_outlined,
    ExpenseStatus.submitted => Icons.cloud_done_outlined,
    ExpenseStatus.missingProof => Icons.image_not_supported_outlined,
    ExpenseStatus.needsReview => Icons.fact_check_outlined,
  };

  Color color(ColorScheme colors) => switch (this) {
    ExpenseStatus.ready => colors.primary,
    ExpenseStatus.submitted => colors.tertiary,
    ExpenseStatus.missingProof =>
      colors.brightness == Brightness.dark
          ? const Color(0xFFFFB870)
          : const Color(0xFF8B5000),
    ExpenseStatus.needsReview => colors.error,
  };
}

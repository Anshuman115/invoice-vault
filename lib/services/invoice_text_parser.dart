import '../expenses/invoice_extraction.dart';

class InvoiceTextParser {
  const InvoiceTextParser();

  InvoiceExtractionResult parse(
    String rawText, {
    required InvoiceExtractionSource source,
    DateTime? now,
  }) {
    final lines = rawText
        .replaceAll('\u00a0', ' ')
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return InvoiceExtractionResult(
      source: source,
      purchaseDate: _findDate(lines, now ?? DateTime.now()),
      totalAmount: _findAmount(lines),
      invoiceNumber: _findInvoiceNumber(lines),
    );
  }

  ExtractedValue<double>? _findAmount(List<String> lines) {
    final candidates = <_AmountCandidate>[];
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final normalized = line.toLowerCase();
      final labelScore = _amountLabelScore(normalized);
      if (labelScore == 0 || _isExcludedAmountLine(normalized)) continue;

      final sameLine = _moneyValues(line).toList();
      final nextLine = index + 1 < lines.length
          ? _moneyValues(lines[index + 1]).toList()
          : const <double>[];
      final values = sameLine.isNotEmpty ? sameLine : nextLine;
      for (final value in values) {
        if (value <= 0 || value > 100000000) continue;
        candidates.add(
          _AmountCandidate(
            value: value,
            score: labelScore + (sameLine.isNotEmpty ? 5 : 0),
            evidence: sameLine.isNotEmpty ? line : '$line ${lines[index + 1]}',
            index: index,
          ),
        );
      }
    }

    if (candidates.isNotEmpty) {
      candidates.sort((a, b) {
        final score = b.score.compareTo(a.score);
        return score != 0 ? score : b.index.compareTo(a.index);
      });
      final best = candidates.first;
      return ExtractedValue(
        value: best.value,
        confidence: best.score >= 95 ? 0.96 : 0.86,
        evidence: best.evidence,
      );
    }

    final currencyCandidates = <_AmountCandidate>[];
    final currencyPattern = RegExp(
      r'(?:₹|\bINR\b|\bRs\.?)(?:\s*)([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    for (var index = 0; index < lines.length; index++) {
      final normalized = lines[index].toLowerCase();
      if (_isExcludedAmountLine(normalized)) continue;
      for (final match in currencyPattern.allMatches(lines[index])) {
        final value = _parseAmount(match.group(1));
        if (value != null && value > 0 && value <= 100000000) {
          currencyCandidates.add(
            _AmountCandidate(
              value: value,
              score: 40,
              evidence: lines[index],
              index: index,
            ),
          );
        }
      }
    }
    if (currencyCandidates.isEmpty) return null;
    currencyCandidates.sort((a, b) => b.value.compareTo(a.value));
    final best = currencyCandidates.first;
    return ExtractedValue(
      value: best.value,
      confidence: 0.55,
      evidence: best.evidence,
    );
  }

  int _amountLabelScore(String line) {
    if (line.contains('grand total')) return 100;
    if (line.contains('total payable') || line.contains('amount payable')) {
      return 99;
    }
    if (line.contains('invoice total')) return 98;
    if (line.contains('total amount')) return 97;
    if (line.contains('order total')) return 96;
    if (line.contains('net amount')) return 94;
    if (line.contains('amount paid')) return 92;
    if (RegExp(r'(^|\s)total\s*[:₹rs.inr]').hasMatch(line) ||
        RegExp(r'^total\b').hasMatch(line)) {
      return 80;
    }
    return 0;
  }

  bool _isExcludedAmountLine(String line) {
    return line.contains('subtotal') ||
        line.contains('sub total') ||
        line.contains('discount') ||
        line.contains('you saved') ||
        line.contains('savings') ||
        line.contains('total tax') ||
        line.contains('tax total') ||
        line.contains('cgst') ||
        line.contains('sgst') ||
        line.contains('igst') ||
        line.contains('shipping') ||
        line.contains('delivery fee') ||
        line.contains('round off');
  }

  Iterable<double> _moneyValues(String line) sync* {
    final pattern = RegExp(
      r'(?:₹|\bINR\b|\bRs\.?)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    for (final match in pattern.allMatches(line)) {
      final value = _parseAmount(match.group(1));
      if (value != null) yield value;
    }
  }

  double? _parseAmount(String? value) {
    if (value == null) return null;
    return double.tryParse(value.replaceAll(',', ''));
  }

  ExtractedValue<DateTime>? _findDate(List<String> lines, DateTime now) {
    final labelled = <_DateCandidate>[];
    final fallback = <_DateCandidate>[];
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final normalized = line.toLowerCase();
      final isDueDate =
          normalized.contains('due date') ||
          normalized.contains('delivery date') ||
          normalized.contains('ship date');
      final score = normalized.contains('invoice date')
          ? 100
          : normalized.contains('bill date')
          ? 96
          : normalized.contains('order date')
          ? 92
          : RegExp(r'(^|\s)date\s*[:\-]').hasMatch(normalized)
          ? 82
          : 0;

      var dates = _datesIn(line).toList();
      if (dates.isEmpty && score > 0 && index + 1 < lines.length) {
        final next = lines[index + 1].toLowerCase();
        final nextIsExcluded =
            next.contains('due date') ||
            next.contains('delivery date') ||
            next.contains('ship date');
        if (!nextIsExcluded) dates = _datesIn(lines[index + 1]).toList();
      }
      for (final date in dates) {
        if (!_isSensibleDate(date, now)) continue;
        final candidate = _DateCandidate(
          value: date,
          score: isDueDate ? 0 : score,
          evidence: line,
          index: index,
        );
        if (candidate.score > 0) {
          labelled.add(candidate);
        } else if (!isDueDate) {
          fallback.add(candidate);
        }
      }
    }

    final candidates = labelled.isNotEmpty ? labelled : fallback;
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final score = b.score.compareTo(a.score);
      return score != 0 ? score : a.index.compareTo(b.index);
    });
    final best = candidates.first;
    return ExtractedValue(
      value: best.value,
      confidence: best.score >= 90
          ? 0.96
          : best.score > 0
          ? 0.84
          : 0.55,
      evidence: best.evidence,
    );
  }

  Iterable<DateTime> _datesIn(String text) sync* {
    final iso = RegExp(r'\b(20\d{2})[-/.](\d{1,2})[-/.](\d{1,2})\b');
    for (final match in iso.allMatches(text)) {
      final date = _validDate(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
      if (date != null) yield date;
    }

    final numeric = RegExp(r'\b([0-3]?\d)[-/.]([01]?\d)[-/.](\d{2}|20\d{2})\b');
    for (final match in numeric.allMatches(text)) {
      var year = int.parse(match.group(3)!);
      if (year < 100) year += 2000;
      final date = _validDate(
        year,
        int.parse(match.group(2)!),
        int.parse(match.group(1)!),
      );
      if (date != null) yield date;
    }

    final dayMonthName = RegExp(
      r'\b([0-3]?\d)(?:st|nd|rd|th)?\s+([A-Za-z]{3,9})\s*,?\s*(20\d{2}|\d{2})\b',
      caseSensitive: false,
    );
    for (final match in dayMonthName.allMatches(text)) {
      var year = int.parse(match.group(3)!);
      if (year < 100) year += 2000;
      final month = _monthNumber(match.group(2)!);
      final date = month == null
          ? null
          : _validDate(year, month, int.parse(match.group(1)!));
      if (date != null) yield date;
    }

    final monthNameDay = RegExp(
      r'\b([A-Za-z]{3,9})\s+([0-3]?\d)(?:st|nd|rd|th)?\s*,?\s*(20\d{2}|\d{2})\b',
      caseSensitive: false,
    );
    for (final match in monthNameDay.allMatches(text)) {
      var year = int.parse(match.group(3)!);
      if (year < 100) year += 2000;
      final month = _monthNumber(match.group(1)!);
      final date = month == null
          ? null
          : _validDate(year, month, int.parse(match.group(2)!));
      if (date != null) yield date;
    }
  }

  int? _monthNumber(String value) {
    const names = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    return names[value.substring(0, 3).toLowerCase()];
  }

  DateTime? _validDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return date;
  }

  bool _isSensibleDate(DateTime date, DateTime now) {
    final earliest = DateTime(now.year - 5, now.month, now.day);
    final latest = now.add(const Duration(days: 31));
    return !date.isBefore(earliest) && !date.isAfter(latest);
  }

  ExtractedValue<String>? _findInvoiceNumber(List<String> lines) {
    final patterns = [
      RegExp(
        r'\binvoice\s*(?:number|no\.?|#)\s*[:#-]?\s*([A-Z0-9][A-Z0-9._/-]{2,})',
        caseSensitive: false,
      ),
      RegExp(
        r'\bbill\s*(?:number|no\.?|#)\s*[:#-]?\s*([A-Z0-9][A-Z0-9._/-]{2,})',
        caseSensitive: false,
      ),
      RegExp(
        r'\border\s*(?:number|no\.?|#|id)\s*[:#-]?\s*([A-Z0-9][A-Z0-9._/-]{2,})',
        caseSensitive: false,
      ),
    ];
    for (final line in lines) {
      for (var index = 0; index < patterns.length; index++) {
        final match = patterns[index].firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        if (value.toLowerCase() == 'date' ||
            RegExp(r'^\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}$').hasMatch(value)) {
          continue;
        }
        return ExtractedValue(
          value: value,
          confidence: index < 2 ? 0.92 : 0.78,
          evidence: line,
        );
      }
    }
    return null;
  }
}

class _AmountCandidate {
  const _AmountCandidate({
    required this.value,
    required this.score,
    required this.evidence,
    required this.index,
  });

  final double value;
  final int score;
  final String evidence;
  final int index;
}

class _DateCandidate {
  const _DateCandidate({
    required this.value,
    required this.score,
    required this.evidence,
    required this.index,
  });

  final DateTime value;
  final int score;
  final String evidence;
  final int index;
}

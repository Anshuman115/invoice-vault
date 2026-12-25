class FinancialYear {
  const FinancialYear(this.startYear);

  factory FinancialYear.forDate(DateTime date) =>
      FinancialYear(date.month >= 4 ? date.year : date.year - 1);

  final int startYear;

  DateTime get start => DateTime(startYear, 4, 1);
  DateTime get end => DateTime(startYear + 1, 3, 31, 23, 59, 59);
  DateTime get submissionDeadline => DateTime(startYear + 1, 3, 15, 23, 59, 59);

  bool contains(DateTime date) => !date.isBefore(start) && !date.isAfter(end);
}

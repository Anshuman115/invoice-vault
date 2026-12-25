import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/financial_year.dart';
import '../core/models.dart';
import '../widgets/empty_state.dart';
import '../widgets/expense_tile.dart';
import 'expense_form_screen.dart';
import 'razorpay_automation_screen.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key, required this.state});
  final AppState state;

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  String _query = '';
  String? _benefitId;
  ExpenseStatus? _status;
  DateTimeRange? _dateRange;
  int? _financialYearStart;

  @override
  Widget build(BuildContext context) {
    final filtered = widget.state.expenses.where((expense) {
      final queryMatches =
          _query.isEmpty ||
          expense.merchant.toLowerCase().contains(_query.toLowerCase()) ||
          (expense.invoiceNumber ?? '').toLowerCase().contains(
            _query.toLowerCase(),
          );
      final benefitMatches =
          _benefitId == null || expense.benefitId == _benefitId;
      final statusMatches = _status == null || expense.status == _status;
      final dateMatches =
          _dateRange == null ||
          (!expense.purchaseDate.isBefore(_dateRange!.start) &&
              !expense.purchaseDate.isAfter(
                _dateRange!.end.add(const Duration(days: 1)),
              ));
      final fyMatches =
          _financialYearStart == null ||
          FinancialYear(_financialYearStart!).contains(expense.purchaseDate);
      return queryMatches &&
          benefitMatches &&
          statusMatches &&
          dateMatches &&
          fyMatches;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Merchant or invoice number',
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            children: [
              FilterChip(
                label: Text(
                  _benefitId == null
                      ? 'All benefits'
                      : widget.state.benefitFor(_benefitId!)?.name ?? 'Benefit',
                ),
                selected: _benefitId != null,
                onSelected: (_) => _chooseBenefit(),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(
                  _financialYearStart == null
                      ? 'Any financial year'
                      : 'FY $_financialYearStart-${(_financialYearStart! + 1).toString().substring(2)}',
                ),
                selected: _financialYearStart != null,
                onSelected: (_) => _chooseFinancialYear(),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(_status?.label ?? 'All statuses'),
                selected: _status != null,
                onSelected: (_) => _chooseStatus(),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(_dateRange == null ? 'Any date' : 'Date range'),
                selected: _dateRange != null,
                onSelected: (_) => _chooseDateRange(),
              ),
              if (_benefitId != null ||
                  _status != null ||
                  _financialYearStart != null ||
                  _dateRange != null) ...[
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.clear, size: 18),
                  label: const Text('Clear'),
                  onPressed: () => setState(() {
                    _benefitId = null;
                    _status = null;
                    _financialYearStart = null;
                    _dateRange = null;
                  }),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? widget.state.expenses.isEmpty
                    ? const EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No receipts yet',
                        message:
                            'Add a receipt or share an invoice to Invoice Vault.',
                      )
                    : const EmptyState(
                        icon: Icons.search_off,
                        title: 'No matching expenses',
                        message: 'Try another search or clear a filter.',
                      )
              : RefreshIndicator(
                  onRefresh: widget.state.refresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final expense = filtered[index];
                      return ExpenseTile(
                        expense: expense,
                        benefitName: widget.state
                            .benefitFor(expense.benefitId)
                            ?.name,
                        trailing:
                            expense.status == ExpenseStatus.ready &&
                                !widget.state.needsRefresh
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (expense.attachments.isNotEmpty)
                                    IconButton(
                                      tooltip: 'Fill Razorpay form',
                                      icon: const Icon(
                                        Icons.cloud_upload_outlined,
                                      ),
                                      onPressed: () =>
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  RazorpayAutomationScreen(
                                                    state: widget.state,
                                                    expense: expense,
                                                  ),
                                            ),
                                          ),
                                    ),
                                  IconButton(
                                    tooltip: 'Mark as submitted',
                                    icon: const Icon(Icons.cloud_done_outlined),
                                    onPressed: () => _markAsSubmitted(expense),
                                  ),
                                ],
                              )
                            : null,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ExpenseFormScreen(
                              state: widget.state,
                              expense: expense,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _markAsSubmitted(Expense expense) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark as submitted?'),
        content: Text(
          '${expense.merchant}\n₹${expense.eligibleAmount.toInt()}\n\nUse this only after you submitted it yourself in Razorpay. This will only update Invoice Vault.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Mark submitted'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.state.recordSubmission(
        requestedAmount: expense.eligibleAmount,
        submittedOn: DateTime.now(),
        description: expense.merchant.trim(),
        expenseIds: [expense.id],
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _chooseBenefit() async {
    final value = await showModalBottomSheet<String?>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('All benefits'),
              onTap: () => Navigator.pop(context, ''),
            ),
            ...widget.state.benefits.map(
              (benefit) => ListTile(
                title: Text(benefit.name),
                onTap: () => Navigator.pop(context, benefit.id),
              ),
            ),
          ],
        ),
      ),
    );
    if (value != null) {
      setState(() => _benefitId = value.isEmpty ? null : value);
    }
  }

  Future<void> _chooseStatus() async {
    final value = await showModalBottomSheet<String?>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('All statuses'),
              onTap: () => Navigator.pop(context, ''),
            ),
            ...ExpenseStatus.values.map(
              (status) => ListTile(
                title: Text(status.label),
                onTap: () => Navigator.pop(context, status.name),
              ),
            ),
          ],
        ),
      ),
    );
    if (value != null) {
      setState(
        () =>
            _status = value.isEmpty ? null : ExpenseStatus.values.byName(value),
      );
    }
  }

  Future<void> _chooseDateRange() async {
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 366)),
      initialDateRange: _dateRange,
    );
    if (value != null) setState(() => _dateRange = value);
  }

  Future<void> _chooseFinancialYear() async {
    final years =
        widget.state.benefits
            .map((benefit) => benefit.financialYearStart.year)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final value = await showModalBottomSheet<int?>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('Any financial year'),
              onTap: () => Navigator.pop(context, 0),
            ),
            ...years.map(
              (year) => ListTile(
                title: Text('FY $year-${(year + 1).toString().substring(2)}'),
                onTap: () => Navigator.pop(context, year),
              ),
            ),
          ],
        ),
      ),
    );
    if (value != null) {
      setState(() => _financialYearStart = value == 0 ? null : value);
    }
  }
}

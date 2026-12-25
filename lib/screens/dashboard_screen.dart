import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/app_state.dart';
import '../core/money.dart';
import '../core/models.dart';
import '../widgets/expense_status_style.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.state});

  final AppState state;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final submittedThisMonth = state.expenses.where(
      (expense) =>
          expense.status == ExpenseStatus.submitted &&
          expense.purchaseDate.year == _month.year &&
          expense.purchaseDate.month == _month.month,
    );
    final submittedTotal = submittedThisMonth.fold<double>(
      0,
      (sum, expense) => sum + expense.eligibleAmount,
    );
    final statusCounts = {
      for (final status in ExpenseStatus.values)
        status: state.expenses
            .where((expense) => expense.status == status)
            .length,
    };

    return RefreshIndicator(
      onRefresh: state.refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          _MonthHero(
            month: _month,
            submittedTotal: submittedTotal,
            submittedCount: submittedThisMonth.length,
            onPrevious: () => setState(
              () => _month = DateTime(_month.year, _month.month - 1),
            ),
            onNext: _isCurrentMonth
                ? null
                : () => setState(
                    () => _month = DateTime(_month.year, _month.month + 1),
                  ),
          ),
          const SizedBox(height: 22),
          Text(
            'Monthly progress',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          if (state.activeBenefits.every((benefit) => benefit.limitAmount <= 0))
            const _SetLimitsCard(),
          if (state.activeBenefits.isNotEmpty)
            Card(
              child: Column(
                children: [
                  for (final (index, benefit)
                      in state.activeBenefits.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    _BenefitMonthRow(
                      benefit: benefit,
                      submitted: state.submittedForMonth(benefit, _month),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 22),
          Text('Receipt status', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            childAspectRatio: 1.75,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              _StatusCard(
                status: ExpenseStatus.ready,
                label: 'Ready',
                count: statusCounts[ExpenseStatus.ready]!,
              ),
              _StatusCard(
                status: ExpenseStatus.submitted,
                label: 'Submitted',
                count: statusCounts[ExpenseStatus.submitted]!,
              ),
              _StatusCard(
                status: ExpenseStatus.missingProof,
                label: 'Missing proof',
                count: statusCounts[ExpenseStatus.missingProof]!,
              ),
              _StatusCard(
                status: ExpenseStatus.needsReview,
                label: 'Needs review',
                count: statusCounts[ExpenseStatus.needsReview]!,
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }
}

class _MonthHero extends StatelessWidget {
  const _MonthHero({
    required this.month,
    required this.submittedTotal,
    required this.submittedCount,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final double submittedTotal;
  final int submittedCount;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: onPrevious,
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Previous month',
                ),
                Expanded(
                  child: Text(
                    DateFormat('MMMM yyyy').format(month),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: onNext,
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Next month',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Submitted', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              formatRupees(submittedTotal),
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: colors.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Text('$submittedCount receipt${submittedCount == 1 ? '' : 's'}'),
          ],
        ),
      ),
    );
  }
}

class _BenefitMonthRow extends StatelessWidget {
  const _BenefitMonthRow({required this.benefit, required this.submitted});

  final Benefit benefit;
  final double submitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final limit = benefit.limitAmount;
    final period = benefit.period == BenefitPeriod.monthly
        ? 'monthly limit'
        : 'annual limit';
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(benefit.name, style: theme.textTheme.titleMedium),
              ),
              Text(
                limit <= 0
                    ? formatRupees(submitted)
                    : '${formatRupees(submitted)} / ${formatRupees(limit)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (limit > 0) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: (submitted / limit).clamp(0.0, 1.0),
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
            ),
            const SizedBox(height: 6),
            Text(
              '${formatRupees((limit - submitted).clamp(0, double.infinity))} left • $period',
              style: detail,
            ),
          ] else ...[
            const SizedBox(height: 2),
            Text('Submitted • no limit set', style: detail),
          ],
        ],
      ),
    );
  }
}

class _SetLimitsCard extends StatelessWidget {
  const _SetLimitsCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        color: colors.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.tune, color: colors.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Set benefit limits in Settings to see progress.',
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.label,
    required this.count,
  });

  final ExpenseStatus status;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = status.color(theme.colorScheme);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.14),
              child: Icon(status.icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$count', style: theme.textTheme.headlineSmall),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

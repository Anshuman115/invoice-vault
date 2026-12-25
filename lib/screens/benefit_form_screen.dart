import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../core/app_state.dart';
import '../core/financial_year.dart';
import '../core/models.dart';

class BenefitFormScreen extends StatefulWidget {
  const BenefitFormScreen({super.key, required this.state, this.benefit});
  final AppState state;
  final Benefit? benefit;

  @override
  State<BenefitFormScreen> createState() => _BenefitFormScreenState();
}

class _BenefitFormScreenState extends State<BenefitFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _limit = TextEditingController();
  late BenefitPeriod _period;
  late DateTime _fyStart;
  late DateTime _fyEnd;
  late DateTime _deadline;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final year = FinancialYear.forDate(DateTime.now());
    _name.text = widget.benefit?.name ?? '';
    _limit.text = widget.benefit == null
        ? ''
        : widget.benefit!.limitAmount.toStringAsFixed(0);
    _period = widget.benefit?.period ?? BenefitPeriod.annual;
    _fyStart = widget.benefit?.financialYearStart ?? year.start;
    _fyEnd = widget.benefit?.financialYearEnd ?? DateUtils.dateOnly(year.end);
    _deadline =
        widget.benefit?.submissionDeadline ??
        DateUtils.dateOnly(year.submissionDeadline);
  }

  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.benefit == null ? 'Add benefit' : 'Edit benefit'),
        actions: [
          if (widget.benefit != null)
            IconButton(
              tooltip: 'Delete benefit',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : _delete,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text('Benefit', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Benefit name'),
              textCapitalization: TextCapitalization.words,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Name is required'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _limit,
              decoration: const InputDecoration(
                labelText: 'Limit',
                prefixText: '₹ ',
                helperText: 'Enter 0 if there is no limit.',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (value) {
                final amount = double.tryParse(value ?? '');
                return amount == null || amount < 0
                    ? 'Enter a valid limit'
                    : null;
              },
            ),
            const SizedBox(height: 16),
            Text(
              'Limit applies',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<BenefitPeriod>(
              segments: const [
                ButtonSegment(
                  value: BenefitPeriod.annual,
                  label: Text('Annual'),
                ),
                ButtonSegment(
                  value: BenefitPeriod.monthly,
                  label: Text('Monthly'),
                ),
              ],
              selected: {_period},
              onSelectionChanged: (value) =>
                  setState(() => _period = value.first),
            ),
            const SizedBox(height: 24),
            Text(
              'Financial year',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            _dateField(
              'Financial year starts',
              _fyStart,
              (date) => _fyStart = date,
            ),
            _dateField('Financial year ends', _fyEnd, (date) => _fyEnd = date),
            _dateField(
              'Submission deadline',
              _deadline,
              (date) => _deadline = date,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save benefit'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dateField(
    String label,
    DateTime value,
    ValueChanged<DateTime> setter,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final selected = await showDatePicker(
          context: context,
          firstDate: DateTime(2020),
          lastDate: DateTime(2040),
          initialDate: value,
        );
        if (selected != null) setState(() => setter(selected));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        child: Text(DateFormat('d MMM yyyy').format(value)),
      ),
    ),
  );

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_fyEnd.isAfter(_fyStart)) {
      _error('Financial year end must be after its start.');
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.state.saveBenefit(
        Benefit(
          id: widget.benefit?.id ?? const Uuid().v4(),
          name: _name.text.trim(),
          limitAmount: double.parse(_limit.text),
          period: _period,
          financialYearStart: _fyStart,
          financialYearEnd: _fyEnd,
          submissionDeadline: _deadline,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _error(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete benefit?'),
        content: const Text('Benefits used by expenses cannot be deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.state.deleteBenefit(widget.benefit!);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _error(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  void _error(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));
}

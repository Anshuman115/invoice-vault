import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_state.dart';
import '../core/money.dart';
import '../core/models.dart';
import '../services/receipt_service.dart';
import '../widgets/empty_state.dart';
import '../widgets/expense_status_style.dart';

class SubmissionsScreen extends StatelessWidget {
  const SubmissionsScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                state.expenses.any(
                  (expense) => expense.status == ExpenseStatus.ready,
                )
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SubmissionFormScreen(state: state),
                    ),
                  )
                : null,
            icon: const Icon(Icons.cloud_done_outlined),
            label: const Text('Mark receipts as submitted'),
          ),
        ),
      ),
      Expanded(
        child: state.submissions.isEmpty
            ? const EmptyState(
                icon: Icons.cloud_done_outlined,
                title: 'Nothing submitted yet',
                message: 'Submit a receipt to Razorpay, then mark it here.',
              )
            : RefreshIndicator(
                onRefresh: state.refresh,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  itemCount: state.submissions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final submission = state.submissions[index];
                    return Card(
                      child: ListTile(
                        onTap: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          showDragHandle: true,
                          builder: (_) => SubmissionDetailsSheet(
                            state: state,
                            submission: submission,
                          ),
                        ),
                        leading: CircleAvatar(
                          backgroundColor: ExpenseStatus.submitted
                              .color(Theme.of(context).colorScheme)
                              .withValues(alpha: 0.14),
                          child: Icon(
                            ExpenseStatus.submitted.icon,
                            color: ExpenseStatus.submitted.color(
                              Theme.of(context).colorScheme,
                            ),
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                submission.description.isEmpty
                                    ? 'Razorpay submission'
                                    : submission.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              formatRupees(submission.requestedAmount),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          '${DateFormat('d MMM yyyy').format(submission.submittedOn)} • ${submission.expenseIds.length} receipt${submission.expenseIds.length == 1 ? '' : 's'}',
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

class SubmissionFormScreen extends StatefulWidget {
  const SubmissionFormScreen({super.key, required this.state});

  final AppState state;

  @override
  State<SubmissionFormScreen> createState() => _SubmissionFormScreenState();
}

class _SubmissionFormScreenState extends State<SubmissionFormScreen> {
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final Set<String> _selected = {};
  DateTime _submittedOn = DateTime.now();
  bool _saving = false;

  List<Expense> get _available => widget.state.expenses
      .where((expense) => expense.status == ExpenseStatus.ready)
      .toList();

  double get _selectedTotal => _available
      .where((expense) => _selected.contains(expense.id))
      .fold(0, (sum, expense) => sum + expense.eligibleAmount);

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Mark submitted')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Card(
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline,
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Use this after you submit in Razorpay. It only updates Invoice Vault.',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('Choose receipts', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, expense) in _available.indexed) ...[
                if (index > 0) const Divider(height: 1),
                CheckboxListTile(
                  value: _selected.contains(expense.id),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(expense.id);
                      if (_description.text.trim().isEmpty) {
                        _description.text = expense.merchant;
                      }
                    } else {
                      _selected.remove(expense.id);
                    }
                    _amount.text = _selectedTotal.floor().toString();
                  }),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(expense.merchant),
                  subtitle: Text(
                    '${DateFormat('d MMM yyyy').format(expense.purchaseDate)} • ${widget.state.benefitFor(expense.benefitId)?.name ?? ''}',
                  ),
                  secondary: Text(
                    formatRupees(expense.eligibleAmount),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _description,
          decoration: const InputDecoration(labelText: 'Description'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amount,
          decoration: const InputDecoration(
            labelText: 'Submitted amount (whole rupees)',
            prefixText: '₹ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: false),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: 12),
        InkWell(
          onTap: _chooseDate,
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Submitted on',
              suffixIcon: Icon(Icons.calendar_today_outlined),
            ),
            child: Text(DateFormat('d MMM yyyy').format(_submittedOn)),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.cloud_done_outlined),
          label: const Text('Mark submitted'),
        ),
      ],
    ),
  );

  Future<void> _chooseDate() async {
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
      initialDate: _submittedOn,
    );
    if (value != null) setState(() => _submittedOn = value);
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text);
    if (amount == null) {
      _error('Enter a valid amount.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.state.recordSubmission(
        requestedAmount: amount,
        submittedOn: _submittedOn,
        description: _description.text.trim(),
        expenseIds: _selected.toList(),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _error(error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _error(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));
}

class SubmissionDetailsSheet extends StatefulWidget {
  const SubmissionDetailsSheet({
    super.key,
    required this.state,
    required this.submission,
  });

  final AppState state;
  final Submission submission;

  @override
  State<SubmissionDetailsSheet> createState() => _SubmissionDetailsSheetState();
}

class _SubmissionDetailsSheetState extends State<SubmissionDetailsSheet> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final expenses = widget.submission.expenseIds
        .map(widget.state.expenseFor)
        .whereType<Expense>()
        .toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.cloud_done_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.submission.description.isEmpty
                          ? 'Razorpay submission'
                          : widget.submission.description,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _Fact(
                      label: 'Submitted on',
                      value: DateFormat(
                        'd MMM yyyy',
                      ).format(widget.submission.submittedOn),
                    ),
                  ),
                  Expanded(
                    child: _Fact(
                      label: 'Amount',
                      value: formatRupees(widget.submission.requestedAmount),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                'Linked receipts',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ...expenses.map(
                (expense) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text(expense.merchant),
                  subtitle: Text(
                    DateFormat('d MMM yyyy').format(expense.purchaseDate),
                  ),
                  trailing: Text(
                    formatRupees(expense.eligibleAmount),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (expenses.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => _shareReceipts(expenses),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share receipt proofs'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _detachReceipts,
                    icon: const Icon(Icons.link_off),
                    label: const Text('Undo submitted mark'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareReceipts(List<Expense> expenses) async {
    setState(() => _busy = true);
    PreparedUploadBatch? prepared;
    try {
      prepared = await widget.state.receiptService.prepareUploads(
        expenses.expand((expense) => expense.attachments),
      );
      if (!mounted) return;
      final files = prepared.files.map((file) => XFile(file.path)).toList();
      if (files.isEmpty) throw const FormatException('No proofs attached');
      await SharePlus.instance.share(
        ShareParams(files: files, text: widget.submission.description),
      );
    } catch (error) {
      if (mounted) _error(error.toString());
    } finally {
      await prepared?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _detachReceipts() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Undo submitted mark?'),
        content: const Text(
          'The receipts will return to Ready. This does not change Razorpay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.state.detachSubmissionReceipts(widget.submission);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _error(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

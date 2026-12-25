import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../core/app_state.dart';
import '../core/expense_identity.dart';
import '../core/money.dart';
import '../core/models.dart';
import '../expenses/expense_draft.dart';
import '../services/receipt_service.dart';
import '../widgets/expense_status_style.dart';
import 'razorpay_automation_screen.dart';

class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({
    super.key,
    required this.state,
    this.expense,
    this.initialPaths = const [],
  });

  final AppState state;
  final Expense? expense;
  final List<String> initialPaths;

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _merchant = TextEditingController();
  final _invoiceNumber = TextEditingController();
  final _total = TextEditingController();
  final _eligible = TextEditingController();
  late final ExpenseDraft _draft;
  String? _benefitId;
  final Set<String> _acknowledgedDuplicateIds = {};
  bool _busy = false;
  String _busyStatus = 'Importing invoice securely...';

  bool get _locked =>
      widget.expense != null && widget.state.isExpenseLocked(widget.expense!);

  bool get _hasSubmission =>
      widget.expense != null &&
      widget.state.hasSubmissionForExpense(widget.expense!.id);

  @override
  void initState() {
    super.initState();
    final expense = widget.expense;
    _draft = ExpenseDraft(
      id: expense?.id ?? const Uuid().v4(),
      purchaseDate: DateTime.now(),
      status: widget.initialPaths.isEmpty
          ? ExpenseStatus.missingProof
          : ExpenseStatus.ready,
      expense: expense,
      importReceipt: widget.state.receiptService.importAndExtract,
      deleteAttachment: widget.state.receiptService.deleteAttachment,
    );
    final activeBenefits = widget.state.activeBenefits;
    final defaultBenefit = activeBenefits.isEmpty
        ? null
        : activeBenefits.firstWhere(
            (benefit) => benefit.name.toLowerCase().contains('meal'),
            orElse: () => activeBenefits.first,
          );
    _benefitId = expense?.benefitId ?? defaultBenefit?.id;
    _merchant.text = expense?.merchant ?? '';
    _invoiceNumber.text = _draft.invoiceNumberText;
    _total.text = _draft.totalText;
    _eligible.text = _draft.eligibleText;
    _total.addListener(() => _draft.totalText = _total.text);
    _eligible.addListener(() => _draft.eligibleText = _eligible.text);
    _invoiceNumber.addListener(
      () => _draft.invoiceNumberText = _invoiceNumber.text,
    );
    if (widget.initialPaths.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _importPaths(widget.initialPaths),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_draft.dispose());
    _merchant.dispose();
    _invoiceNumber.dispose();
    _total.dispose();
    _eligible.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.expense == null ? 'Add expense' : 'Edit expense'),
        actions: [
          if (widget.expense != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete',
              onPressed: _busy || _locked || _hasSubmission
                  ? null
                  : _deleteExpense,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (widget.expense != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: _StatusPill(status: widget.expense!.status),
              ),
              const SizedBox(height: 12),
            ],
            if (_locked) ...[
              Card(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const ListTile(
                  leading: Icon(Icons.lock_outline),
                  title: Text('Submitted expense is locked'),
                  subtitle: Text(
                    'To correct it, open the request on the Submitted tab and tap Undo submitted mark. This does not change Razorpay.',
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text('Invoice', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            if (_draft.attachments.isEmpty)
              Card(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Padding(
                  padding: EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Icon(Icons.receipt_outlined),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'No proof yet. Add a PDF, screenshot, photo, or other receipt image.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ..._draft.attachments.map(_attachmentCard),
            if (!_locked) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _takePhoto,
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Photograph'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickFiles,
                    icon: const Icon(Icons.attach_file),
                    label: const Text('Choose image or PDF'),
                  ),
                ],
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              const SizedBox(height: 6),
              Text(_busyStatus),
            ],
            if (!_busy && _draft.extractionMessage != null) ...[
              const SizedBox(height: 12),
              Card(
                color: _draft.extractionNeedsReview
                    ? Theme.of(context).colorScheme.tertiaryContainer
                    : Theme.of(context).colorScheme.secondaryContainer,
                child: ListTile(
                  leading: Icon(
                    _draft.extractionNeedsReview
                        ? Icons.fact_check_outlined
                        : Icons.auto_awesome_outlined,
                  ),
                  title: Text(_draft.extractionMessage!),
                  subtitle: const Text(
                    'Confirm the extracted values before saving. Processing stays on this device.',
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Text(
              'Request details',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _merchant,
              enabled: !_locked,
              decoration: const InputDecoration(
                labelText: 'Name / description',
              ),
              textCapitalization: TextCapitalization.words,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Name or description is required'
                  : null,
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: _locked ? null : _chooseDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Purchase date',
                  enabled: !_locked,
                  suffixIcon: const Icon(Icons.calendar_today_outlined),
                ),
                child: Text(
                  DateFormat('d MMM yyyy').format(_draft.purchaseDate),
                  style: _locked
                      ? TextStyle(
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withValues(alpha: 0.38),
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _benefitId,
              disabledHint: Text(
                widget.state.benefitFor(_benefitId ?? '')?.name ?? '',
              ),
              decoration: const InputDecoration(labelText: 'FBP benefit'),
              items: widget.state.activeBenefits
                  .map(
                    (benefit) => DropdownMenuItem(
                      value: benefit.id,
                      child: Text(benefit.name),
                    ),
                  )
                  .toList(),
              onChanged: _locked
                  ? null
                  : (value) => setState(() => _benefitId = value),
              validator: (value) => value == null ? 'Choose a benefit' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _total,
              enabled: !_locked,
              decoration: const InputDecoration(
                labelText: 'Invoice total',
                prefixText: '₹ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _amountValidator,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _eligible,
              enabled: !_locked,
              decoration: const InputDecoration(
                labelText: 'Amount to claim (whole rupees)',
                prefixText: '₹ ',
                helperText:
                    'The invoice may contain paise. The Razorpay claim uses whole rupees and never rounds up.',
                helperMaxLines: 3,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: false,
              ),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              validator: _eligibleAmountValidator,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _invoiceNumber,
              enabled: !_locked,
              decoration: const InputDecoration(
                labelText: 'Invoice number (optional)',
              ),
            ),
            if (!_locked) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _busy ? null : () => _save(),
                icon: const Icon(Icons.save_outlined),
                label: Text(
                  widget.expense == null ? 'Save expense' : 'Save changes',
                ),
              ),
            ],
            if (_draft.attachments.isNotEmpty &&
                !_locked &&
                _draft.status != ExpenseStatus.submitted) ...[
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _save(uploadAfter: true),
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('Save and fill Razorpay form'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _attachmentCard(ReceiptAttachment attachment) {
    final isImage = attachment.mimeType.startsWith('image/');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            if (isImage)
              FutureBuilder<Uint8List>(
                future: widget.state.receiptService.readDecryptedBytes(
                  attachment,
                ),
                builder: (context, snapshot) {
                  if (snapshot.hasData) {
                    return Image.memory(
                      snapshot.data!,
                      height: 150,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      errorBuilder: (_, __, ___) => const SizedBox(
                        height: 80,
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    );
                  }
                  return const SizedBox(
                    height: 80,
                    child: Center(child: CircularProgressIndicator()),
                  );
                },
              ),
            ListTile(
              leading: Icon(
                isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined,
              ),
              title: Text(
                attachment.originalName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_fileSize(attachment.sizeBytes)),
              trailing: PopupMenuButton<String>(
                tooltip: 'Proof options',
                enabled: !_busy,
                onSelected: (value) {
                  if (value == 'share') _shareUploadCopy(attachment);
                  if (value == 'remove') {
                    setState(() => _draft.removeAttachment(attachment));
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'share',
                    child: Text('Prepare and share'),
                  ),
                  if (!_locked)
                    const PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _fileSize(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _takePhoto() async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
    );
    if (image != null) await _importPaths([image.path]);
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic'],
    );
    final paths = result?.paths.whereType<String>().toList() ?? [];
    if (paths.isNotEmpty) await _importPaths(paths);
  }

  Future<void> _importPaths(List<String> paths) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _busyStatus = 'Securing and reading invoice locally...';
    });
    try {
      final completed = await _draft.importPaths(paths);
      if (!completed || !mounted) return;
      setState(() {
        _total.text = _draft.totalText;
        _eligible.text = _draft.eligibleText;
        _invoiceNumber.text = _draft.invoiceNumberText;
      });
      await _warnAboutDuplicates(
        _importIdentity(),
        closeOnCancel: widget.expense == null,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _total.text = _draft.totalText;
          _eligible.text = _draft.eligibleText;
          _invoiceNumber.text = _draft.invoiceNumberText;
        });
        _showError(error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareUploadCopy(ReceiptAttachment attachment) async {
    setState(() => _busy = true);
    PreparedUploadBatch? batch;
    try {
      batch = await widget.state.receiptService.prepareUploads([attachment]);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: batch.files.map((file) => XFile(file.path)).toList(),
          text: '${_merchant.text} receipt for Razorpay',
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      await batch?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseDate() async {
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
      initialDate: _draft.purchaseDate,
    );
    if (value != null && mounted) {
      setState(() => _draft.chooseDate(value));
    }
  }

  String? _amountValidator(String? value) {
    final amount = double.tryParse(value ?? '');
    if (amount == null) return 'Enter an amount';
    if (amount <= 0) return 'Amount must be greater than zero';
    return null;
  }

  String? _eligibleAmountValidator(String? value) {
    final validation = _amountValidator(value);
    if (validation != null) return validation;
    final total = double.tryParse(_total.text);
    final eligible = double.parse(value!);
    if (!isWholeRupeeAmount(eligible)) {
      return 'Use whole rupees only';
    }
    if (total != null && eligible > total) {
      return 'Claim cannot exceed invoice total';
    }
    return null;
  }

  Future<void> _save({bool uploadAfter = false}) async {
    if (!_formKey.currentState!.validate()) return;
    final now = DateTime.now();
    final status = _draft.attachments.isEmpty
        ? ExpenseStatus.missingProof
        : _draft.status;
    final totalAmount = double.parse(_total.text);
    final eligibleAmount = double.parse(_eligible.text);
    final invoiceNumber = _invoiceNumber.text.trim();
    final expense = Expense(
      id: _draft.id,
      merchant: _merchant.text.trim(),
      purchaseDate: _draft.purchaseDate,
      invoiceNumber: invoiceNumber.isEmpty ? null : invoiceNumber,
      totalAmount: totalAmount,
      eligibleAmount: eligibleAmount,
      benefitId: _benefitId!,
      notes: widget.expense?.notes ?? '',
      status: status,
      duplicateFingerprint: ExpenseIdentity.fingerprintFor(
        merchant: _merchant.text,
        date: _draft.purchaseDate,
        amount: totalAmount,
        invoiceNumber: invoiceNumber.isEmpty ? null : invoiceNumber,
      ),
      createdAt: widget.expense?.createdAt ?? now,
      updatedAt: now,
      attachments: List.of(_draft.attachments),
    );
    if (!await _warnAboutDuplicates(ExpenseIdentity.fromExpense(expense))) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await _draft.persist(() => widget.state.saveExpense(expense));
      if (!mounted) return;
      if (uploadAfter) {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) =>
                RazorpayAutomationScreen(state: widget.state, expense: expense),
          ),
        );
      } else {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ExpenseIdentity _importIdentity() {
    final invoiceNumber = _draft.invoiceNumberText.trim();
    return ExpenseIdentity(
      id: _draft.id,
      merchant: _merchant.text.trim(),
      purchaseDate: _draft.purchaseDate,
      invoiceNumber: invoiceNumber.isEmpty ? null : invoiceNumber,
      totalAmount: double.tryParse(_draft.totalText) ?? 0,
      attachmentHashes: _draft.attachments.map((item) => item.sha256),
    );
  }

  Future<bool> _warnAboutDuplicates(
    ExpenseIdentity candidate, {
    bool closeOnCancel = false,
  }) async {
    final duplicates = widget.state
        .findDuplicates(candidate)
        .where((item) => !_acknowledgedDuplicateIds.contains(item.id))
        .toList();
    if (duplicates.isEmpty || !mounted) return true;
    final duplicate = duplicates.first;
    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Possible duplicate invoice'),
        content: Text(
          'This may already be saved as ${duplicate.merchant} from ${DateFormat('d MMM yyyy').format(duplicate.purchaseDate)} for ₹${duplicate.totalAmount.toStringAsFixed(2)}.\n\nDo you still want to add it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add anyway'),
          ),
        ],
      ),
    );
    if (proceed == true) {
      _acknowledgedDuplicateIds.addAll(duplicates.map((item) => item.id));
      return true;
    }
    if (closeOnCancel && mounted) Navigator.pop(context);
    return false;
  }

  Future<void> _deleteExpense() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete expense?'),
        content: const Text(
          'The local record and its stored receipt files will be permanently removed.',
        ),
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
      await widget.state.deleteExpense(widget.expense!);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final ExpenseStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = status.color(theme.colorScheme);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(status.icon, size: 18, color: color),
            const SizedBox(width: 6),
            Text(
              status.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../core/money.dart';
import 'benefit_form_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      children: [
        Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'system',
                  icon: Icon(Icons.brightness_auto_outlined),
                  label: Text('System'),
                ),
                ButtonSegment(
                  value: 'light',
                  icon: Icon(Icons.light_mode_outlined),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: 'dark',
                  icon: Icon(Icons.dark_mode_outlined),
                  label: Text('Dark'),
                ),
              ],
              selected: {widget.state.themePreference},
              onSelectionChanged: (value) =>
                  widget.state.setThemePreference(value.single),
            ),
          ),
        ),
        const SizedBox(height: 28),
        Text(
          'Benefits and limits',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final benefit in widget.state.benefits) ...[
                ListTile(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => BenefitFormScreen(
                        state: widget.state,
                        benefit: benefit,
                      ),
                    ),
                  ),
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(benefit.name),
                  subtitle: Text(
                    '${benefit.limitAmount == 0 ? 'Limit not set' : '${formatRupees(benefit.limitAmount)} ${benefit.period == BenefitPeriod.monthly ? 'per month' : 'per year'}'}\nFY ${DateFormat('d MMM yyyy').format(benefit.financialYearStart)} to ${DateFormat('d MMM yyyy').format(benefit.financialYearEnd)}',
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                ),
                const Divider(height: 1),
              ],
              ListTile(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => BenefitFormScreen(state: widget.state),
                  ),
                ),
                leading: Icon(
                  Icons.add,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(
                  'Add benefit',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Text('Encrypted backup', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                enabled: !_busy,
                onTap: _exportBackup,
                leading: const Icon(Icons.enhanced_encryption_outlined),
                title: const Text('Export encrypted backup'),
                subtitle: const Text('Includes all records and receipt files'),
              ),
              const Divider(height: 1),
              ListTile(
                enabled: !_busy,
                onTap: _restoreBackup,
                leading: const Icon(Icons.restore),
                title: const Text('Restore encrypted backup'),
                subtitle: const Text(
                  'Replaces the data currently on this device',
                ),
              ),
            ],
          ),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        const SizedBox(height: 28),
        Text('Privacy', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Invoice Vault has no backend. Records and new receipt files are encrypted in app-private storage. Reading, sharing or uploading a receipt makes a temporary unencrypted copy, which the app deletes afterwards. Razorpay login stays inside the local form window and the app never stores your password.',
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _exportBackup() async {
    final password = await _passwordDialog(
      confirm: true,
      title: 'Protect backup',
    );
    if (password == null) return;
    setState(() => _busy = true);
    try {
      final backup = await widget.state.createBackup(password);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(backup.path, mimeType: 'application/octet-stream')],
          text: 'Invoice Vault encrypted backup',
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ivb'],
    );
    final path = result?.files.single.path;
    if (path == null || !mounted) return;
    final password = await _passwordDialog(
      confirm: false,
      title: 'Unlock backup',
    );
    if (password == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace local data?'),
        content: const Text(
          'A successful restore replaces all current benefits, expenses, submissions, and receipt links. Export a current backup first if needed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.state.restoreBackup(path, password);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Backup restored successfully.')),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _passwordDialog({
    required bool confirm,
    required String title,
  }) async {
    final first = TextEditingController();
    final second = TextEditingController();
    String? validation;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: first,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                if (confirm) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: second,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Confirm password',
                    ),
                  ),
                ],
                if (validation != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    validation!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (first.text.length < 8) {
                    setDialogState(
                      () => validation = 'Use at least 8 characters.',
                    );
                  } else if (confirm && first.text != second.text) {
                    setDialogState(
                      () => validation = 'Passwords do not match.',
                    );
                  } else {
                    Navigator.pop(context, first.text);
                  }
                },
                child: Text(confirm ? 'Export' : 'Unlock'),
              ),
            ],
          );
        },
      ),
    );
    first.dispose();
    second.dispose();
    return value;
  }

  void _showError(Object error) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
  );
}

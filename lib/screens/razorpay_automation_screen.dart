import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/app_state.dart';
import '../core/money.dart';
import '../core/models.dart';
import '../core/mutation.dart';
import '../services/razorpay_automation.dart';
import '../services/razorpay_session.dart';
import '../services/receipt_service.dart';

class RazorpayAutomationScreen extends StatefulWidget {
  const RazorpayAutomationScreen({
    super.key,
    required this.state,
    required this.expense,
  });

  final AppState state;
  final Expense expense;

  @override
  State<RazorpayAutomationScreen> createState() =>
      _RazorpayAutomationScreenState();
}

class _RazorpayAutomationScreenState extends State<RazorpayAutomationScreen> {
  final _scriptBuilder = const RazorpayAutomationScript();
  late final WebViewController _controller;
  late final RazorpaySession _session;
  PreparedUploadBatch? _uploads;
  Timer? _poller;
  double _progress = 0;

  RazorpayAutomationPayload get _payload => _session.payload;

  @override
  void initState() {
    super.initState();
    final benefit = widget.state.benefitFor(widget.expense.benefitId)!;
    _session = RazorpaySession(
      id: const Uuid().v4(),
      payload: RazorpayAutomationPayload(
        benefit: _scriptBuilder.portalBenefitName(benefit),
        amount: widget.expense.eligibleAmount,
        description: widget.expense.merchant.trim(),
      ),
    );
    _controller = WebViewController.fromPlatformCreationParams(
      const PlatformWebViewControllerCreationParams(),
    );
    unawaited(_configureController());
    unawaited(_prepareFiles());
  }

  @override
  void dispose() {
    _poller?.cancel();
    final uploads = _uploads;
    _uploads = null;
    if (uploads != null) unawaited(uploads.dispose());
    super.dispose();
  }

  Future<void> _configureController() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.addJavaScriptChannel(
        RazorpayPortalEvent.channelName,
        onMessageReceived: _handlePortalMessage,
      );
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress / 100);
          },
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _progress = 0;
              _session.pageStarted();
            });
          },
          onPageFinished: (_) {
            if (mounted && _session.isFilling) unawaited(_runAutomation());
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            final host = uri?.host.toLowerCase() ?? '';
            return host == 'payroll.razorpay.com' ||
                    host.endsWith('.razorpay.com')
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _session.pageFailed(
                  'Could not load Razorpay: ${error.description}',
                );
              });
              if (!_session.isFilling) _poller?.cancel();
            }
          },
        ),
      );
      if (_controller.platform is AndroidWebViewController) {
        final android = _controller.platform as AndroidWebViewController;
        await android.setOnShowFileSelector((_) async {
          final uploads = _uploads;
          if (!mounted ||
              widget.state.needsRefresh ||
              !_session.isFilling ||
              uploads == null) {
            return const [];
          }
          return uploads.files
              .map((file) => Uri.file(file.path).toString())
              .toList();
        });
      }
      if (mounted) {
        await _controller.loadRequest(
          Uri.parse('https://payroll.razorpay.com/'),
        );
      }
    } catch (error) {
      if (mounted) _stopWithError('Could not load Razorpay: $error');
    }
  }

  Future<void> _prepareFiles() async {
    try {
      final uploads = await widget.state.receiptService.prepareUploads(
        widget.expense.attachments,
      );
      if (!mounted) {
        await uploads.dispose();
        return;
      }
      setState(() {
        _uploads = uploads;
        _session.prepared();
      });
      if (_session.phase == RazorpaySessionPhase.idle) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_confirmAndStart());
        });
      }
    } catch (error) {
      if (mounted) _stopWithError(error.toString());
    }
  }

  Future<void> _startAutomation() async {
    _poller?.cancel();
    _poller = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_session.isFilling) unawaited(_runAutomation());
    });
    await _runAutomation();
  }

  Future<void> _confirmAndStart() async {
    if (!_session.canReview || !_ensureFreshState()) return;
    if (_uploads == null || _uploads!.files.isEmpty) {
      _showError('Attach an invoice before filling the form.');
      return;
    }
    final amount = _payload.amount;
    if (amount <= 0 || !isWholeRupeeAmount(amount)) {
      _showError(
        'Edit this expense and use a positive whole-rupee claim amount first.',
      );
      return;
    }
    if (!_session.beginFillConfirmation()) return;
    setState(() {});
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review before filling'),
        content: Text(
          '${widget.expense.merchant}\n${_payload.benefit}\nClaim amount: ₹${amount.toInt()}\n\nInvoice Vault will fill the form and attach proof. It will submit only after you tap Submit to Razorpay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Fill Razorpay form'),
          ),
        ],
      ),
    );
    if (!mounted || !_ensureFreshState()) return;
    var started = false;
    setState(() {
      started = _session.finishFillConfirmation(confirmed: confirmed == true);
    });
    if (started) await _startAutomation();
  }

  Future<void> _runAutomation() async {
    if (!mounted || !_session.isFilling || _progress < 1) return;
    if (!_ensureFreshState()) return;
    final operationId = _session.operationId;
    try {
      await _controller.runJavaScript(
        _scriptBuilder.buildFill(_payload, operationId: operationId),
      );
    } catch (error) {
      if (mounted) {
        _stopWithError('Automation paused: $error', operationId: operationId);
      }
    }
  }

  void _handlePortalMessage(JavaScriptMessage message) {
    if (!mounted) return;
    final event = RazorpayPortalEvent.parse(message.message);
    if (event == null || !_session.handleEvent(event)) return;
    if (!_session.isFilling) _poller?.cancel();
    setState(() {});
    if (_session.phase == RazorpaySessionPhase.recording) {
      unawaited(_markSubmitted());
    }
  }

  Future<void> _submitToRazorpay() async {
    if (!_ensureFreshState() || !_session.beginSubmitConfirmation()) return;
    setState(() {});
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Submit to Razorpay?'),
        content: Text(
          'This will press Add Request for exactly ₹${_payload.amount.toInt()}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Submit now'),
          ),
        ],
      ),
    );
    if (!mounted || !_ensureFreshState()) return;
    var submitting = false;
    setState(() {
      submitting = _session.finishSubmitConfirmation(
        confirmed: confirmed == true,
      );
    });
    if (!submitting) return;
    _poller?.cancel();
    final operationId = _session.operationId;
    try {
      await _controller.runJavaScript(
        _scriptBuilder.buildSubmit(_payload, operationId: operationId),
      );
    } catch (error) {
      if (mounted) {
        _stopWithError(error.toString(), operationId: operationId);
      }
    }
  }

  Future<void> _markSubmitted() async {
    if (_session.phase != RazorpaySessionPhase.recording) return;
    var needsRefresh = false;
    try {
      await widget.state.recordSubmission(
        id: _session.id,
        requestedAmount: _payload.amount,
        submittedOn: DateTime.now(),
        description: _payload.description,
        expenseIds: [widget.expense.id],
      );
    } on CommittedMutationException {
      needsRefresh = true;
    } catch (error) {
      if (!mounted) return;
      setState(() => _session.recordingFailed(error.toString()));
      _showError(error.toString());
      return;
    }
    if (!mounted) return;
    setState(_session.recordingSucceeded);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Submission sent'),
        content: Text(
          needsRefresh
              ? 'Add Request was triggered and the submission was saved locally, but the receipt list could not refresh. Refresh the app records before making further changes.'
              : 'Add Request was triggered and the receipt is now marked Submitted.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    if (mounted) Navigator.pop(context, true);
  }

  bool _ensureFreshState() {
    if (!widget.state.needsRefresh) return true;
    const message =
        'Refresh the app records before filling or submitting to Razorpay.';
    _stopWithError(message);
    _showError(message);
    return false;
  }

  void _stopWithError(String message, {String? operationId}) {
    _session.fail(message, operationId: operationId);
    if (!_session.isFilling) _poller?.cancel();
    setState(() {});
  }

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('Fill Razorpay form')),
      body: Column(
        children: [
          if (_progress < 1) LinearProgressIndicator(value: _progress),
          Card(
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _payload.benefit,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _payload.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '₹${exactMoneyAmount(_payload.amount)}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SessionStatus(
                    phase: _session.phase,
                    status: _session.status,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: _session.showsSubmit
                        ? FilledButton.icon(
                            onPressed: _session.canSubmit
                                ? _submitToRazorpay
                                : null,
                            icon: const Icon(Icons.send_outlined),
                            label: const Text('Submit to Razorpay'),
                          )
                        : FilledButton(
                            onPressed: _uploads == null || !_session.canReview
                                ? null
                                : _confirmAndStart,
                            child: const Text('Review and fill form'),
                          ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 16,
                        color: muted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Invoice Vault never submits automatically. Only your tap on Submit to Razorpay can press Add Request.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}

class _SessionStatus extends StatelessWidget {
  const _SessionStatus({required this.phase, required this.status});

  final RazorpaySessionPhase phase;
  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground, icon) = switch (phase) {
      RazorpaySessionPhase.failed || RazorpaySessionPhase.recordingFailed => (
        colors.errorContainer,
        colors.onErrorContainer,
        Icons.error_outline,
      ),
      RazorpaySessionPhase.ready || RazorpaySessionPhase.recorded => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
        Icons.check_circle_outline,
      ),
      RazorpaySessionPhase.preparing ||
      RazorpaySessionPhase.filling ||
      RazorpaySessionPhase.submitting ||
      RazorpaySessionPhase.recording => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
        Icons.hourglass_top,
      ),
      _ => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
        Icons.info_outline,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: foreground),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                status,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

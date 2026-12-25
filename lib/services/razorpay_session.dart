import 'razorpay_automation.dart';

enum RazorpaySessionPhase {
  preparing,
  idle,
  confirmingFill,
  filling,
  ready,
  confirmingSubmit,
  submitting,
  recording,
  recordingFailed,
  recorded,
  failed,
}

class RazorpaySession {
  RazorpaySession({required this.payload, required this.id});

  final RazorpayAutomationPayload payload;
  final String id;
  int _operation = 0;
  RazorpaySessionPhase _phase = RazorpaySessionPhase.preparing;
  String _status = 'Preparing invoice for Razorpay...';

  RazorpaySessionPhase get phase => _phase;
  String get status => _status;
  String get operationId => '$id:$_operation';
  bool get isFilling => _phase == RazorpaySessionPhase.filling;
  bool get canReview =>
      _phase == RazorpaySessionPhase.idle ||
      _phase == RazorpaySessionPhase.failed;
  bool get canSubmit => _phase == RazorpaySessionPhase.ready;
  bool get showsSubmit =>
      canSubmit || _phase == RazorpaySessionPhase.confirmingSubmit;

  void prepared() {
    if (_phase != RazorpaySessionPhase.preparing) return;
    _phase = RazorpaySessionPhase.idle;
    _status = 'Review the amount before filling Razorpay.';
  }

  bool beginFillConfirmation() {
    if (!canReview) return false;
    _phase = RazorpaySessionPhase.confirmingFill;
    return true;
  }

  bool finishFillConfirmation({required bool confirmed}) {
    if (_phase != RazorpaySessionPhase.confirmingFill) return false;
    if (!confirmed) {
      _phase = RazorpaySessionPhase.idle;
      return false;
    }
    _operation += 1;
    _phase = RazorpaySessionPhase.filling;
    _status = 'Finding the Flexible Benefits form...';
    return true;
  }

  bool beginSubmitConfirmation() {
    if (!canSubmit) return false;
    _phase = RazorpaySessionPhase.confirmingSubmit;
    return true;
  }

  bool finishSubmitConfirmation({required bool confirmed}) {
    if (_phase != RazorpaySessionPhase.confirmingSubmit) return false;
    if (!confirmed) {
      _phase = RazorpaySessionPhase.ready;
      return false;
    }
    _operation += 1;
    _phase = RazorpaySessionPhase.submitting;
    _status = 'Running final checks before submission...';
    return true;
  }

  void pageStarted() {
    if (isFilling) {
      _operation += 1;
      _status = 'Finding the Flexible Benefits form...';
    } else if (_phase == RazorpaySessionPhase.ready ||
        _phase == RazorpaySessionPhase.confirmingSubmit) {
      _operation += 1;
      _phase = RazorpaySessionPhase.idle;
      _status = 'Razorpay changed pages. Review and fill the form again.';
    }
  }

  bool handleEvent(RazorpayPortalEvent event) {
    if (event.operationId != operationId) return false;
    if (event.type == RazorpayPortalEventType.submitClicked) {
      if (_phase != RazorpaySessionPhase.submitting) return false;
      _phase = RazorpaySessionPhase.recording;
      _status = 'Add Request triggered. Recording the submission...';
      return true;
    }
    if (event.type == RazorpayPortalEventType.preSubmitError) {
      if (!isFilling && _phase != RazorpaySessionPhase.submitting) return false;
      fail(event.detail.isEmpty ? 'Nothing was submitted.' : event.detail);
      return true;
    }
    if (!isFilling) return false;
    switch (event.type) {
      case RazorpayPortalEventType.loginRequired:
        _status =
            'Log in to Razorpay here. The app does not read or store your password.';
      case RazorpayPortalEventType.navigating:
        _status = 'Opening Flexible Benefits...';
      case RazorpayPortalEventType.formNotFound:
        _status = 'Open Flexible Benefits if the portal menu is collapsed.';
      case RazorpayPortalEventType.filled:
        _status = 'Values matched. Attaching invoice...';
      case RazorpayPortalEventType.readyForUserSubmit:
        _phase = RazorpaySessionPhase.ready;
        _status =
            'Form filled. Review every value, then tap Submit to Razorpay.';
      case RazorpayPortalEventType.submitClicked:
      case RazorpayPortalEventType.preSubmitError:
        return false;
    }
    return true;
  }

  void pageFailed(String message) {
    if (_phase == RazorpaySessionPhase.submitting) {
      // Navigation can fail after Add Request clicks but before its message arrives.
      _status = message;
    } else {
      fail(message);
    }
  }

  void fail(String message, {String? operationId}) {
    if (operationId != null && operationId != this.operationId) return;
    if (_phase == RazorpaySessionPhase.recording ||
        _phase == RazorpaySessionPhase.recordingFailed ||
        _phase == RazorpaySessionPhase.recorded) {
      return;
    }
    _operation += 1;
    _phase = RazorpaySessionPhase.failed;
    _status = message;
  }

  void recordingSucceeded() {
    if (_phase != RazorpaySessionPhase.recording) return;
    _phase = RazorpaySessionPhase.recorded;
    _status = 'Submitted and recorded.';
  }

  void recordingFailed(String message) {
    if (_phase != RazorpaySessionPhase.recording) return;
    _phase = RazorpaySessionPhase.recordingFailed;
    _status =
        'Add Request was triggered, but the local record could not be saved: $message. Check Razorpay before marking this receipt submitted locally.';
  }
}

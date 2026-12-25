import 'dart:convert';

import '../core/money.dart';
import '../core/models.dart';

enum RazorpayPortalEventType {
  loginRequired('login_required'),
  navigating('navigating'),
  formNotFound('form_not_found'),
  filled('filled'),
  readyForUserSubmit('ready_for_user_submit'),
  submitClicked('submit_clicked'),
  preSubmitError('pre_submit_error');

  const RazorpayPortalEventType(this.wireName);

  final String wireName;
}

class RazorpayPortalEvent {
  const RazorpayPortalEvent({
    required this.type,
    required this.operationId,
    this.detail = '',
  });

  static const channelName = 'InvoiceVault';

  final RazorpayPortalEventType type;
  final String operationId;
  final String detail;

  static RazorpayPortalEvent? parse(String message) {
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final type = decoded['type'];
    final operationId = decoded['operationId'];
    final detail = decoded['detail'] ?? '';
    if (type is! String ||
        operationId is! String ||
        operationId.isEmpty ||
        detail is! String) {
      return null;
    }
    for (final eventType in RazorpayPortalEventType.values) {
      if (eventType.wireName == type) {
        return RazorpayPortalEvent(
          type: eventType,
          operationId: operationId,
          detail: detail,
        );
      }
    }
    return null;
  }
}

class RazorpayAutomationPayload {
  const RazorpayAutomationPayload({
    required this.benefit,
    required this.amount,
    required this.description,
  });

  final String benefit;
  final double amount;
  final String description;

  Map<String, Object> toJson() {
    if (amount <= 0 || !isWholeRupeeAmount(amount)) {
      throw const FormatException(
        'Razorpay claims must use a positive whole-rupee amount.',
      );
    }
    return {
      'benefit': benefit,
      'amount': amount.toInt().toString(),
      'description': description,
    };
  }
}

class RazorpayAutomationScript {
  const RazorpayAutomationScript();

  String portalBenefitName(Benefit benefit) {
    final normalized = benefit.name.toLowerCase();
    if (normalized.contains('meal') || normalized.contains('food')) {
      return 'Meal / Food Vouchers';
    }
    if (normalized.contains('fuel')) return 'Fuel & Maintenance';
    if (normalized.contains('gift')) return 'Gift Vouchers';
    if (normalized.contains('mobile') || normalized.contains('internet')) {
      return 'Mobile / Internet Reimbursement';
    }
    return benefit.name;
  }

  String buildFill(
    RazorpayAutomationPayload payload, {
    required String operationId,
  }) =>
      '''
(() => {
  ${_preamble(payload, operationId)}
  const previous = window.__invoiceVaultFill;
  if (previous && previous.operationId === operationId) return;
  if (previous && previous.watcher !== null) clearInterval(previous.watcher);
  const run = {operationId, watcher: null};
  window.__invoiceVaultFill = run;
  const finish = () => {
    if (run.watcher !== null) clearInterval(run.watcher);
    if (window.__invoiceVaultFill === run) window.__invoiceVaultFill = null;
  };
  const fail = (detail) => {
    finish();
    notify(messageTypes.preSubmitError, detail);
  };
  try {
    if (document.querySelector('input[type="password"]') && normalize(document.body.innerText).includes('login')) {
      finish();
      notify(messageTypes.loginRequired);
      return;
    }
    const scope = findForm();
    if (!scope) {
      const benefitLink = Array.from(document.querySelectorAll('a,button,[role="button"]')).find(
        (element) => visible(element) && normalize(element.textContent).includes('flexible benefits'),
      );
      finish();
      if (benefitLink) {
        notify(messageTypes.navigating);
        benefitLink.click();
      } else {
        notify(messageTypes.formNotFound);
      }
      return;
    }
    const fields = findFields(scope);
    const {select, amountInput, descriptionInput, fileInput} = fields;
    if (!select || !amountInput || !descriptionInput || !fileInput) {
      fail('Razorpay form fields changed. No request was submitted.');
      return;
    }
    const option = Array.from(select.options || []).find(
      (item) => normalize(item.textContent) === normalize(payload.benefit),
    );
    if (!option) {
      fail('The selected benefit is not available in Razorpay.');
      return;
    }
    setValue(select, option.value);
    setValue(amountInput, payload.amount);
    setValue(descriptionInput, payload.description);
    notify(messageTypes.filled);

    let checks = 0;
    run.watcher = setInterval(() => {
      if (window.__invoiceVaultFill !== run) {
        clearInterval(run.watcher);
        return;
      }
      try {
        checks += 1;
        if (fileInput.files && fileInput.files.length > 0) {
          if (!valuesMatch(fields)) {
            fail('The portal values did not match. No request was submitted.');
            return;
          }
          const button = findButton(scope);
          if (!button || !visible(button) || button.disabled) {
            fail('The Add Request button is unavailable. No request was submitted.');
            return;
          }
          finish();
          notify(messageTypes.readyForUserSubmit);
          return;
        }
        if (checks > 120) fail('Invoice attachment was not accepted.');
      } catch (_) {
        fail('Razorpay could not check the filled form. No request was submitted.');
      }
    }, 500);
    fileInput.click();
  } catch (_) {
    fail('Razorpay could not fill the form. No request was submitted.');
  }
})();
''';

  String buildSubmit(
    RazorpayAutomationPayload payload, {
    required String operationId,
  }) =>
      '''
(() => {
  ${_preamble(payload, operationId)}
  try {
    const scope = findForm();
    if (!scope) {
      notify(messageTypes.preSubmitError, 'The Razorpay form is no longer open. Nothing was submitted.');
      return;
    }
    const fields = findFields(scope);
    if (!valuesMatch(fields)) {
      notify(messageTypes.preSubmitError, 'Final values changed. Nothing was submitted. Fill the form again.');
      return;
    }
    const fileInput = fields.fileInput;
    if (!fileInput || !fileInput.files || fileInput.files.length === 0) {
      notify(messageTypes.preSubmitError, 'The invoice is no longer attached. Nothing was submitted.');
      return;
    }
    const button = findButton(scope);
    if (!button || !visible(button) || button.disabled) {
      notify(messageTypes.preSubmitError, 'Add Request is unavailable. Nothing was submitted.');
      return;
    }
    button.click();
    notify(messageTypes.submitClicked);
  } catch (_) {
    notify(messageTypes.preSubmitError, 'Razorpay did not accept the submit action. Nothing was recorded.');
  }
})();
''';

  static final _messageTypes = jsonEncode({
    for (final type in RazorpayPortalEventType.values) type.name: type.wireName,
  });

  String _preamble(RazorpayAutomationPayload payload, String operationId) =>
      '''
  const payload = ${jsonEncode(payload.toJson())};
  const operationId = ${jsonEncode(operationId)};
  const messageTypes = $_messageTypes;
  const channel = window[${jsonEncode(RazorpayPortalEvent.channelName)}];
  $_sharedScript
''';

  static const _sharedScript = r'''
  const normalize = (value) => String(value || '').replace(/\s+/g, ' ').trim().toLowerCase();
  const notify = (type, detail = '') => {
    if (channel && channel.postMessage) {
      channel.postMessage(JSON.stringify({type, detail, operationId}));
    }
  };
  const visible = (element) => !!element && element.getClientRects().length > 0;
  const setValue = (element, value) => {
    const descriptor = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(element), 'value');
    if (descriptor && descriptor.set) descriptor.set.call(element, value);
    else element.value = value;
    element.dispatchEvent(new Event('input', {bubbles: true}));
    element.dispatchEvent(new Event('change', {bubbles: true}));
    element.dispatchEvent(new Event('blur', {bubbles: true}));
  };
  const controlForLabel = (scope, labelText) => {
    const label = Array.from(scope.querySelectorAll('label')).find(
      (item) => normalize(item.textContent).includes(normalize(labelText)),
    );
    if (!label) return null;
    if (label.htmlFor) {
      const linked = document.getElementById(label.htmlFor);
      if (linked) return linked;
    }
    const nested = label.querySelector('input, textarea, select');
    if (nested) return nested;
    let sibling = label.nextElementSibling;
    while (sibling) {
      if (sibling.matches && sibling.matches('input, textarea, select')) return sibling;
      const inside = sibling.querySelector && sibling.querySelector('input, textarea, select');
      if (inside) return inside;
      sibling = sibling.nextElementSibling;
    }
    return null;
  };
  const findForm = () => {
    const heading = Array.from(document.querySelectorAll('h1,h2,h3,h4,h5,div,p')).find(
      (element) => normalize(element.textContent) === 'upload new reimbursement for tax exemption',
    );
    let scope = heading ? heading.closest('form') : null;
    if (!scope && heading) {
      scope = heading.parentElement;
      while (scope && scope.querySelectorAll('input,select,textarea').length < 3) {
        scope = scope.parentElement;
      }
    }
    return scope;
  };
  const findFields = (scope) => ({
    select: controlForLabel(scope, 'flexible benefit') || scope.querySelector('select'),
    amountInput: controlForLabel(scope, 'amount') || scope.querySelector('input[type="number"]'),
    descriptionInput: controlForLabel(scope, 'description') || scope.querySelector('textarea'),
    fileInput: scope.querySelector('input[type="file"]'),
  });
  const findButton = (scope) => Array.from(scope.querySelectorAll('button,input[type="submit"]')).find(
    (item) => normalize(item.textContent || item.value).includes('add request'),
  );
  const valuesMatch = ({select, amountInput, descriptionInput}) =>
    !!select && !!amountInput && !!descriptionInput
    && normalize(select.options[select.selectedIndex]?.textContent) === normalize(payload.benefit)
    && Number(String(amountInput.value).replace(/,/g, '')) === Number(payload.amount)
    && normalize(descriptionInput.value) === normalize(payload.description);
''';
}

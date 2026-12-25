import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/services/razorpay_automation.dart';
import 'package:invoice_vault/services/razorpay_session.dart';

import 'support/portal_script_runner.dart';

void main() {
  const builder = RazorpayAutomationScript();
  const payload = RazorpayAutomationPayload(
    benefit: 'Meal / Food Vouchers',
    amount: 403,
    description: 'Food',
  );

  test(
    'executed form-ready messages never authorize an automatic submit',
    () async {
      final session = RazorpaySession(id: 'review-only', payload: payload)
        ..prepared();
      expect(session.isFilling, isFalse);
      expect(session.beginFillConfirmation(), isTrue);
      expect(session.finishFillConfirmation(confirmed: true), isTrue);
      final result = await executePortalScripts(
        steps: [
          {
            'action': 'run',
            'script': builder.buildFill(
              payload,
              operationId: session.operationId,
            ),
          },
          {'action': 'tick', 'count': 125},
        ],
      );
      for (final message in result['messages'] as List) {
        final event = RazorpayPortalEvent.parse(jsonEncode(message))!;
        expect(session.handleEvent(event), isTrue);
      }
      expect(session.phase, RazorpaySessionPhase.ready);
      expect(session.finishSubmitConfirmation(confirmed: true), isFalse);
      expect(
        session.handleEvent(
          RazorpayPortalEvent(
            type: RazorpayPortalEventType.submitClicked,
            operationId: session.operationId,
          ),
        ),
        isFalse,
      );
      expect(session.phase, RazorpaySessionPhase.ready);
      expect(result['clicks']['submit'], 0);
    },
  );

  test(
    'confirmed submission produces one click and one recording transition',
    () async {
      final session = RazorpaySession(id: 'confirmed', payload: payload)
        ..prepared()
        ..beginFillConfirmation()
        ..finishFillConfirmation(confirmed: true);
      final fill = builder.buildFill(payload, operationId: session.operationId);
      final filled = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
        ],
      );
      for (final message in filled['messages'] as List) {
        expect(
          session.handleEvent(RazorpayPortalEvent.parse(jsonEncode(message))!),
          isTrue,
        );
      }
      expect(filled['clicks']['submit'], 0);
      expect(session.beginSubmitConfirmation(), isTrue);
      expect(session.finishSubmitConfirmation(confirmed: true), isTrue);

      final submitted = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
          {
            'action': 'run',
            'script': builder.buildSubmit(
              payload,
              operationId: session.operationId,
            ),
          },
          {'action': 'tick', 'count': 125},
        ],
      );
      var recordingTransitions = 0;
      for (final message in submitted['messages'] as List) {
        final event = RazorpayPortalEvent.parse(jsonEncode(message))!;
        if (session.handleEvent(event)) {
          expect(session.phase, RazorpaySessionPhase.recording);
          recordingTransitions += 1;
        }
        expect(session.handleEvent(event), isFalse);
      }
      expect(submitted['clicks']['submit'], 1);
      expect(recordingTransitions, 1);
      expect(session.phase, RazorpaySessionPhase.recording);
    },
  );
}

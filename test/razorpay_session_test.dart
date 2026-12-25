import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/services/razorpay_automation.dart';
import 'package:invoice_vault/services/razorpay_session.dart';

void main() {
  test('preparation and automatic review never approve filling', () {
    final session = _newSession();
    expect(session.canReview, isFalse);
    expect(session.beginFillConfirmation(), isFalse);
    expect(session.finishFillConfirmation(confirmed: true), isFalse);

    session.prepared();
    expect(session.phase, RazorpaySessionPhase.idle);
    expect(session.canReview, isTrue);
    expect(session.isFilling, isFalse);
    expect(session.canSubmit, isFalse);
    expect(session.finishFillConfirmation(confirmed: true), isFalse);
  });

  test(
    'fill confirmation is exclusive and cancellation leaves form untouched',
    () {
      final session = _preparedSession();
      final operation = session.operationId;
      expect(session.beginFillConfirmation(), isTrue);
      expect(session.beginFillConfirmation(), isFalse);
      expect(session.canReview, isFalse);
      expect(session.finishFillConfirmation(confirmed: false), isFalse);
      expect(session.phase, RazorpaySessionPhase.idle);
      expect(session.operationId, operation);
      expect(session.canReview, isTrue);
      expect(session.isFilling, isFalse);
    },
  );

  test('ready event does not authorize submission or recording', () {
    final session = _fillingSession();
    expect(
      session.handleEvent(
        _event(session, RazorpayPortalEventType.submitClicked),
      ),
      isFalse,
    );
    expect(
      session.handleEvent(
        _event(session, RazorpayPortalEventType.readyForUserSubmit),
      ),
      isTrue,
    );
    expect(session.phase, RazorpaySessionPhase.ready);
    expect(session.isFilling, isFalse);
    expect(session.canSubmit, isTrue);
    expect(session.finishSubmitConfirmation(confirmed: true), isFalse);
    expect(
      session.handleEvent(
        _event(session, RazorpayPortalEventType.submitClicked),
      ),
      isFalse,
    );
    expect(session.phase, RazorpaySessionPhase.ready);
  });

  test(
    'submit confirmation is exclusive and cancellation preserves review',
    () {
      final session = _readySession();
      final operation = session.operationId;
      expect(session.beginSubmitConfirmation(), isTrue);
      expect(session.beginSubmitConfirmation(), isFalse);
      expect(session.showsSubmit, isTrue);
      expect(session.canSubmit, isFalse);
      expect(session.finishSubmitConfirmation(confirmed: false), isFalse);
      expect(session.phase, RazorpaySessionPhase.ready);
      expect(session.operationId, operation);
      expect(session.canSubmit, isTrue);
    },
  );

  test('only a confirmed submit accepts one click for local recording', () {
    final session = _readySession();
    final staleClick = _event(session, RazorpayPortalEventType.submitClicked);
    expect(session.beginSubmitConfirmation(), isTrue);
    expect(session.finishSubmitConfirmation(confirmed: true), isTrue);
    expect(session.operationId, isNot(staleClick.operationId));
    expect(session.phase, RazorpaySessionPhase.submitting);
    expect(session.handleEvent(staleClick), isFalse);

    final click = _event(session, RazorpayPortalEventType.submitClicked);
    expect(session.handleEvent(click), isTrue);
    expect(session.phase, RazorpaySessionPhase.recording);
    expect(session.handleEvent(click), isFalse);
    expect(session.canReview, isFalse);
    expect(session.canSubmit, isFalse);
    session.recordingSucceeded();
    expect(session.phase, RazorpaySessionPhase.recorded);
    expect(session.handleEvent(click), isFalse);
    expect(session.id, 'session');
  });

  test('local recording failure never re-enables a portal submission', () {
    final session = _submittingSession();
    final click = _event(session, RazorpayPortalEventType.submitClicked);
    expect(session.handleEvent(click), isTrue);
    session.recordingFailed('Disk full');
    expect(session.phase, RazorpaySessionPhase.recordingFailed);
    expect(session.status, contains('Add Request was triggered'));
    expect(session.status, contains('Disk full'));
    expect(session.canReview, isFalse);
    expect(session.canSubmit, isFalse);
    expect(session.beginFillConfirmation(), isFalse);
    expect(session.beginSubmitConfirmation(), isFalse);
    expect(session.handleEvent(click), isFalse);
    session.fail('Later page error');
    session.pageStarted();
    expect(session.phase, RazorpaySessionPhase.recordingFailed);
  });

  test('stale messages and evaluation failures cannot change a newer fill', () {
    final session = _fillingSession();
    final oldOperation = session.operationId;
    final staleReady = _event(
      session,
      RazorpayPortalEventType.readyForUserSubmit,
    );
    session.pageStarted();
    expect(session.operationId, isNot(oldOperation));
    expect(session.handleEvent(staleReady), isFalse);
    session.fail('Old script failed', operationId: oldOperation);
    expect(session.isFilling, isTrue);
    expect(
      session.handleEvent(
        _event(session, RazorpayPortalEventType.loginRequired),
      ),
      isTrue,
    );
    expect(session.status, contains('does not read or store your password'));
  });

  for (final confirming in [false, true]) {
    test(
      'navigation invalidates ${confirming ? 'submit confirmation' : 'readiness'}',
      () {
        final session = _readySession();
        final operation = session.operationId;
        if (confirming) expect(session.beginSubmitConfirmation(), isTrue);
        session.pageStarted();
        expect(session.phase, RazorpaySessionPhase.idle);
        expect(session.operationId, isNot(operation));
        expect(session.canSubmit, isFalse);
        expect(session.finishSubmitConfirmation(confirmed: true), isFalse);
        expect(session.canReview, isTrue);
      },
    );
  }

  test('navigation errors after submit preserve its pending click message', () {
    final session = _submittingSession();
    final click = _event(session, RazorpayPortalEventType.submitClicked);
    session.pageStarted();
    session.pageFailed('Could not load Razorpay');
    expect(session.phase, RazorpaySessionPhase.submitting);
    expect(session.status, 'Could not load Razorpay');
    expect(session.handleEvent(click), isTrue);
    expect(session.phase, RazorpaySessionPhase.recording);
  });

  test('pre-submit refusal permits a new explicitly confirmed fill', () {
    final session = _submittingSession();
    final oldOperation = session.operationId;
    expect(
      session.handleEvent(
        _event(
          session,
          RazorpayPortalEventType.preSubmitError,
          detail: 'Final values changed.',
        ),
      ),
      isTrue,
    );
    expect(session.phase, RazorpaySessionPhase.failed);
    expect(session.status, 'Final values changed.');
    expect(session.canReview, isTrue);
    expect(session.canSubmit, isFalse);
    expect(session.finishFillConfirmation(confirmed: true), isFalse);
    expect(session.beginFillConfirmation(), isTrue);
    expect(session.finishFillConfirmation(confirmed: true), isTrue);
    expect(session.operationId, isNot(oldOperation));
    expect(session.isFilling, isTrue);
  });

  for (final type in [
    RazorpayPortalEventType.navigating,
    RazorpayPortalEventType.formNotFound,
    RazorpayPortalEventType.filled,
  ]) {
    test('${type.name} updates guidance without enabling submission', () {
      final session = _fillingSession();
      final previousStatus = session.status;
      expect(session.handleEvent(_event(session, type)), isTrue);
      expect(session.status, isNot(previousStatus));
      expect(session.isFilling, isTrue);
      expect(session.canSubmit, isFalse);
      expect(session.phase, RazorpaySessionPhase.filling);
    });
  }

  test('known portal events decode with their operation and detail', () {
    final event = RazorpayPortalEvent.parse(
      '{"type":"pre_submit_error","operationId":"session:2","detail":"Changed"}',
    );
    expect(event, isNotNull);
    expect(event!.type, RazorpayPortalEventType.preSubmitError);
    expect(event.operationId, 'session:2');
    expect(event.detail, 'Changed');
    expect(
      RazorpayPortalEvent.parse(
        '{"type":"filled","operationId":"session:1"}',
      )!.detail,
      isEmpty,
    );
  });

  test(
    'malformed and unknown channel messages are ignored without throwing',
    () {
      for (final message in [
        '',
        '{',
        'null',
        '[]',
        'false',
        '42',
        '"filled"',
        '{}',
        '{"type":"unknown","operationId":"session:1"}',
        '{"type":"filled"}',
        '{"type":"filled","operationId":""}',
        for (final value in [1, true, [], {}]) ...[
          jsonEncode({'type': value, 'operationId': 'session:1'}),
          jsonEncode({'type': 'filled', 'operationId': value}),
          jsonEncode({
            'type': 'filled',
            'operationId': 'session:1',
            'detail': value,
          }),
        ],
      ]) {
        expect(RazorpayPortalEvent.parse(message), isNull, reason: message);
      }
    },
  );
}

RazorpaySession _newSession() => RazorpaySession(
  id: 'session',
  payload: const RazorpayAutomationPayload(
    benefit: 'Meal / Food Vouchers',
    amount: 455,
    description: 'Zepto Dinner',
  ),
);

RazorpaySession _preparedSession() => _newSession()..prepared();

RazorpaySession _fillingSession() => _preparedSession()
  ..beginFillConfirmation()
  ..finishFillConfirmation(confirmed: true);

RazorpaySession _readySession() {
  final session = _fillingSession();
  session.handleEvent(
    _event(session, RazorpayPortalEventType.readyForUserSubmit),
  );
  return session;
}

RazorpaySession _submittingSession() => _readySession()
  ..beginSubmitConfirmation()
  ..finishSubmitConfirmation(confirmed: true);

RazorpayPortalEvent _event(
  RazorpaySession session,
  RazorpayPortalEventType type, {
  String detail = '',
}) => RazorpayPortalEvent(
  type: type,
  operationId: session.operationId,
  detail: detail,
);

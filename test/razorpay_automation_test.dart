import 'package:flutter_test/flutter_test.dart';
import 'package:invoice_vault/core/models.dart';
import 'package:invoice_vault/services/razorpay_automation.dart';

import 'support/portal_script_runner.dart';

void main() {
  const builder = RazorpayAutomationScript();
  const payload = RazorpayAutomationPayload(
    benefit: 'Meal / Food Vouchers',
    amount: 455,
    description: 'Zepto Dinner',
  );
  final fill = builder.buildFill(payload, operationId: 'fill');
  final submit = builder.buildSubmit(payload, operationId: 'submit');

  for (final entry in {
    'Meal / Food': 'Meal / Food Vouchers',
    'FOOD': 'Meal / Food Vouchers',
    'Fuel': 'Fuel & Maintenance',
    'Gift': 'Gift Vouchers',
    'Mobile': 'Mobile / Internet Reimbursement',
    'Internet': 'Mobile / Internet Reimbursement',
    'Books': 'Books',
  }.entries) {
    test('maps ${entry.key} to its portal benefit', () {
      expect(builder.portalBenefitName(_benefit(entry.key)), entry.value);
    });
  }

  test('portal amount is a whole-rupee string', () {
    const wholeRupees = RazorpayAutomationPayload(
      benefit: 'Meal / Food Vouchers',
      amount: 403,
      description: 'Food',
    );
    expect(wholeRupees.toJson()['amount'], '403');
  });

  for (final amount in [403.28, 0.0, -1.0, double.nan, double.infinity]) {
    test('portal payload rejects invalid amount $amount', () {
      final invalid = RazorpayAutomationPayload(
        benefit: 'Meal / Food Vouchers',
        amount: amount,
        description: 'Food',
      );
      expect(invalid.toJson, throwsFormatException);
    });
  }

  test('executed fill preserves hostile description as literal data', () async {
    const hostile = RazorpayAutomationPayload(
      benefit: 'Meal / Food Vouchers',
      amount: 455,
      description:
          'Zepto "Dinner" \\\n"); window.hostileExecuted = true; // </script> ₹\u2028end',
    );
    final result = await executePortalScripts(
      steps: [
        {
          'action': 'run',
          'script': builder.buildFill(hostile, operationId: 'quoted-operation'),
        },
        {'action': 'tick'},
      ],
    );

    expect(result['values'], {
      'benefit': 'meal',
      'benefitLabel': 'Meal / Food Vouchers',
      'amount': '455',
      'description': hostile.description,
      'attachments': 1,
    });
    expect(result['hostileExecuted'], isFalse);
    expect(result['clicks'], {'submit': 0, 'file': 1, 'navigation': 0});
    expect(_types(result), ['filled', 'ready_for_user_submit']);
    expect(
      (result['messages'] as List).map((event) => event['operationId']),
      everyElement('quoted-operation'),
    );
    expect(result['events'], [
      for (final field in ['benefit', 'amount', 'description'])
        for (final event in ['input', 'change', 'blur'])
          {'field': field, 'type': event, 'bubbles': true},
    ]);
  });

  test(
    'fill never submits, including reinjection and later timer ticks',
    () async {
      final result = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'run', 'script': fill},
          {'action': 'tick', 'count': 125},
        ],
      );

      expect(_types(result), ['filled', 'ready_for_user_submit']);
      expect(result['clicks'], {'submit': 0, 'file': 1, 'navigation': 0});
      expect(result['activeTimers'], 0);
      expect(result['delays'], [500]);
    },
  );

  for (final labels in [
    'linked',
    'nested',
    'sibling',
    'siblingContainer',
    'fallback',
  ]) {
    test('fills controls using $labels labels', () async {
      final result = await executePortalScripts(
        fixture: {'labels': labels},
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
        ],
      );
      expect(_types(result), ['filled', 'ready_for_user_submit']);
      expect(result['clicks']['submit'], 0);
    });
  }

  test('supports heading ancestor scope and submit input buttons', () async {
    final result = await executePortalScripts(
      fixture: {'formMode': 'ancestor', 'submitInput': true},
      steps: [
        {'action': 'run', 'script': fill},
        {'action': 'tick'},
        {'action': 'run', 'script': submit},
      ],
    );
    expect(_types(result), [
      'filled',
      'ready_for_user_submit',
      'submit_clicked',
    ]);
    expect(result['clicks']['submit'], 1);
  });

  test('login detection leaves credentials and form untouched', () async {
    final result = await executePortalScripts(
      fixture: {'login': true},
      steps: [
        {'action': 'run', 'script': fill},
      ],
    );
    expect(_types(result), ['login_required']);
    expect(result['events'], isEmpty);
    expect(result['clicks'], {'submit': 0, 'file': 0, 'navigation': 0});
    expect(result['activeTimers'], 0);
  });

  test('missing form navigates only through a visible benefits link', () async {
    for (final visible in [true, false]) {
      final result = await executePortalScripts(
        fixture: {
          'formMode': 'missing',
          'benefitsLink': true,
          'benefitsLinkVisible': visible,
        },
        steps: [
          {'action': 'run', 'script': fill},
        ],
      );
      expect(_types(result), [visible ? 'navigating' : 'form_not_found']);
      expect(result['clicks']['navigation'], visible ? 1 : 0);
      expect(result['clicks']['submit'], 0);
      expect(result['activeTimers'], 0);
    }
  });

  for (final field in ['benefit', 'amount', 'description', 'proof']) {
    test('missing $field refuses filling without opening picker', () async {
      final result = await executePortalScripts(
        fixture: {'missingField': field},
        steps: [
          {'action': 'run', 'script': fill},
        ],
      );
      expect(_types(result), ['pre_submit_error']);
      expect(result['clicks'], {'submit': 0, 'file': 0, 'navigation': 0});
      expect(result['activeTimers'], 0);
    });
  }

  test('unavailable benefit refuses filling', () async {
    const unavailable = RazorpayAutomationPayload(
      benefit: 'Books',
      amount: 455,
      description: 'Bookshop',
    );
    final result = await executePortalScripts(
      steps: [
        {
          'action': 'run',
          'script': builder.buildFill(unavailable, operationId: 'unavailable'),
        },
      ],
    );
    expect(_types(result), ['pre_submit_error']);
    expect(result['events'], isEmpty);
    expect(result['clicks']['submit'], 0);
  });

  for (final checks in [120, 121]) {
    test('attachment watcher after $checks checks', () async {
      final result = await executePortalScripts(
        fixture: {'attachOnClick': false},
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick', 'count': checks},
        ],
      );
      expect(
        _types(result),
        checks == 120 ? ['filled'] : ['filled', 'pre_submit_error'],
      );
      expect(result['activeTimers'], checks == 120 ? 1 : 0);
      expect(result['clicks']['submit'], 0);
    });
  }

  test(
    'picker exception clears attachment watcher without submitting',
    () async {
      final result = await executePortalScripts(
        fixture: {'fileClickThrows': true},
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick', 'count': 125},
        ],
      );
      expect(_types(result), ['filled', 'pre_submit_error']);
      expect(result['activeTimers'], 0);
      expect(result['clicks']['submit'], 0);
    },
  );

  final unsafeChanges = <String, Map<String, Object?>>{
    'benefit': {'benefit': 'fuel'},
    'amount': {'amount': '456'},
    'description': {'description': 'Other merchant'},
    'missing proof': {'attached': false},
    'disabled button': {'buttonDisabled': true},
    'hidden button': {'buttonVisible': false},
    'missing button': {'buttonPresent': false},
    'closed form': {'formPresent': false},
  };
  for (final change in unsafeChanges.entries) {
    test('final submit refuses ${change.key}', () async {
      final result = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
          {'action': 'mutate', 'values': change.value},
          {'action': 'run', 'script': submit},
          {'action': 'tick', 'count': 125},
        ],
      );
      expect(_types(result), [
        'filled',
        'ready_for_user_submit',
        'pre_submit_error',
      ]);
      expect(result['clicks']['submit'], 0);
      expect(result['activeTimers'], 0);
    });
  }

  for (final change in unsafeChanges.entries.where(
    (entry) => entry.key != 'missing proof' && entry.key != 'closed form',
  )) {
    test('fill watcher refuses changed ${change.key}', () async {
      final result = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'mutate', 'values': change.value},
          {'action': 'tick'},
        ],
      );
      expect(_types(result), ['filled', 'pre_submit_error']);
      expect(result['clicks']['submit'], 0);
      expect(result['activeTimers'], 0);
    });
  }

  test(
    'explicit submit clicks once and preserves normalization rules',
    () async {
      final result = await executePortalScripts(
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
          {
            'action': 'mutate',
            'values': {'amount': '0,455', 'description': ' ZEPTO   DINNER '},
          },
          {'action': 'run', 'script': submit},
          {'action': 'tick', 'count': 125},
        ],
      );
      expect(_types(result), [
        'filled',
        'ready_for_user_submit',
        'submit_clicked',
      ]);
      expect(result['clicks'], {'submit': 1, 'file': 1, 'navigation': 0});
      expect(result['messages'].last['operationId'], 'submit');
      expect(result['activeTimers'], 0);
    },
  );

  test(
    'submit click exception reports failure without recording a click',
    () async {
      final result = await executePortalScripts(
        fixture: {'submitClickThrows': true},
        steps: [
          {'action': 'run', 'script': fill},
          {'action': 'tick'},
          {'action': 'run', 'script': submit},
        ],
      );
      expect(_types(result), [
        'filled',
        'ready_for_user_submit',
        'pre_submit_error',
      ]);
      expect(result['clicks']['submit'], 0);
    },
  );
}

List<Object?> _types(Map<String, dynamic> result) =>
    (result['messages'] as List).map((event) => event['type']).toList();

Benefit _benefit(String name) => Benefit(
  id: 'benefit',
  name: name,
  limitAmount: 10000,
  period: BenefitPeriod.annual,
  financialYearStart: DateTime(2026, 4, 1),
  financialYearEnd: DateTime(2027, 3, 31),
  submissionDeadline: DateTime(2027, 3, 15),
);

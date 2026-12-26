import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/features/pos/widgets/due_date_dialog.dart';

/// Selling on credit always names the day it will be paid.
void main() {
  test('says how late or how soon', () {
    final now = DateTime(2027, 1, 10, 15);
    expect(dueLabel('2027-01-08', now), '2 days overdue');
    expect(dueLabel('2027-01-09', now), '1 day overdue');
    expect(dueLabel('2027-01-10', now), 'due today');
    expect(dueLabel('2027-01-11', now), 'due in 1 day');
    expect(dueLabel(null, now), isNull);
  });

  Future<List<DateTime?>> open(WidgetTester tester) async {
    final answers = <DateTime?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(
            await DueDateDialog.show(context, customerName: 'Mary Banda', amount: 'K100.00'),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  testWidgets('cannot be confirmed until a day is chosen', (tester) async {
    final answers = await open(tester);
    final confirm = find.widgetWithText(FilledButton, 'Charge to account');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tap(find.text('14 days'));
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final today = DateUtils.dateOnly(DateTime.now());
    expect(answers, [DateUtils.addDaysToDate(today, 14)]);
    expect(isoDay(DateTime(2027, 1, 9)), '2027-01-09');
  });

  testWidgets('cancelling calls the sale off', (tester) async {
    final answers = await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });
}

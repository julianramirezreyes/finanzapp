import 'package:finanzapp_v2/features/automation/domain/recurring_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime.utc(2026, 11, 4);

  test('monthly uses the chosen day, including today', () {
    final next = nextRecurringDate(
      frequency: 'monthly',
      schedule: const RecurringSchedule(
        monthDay: 4,
        weekday: DateTime.wednesday,
        yearMonth: 11,
        yearDay: 4,
      ),
      today: today,
    );
    expect(next, DateTime.utc(2026, 11, 4));
  });

  test('monthly moves to next month when the day already passed', () {
    final next = nextRecurringDate(
      frequency: 'monthly',
      schedule: const RecurringSchedule(
        monthDay: 16,
        weekday: DateTime.monday,
        yearMonth: 1,
        yearDay: 1,
      ),
      today: today,
    );
    expect(next, DateTime.utc(2026, 11, 16));
  });

  test('a short month charges on its last day', () {
    final next = nextRecurringDate(
      frequency: 'monthly',
      schedule: const RecurringSchedule(
        monthDay: 31,
        weekday: DateTime.monday,
        yearMonth: 1,
        yearDay: 1,
      ),
      today: DateTime.utc(2026, 2, 1),
    );
    expect(next, DateTime.utc(2026, 2, 28));
  });

  test('weekly picks the next weekday and yearly the next month and day', () {
    final weekly = nextRecurringDate(
      frequency: 'weekly',
      schedule: const RecurringSchedule(
        monthDay: 1,
        weekday: DateTime.monday,
        yearMonth: 1,
        yearDay: 1,
      ),
      today: today,
    );
    expect(weekly, DateTime.utc(2026, 11, 9));

    final yearly = nextRecurringDate(
      frequency: 'yearly',
      schedule: const RecurringSchedule(
        monthDay: 1,
        weekday: DateTime.monday,
        yearMonth: 3,
        yearDay: 16,
      ),
      today: today,
    );
    expect(yearly, DateTime.utc(2027, 3, 16));
  });

  test('editing keeps an overdue charge on the same day', () {
    final next = resolveNextExecution(
      frequency: 'monthly',
      schedule: const RecurringSchedule(
        monthDay: 1,
        weekday: DateTime.sunday,
        yearMonth: 11,
        yearDay: 1,
      ),
      today: today,
      existingNext: DateTime.utc(2026, 11, 1),
      previousFrequency: 'monthly',
    );
    expect(next, DateTime.utc(2026, 11, 1));
  });
}

/// Calendar day a recurring payment should charge.
///
/// Monthly uses [monthDay], weekly uses [weekday] (Monday = 1), and yearly
/// uses [yearMonth] plus [yearDay]. Dates are UTC midnights so saving them
/// does not shift the calendar day.
class RecurringSchedule {
  const RecurringSchedule({
    required this.monthDay,
    required this.weekday,
    required this.yearMonth,
    required this.yearDay,
  });

  final int monthDay;
  final int weekday;
  final int yearMonth;
  final int yearDay;

  factory RecurringSchedule.fromDate(DateTime date) {
    final day = calendarDate(date);
    return RecurringSchedule(
      monthDay: day.day,
      weekday: day.weekday,
      yearMonth: day.month,
      yearDay: day.day,
    );
  }
}

/// UTC calendar date of [value]. Stored payment dates are UTC midnights.
DateTime calendarDate(DateTime value) {
  final utc = value.toUtc();
  return DateTime.utc(utc.year, utc.month, utc.day);
}

/// Today in America/Bogota, which has no daylight saving.
DateTime bogotaToday() {
  final bogota = DateTime.now().toUtc().add(const Duration(hours: -5));
  return DateTime.utc(bogota.year, bogota.month, bogota.day);
}

int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

/// Next charge on or after [today]. A short month uses its last day.
DateTime nextRecurringDate({
  required String frequency,
  required RecurringSchedule schedule,
  required DateTime today,
}) {
  final day = calendarDate(today);
  switch (frequency) {
    case 'weekly':
      final wanted = schedule.weekday.clamp(DateTime.monday, DateTime.sunday);
      final delta = (wanted - day.weekday) % 7;
      return DateTime.utc(day.year, day.month, day.day + delta);
    case 'yearly':
      final month = schedule.yearMonth.clamp(1, 12);
      final first = _clamped(day.year, month, schedule.yearDay);
      if (!first.isBefore(day)) return first;
      return _clamped(day.year + 1, month, schedule.yearDay);
    case 'monthly':
    default:
      final first = _clamped(day.year, day.month, schedule.monthDay);
      if (!first.isBefore(day)) return first;
      final nextMonth = DateTime.utc(day.year, day.month + 1, 1);
      return _clamped(nextMonth.year, nextMonth.month, schedule.monthDay);
  }
}

/// Keeps an overdue charge that still matches the chosen day, so editing the
/// description does not skip a payment that is already due.
DateTime resolveNextExecution({
  required String frequency,
  required RecurringSchedule schedule,
  required DateTime today,
  DateTime? existingNext,
  String? previousFrequency,
}) {
  final scheduled = nextRecurringDate(
    frequency: frequency,
    schedule: schedule,
    today: today,
  );
  if (existingNext != null && previousFrequency == frequency) {
    final existing = calendarDate(existingNext);
    if (existing.isBefore(calendarDate(today)) &&
        matchesSchedule(frequency, schedule, existing)) {
      return existing;
    }
  }
  return scheduled;
}

bool matchesSchedule(
  String frequency,
  RecurringSchedule schedule,
  DateTime date,
) {
  final day = calendarDate(date);
  switch (frequency) {
    case 'weekly':
      return day.weekday == schedule.weekday;
    case 'yearly':
      final clamped = schedule.yearDay.clamp(
        1,
        daysInMonth(day.year, schedule.yearMonth.clamp(1, 12)),
      );
      return day.month == schedule.yearMonth && day.day == clamped;
    case 'monthly':
    default:
      final clamped = schedule.monthDay.clamp(
        1,
        daysInMonth(day.year, day.month),
      );
      return day.day == clamped;
  }
}

DateTime _clamped(int year, int month, int day) {
  final safeMonth = month.clamp(1, 12);
  final safeDay = day.clamp(1, daysInMonth(year, safeMonth));
  return DateTime.utc(year, safeMonth, safeDay);
}

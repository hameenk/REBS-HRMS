import 'dart:math';

import 'models.dart';

/// Company-local wall clock, carried in a UTC DateTime.
DateTime companyTime(DateTime instant, int offsetMin) =>
    instant.toUtc().add(Duration(minutes: offsetMin));

String dateKey(DateTime d) => d.toIso8601String().substring(0, 10);

String companyDate(DateTime instant, int offsetMin) =>
    dateKey(companyTime(instant, offsetMin));

double distanceM(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * pi / 180;
  final a =
      pow(sin(rad(lat2 - lat1) / 2), 2) +
      cos(rad(lat1)) * cos(rad(lat2)) * pow(sin(rad(lng2 - lng1) / 2), 2);
  return 2 * r * asin(sqrt(a));
}

/// Server history merged with local events that the server has not rejected.
/// Newest first.
List<DayRecord> mergedRecords(AppData data) {
  final offset = data.employee?.utcOffsetMin ?? 0;
  final days = {for (final r in data.history) r.date: r};
  for (final e in data.events) {
    if (e.status == SyncStatus.rejected) continue;
    final date = companyDate(e.at, offset);
    final r = days[date] ?? DayRecord(date, null, null);
    days[date] = e.type == EventType.checkIn
        ? DayRecord(date, r.checkIn ?? e.at, r.checkOut)
        : DayRecord(date, r.checkIn, r.checkOut ?? e.at);
  }
  return days.values.toList()..sort((a, b) => b.date.compareTo(a.date));
}

DayRecord todayRecord(AppData data, DateTime now) {
  final date = companyDate(now, data.employee?.utcOffsetMin ?? 0);
  return mergedRecords(data).firstWhere(
    (r) => r.date == date,
    orElse: () => DayRecord(date, null, null),
  );
}

/// Returns why the action is not allowed, or null.
String? attendanceError(AppData data, EventType type, DateTime now) {
  final today = todayRecord(data, now);
  if (type == EventType.checkIn) {
    return today.checkIn == null ? null : 'You have already checked in today.';
  }
  if (today.checkIn == null) return 'Check in before checking out.';
  if (today.checkOut != null) return 'You have already checked out today.';
  if (now.isBefore(today.checkIn!)) {
    return 'Device time is earlier than your check-in. Check the clock.';
  }
  return null;
}

String? geofenceError(Employee e, double lat, double lng) {
  final d = distanceM(e.officeLat, e.officeLng, lat, lng);
  if (d <= e.radiusM) return null;
  return 'You are ${d.round()} m from the office. '
      'Attendance is allowed within ${e.radiusM.round()} m.';
}

int leaveDays(String start, String end) =>
    DateTime.parse('${end}T00:00:00Z')
        .difference(DateTime.parse('${start}T00:00:00Z'))
        .inDays +
    1;

String? leaveError({
  required String start,
  required String end,
  required String reason,
  required String today,
  required int balance,
  required List<LeaveRequest> existing,
}) {
  if (start.compareTo(today) < 0) return 'Start date cannot be in the past.';
  if (end.compareTo(start) < 0) return 'End date cannot be before start date.';
  if (reason.replaceAll(RegExp(r'\s'), '').length < 10) {
    return 'Reason needs at least 10 characters, not counting spaces.';
  }
  final days = leaveDays(start, end);
  if (days > balance) return 'You asked for $days days but have $balance.';
  for (final l in existing) {
    if (l.status != 'Rejected' &&
        start.compareTo(l.end) <= 0 &&
        end.compareTo(l.start) >= 0) {
      return 'Overlaps your ${l.status.toLowerCase()} leave '
          '${l.start} to ${l.end}.';
    }
  }
  return null;
}

String newId() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

import 'api.dart';
import 'models.dart';
import 'rules.dart';
import 'store.dart';

/// Business actions over the local data and the API.
class Repository {
  Repository(this.api, this.store, {DateTime Function()? clock})
    : now = clock ?? DateTime.now;

  final Api api;
  final Store store;
  final DateTime Function() now;
  AppData data = AppData();

  bool _recording = false;
  Future<void>? _syncing;
  String? _leaveKey, _leaveId;

  Future<void> load() async => data = await store.load();

  /// Saves a pending event before any network call (write-ahead).
  /// Throws [StateError] with a user-facing message if not allowed.
  Future<void> record(
    EventType type, {
    required double lat,
    required double lng,
    required double accuracyM,
  }) async {
    if (_recording) throw StateError('Already saving. Please wait.');
    _recording = true;
    try {
      final employee = data.employee;
      if (employee == null) {
        throw StateError('Connect once to load your office details.');
      }
      final at = now().toUtc();
      final error =
          attendanceError(data, type, at) ?? geofenceError(employee, lat, lng);
      if (error != null) throw StateError(error);
      final event = AttendanceEvent(
        id: newId(),
        type: type,
        at: at,
        lat: lat,
        lng: lng,
        accuracyM: accuracyM,
      );
      data.events.add(event);
      try {
        await store.save(data);
      } catch (_) {
        data.events.remove(event);
        rethrow;
      }
    } finally {
      _recording = false;
    }
  }

  /// Sends pending events oldest first. Concurrent callers share one run.
  /// Stops at the first temporary failure so order is preserved.
  Future<void> sync() =>
      _syncing ??= _drain().whenComplete(() => _syncing = null);

  Future<void> _drain() async {
    while (true) {
      final next = data.events
          .where((e) => e.status == SyncStatus.pending)
          .firstOrNull;
      if (next == null) return;
      try {
        await api.postEvent(next);
        next.status = SyncStatus.synced;
      } on ApiRejected catch (e) {
        next.status = SyncStatus.rejected;
        next.reason = e.message;
      }
      await store.save(data);
    }
  }

  /// Syncs, then replaces the cache. The cache is untouched if any call fails.
  Future<void> refresh() async {
    await sync();
    final employee = await api.me();
    final local = companyTime(now(), employee.utcOffsetMin);
    String month(DateTime d) => dateKey(d).substring(0, 7);
    // Previous month too, so "latest five" works early in a month.
    final history = [
      ...await api.attendance(month(local)),
      ...await api.attendance(month(DateTime.utc(local.year, local.month - 1))),
    ];
    final balance = await api.leaveBalance();
    final leaves = await api.leaveRequests();
    data
      ..employee = employee
      ..history = history
      ..balance = balance
      ..leaves = leaves
      ..fetchedAt = now().toUtc();
    await store.save(data);
  }

  Future<void> submitLeave(
    String type,
    String start,
    String end,
    String reason,
  ) async {
    final employee = data.employee, balance = data.balance;
    if (employee == null || balance == null) {
      throw StateError('Connect once to load your leave balance.');
    }
    final error = leaveError(
      start: start,
      end: end,
      reason: reason,
      today: companyDate(now(), employee.utcOffsetMin),
      balance: balance,
      existing: data.leaves,
    );
    if (error != null) throw StateError(error);

    // Same form contents reuse the same id, so a retry after a timeout is safe.
    final key = '$type|$start|$end|$reason';
    if (key != _leaveKey) {
      _leaveKey = key;
      _leaveId = newId();
    }
    final created = await api.postLeave({
      'id': _leaveId!,
      'type': type,
      'start': start,
      'end': end,
      'reason': reason,
    });
    _leaveKey = null;
    data.leaves = [...data.leaves.where((l) => l.id != created.id), created];
    data.balance = balance - leaveDays(start, end);
    await store.save(data);
  }
}

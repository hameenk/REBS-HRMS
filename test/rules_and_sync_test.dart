import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teqbaetext/core/api.dart';
import 'package:teqbaetext/core/models.dart';
import 'package:teqbaetext/core/repository.dart';
import 'package:teqbaetext/core/rules.dart';
import 'package:teqbaetext/core/store.dart';

class FakeApi implements Api {
  FakeApi({
    Employee? employee,
    List<DayRecord>? history,
    List<LeaveRequest>? leaves,
    this.balance = 10,
  }) : employee =
           employee ??
           const Employee(
             id: 'EMP-1',
             name: 'Test Employee',
             department: 'Engineering',
             officeLat: 9.9312,
             officeLng: 76.2673,
             radiusM: 200,
             utcOffsetMin: 330,
           ),
       history = history ?? [],
       leaves = leaves ?? [];

  Employee employee;
  List<DayRecord> history;
  List<LeaveRequest> leaves;
  int balance;

  final List<AttendanceEvent> postedEvents = [];
  final Set<String> acceptedIds = {};
  bool failNextPostEventWithTimeout = false;
  bool acceptBeforeTimeout = false;
  ApiRejected? rejectNextPostEvent;

  @override
  Future<Employee> me() async => employee;

  @override
  Future<List<DayRecord>> attendance(String month) async =>
      history.where((r) => r.date.startsWith(month)).toList();

  @override
  Future<void> postEvent(AttendanceEvent event) async {
    if (rejectNextPostEvent != null) {
      final err = rejectNextPostEvent!;
      rejectNextPostEvent = null;
      throw err;
    }
    if (failNextPostEventWithTimeout) {
      failNextPostEventWithTimeout = false;
      if (acceptBeforeTimeout) {
        if (acceptedIds.add(event.id)) {
          postedEvents.add(event);
        }
      }
      throw ApiUnavailable('The server took too long to respond.');
    }
    // Server-side idempotency: only record once per event.id.
    if (acceptedIds.add(event.id)) {
      postedEvents.add(event);
    }
  }

  @override
  Future<int> leaveBalance() async => balance;

  @override
  Future<List<LeaveRequest>> leaveRequests() async => leaves;

  @override
  Future<LeaveRequest> postLeave(Map<String, String> body) async {
    final created = LeaveRequest(
      body['id']!,
      body['type']!,
      body['start']!,
      body['end']!,
      body['reason']!,
      'Pending',
    );
    leaves = [...leaves, created];
    return created;
  }
}

void main() {
  const emp = Employee(
    id: 'EMP-1',
    name: 'Test Employee',
    department: 'Engineering',
    officeLat: 9.9312,
    officeLng: 76.2673,
    radiusM: 200,
    utcOffsetMin: 330,
  );

  group('Attendance rules', () {
    test('check-out without check-in is rejected', () async {
      final api = FakeApi(employee: emp);
      final repo = Repository(
        api,
        MemoryStore(AppData()..employee = emp),
        clock: () => DateTime.utc(2026, 5, 10, 4, 0),
      );
      await repo.load();

      await expectLater(
        repo.record(
          EventType.checkOut,
          lat: emp.officeLat,
          lng: emp.officeLng,
          accuracyM: 5,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Check in before checking out'),
          ),
        ),
      );
      expect(repo.data.events, isEmpty);
    });

    test('repeated check-in or retry after timeout does not create duplicates',
        () async {
      final api = FakeApi(employee: emp);
      var currentTime = DateTime.utc(2026, 5, 10, 4, 0);
      final repo = Repository(
        api,
        MemoryStore(AppData()..employee = emp),
        clock: () => currentTime,
      );
      await repo.load();

      await repo.record(
        EventType.checkIn,
        lat: emp.officeLat,
        lng: emp.officeLng,
        accuracyM: 5,
      );

      // Second check-in on the same day is rejected locally.
      await expectLater(
        repo.record(
          EventType.checkIn,
          lat: emp.officeLat,
          lng: emp.officeLng,
          accuracyM: 5,
        ),
        throwsA(isA<StateError>()),
      );
      expect(repo.data.events.length, 1);

      // Simulate server accepting the event but client timing out.
      api.failNextPostEventWithTimeout = true;
      api.acceptBeforeTimeout = true;
      await expectLater(repo.sync(), throwsA(isA<ApiUnavailable>()));
      expect(repo.data.events.single.status, SyncStatus.pending);
      expect(api.postedEvents.length, 1);

      // Retry sync: same idempotency key is sent, server deduplicates, client marks synced.
      await repo.sync();
      expect(repo.data.events.single.status, SyncStatus.synced);
      expect(api.postedEvents.length, 1);
    });

    test('outside geofence is rejected', () async {
      final api = FakeApi(employee: emp);
      final repo = Repository(
        api,
        MemoryStore(AppData()..employee = emp),
        clock: () => DateTime.utc(2026, 5, 10, 4, 0),
      );
      await repo.load();

      await expectLater(
        repo.record(
          EventType.checkIn,
          lat: emp.officeLat + 0.0045, // ~500m away
          lng: emp.officeLng,
          accuracyM: 5,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('200 m'),
          ),
        ),
      );
    });
  });

  group('Offline persistence & ordered sync', () {
    test('pending attendance survives FileStore reload and syncs in order',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('rebs_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final storePath = '${tempDir.path}/workspace.json';

      var clockTime = DateTime.utc(2026, 5, 10, 4, 0);
      final api1 = FakeApi(employee: emp);
      final repo1 = Repository(
        api1,
        FileStore(storePath),
        clock: () => clockTime,
      );
      repo1.data.employee = emp;
      await repo1.store.save(repo1.data);

      await repo1.record(
        EventType.checkIn,
        lat: emp.officeLat,
        lng: emp.officeLng,
        accuracyM: 5,
      );
      clockTime = DateTime.utc(2026, 5, 10, 12, 30);
      await repo1.record(
        EventType.checkOut,
        lat: emp.officeLat,
        lng: emp.officeLng,
        accuracyM: 5,
      );
      expect(repo1.data.events.length, 2);
      expect(
        repo1.data.events.every((e) => e.status == SyncStatus.pending),
        isTrue,
      );

      // Simulate app restart by creating a new Repository + FileStore at the same path.
      final api2 = FakeApi(employee: emp);
      final repo2 = Repository(
        api2,
        FileStore(storePath),
        clock: () => clockTime,
      );
      await repo2.load();
      expect(repo2.data.events.length, 2);
      expect(repo2.data.events[0].type, EventType.checkIn);
      expect(repo2.data.events[1].type, EventType.checkOut);
      expect(repo2.data.events[0].status, SyncStatus.pending);
      expect(repo2.data.events[1].status, SyncStatus.pending);

      // Sync now sends check-in before check-out.
      await repo2.sync();
      expect(api2.postedEvents.length, 2);
      expect(api2.postedEvents[0].type, EventType.checkIn);
      expect(api2.postedEvents[1].type, EventType.checkOut);
      expect(
        repo2.data.events.every((e) => e.status == SyncStatus.synced),
        isTrue,
      );
    });
  });

  group('Leave validation rules', () {
    test('overlapping leave dates with Pending or Approved are rejected', () {
      const existing = [
        LeaveRequest(
          'l1',
          'casual',
          '2026-05-12',
          '2026-05-14',
          'Family event out of station.',
          'Pending',
        ),
        LeaveRequest(
          'l2',
          'sick',
          '2026-05-20',
          '2026-05-20',
          'Medical checkup appointment.',
          'Rejected',
        ),
      ];

      final overlapError = leaveError(
        start: '2026-05-13',
        end: '2026-05-15',
        reason: 'Another personal trip planned.',
        today: '2026-05-10',
        balance: 10,
        existing: existing,
      );
      expect(overlapError, contains('Overlaps'));

      // Rejected request should not block re-applying for the same date.
      final allowedAfterRejected = leaveError(
        start: '2026-05-20',
        end: '2026-05-20',
        reason: 'Rescheduled medical checkup.',
        today: '2026-05-10',
        balance: 10,
        existing: existing,
      );
      expect(allowedAfterRejected, isNull);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teqbaetext/app_controller.dart';
import 'package:teqbaetext/core/api.dart';
import 'package:teqbaetext/core/location.dart';
import 'package:teqbaetext/core/models.dart';
import 'package:teqbaetext/core/repository.dart';
import 'package:teqbaetext/core/store.dart';
import 'package:teqbaetext/ui/app.dart';

class _WidgetFakeApi implements Api {
  _WidgetFakeApi({this.failNetwork = false});

  final bool failNetwork;

  @override
  Future<Employee> me() async {
    if (failNetwork) throw ApiUnavailable('Cannot reach the server.');
    return const Employee(
      id: 'EMP-1042',
      name: 'Arjun Menon',
      department: 'Engineering',
      officeLat: 9.9312,
      officeLng: 76.2673,
      radiusM: 200,
      utcOffsetMin: 330,
    );
  }

  @override
  Future<List<DayRecord>> attendance(String month) async => [];

  @override
  Future<void> postEvent(AttendanceEvent event) async {
    if (failNetwork) throw ApiUnavailable('Cannot reach the server.');
  }

  @override
  Future<int> leaveBalance() async => 12;

  @override
  Future<List<LeaveRequest>> leaveRequests() async => [];

  @override
  Future<LeaveRequest> postLeave(Map<String, String> body) async =>
      throw UnimplementedError();
}

class _FakeLocation implements LocationService {
  @override
  Future<Fix> current() async => const Fix(9.9312, 76.2673, 5);

  @override
  Future<void> openSettings(SettingsTarget target) async {}
}

void main() {
  testWidgets('shows loading state then offline & pending-sync banners',
      (WidgetTester tester) async {
    final data = AppData()
      ..employee = const Employee(
        id: 'EMP-1042',
        name: 'Arjun Menon',
        department: 'Engineering',
        officeLat: 9.9312,
        officeLng: 76.2673,
        radiusM: 200,
        utcOffsetMin: 330,
      )
      ..balance = 12
      ..events = [
        AttendanceEvent(
          id: 'evt-1',
          type: EventType.checkIn,
          at: DateTime.utc(2026, 5, 10, 4, 0),
          lat: 9.9312,
          lng: 76.2673,
          accuracyM: 5,
          status: SyncStatus.pending,
        ),
      ];

    final repo = Repository(
      _WidgetFakeApi(failNetwork: true),
      MemoryStore(data),
      clock: () => DateTime.utc(2026, 5, 10, 5, 0),
    );
    final controller = AppController(repo, _FakeLocation());

    await tester.pumpWidget(RebsApp(controller));
    // Initial loading spinner before start() loads cached store.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await controller.start();
    await tester.pump();

    // Offline banner + Pending sync banner + Checked In status are visible.
    expect(find.textContaining('Offline.'), findsOneWidget);
    expect(find.text('1 pending sync'), findsOneWidget);
    expect(find.text('Checked In'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Pending sync'), 200);
    expect(find.text('Pending sync'), findsOneWidget);
  });
}

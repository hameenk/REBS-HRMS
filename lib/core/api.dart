import 'models.dart';

/// Outcome unknown or temporary: keep the data and retry later.
class ApiUnavailable implements Exception {
  ApiUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The server refused the request. Retrying will not help.
class ApiRejected implements Exception {
  ApiRejected(this.code, this.message);
  final String code, message;
  @override
  String toString() => message;
}

abstract class Api {
  Future<Employee> me();
  Future<List<DayRecord>> attendance(String month);
  Future<void> postEvent(AttendanceEvent event);
  Future<int> leaveBalance();
  Future<List<LeaveRequest>> leaveRequests();
  Future<LeaveRequest> postLeave(Map<String, String> body);
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/api.dart';
import '../core/models.dart';

class HttpApi implements Api {
  HttpApi(this.baseUrl, {this.timeout = const Duration(seconds: 8)});

  String baseUrl;
  final Duration timeout;
  late final HttpClient _client = HttpClient()..connectionTimeout = timeout;

  Future<dynamic> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    try {
      return await () async {
        final req = await _client.openUrl(method, Uri.parse('$baseUrl$path'));
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.headers.set('Idempotency-Key', body['id'] as String);
          final bytes = utf8.encode(jsonEncode(body));
          req.contentLength = bytes.length; // no chunked encoding
          req.add(bytes);
        }
        final res = await req.close();
        final text = await utf8.decodeStream(res);
        final code = res.statusCode;
        if (code >= 200 && code < 300) return jsonDecode(text);
        // Only these mean "refused". Anything else (5xx, 404 from a wrong URL,
        // 400, 401, 429...) must never discard a pending event.
        if (code == 409 || code == 422) {
          final error = jsonDecode(text)['error'];
          throw ApiRejected(error['code'], error['message']);
        }
        throw ApiUnavailable('Server error ($code).');
      }().timeout(timeout);
    } on ApiRejected {
      rethrow;
    } on ApiUnavailable {
      rethrow;
    } on TimeoutException {
      throw ApiUnavailable('The server took too long to respond.');
    } on IOException {
      throw ApiUnavailable('Cannot reach the server.');
    } on FormatException {
      throw ApiUnavailable('The server sent an unreadable response.');
    }
  }

  List<T> _list<T>(dynamic j, T Function(Map<String, dynamic>) f) => [
    for (final e in j as List) f(e as Map<String, dynamic>),
  ];

  @override
  Future<Employee> me() async =>
      Employee.fromJson(await _send('GET', '/employee/me'));

  @override
  Future<List<DayRecord>> attendance(String month) async =>
      _list(await _send('GET', '/attendance?month=$month'), DayRecord.fromJson);

  @override
  Future<void> postEvent(AttendanceEvent event) =>
      _send('POST', '/attendance/events', event.toWire());

  @override
  Future<int> leaveBalance() async =>
      (await _send('GET', '/leave/balance'))['available'] as int;

  @override
  Future<List<LeaveRequest>> leaveRequests() async =>
      _list(await _send('GET', '/leave/requests'), LeaveRequest.fromJson);

  @override
  Future<LeaveRequest> postLeave(Map<String, String> body) async =>
      LeaveRequest.fromJson(await _send('POST', '/leave/requests', body));
}

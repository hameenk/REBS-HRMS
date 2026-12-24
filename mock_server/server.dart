import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Local mock HTTP API server for REBS HRMS.
///
/// Run with:
///   dart run mock_server/server.dart [--port=8080] [--scenario=success]
///
/// Supported scenarios (switchable at runtime via POST /_scenario):
///   - success              Normal responses (default)
///   - slow                 3s artificial delay before normal response
///   - timeout              12s delay (triggers client 8s timeout) without saving
///   - timeout_after_accept Saves the event on server, then delays 12s before responding
///   - server_error         Returns HTTP 500 on API endpoints
///   - duplicate_conflict   Returns HTTP 409 on POST /attendance/events
///   - leave_rejected       Returns HTTP 422 on POST /leave/requests
Future<void> main(List<String> args) async {
  var port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  var initialScenario = 'success';
  for (final arg in args) {
    if (arg.startsWith('--port=')) {
      port = int.tryParse(arg.substring(7)) ?? port;
    } else if (arg.startsWith('--scenario=')) {
      initialScenario = arg.substring(11);
    }
  }

  final state = MockServerState(scenario: initialScenario);
  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln(
    'REBS Mock API listening on http://0.0.0.0:$port '
    '(scenario: ${state.scenario})',
  );
  stdout.writeln('Emulator URL: http://10.0.2.2:$port');
  stdout.writeln(
    'Switch scenario: curl -X POST http://localhost:$port/_scenario '
    '-H "Content-Type: application/json" -d "{\\"scenario\\":\\"slow\\"}"',
  );

  await for (final req in server) {
    unawaited(_handleRequest(req, state));
  }
}

Future<void> _handleRequest(HttpRequest req, MockServerState state) async {
  final res = req.response;
  res.headers.set('Access-Control-Allow-Origin', '*');
  res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.headers.set(
    'Access-Control-Allow-Headers',
    'Content-Type, Idempotency-Key',
  );
  if (req.method == 'OPTIONS') {
    res.statusCode = 204;
    await res.close();
    return;
  }

  final path = req.uri.path;
  final bodyText = await utf8.decodeStream(req);
  Map<String, dynamic>? body;
  if (bodyText.isNotEmpty) {
    try {
      body = jsonDecode(bodyText) as Map<String, dynamic>;
    } catch (_) {
      await _json(res, 400, {
        'error': {'code': 'INVALID_JSON', 'message': 'Malformed JSON body.'},
      });
      return;
    }
  }

  stdout.writeln(
    '[${DateTime.now().toIso8601String()}] ${req.method} ${req.uri}',
  );

  // Control endpoints (never delayed or errored by scenario)
  if (path == '/_scenario' && req.method == 'GET') {
    await _json(res, 200, {'scenario': state.scenario});
    return;
  }
  if (path == '/_scenario' && req.method == 'POST') {
    final next = body?['scenario'] as String?;
    if (next == null || !MockServerState.scenarios.contains(next)) {
      await _json(res, 400, {
        'error': {
          'code': 'INVALID_SCENARIO',
          'message': 'Valid scenarios: ${MockServerState.scenarios.join(', ')}',
        },
      });
      return;
    }
    state.scenario = next;
    stdout.writeln('Scenario switched to: $next');
    await _json(res, 200, {'scenario': state.scenario});
    return;
  }
  if (path == '/_reset' && req.method == 'POST') {
    state.reset();
    stdout.writeln('Mock server state reset.');
    await _json(res, 200, {'reset': true, 'scenario': state.scenario});
    return;
  }

  // Apply scenario delays/errors
  switch (state.scenario) {
    case 'slow':
      await Future<void>.delayed(const Duration(seconds: 3));
    case 'timeout':
      await Future<void>.delayed(const Duration(seconds: 12));
      return _safeClose(res);
    case 'server_error':
      await _json(res, 500, {
        'error': {
          'code': 'INTERNAL_ERROR',
          'message': 'Simulated server error (500).',
        },
      });
      return;
  }

  if (req.method == 'GET' && path == '/employee/me') {
    await _json(res, 200, state.employee);
    return;
  }

  if (req.method == 'GET' && path == '/attendance') {
    final month =
        req.uri.queryParameters['month'] ?? state.todayDate().substring(0, 7);
    final records = state.attendanceForMonth(month);
    await _json(res, 200, records);
    return;
  }

  if (req.method == 'POST' && path == '/attendance/events') {
    if (state.scenario == 'duplicate_conflict') {
      await _json(res, 409, {
        'error': {
          'code': 'ALREADY_EXISTS',
          'message': 'Attendance already exists for this day.',
        },
      });
      return;
    }

    final result = state.handleAttendanceEvent(
      body ?? const {},
      idempotencyKey: req.headers.value('Idempotency-Key'),
    );

    if (state.scenario == 'timeout_after_accept') {
      stdout.writeln(
        'timeout_after_accept: event saved on server, delaying response 12s...',
      );
      await Future<void>.delayed(const Duration(seconds: 12));
      return _safeClose(res);
    }

    await _json(res, result.statusCode, result.body);
    return;
  }

  if (req.method == 'GET' && path == '/leave/balance') {
    await _json(res, 200, {'available': state.leaveBalance});
    return;
  }

  if (req.method == 'GET' && path == '/leave/requests') {
    await _json(res, 200, state.leaves);
    return;
  }

  if (req.method == 'POST' && path == '/leave/requests') {
    if (state.scenario == 'leave_rejected') {
      await _json(res, 422, {
        'error': {
          'code': 'LEAVE_POLICY_VIOLATION',
          'message': 'Team capacity limit reached for the selected dates.',
        },
      });
      return;
    }
    final result = state.handleLeaveRequest(
      body ?? const {},
      idempotencyKey: req.headers.value('Idempotency-Key'),
    );
    await _json(res, result.statusCode, result.body);
    return;
  }

  await _json(res, 404, {
    'error': {'code': 'NOT_FOUND', 'message': 'Unknown endpoint: $path'},
  });
}

Future<void> _json(HttpResponse res, int statusCode, Object payload) async {
  try {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(payload));
    await res.close();
  } catch (_) {
    // Client may have closed connection on timeout.
  }
}

Future<void> _safeClose(HttpResponse res) async {
  try {
    await res.close();
  } catch (_) {}
}

class MockResponse {
  const MockResponse(this.statusCode, this.body);
  final int statusCode;
  final Object body;
}

class MockServerState {
  MockServerState({this.scenario = 'success'}) {
    reset();
  }

  static const scenarios = {
    'success',
    'slow',
    'timeout',
    'timeout_after_accept',
    'server_error',
    'duplicate_conflict',
    'leave_rejected',
  };

  String scenario;
  late Map<String, dynamic> employee;
  late Map<String, Map<String, dynamic>> attendanceByDate;
  late Map<String, MockResponse> processedEvents;
  late Map<String, MockResponse> processedLeaves;
  late List<Map<String, dynamic>> leaves;
  late int leaveBalance;

  void reset() {
    final lat =
        double.tryParse(Platform.environment['OFFICE_LAT'] ?? '') ?? 11.078115;
    final lng =
        double.tryParse(Platform.environment['OFFICE_LNG'] ?? '') ?? 76.097669;
    final radiusM =
        double.tryParse(Platform.environment['OFFICE_RADIUS_M'] ?? '') ?? 200.0;
    final offsetMin =
        int.tryParse(Platform.environment['UTC_OFFSET_MIN'] ?? '') ?? 330;

    employee = {
      'id': 'EMP-1042',
      'name': 'Arjun Menon',
      'department': 'Engineering',
      'office': {'lat': lat, 'lng': lng, 'radiusM': radiusM},
      'utcOffsetMin': offsetMin,
    };

    attendanceByDate = {};
    processedEvents = {};
    processedLeaves = {};
    leaveBalance = 12;
    leaves = [];
  }

  int get _offsetMin => employee['utcOffsetMin'] as int;

  DateTime _companyNow() =>
      DateTime.now().toUtc().add(Duration(minutes: _offsetMin));

  String _dateKey(DateTime d) => d.toIso8601String().substring(0, 10);

  String todayDate() => _dateKey(_companyNow());

  List<Map<String, dynamic>> attendanceForMonth(String month) {
    final list =
        attendanceByDate.values
            .where((r) => (r['date'] as String).startsWith(month))
            .toList()
          ..sort(
            (a, b) => (b['date'] as String).compareTo(a['date'] as String),
          );
    return list;
  }

  MockResponse handleAttendanceEvent(
    Map<String, dynamic> body, {
    String? idempotencyKey,
  }) {
    final id = (body['id'] as String?) ?? idempotencyKey;
    if (id == null || id.isEmpty) {
      return const MockResponse(422, {
        'error': {'code': 'MISSING_ID', 'message': 'Event id is required.'},
      });
    }
    final cached = processedEvents[id];
    if (cached != null) return cached;

    final type = body['type'] as String?;
    final occurredAtStr = body['occurredAt'] as String?;
    final lat = (body['lat'] as num?)?.toDouble();
    final lng = (body['lng'] as num?)?.toDouble();
    if (type == null || occurredAtStr == null || lat == null || lng == null) {
      return const MockResponse(422, {
        'error': {
          'code': 'INVALID_PAYLOAD',
          'message': 'type, occurredAt, lat, and lng are required.',
        },
      });
    }

    final office = employee['office'] as Map<String, dynamic>;
    final dist = _distanceM(
      (office['lat'] as num).toDouble(),
      (office['lng'] as num).toDouble(),
      lat,
      lng,
    );
    final radiusM = (office['radiusM'] as num).toDouble();
    if (dist > radiusM) {
      final resp = MockResponse(422, {
        'error': {
          'code': 'OUTSIDE_GEOFENCE',
          'message':
              'Outside office geofence (${dist.round()} m > ${radiusM.round()} m).',
        },
      });
      processedEvents[id] = resp;
      return resp;
    }

    final occurredAt = DateTime.parse(occurredAtStr).toUtc();
    final date = _dateKey(occurredAt.add(Duration(minutes: _offsetMin)));
    final existing = attendanceByDate[date];

    if (type == 'check_in') {
      if (existing != null && existing['checkIn'] != null) {
        final resp = const MockResponse(409, {
          'error': {
            'code': 'ALREADY_CHECKED_IN',
            'message': 'Attendance already exists for today.',
          },
        });
        processedEvents[id] = resp;
        return resp;
      }
      attendanceByDate[date] = {
        'date': date,
        'checkIn': occurredAt.toIso8601String(),
        'checkOut': existing?['checkOut'],
      };
    } else if (type == 'check_out') {
      if (existing == null || existing['checkIn'] == null) {
        final resp = const MockResponse(422, {
          'error': {
            'code': 'NOT_CHECKED_IN',
            'message': 'Check in before checking out.',
          },
        });
        processedEvents[id] = resp;
        return resp;
      }
      if (existing['checkOut'] != null) {
        final resp = const MockResponse(409, {
          'error': {
            'code': 'ALREADY_CHECKED_OUT',
            'message': 'Already checked out today.',
          },
        });
        processedEvents[id] = resp;
        return resp;
      }
      final checkInAt = DateTime.parse(existing['checkIn'] as String).toUtc();
      if (occurredAt.isBefore(checkInAt)) {
        final resp = const MockResponse(422, {
          'error': {
            'code': 'INVALID_ORDER',
            'message': 'Check-out time cannot be earlier than check-in.',
          },
        });
        processedEvents[id] = resp;
        return resp;
      }
      attendanceByDate[date] = {
        'date': date,
        'checkIn': existing['checkIn'],
        'checkOut': occurredAt.toIso8601String(),
      };
    } else {
      return const MockResponse(422, {
        'error': {'code': 'INVALID_TYPE', 'message': 'Invalid event type.'},
      });
    }

    final resp = MockResponse(201, {
      'id': id,
      'type': type,
      'date': date,
      'status': 'accepted',
    });
    processedEvents[id] = resp;
    return resp;
  }

  MockResponse handleLeaveRequest(
    Map<String, dynamic> body, {
    String? idempotencyKey,
  }) {
    final id = (body['id'] as String?) ?? idempotencyKey;
    if (id == null || id.isEmpty) {
      return const MockResponse(422, {
        'error': {'code': 'MISSING_ID', 'message': 'Request id is required.'},
      });
    }
    final cached = processedLeaves[id];
    if (cached != null) return cached;

    final type = body['type'] as String? ?? '';
    final start = body['start'] as String? ?? '';
    final end = body['end'] as String? ?? '';
    final reason = body['reason'] as String? ?? '';
    final today = todayDate();

    if (type != 'casual' && type != 'sick') {
      return const MockResponse(422, {
        'error': {
          'code': 'INVALID_TYPE',
          'message': 'Leave type must be casual or sick.',
        },
      });
    }
    if (start.compareTo(today) < 0) {
      return const MockResponse(422, {
        'error': {
          'code': 'PAST_START_DATE',
          'message': 'Start date cannot be in the past.',
        },
      });
    }
    if (end.compareTo(start) < 0) {
      return const MockResponse(422, {
        'error': {
          'code': 'INVALID_RANGE',
          'message': 'End date cannot be before start date.',
        },
      });
    }
    if (reason.replaceAll(RegExp(r'\s'), '').length < 10) {
      return const MockResponse(422, {
        'error': {
          'code': 'REASON_TOO_SHORT',
          'message':
              'Reason needs at least 10 characters, not counting spaces.',
        },
      });
    }

    final days =
        DateTime.parse('${end}T00:00:00Z')
            .difference(DateTime.parse('${start}T00:00:00Z'))
            .inDays +
        1;
    if (days > leaveBalance) {
      return MockResponse(422, {
        'error': {
          'code': 'INSUFFICIENT_BALANCE',
          'message':
              'Requested $days days exceeds available balance ($leaveBalance).',
        },
      });
    }

    for (final l in leaves) {
      if (l['status'] != 'Rejected' &&
          start.compareTo(l['end'] as String) <= 0 &&
          end.compareTo(l['start'] as String) >= 0) {
        return MockResponse(422, {
          'error': {
            'code': 'OVERLAPPING_LEAVE',
            'message':
                'Overlaps existing ${l['status']} leave ${l['start']} to ${l['end']}.',
          },
        });
      }
    }

    final created = {
      'id': id,
      'type': type,
      'start': start,
      'end': end,
      'reason': reason,
      'status': 'Pending',
    };
    leaves.add(created);
    leaveBalance -= days;
    final resp = MockResponse(201, created);
    processedLeaves[id] = resp;
    return resp;
  }

  static double _distanceM(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    double rad(double d) => d * pi / 180;
    final a =
        pow(sin(rad(lat2 - lat1) / 2), 2) +
        cos(rad(lat1)) * cos(rad(lat2)) * pow(sin(rad(lng2 - lng1) / 2), 2);
    return 2 * r * asin(sqrt(a));
  }
}

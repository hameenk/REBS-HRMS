enum EventType { checkIn, checkOut }

enum SyncStatus { pending, synced, rejected }

DateTime? _time(Object? v) =>
    v == null ? null : DateTime.parse(v as String).toUtc();

class Employee {
  const Employee({
    required this.id,
    required this.name,
    required this.department,
    required this.officeLat,
    required this.officeLng,
    required this.radiusM,
    required this.utcOffsetMin,
  });

  final String id, name, department;
  final double officeLat, officeLng, radiusM;

  /// Company timezone as a fixed UTC offset (no daylight saving).
  final int utcOffsetMin;

  factory Employee.fromJson(Map<String, dynamic> j) => Employee(
    id: j['id'],
    name: j['name'],
    department: j['department'],
    officeLat: (j['office']['lat'] as num).toDouble(),
    officeLng: (j['office']['lng'] as num).toDouble(),
    radiusM: (j['office']['radiusM'] as num).toDouble(),
    utcOffsetMin: j['utcOffsetMin'],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'department': department,
    'office': {'lat': officeLat, 'lng': officeLng, 'radiusM': radiusM},
    'utcOffsetMin': utcOffsetMin,
  };
}

class AttendanceEvent {
  AttendanceEvent({
    required this.id,
    required this.type,
    required this.at,
    required this.lat,
    required this.lng,
    required this.accuracyM,
    this.status = SyncStatus.pending,
    this.reason,
  });

  /// Client-generated UUID. It is the idempotency key and never changes on retry.
  final String id;
  final EventType type;
  final DateTime at;
  final double lat, lng, accuracyM;
  SyncStatus status;
  String? reason;

  Map<String, dynamic> toWire() => {
    'id': id,
    'type': type == EventType.checkIn ? 'check_in' : 'check_out',
    'occurredAt': at.toUtc().toIso8601String(),
    'lat': lat,
    'lng': lng,
    'accuracyM': accuracyM,
  };

  Map<String, dynamic> toJson() => {
    ...toWire(),
    'status': status.name,
    'reason': reason,
  };

  factory AttendanceEvent.fromJson(Map<String, dynamic> j) => AttendanceEvent(
    id: j['id'],
    type: j['type'] == 'check_in' ? EventType.checkIn : EventType.checkOut,
    at: _time(j['occurredAt'])!,
    lat: (j['lat'] as num).toDouble(),
    lng: (j['lng'] as num).toDouble(),
    accuracyM: (j['accuracyM'] as num).toDouble(),
    status: SyncStatus.values.byName(j['status']),
    reason: j['reason'],
  );
}

class DayRecord {
  const DayRecord(this.date, this.checkIn, this.checkOut);

  /// Company-local date, YYYY-MM-DD.
  final String date;
  final DateTime? checkIn, checkOut;

  factory DayRecord.fromJson(Map<String, dynamic> j) =>
      DayRecord(j['date'], _time(j['checkIn']), _time(j['checkOut']));

  Map<String, dynamic> toJson() => {
    'date': date,
    'checkIn': checkIn?.toIso8601String(),
    'checkOut': checkOut?.toIso8601String(),
  };
}

class LeaveRequest {
  const LeaveRequest(
    this.id,
    this.type,
    this.start,
    this.end,
    this.reason,
    this.status,
  );

  /// type: casual | sick. status: Pending | Approved | Rejected.
  final String id, type, start, end, reason, status;

  factory LeaveRequest.fromJson(Map<String, dynamic> j) => LeaveRequest(
    j['id'],
    j['type'],
    j['start'],
    j['end'],
    j['reason'],
    j['status'],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'start': start,
    'end': end,
    'reason': reason,
    'status': status,
  };
}

class AppData {
  Employee? employee;
  List<DayRecord> history = [];
  List<LeaveRequest> leaves = [];
  List<AttendanceEvent> events = []; // creation order = sync order
  int? balance;
  DateTime? fetchedAt;
  String? serverUrl;
  String? locationMode;

  AppData();

  factory AppData.fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) => [
      for (final e in j[k] as List) f(e as Map<String, dynamic>),
    ];
    return AppData()
      ..employee = j['employee'] == null
          ? null
          : Employee.fromJson(j['employee'])
      ..history = list('history', DayRecord.fromJson)
      ..leaves = list('leaves', LeaveRequest.fromJson)
      ..events = list('events', AttendanceEvent.fromJson)
      ..balance = j['balance']
      ..fetchedAt = _time(j['fetchedAt'])
      ..serverUrl = j['serverUrl'] as String?
      ..locationMode = j['locationMode'] as String?;
  }

  Map<String, dynamic> toJson() => {
    'employee': employee?.toJson(),
    'history': [for (final r in history) r.toJson()],
    'leaves': [for (final l in leaves) l.toJson()],
    'events': [for (final e in events) e.toJson()],
    'balance': balance,
    'fetchedAt': fetchedAt?.toIso8601String(),
    'serverUrl': serverUrl,
    'locationMode': locationMode,
  };
}

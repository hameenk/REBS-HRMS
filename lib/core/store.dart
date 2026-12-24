import 'dart:convert';
import 'dart:io';

import 'models.dart';

abstract class Store {
  Future<AppData> load();
  Future<void> save(AppData data);
}

/// One JSON document, replaced atomically (write temp file, then rename).
class FileStore implements Store {
  FileStore(this.path);
  final String path;
  Future<void> _queue = Future.value();

  @override
  Future<AppData> load() async {
    final file = File(path);
    if (!await file.exists()) return AppData();
    try {
      return AppData.fromJson(jsonDecode(await file.readAsString()));
    } on Object {
      // Keep the unreadable file: it may hold unsynced attendance.
      await file.rename(
        '$path.corrupt-${DateTime.now().millisecondsSinceEpoch}',
      );
      return AppData();
    }
  }

  @override
  Future<void> save(AppData data) {
    final json = jsonEncode(data.toJson()); // snapshot now
    final write = _queue.then((_) async {
      final tmp = File('$path.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(path);
    });
    _queue = write.catchError((_) {});
    return write;
  }
}

class MemoryStore implements Store {
  MemoryStore([AppData? data]) : data = data ?? AppData();
  AppData data;
  @override
  Future<AppData> load() async => data;
  @override
  Future<void> save(AppData d) async => data = d;
}

import 'package:flutter/foundation.dart';

import 'core/api.dart';
import 'core/location.dart';
import 'core/models.dart';
import 'core/repository.dart';
import 'core/rules.dart';

class Problem {
  Problem(this.message, [this.settings]);
  final String message;
  final SettingsTarget? settings;
}

/// UI state. ChangeNotifier is enough for one employee and two screens.
class AppController extends ChangeNotifier {
  AppController(
    this.repo,
    this.location, {
    this.onServerUrl,
    this.onLocationMode,
  });

  final Repository repo;
  final LocationService location;
  final void Function(String url)? onServerUrl;
  final void Function(String mode)? onLocationMode;

  bool loading = true, refreshing = false, punching = false, offline = false;
  String? problem; // why the last refresh failed

  Future<void>? _running;
  bool _again = false;

  AppData get data => repo.data;

  Future<void> start() async {
    await repo.load();
    if (data.serverUrl != null) {
      onServerUrl?.call(data.serverUrl!);
    }
    if (data.locationMode != null) {
      onLocationMode?.call(data.locationMode!);
    }
    // Show cached data at once; spin only when there is none.
    if (data.employee != null) loading = false;
    notifyListeners();
    await refresh();
    loading = false;
    notifyListeners();
  }

  /// Syncs pending events, then reloads. A call made during a run adds one more.
  Future<void> refresh() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _refresh().whenComplete(() => _running = null);
  }

  Future<void> _refresh() async {
    refreshing = true;
    notifyListeners();
    try {
      do {
        _again = false;
        await repo.refresh();
        offline = false;
        problem = null;
      } while (_again);
    } on ApiUnavailable catch (e) {
      offline = true;
      problem = e.message;
    } catch (e) {
      problem = 'Could not refresh: $e';
    }
    refreshing = false;
    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    data.serverUrl = url;
    onServerUrl?.call(url);
    await repo.store.save(data);
    await refresh();
  }

  Future<void> setLocationMode(String mode) async {
    data.locationMode = mode;
    onLocationMode?.call(mode);
    notifyListeners();
    await repo.store.save(data);
  }

  void networkLost() {
    offline = true;
    problem = 'No network connection.';
    notifyListeners();
  }

  Future<Problem?> punch(EventType type) async {
    if (punching) return null;
    punching = true;
    notifyListeners();
    try {
      // Fail fast before asking for GPS.
      final error = attendanceError(data, type, repo.now());
      if (error != null) return Problem(error);
      final fix = await location.current();
      await repo.record(
        type,
        lat: fix.lat,
        lng: fix.lng,
        accuracyM: fix.accuracyM,
      );
    } on LocationFailure catch (e) {
      return Problem(e.message, e.settings);
    } on StateError catch (e) {
      return Problem(e.message);
    } catch (_) {
      return Problem('Could not save on this device. Try again.');
    } finally {
      punching = false;
      notifyListeners();
    }
    refresh(); // not awaited: the event is already safe on disk
    return null;
  }

  /// Returns an error message, or null on success.
  Future<String?> submitLeave(
    String type,
    String start,
    String end,
    String reason,
  ) async {
    try {
      await repo.submitLeave(type, start, end, reason.trim());
    } on StateError catch (e) {
      return e.message;
    } on ApiRejected catch (e) {
      refresh();
      return e.message;
    } on ApiUnavailable catch (e) {
      return '${e.message} Not confirmed; submitting again will not duplicate it.';
    }
    notifyListeners();
    refresh();
    return null;
  }
}

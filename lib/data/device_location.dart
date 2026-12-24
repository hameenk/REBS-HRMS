import 'package:geolocator/geolocator.dart';

import '../core/location.dart';
import '../core/models.dart';

enum SimulatedLocationMode { real, inOffice, outsideOffice }

const _mockLocationEnv = String.fromEnvironment('MOCK_LOCATION');

class DeviceLocation implements LocationService {
  @override
  Future<Fix> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationFailure(
        'Location is turned off. Turn it on and try again.',
        SettingsTarget.location,
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw LocationFailure(
        'Location permission is needed to record attendance.',
      );
    }
    if (permission == LocationPermission.deniedForever) {
      throw LocationFailure(
        'Location permission is blocked. Allow it in app settings.',
        SettingsTarget.app,
      );
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return Fix(p.latitude, p.longitude, p.accuracy);
    } on Exception {
      throw LocationFailure(
        'Could not get your location. Move near a window and try again.',
      );
    }
  }

  @override
  Future<void> openSettings(SettingsTarget target) async {
    target == SettingsTarget.app
        ? await Geolocator.openAppSettings()
        : await Geolocator.openLocationSettings();
  }
}

/// Wraps [DeviceLocation] with optional simulated GPS coordinates for reviewers.
class ConfigurableLocationService implements LocationService {
  ConfigurableLocationService(this._inner, this._employee)
    : mode = switch (_mockLocationEnv) {
        'in_office' => SimulatedLocationMode.inOffice,
        'outside_office' => SimulatedLocationMode.outsideOffice,
        _ => SimulatedLocationMode.real,
      };

  final LocationService _inner;
  final Employee? Function() _employee;
  SimulatedLocationMode mode;

  @override
  Future<Fix> current() async {
    final e = _employee();
    switch (mode) {
      case SimulatedLocationMode.real:
        return _inner.current();
      case SimulatedLocationMode.inOffice:
        if (e == null) {
          throw LocationFailure('Load employee profile before simulating GPS.');
        }
        return Fix(e.officeLat, e.officeLng, 5);
      case SimulatedLocationMode.outsideOffice:
        if (e == null) {
          throw LocationFailure('Load employee profile before simulating GPS.');
        }
        // ~500 m north of the configured office.
        return Fix(e.officeLat + 0.0045, e.officeLng, 5);
    }
  }

  @override
  Future<void> openSettings(SettingsTarget target) =>
      _inner.openSettings(target);
}

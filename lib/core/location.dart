class Fix {
  const Fix(this.lat, this.lng, this.accuracyM);
  final double lat, lng, accuracyM;
}

enum SettingsTarget { app, location }

class LocationFailure implements Exception {
  LocationFailure(this.message, [this.settings]);
  final String message;
  final SettingsTarget? settings;
}

abstract class LocationService {
  Future<Fix> current();
  Future<void> openSettings(SettingsTarget target);
}

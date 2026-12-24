import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app_controller.dart';
import 'core/repository.dart';
import 'core/store.dart';
import 'data/device_location.dart';
import 'data/http_api.dart';
import 'ui/app.dart';

const _envApiUrl = String.fromEnvironment('API_URL');

String defaultApiUrl() {
  if (_envApiUrl.isNotEmpty) return _envApiUrl;
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux)) {
    return 'http://localhost:8080';
  }
  return 'http://10.0.2.2:8080'; // host machine from Android emulator
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  final httpApi = HttpApi(defaultApiUrl());
  final repo = Repository(
    httpApi,
    FileStore('${dir.path}/workspace.json'),
  );
  final location = ConfigurableLocationService(
    DeviceLocation(),
    () => repo.data.employee,
  );
  final app = AppController(
    repo,
    location,
    onServerUrl: (url) => httpApi.baseUrl = url,
    onLocationMode: (mode) {
      location.mode = SimulatedLocationMode.values.firstWhere(
        (m) => m.name == mode,
        orElse: () => SimulatedLocationMode.real,
      );
    },
  );
  runApp(RebsApp(app));
  await app.start();

  // Both listeners live as long as the process.
  Connectivity().onConnectivityChanged.listen((results) {
    results.contains(ConnectivityResult.none)
        ? app.networkLost()
        : app.refresh();
  });
  AppLifecycleListener(onResume: app.refresh);
}

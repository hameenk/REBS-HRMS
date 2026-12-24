import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../data/device_location.dart';
import '../data/http_api.dart';
import 'common.dart';
import 'dashboard.dart';
import 'leave.dart';

class RebsApp extends StatelessWidget {
  const RebsApp(this.app, {super.key});
  final AppController app;

  ThemeData _theme(Brightness b) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1D4ED8),
      brightness: b,
    );
    final isLight = b == Brightness.light;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          isLight ? const Color(0xFFF4F7FB) : const Color(0xFF0E141B),
      appBarTheme: AppBarTheme(
        backgroundColor: isLight ? Colors.white : scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isLight ? Colors.white : scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isLight ? Colors.white : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isLight
                ? const Color(0xFFE2E8F0)
                : scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight ? const Color(0xFFF8FAFC) : scheme.surfaceContainerLowest,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'REBS Workspace',
    themeMode: ThemeMode.light,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: HomeScreen(app),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.app, {super.key});
  final AppController app;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  Future<void> _editServerUrl(HttpApi api) async {
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _ServerUrlDialog(initialUrl: api.baseUrl),
    );
    if (updated == null || updated.isEmpty || !mounted) return;
    widget.app.setServerUrl(updated);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final ready = app.data.employee != null;
        final loc = app.location;
        final sim = loc is ConfigurableLocationService ? loc : null;
        final api = app.repo.api;
        final httpApi = api is HttpApi ? api : null;

        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [
                Icon(Icons.work_history_outlined, size: 22),
                SizedBox(width: 10),
                Text('REBS HRMS', style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
            actions: [
              if (httpApi != null)
                IconButton(
                  tooltip: 'Server URL',
                  onPressed: () => _editServerUrl(httpApi),
                  icon: const Icon(Icons.dns_outlined),
                ),
              if (sim != null)
                PopupMenuButton<SimulatedLocationMode>(
                  tooltip: 'Location source',
                  icon: Icon(
                    sim.mode == SimulatedLocationMode.real
                        ? Icons.my_location
                        : Icons.edit_location_alt,
                  ),
                  initialValue: sim.mode,
                  onSelected: (m) => app.setLocationMode(m.name),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: SimulatedLocationMode.real,
                      child: Text('Use real GPS'),
                    ),
                    PopupMenuItem(
                      value: SimulatedLocationMode.inOffice,
                      child: Text('Simulate: In office'),
                    ),
                    PopupMenuItem(
                      value: SimulatedLocationMode.outsideOffice,
                      child: Text('Simulate: Outside office (>200 m)'),
                    ),
                  ],
                ),
              IconButton(
                tooltip: 'Sync Now',
                onPressed: app.refreshing ? null : app.refresh,
                icon: const Icon(Icons.sync),
              ),
            ],
          ),
          body: Column(
            children: [
              if (app.refreshing) const LinearProgressIndicator(minHeight: 3),
              if (sim != null && sim.mode != SimulatedLocationMode.real)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: StatusBanner(
                    icon: Icons.edit_location_alt,
                    text: sim.mode == SimulatedLocationMode.inOffice
                        ? 'Simulated GPS: Inside office geofence'
                        : 'Simulated GPS: Outside office geofence (>200 m)',
                    action: 'Use GPS',
                    onAction: () =>
                        app.setLocationMode(SimulatedLocationMode.real.name),
                  ),
                ),
              if (ready && app.problem != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: StatusBanner(
                    icon: app.offline ? Icons.cloud_off : Icons.warning_amber,
                    text:
                        '${app.offline ? 'Offline. ' : ''}${app.problem} '
                        'Showing saved data.',
                    action: 'Retry',
                    onAction: app.refresh,
                  ),
                ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: !ready
                      ? _firstLoad(app, httpApi)
                      : IndexedStack(
                          key: const ValueKey('ready'),
                          index: _tab,
                          children: [Dashboard(app), LeaveScreen(app)],
                        ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: !ready
              ? null
              : NavigationBar(
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.schedule_outlined),
                      selectedIcon: Icon(Icons.schedule),
                      label: 'Attendance',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.event_note_outlined),
                      selectedIcon: Icon(Icons.event_note),
                      label: 'Leave',
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _firstLoad(AppController app, HttpApi? httpApi) {
    if (app.loading || app.refreshing) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Connecting to REBS workspace...'),
          ],
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 48,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Unable to Reach Server',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    app.problem ?? 'No data yet.',
                    textAlign: TextAlign.center,
                  ),
                  if (httpApi != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Target: ${httpApi.baseUrl}\n'
                      'Start mock_server/server.dart on your PC. '
                      'On a physical phone, set your PC LAN IP or run adb reverse.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (httpApi != null) ...[
                        OutlinedButton.icon(
                          onPressed: () => _editServerUrl(httpApi),
                          icon: const Icon(Icons.dns_outlined),
                          label: const Text('Server URL'),
                        ),
                        const SizedBox(width: 12),
                      ],
                      FilledButton.icon(
                        onPressed: app.refresh,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Try again'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ServerUrlDialog extends StatefulWidget {
  const _ServerUrlDialog({required this.initialUrl});
  final String initialUrl;

  @override
  State<_ServerUrlDialog> createState() => _ServerUrlDialogState();
}

class _ServerUrlDialogState extends State<_ServerUrlDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialUrl,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Mock API Server URL'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Server URL',
            hintText: 'http://192.168.1.8:8080',
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              label: const Text('Emulator'),
              onPressed: () => _controller.text = 'http://10.0.2.2:8080',
            ),
            ActionChip(
              label: const Text('Localhost / USB'),
              onPressed: () => _controller.text = 'http://localhost:8080',
            ),
            ActionChip(
              label: const Text('Wi-Fi (192.168.1.8)'),
              onPressed: () => _controller.text = 'http://192.168.1.8:8080',
            ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Save & Retry'),
      ),
    ],
  );
}

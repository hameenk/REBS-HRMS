import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/models.dart';
import '../core/rules.dart';
import 'common.dart';

const _labels = {
  SyncStatus.pending: 'Pending sync',
  SyncStatus.synced: 'Synced',
  SyncStatus.rejected: 'Rejected',
};

class Dashboard extends StatelessWidget {
  const Dashboard(this.app, {super.key});
  final AppController app;

  Future<void> _punch(BuildContext context, EventType type) async {
    final problem = await app.punch(type);
    if (problem == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(problem.message),
        action: problem.settings == null
            ? null
            : SnackBarAction(
                label: 'Open settings',
                onPressed: () => app.location.openSettings(problem.settings!),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = app.data;
    final employee = data.employee!;
    final offset = employee.utcOffsetMin;
    final now = app.repo.now();
    final today = todayRecord(data, now);
    final records = mergedRecords(data).take(5).toList();
    final events = data.events.reversed.take(10).toList();
    final pending = data.events
        .where((e) => e.status == SyncStatus.pending)
        .length;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final status = today.checkOut != null
        ? 'Checked Out'
        : today.checkIn != null
        ? 'Checked In'
        : 'Not Checked In';
    final next = today.checkIn == null ? EventType.checkIn : EventType.checkOut;

    return RefreshIndicator(
      onRefresh: app.refresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (pending > 0)
            StatusBanner(
              icon: Icons.cloud_upload_outlined,
              text: '$pending pending sync',
              action: app.refreshing ? 'Syncing' : 'Sync Now',
              onAction: app.refreshing ? null : app.refresh,
            ),
          AnimatedEntrance(
            delayMs: 0,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: colors.primaryContainer,
                      child: Text(
                        initials(employee.name),
                        style: text.titleMedium?.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            employee.name,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${employee.id} • ${employee.department}',
                            style: text.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    StatusPill(
                      label: app.offline ? 'Offline' : 'Online',
                      color: app.offline
                          ? Colors.orange.shade700
                          : Colors.green.shade700,
                      icon: app.offline ? Icons.cloud_off : Icons.circle,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          AnimatedEntrance(
            delayMs: 70,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeInOut,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: today.checkOut != null
                      ? const [Color(0xFF0F766E), Color(0xFF0D9488)]
                      : today.checkIn != null
                      ? const [Color(0xFF047857), Color(0xFF10B981)]
                      : const [Color(0xFF1E40AF), Color(0xFF2563EB)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: (today.checkIn != null
                            ? const Color(0xFF059669)
                            : const Color(0xFF1D4ED8))
                        .withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Today • ${companyDate(now, offset)}',
                            style: text.labelLarge?.copyWith(
                              color: Colors.white.withValues(alpha: 0.88),
                            ),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          child: Container(
                            key: ValueKey(status),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              status,
                              style: text.labelMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        _MetricColumn(
                          label: 'Check In',
                          value: clockText(today.checkIn, offset),
                          color: Colors.white,
                        ),
                        _MetricColumn(
                          label: 'Check Out',
                          value: clockText(today.checkOut, offset),
                          color: Colors.white,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Worked',
                                style: text.labelMedium?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Elapsed(today, app.repo.now, color: Colors.white),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: app.punching || today.checkOut != null
                          ? null
                          : () => _punch(context, next),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: today.checkIn != null
                            ? const Color(0xFF047857)
                            : const Color(0xFF1E40AF),
                        disabledBackgroundColor: Colors.white.withValues(
                          alpha: 0.24,
                        ),
                        disabledForegroundColor: Colors.white.withValues(
                          alpha: 0.85,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: app.punching
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              today.checkOut != null
                                  ? Icons.check_circle_outline
                                  : next == EventType.checkIn
                                  ? Icons.login
                                  : Icons.logout,
                            ),
                      label: Text(
                        app.punching
                            ? 'Getting location...'
                            : today.checkOut != null
                            ? 'Completed for Today'
                            : next == EventType.checkIn
                            ? 'Check In'
                            : 'Check Out',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          AnimatedEntrance(
            delayMs: 140,
            child: Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: CircleAvatar(
                  backgroundColor: colors.secondaryContainer,
                  child: Icon(
                    Icons.event_available_outlined,
                    color: colors.onSecondaryContainer,
                  ),
                ),
                title: const Text('Available leave balance'),
                subtitle: const Text('Casual & Sick combined'),
                trailing: Text(
                  '${data.balance ?? '--'} days',
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
          const Section('Latest attendance'),
          if (records.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('No attendance records yet.'),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < records.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        records[i].checkOut != null
                            ? Icons.check_circle_outline
                            : Icons.timelapse,
                        color: records[i].checkOut != null
                            ? Colors.green.shade700
                            : colors.primary,
                      ),
                      title: Text(
                        records[i].date,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${clockText(records[i].checkIn, offset)} → '
                        '${clockText(records[i].checkOut, offset)}',
                      ),
                      trailing: Text(
                        durationText(records[i].checkIn, records[i].checkOut),
                        style: text.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (events.isNotEmpty) ...[
            const Section('Actions from this device'),
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < events.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        switch (events[i].status) {
                          SyncStatus.pending => Icons.schedule,
                          SyncStatus.synced => Icons.cloud_done_outlined,
                          SyncStatus.rejected => Icons.error_outline,
                        },
                        color: switch (events[i].status) {
                          SyncStatus.pending => Colors.orange.shade700,
                          SyncStatus.synced => Colors.green.shade700,
                          SyncStatus.rejected => colors.error,
                        },
                      ),
                      title: Text(
                        '${events[i].type == EventType.checkIn ? 'Check in' : 'Check out'} • '
                        '${companyDate(events[i].at, offset)} ${clockText(events[i].at, offset)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [_labels[events[i].status], events[i].reason]
                            .nonNulls
                            .join(': '),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricColumn extends StatelessWidget {
  const _MetricColumn({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: text.labelMedium?.copyWith(
              color: color.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: text.titleLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Worked duration, redrawn while a session is open.
class Elapsed extends StatefulWidget {
  const Elapsed(this.record, this.now, {super.key, this.color});
  final DayRecord record;
  final DateTime Function() now;
  final Color? color;
  @override
  State<Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<Elapsed> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (widget.record.checkOut == null) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleLarge?.copyWith(
      color: widget.color,
      fontWeight: FontWeight.w700,
    );
    final start = widget.record.checkIn;
    if (start == null) return Text('0h 0m', style: style);
    final raw = (widget.record.checkOut ?? widget.now()).difference(start);
    final d = raw.isNegative ? Duration.zero : raw;
    return Text('${d.inHours}h ${d.inMinutes % 60}m', style: style);
  }
}

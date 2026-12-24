import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/rules.dart';
import 'common.dart';

class LeaveScreen extends StatefulWidget {
  const LeaveScreen(this.app, {super.key});
  final AppController app;
  @override
  State<LeaveScreen> createState() => _LeaveScreenState();
}

class _LeaveScreenState extends State<LeaveScreen> {
  final _reason = TextEditingController();
  String _type = 'casual';
  String? _start, _end, _error;
  bool _busy = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pick(bool isStart) async {
    final offset = widget.app.data.employee!.utcOffsetMin;
    final today = DateTime.parse(companyDate(widget.app.repo.now(), offset));
    final chosen = DateTime.tryParse((isStart ? _start : _end ?? _start) ?? '');
    final picked = await showDatePicker(
      context: context,
      initialDate: chosen != null && !chosen.isBefore(today) ? chosen : today,
      firstDate: today,
      lastDate: DateTime(today.year + 1, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() => isStart ? _start = dateKey(picked) : _end = dateKey(picked));
  }

  Future<void> _submit() async {
    if (_start == null || _end == null) {
      setState(() => _error = 'Choose a start and end date.');
      return;
    }
    setState(() => _busy = true);
    final error = await widget.app.submitLeave(
      _type,
      _start!,
      _end!,
      _reason.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      if (error == null) {
        _start = _end = null;
        _reason.clear();
      }
    });
    if (error == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Leave request sent')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final leaves = [...app.data.leaves]
      ..sort((a, b) => b.start.compareTo(a.start));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (app.offline)
          const StatusBanner(
            icon: Icons.cloud_off,
            text: 'You need a connection to send leave requests.',
          ),
        AnimatedEntrance(
          delayMs: 0,
          child: Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: colors.primaryContainer,
                child: Icon(
                  Icons.beach_access_outlined,
                  color: colors.onPrimaryContainer,
                ),
              ),
              title: const Text('Available leave balance'),
              trailing: Text(
                '${app.data.balance ?? '--'} days',
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        AnimatedEntrance(
          delayMs: 70,
          child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Apply for leave',
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'casual',
                      icon: Icon(Icons.weekend_outlined),
                      label: Text('Casual'),
                    ),
                    ButtonSegment(
                      value: 'sick',
                      icon: Icon(Icons.medical_services_outlined),
                      label: Text('Sick'),
                    ),
                  ],
                  selected: {_type},
                  onSelectionChanged: (s) => setState(() => _type = s.first),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pick(true),
                        icon: const Icon(Icons.calendar_today_outlined, size: 18),
                        label: Text(_start ?? 'Start date'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pick(false),
                        icon: const Icon(Icons.event_outlined, size: 18),
                        label: Text(_end ?? 'End date'),
                      ),
                    ),
                  ],
                ),
                if (_start != null &&
                    _end != null &&
                    _end!.compareTo(_start!) >= 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: StatusPill(
                        label: '${leaveDays(_start!, _end!)} calendar day(s)',
                        color: colors.primary,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reason,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Reason',
                    hintText: 'At least 10 non-whitespace characters',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  StatusBanner(
                    icon: Icons.error_outline,
                    text: _error!,
                    isError: true,
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _busy || app.offline ? null : _submit,
                  icon: Icon(_busy ? Icons.hourglass_top : Icons.send),
                  label: Text(_busy ? 'Sending...' : 'Send request'),
                ),
              ],
            ),
          ),
        ),
        ),
        const Section('Your requests'),
        if (leaves.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No leave requests yet.'),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (var i = 0; i < leaves.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      leaves[i].type == 'sick'
                          ? Icons.medical_services_outlined
                          : Icons.weekend_outlined,
                    ),
                    title: Text(
                      '${leaves[i].type == 'sick' ? 'Sick' : 'Casual'} • '
                      '${leaves[i].start} to ${leaves[i].end}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(leaves[i].reason),
                    trailing: StatusPill(
                      label: leaves[i].status,
                      color: switch (leaves[i].status) {
                        'Approved' => Colors.green.shade700,
                        'Rejected' => colors.error,
                        _ => Colors.orange.shade700,
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

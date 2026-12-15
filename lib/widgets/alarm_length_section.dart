import 'package:flutter/material.dart';

import '../models/location_alarm.dart';
import '../services/native_bridge.dart';

/// Settings card: global default [AlarmLength] (no per-alarm Default option).
class AlarmLengthSection extends StatefulWidget {
  const AlarmLengthSection({super.key});

  @override
  State<AlarmLengthSection> createState() => _AlarmLengthSectionState();
}

class _AlarmLengthSectionState extends State<AlarmLengthSection> {
  final _nativeBridge = NativeBridge();
  AlarmLength _length = AlarmLength.seconds10;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = await _nativeBridge.getAlarmSound();
    if (!mounted) return;
    setState(() {
      _length = AlarmLength.fromGlobalValue(settings['alarmLength'] as String?);
      _loading = false;
    });
  }

  Future<void> _setLength(AlarmLength? value) async {
    if (value == null || value == _length || value == AlarmLength.useDefault) {
      return;
    }
    setState(() => _length = value);
    await _nativeBridge.setAlarmLength(value.value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (_loading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                child: Icon(Icons.timer_outlined, color: scheme.onPrimaryContainer),
              ),
              title: const Text('Alarm length'),
              subtitle: Text(
                'Default for alarms set to Default. ${_length.subtitle}',
              ),
            ),
            const SizedBox(height: 4),
            InputDecorator(
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<AlarmLength>(
                  isExpanded: true,
                  value: _length,
                  items: [
                    for (final option in AlarmLength.globalOptions)
                      DropdownMenuItem(
                        value: option,
                        child: Text(option.label),
                      ),
                  ],
                  onChanged: _setLength,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

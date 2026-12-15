import 'package:flutter/material.dart';

import '../services/native_bridge.dart';

/// How long a triggered alarm may ring before it stops on its own.
enum AlarmLength {
  seconds5('5', '5 seconds'),
  seconds10('10', '10 seconds'),
  seconds15('15', '15 seconds'),
  seconds30('30', '30 seconds'),
  geofence('geofence', 'Geofence'),
  indefinite('indefinite', 'Indefinite');

  const AlarmLength(this.value, this.label);

  final String value;
  final String label;

  static AlarmLength fromValue(String? raw) {
    for (final option in AlarmLength.values) {
      if (option.value == raw) return option;
    }
    return AlarmLength.geofence;
  }

  String get subtitle => switch (this) {
        AlarmLength.seconds5 ||
        AlarmLength.seconds10 ||
        AlarmLength.seconds15 ||
        AlarmLength.seconds30 =>
          'Stops after $label, or sooner if you press Stop.',
        AlarmLength.geofence =>
          'Rings until you leave the area, or press Stop.',
        AlarmLength.indefinite =>
          'Rings until you press Stop — leaving the area does not end it.',
      };
}

/// Settings card: dropdown for [AlarmLength].
class AlarmLengthSection extends StatefulWidget {
  const AlarmLengthSection({super.key});

  @override
  State<AlarmLengthSection> createState() => _AlarmLengthSectionState();
}

class _AlarmLengthSectionState extends State<AlarmLengthSection> {
  final _nativeBridge = NativeBridge();
  AlarmLength _length = AlarmLength.geofence;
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
      _length = AlarmLength.fromValue(settings['alarmLength'] as String?);
      _loading = false;
    });
  }

  Future<void> _setLength(AlarmLength? value) async {
    if (value == null || value == _length) return;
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
              subtitle: Text(_length.subtitle),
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
                    for (final option in AlarmLength.values)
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

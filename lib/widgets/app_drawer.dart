import 'package:flutter/material.dart';

import '../data/speed_camera_sets.dart';
import '../l10n/strings.g.dart';
import '../models/location_alarm.dart';
import '../screens/about_screen.dart';
import '../screens/reliability_screen.dart';
import '../screens/settings_screen.dart';
import '../services/alarm_set_service.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({
    super.key,
    this.alarms = const [],
    this.onAlarmSetToggle,
  });

  final List<LocationAlarm> alarms;

  /// Called when a set switch flips. Return true if the change stuck so the
  /// drawer can keep the new state; false leaves the switch where it was.
  final Future<bool> Function(String setId, bool enable)? onAlarmSetToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = S.of(context);
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
              child: Row(
                children: [
                  // The same mark as the About screen's, at drawer size.
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.location_on, color: scheme.onPrimary),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        text.appTitle,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        text.appTagline,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ListTile(
                iconColor: scheme.primary,
                leading: const Icon(Icons.health_and_safety_outlined),
                title: Text(text.drawerReliability),
                subtitle: Text(text.drawerReliabilitySubtitle),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ReliabilityScreen()),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ListTile(
                iconColor: scheme.primary,
                leading: const Icon(Icons.settings_outlined),
                title: Text(text.drawerSettings),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ListTile(
                iconColor: scheme.primary,
                leading: const Icon(Icons.info_outline),
                title: Text(text.drawerAbout),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AboutScreen()),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
              child: Text(
                'Alarm sets',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
            _AlarmSetSwitch(
              setId: SpeedCameraSets.bellevueId,
              title: SpeedCameraSets.titleFor(SpeedCameraSets.bellevueId),
              subtitle: '${SpeedCameraSets.bellevue.length} cameras · 300 m',
              alarms: alarms,
              onToggle: onAlarmSetToggle,
            ),
            _AlarmSetSwitch(
              setId: SpeedCameraSets.seattleId,
              title: SpeedCameraSets.titleFor(SpeedCameraSets.seattleId),
              subtitle: '${SpeedCameraSets.seattle.length} cameras · 300 m',
              alarms: alarms,
              onToggle: onAlarmSetToggle,
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                text.mapAttribution,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlarmSetSwitch extends StatefulWidget {
  const _AlarmSetSwitch({
    required this.setId,
    required this.title,
    required this.subtitle,
    required this.alarms,
    required this.onToggle,
  });

  final String setId;
  final String title;
  final String subtitle;
  final List<LocationAlarm> alarms;
  final Future<bool> Function(String setId, bool enable)? onToggle;

  @override
  State<_AlarmSetSwitch> createState() => _AlarmSetSwitchState();
}

class _AlarmSetSwitchState extends State<_AlarmSetSwitch> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final enabled = AlarmSetService.isEnabled(widget.alarms, widget.setId);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SwitchListTile(
        secondary: Icon(
          Icons.speed_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(widget.title),
        subtitle: Text(widget.subtitle),
        value: enabled,
        onChanged: (_busy || widget.onToggle == null)
            ? null
            : (value) async {
                setState(() => _busy = true);
                try {
                  await widget.onToggle!(widget.setId, value);
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
      ),
    );
  }
}

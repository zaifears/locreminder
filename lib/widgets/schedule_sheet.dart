import 'package:flutter/material.dart';

import '../models/location_alarm.dart';

/// Formats [window] using the user's system 12-hour or 24-hour clock format,
/// e.g. `4:00 PM to 7:00 PM` or `16:00 to 19:00`.
String formatLocalizedTimeWindow(BuildContext context, ActiveTimeWindow window) {
  final l10n = MaterialLocalizations.of(context);
  final start = l10n.formatTimeOfDay(
    TimeOfDay(hour: window.startHour, minute: window.startMin),
  );
  final end = l10n.formatTimeOfDay(
    TimeOfDay(hour: window.endHour, minute: window.endMin),
  );
  return '$start to $end';
}

/// Formats an alarm's schedule traits in natural prose using localized times.
String formatLocalizedSchedule(
  BuildContext context, {
  required Set<int> repeatDays,
  required ActiveTimeWindow? activeWindow,
  required int triggerOnEntry,
  bool everyEntry = false,
  bool includeOnceWhenDefault = false,
}) {
  final parts = <String>[
    if (everyEntry || repeatDays.isNotEmpty || includeOnceWhenDefault)
      RepeatSchedule.describe(repeatDays, everyEntry: everyEntry),
    if (activeWindow != null) formatLocalizedTimeWindow(context, activeWindow),
    if (!everyEntry && triggerOnEntry > 1)
      '${formatArrivalOrdinal(triggerOnEntry)} arrival',
  ];
  return parts.join(', ');
}

/// Selected schedule configuration returned by [showScheduleSheet].
class ScheduleSelection {
  const ScheduleSelection({
    required this.repeatDays,
    this.everyEntry = false,
    this.activeWindow,
    this.triggerOnEntry = 1,
    this.autoEndOnExit = true,
  });

  final Set<int> repeatDays;
  final bool everyEntry;
  final ActiveTimeWindow? activeWindow;
  final int triggerOnEntry;

  /// Stop the ringing alert / clear the arrival notification on exit.
  final bool autoEndOnExit;
}

/// Asks when the alarm should trigger: repeat days, optional active time-of-day
/// window, and which arrival count triggers it. Returns null if dismissed.
Future<ScheduleSelection?> showScheduleSheet(
  BuildContext context,
  ScheduleSelection current,
) {
  return showModalBottomSheet<ScheduleSelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _ScheduleSheet(initial: current),
  );
}

/// Lets the user choose between a full-screen alarm and a standard notification.
Future<AlertMode?> showAlertModeSheet(
  BuildContext context,
  AlertMode current,
) {
  return showModalBottomSheet<AlertMode>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Alert style',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ListTile(
                selected: current == AlertMode.alarm,
                leading: Icon(Icons.alarm, color: scheme.primary),
                title: const Text('Full-screen alarm'),
                subtitle: const Text(
                  'Loops on the alarm channel, sounds on silent, and covers your lock screen.',
                ),
                trailing: current == AlertMode.alarm
                    ? Icon(Icons.check, color: scheme.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(AlertMode.alarm),
              ),
              ListTile(
                selected: current == AlertMode.notification,
                leading: Icon(Icons.notifications_outlined, color: scheme.primary),
                title: const Text('Notification only'),
                subtitle: const Text(
                  'Posts one standard notification and respects silent mode.',
                ),
                trailing: current == AlertMode.notification
                    ? Icon(Icons.check, color: scheme.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(AlertMode.notification),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet({required this.initial});

  final ScheduleSelection initial;

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  static const _defaultStartMinute = 16 * 60; // 16:00
  static const _defaultEndMinute = 19 * 60; // 19:00

  late final Set<int> _days = widget.initial.repeatDays.toSet();
  late bool _everyEntry = widget.initial.everyEntry;
  late bool _limitTime = widget.initial.activeWindow != null;
  late int _startMinute =
      widget.initial.activeWindow?.startMinute ?? _defaultStartMinute;
  late int _endMinute =
      widget.initial.activeWindow?.endMinute ?? _defaultEndMinute;
  late int _triggerOnEntry = widget.initial.everyEntry
      ? 1
      : widget.initial.triggerOnEntry;
  late bool _autoEndOnExit = widget.initial.autoEndOnExit;

  void _toggleDay(int day) {
    setState(() {
      _everyEntry = false;
      if (!_days.remove(day)) _days.add(day);
    });
  }

  Future<void> _pickTime({required bool isStart}) async {
    final current = isStart ? _startMinute : _endMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null || !mounted) return;
    final mins = picked.hour * 60 + picked.minute;
    setState(() {
      if (isStart) {
        _startMinute = mins;
      } else {
        _endMinute = mins;
      }
    });
  }

  String _formatMinute(BuildContext context, int minute) {
    final tod = TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    return MaterialLocalizations.of(context).formatTimeOfDay(tod);
  }

  void _commit() {
    final window = _limitTime && _startMinute != _endMinute
        ? ActiveTimeWindow(startMinute: _startMinute, endMinute: _endMinute)
        : null;
    Navigator.of(context).pop(
      ScheduleSelection(
        repeatDays: _everyEntry ? RepeatSchedule.once : _days,
        everyEntry: _everyEntry,
        activeWindow: window,
        triggerOnEntry: _everyEntry ? 1 : _triggerOnEntry,
        autoEndOnExit: _autoEndOnExit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isOnce = !_everyEntry && _days.isEmpty;
    final isDaily =
        !_everyEntry && RepeatSchedule.setEquals(_days, RepeatSchedule.daily);
    final invalidSameTime = _limitTime && _startMinute == _endMinute;

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Schedule', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Always rings every time you enter the area. A day schedule '
                'rings once each day it is set for. A one-off deletes itself '
                'once it has rung.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.looks_one_outlined, color: scheme.primary),
                title: const Text('Once'),
                trailing: isOnce ? Icon(Icons.check, color: scheme.primary) : null,
                onTap: () => setState(() {
                  _everyEntry = false;
                  _days.clear();
                }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.repeat, color: scheme.primary),
                title: const Text('Always'),
                subtitle: const Text(
                  'Rings on every arrival, including more than once a day.',
                ),
                trailing:
                    _everyEntry ? Icon(Icons.check, color: scheme.primary) : null,
                onTap: () => setState(() {
                  _everyEntry = true;
                  _days.clear();
                  _triggerOnEntry = 1;
                }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.today_outlined, color: scheme.primary),
                title: const Text('Every day'),
                trailing: isDaily ? Icon(Icons.check, color: scheme.primary) : null,
                onTap: () => setState(() {
                  _everyEntry = false;
                  _days
                    ..clear()
                    ..addAll(RepeatSchedule.daily);
                }),
              ),
              const SizedBox(height: 4),
              Text(
                'Or pick the days',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var day = 1; day <= 7; day++)
                    FilterChip(
                      label: Text(RepeatSchedule.shortName(day)),
                      selected: !_everyEntry && _days.contains(day),
                      onSelected: (_) => _toggleDay(day),
                    ),
                ],
              ),
              const Divider(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active time window'),
                subtitle: const Text(
                  'Only trigger when you arrive between these hours.',
                ),
                value: _limitTime,
                onChanged: (value) => setState(() => _limitTime = value),
              ),
              if (_limitTime) ...[
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final fromButton = OutlinedButton.icon(
                      onPressed: () => _pickTime(isStart: true),
                      icon: const Icon(Icons.access_time, size: 18),
                      label: Text('From ${_formatMinute(context, _startMinute)}'),
                    );
                    final toButton = OutlinedButton.icon(
                      onPressed: () => _pickTime(isStart: false),
                      icon: const Icon(Icons.access_time, size: 18),
                      label: Text('To ${_formatMinute(context, _endMinute)}'),
                    );
                    if (constraints.maxWidth < 340) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          fromButton,
                          const SizedBox(height: 10),
                          toButton,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: fromButton),
                        const SizedBox(width: 10),
                        Expanded(child: toButton),
                      ],
                    );
                  },
                ),
                if (invalidSameTime)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Start and end times must differ.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.error,
                          ),
                    ),
                  ),
              ],
              if (!_everyEntry) ...[
                const Divider(height: 28),
                Text(
                  'Trigger on arrival',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var n = 1; n <= 5; n++)
                      ChoiceChip(
                        label: Text(formatArrivalOrdinal(n)),
                        selected: _triggerOnEntry == n,
                        onSelected: (_) => setState(() => _triggerOnEntry = n),
                      ),
                  ],
                ),
                if (_triggerOnEntry > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Skips earlier visits today and triggers on your '
                      '${formatArrivalOrdinal(_triggerOnEntry)} arrival in this area.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
              ],
              const Divider(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Stop when you leave'),
                subtitle: const Text(
                  'Ends the ringing alarm or clears the arrival notification '
                  'once you leave this area.',
                ),
                value: _autoEndOnExit,
                onChanged: (value) => setState(() => _autoEndOnExit = value),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: invalidSameTime ? null : _commit,
                  child: const Text('Save schedule'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../models/location_alarm.dart';

/// How often the alarm may ring within its armed days.
enum AlarmFrequency {
  /// Fire once, then delete. Day filter is unused.
  once,

  /// At most one ring per calendar day on armed days.
  oncePerDay,

  /// Every geofence re-entry on armed days.
  always,
}

extension AlarmFrequencyX on AlarmFrequency {
  String get label => switch (this) {
        AlarmFrequency.once => 'Once',
        AlarmFrequency.oncePerDay => 'Once per day',
        AlarmFrequency.always => 'Always',
      };

  String get subtitle => switch (this) {
        AlarmFrequency.once => 'Rings the next time you arrive, then deletes itself.',
        AlarmFrequency.oncePerDay =>
          'Rings at most once each day you arrive on an armed day.',
        AlarmFrequency.always =>
          'Rings every time you enter the area on an armed day.',
      };

  static AlarmFrequency fromAlarm({
    required bool everyEntry,
    required Set<int> repeatDays,
  }) {
    if (everyEntry) return AlarmFrequency.always;
    if (repeatDays.isEmpty) return AlarmFrequency.once;
    return AlarmFrequency.oncePerDay;
  }
}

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
  });

  final Set<int> repeatDays;
  final bool everyEntry;
  final ActiveTimeWindow? activeWindow;
  final int triggerOnEntry;
}

/// Alert style plus full-screen ring length returned by [showAlertModeSheet].
class AlertSelection {
  const AlertSelection({
    required this.alertMode,
    this.alarmLength = AlarmLength.useDefault,
  });

  final AlertMode alertMode;

  /// Full-screen ring cut-off; ignored when [alertMode] is notification-only.
  /// [AlarmLength.useDefault] follows Settings → Alarm length.
  final AlarmLength alarmLength;
}

/// Asks when the alarm should trigger: frequency, armed days, optional time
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

/// Alert style, and for full-screen alarms: ring length (incl. Default).
Future<AlertSelection?> showAlertModeSheet(
  BuildContext context,
  AlertSelection current,
) {
  return showModalBottomSheet<AlertSelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _AlertSheet(initial: current),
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

  late AlarmFrequency _frequency = AlarmFrequencyX.fromAlarm(
    everyEntry: widget.initial.everyEntry,
    repeatDays: widget.initial.repeatDays,
  );

  /// Armed weekdays when frequency is not [AlarmFrequency.once].
  late final Set<int> _days = () {
    final initial = widget.initial.repeatDays;
    if (widget.initial.everyEntry && initial.isEmpty) {
      return RepeatSchedule.daily.toSet();
    }
    if (!widget.initial.everyEntry && initial.isEmpty) {
      // Opening a one-shot: keep a ready day set for if they switch away.
      return RepeatSchedule.daily.toSet();
    }
    return initial.toSet();
  }();

  late bool _everyDay =
      _days.length == 7 || RepeatSchedule.setEquals(_days, RepeatSchedule.daily);

  late bool _limitTime = widget.initial.activeWindow != null;
  late int _startMinute =
      widget.initial.activeWindow?.startMinute ?? _defaultStartMinute;
  late int _endMinute =
      widget.initial.activeWindow?.endMinute ?? _defaultEndMinute;
  late int _triggerOnEntry = widget.initial.everyEntry
      ? 1
      : widget.initial.triggerOnEntry;

  void _setEveryDay(bool value) {
    setState(() {
      _everyDay = value;
      if (value) {
        _days
          ..clear()
          ..addAll(RepeatSchedule.daily);
      }
    });
  }

  void _toggleDay(int day) {
    setState(() {
      _everyDay = false;
      if (!_days.remove(day)) _days.add(day);
      // Never leave a repeating schedule with zero days — fall back to today
      // would be surprising; require at least one selected chip.
      if (_days.isEmpty) _days.add(day);
      if (_days.length == 7) _everyDay = true;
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
    final everyEntry = _frequency == AlarmFrequency.always;
    final days = switch (_frequency) {
      AlarmFrequency.once => RepeatSchedule.once,
      AlarmFrequency.oncePerDay || AlarmFrequency.always =>
        _everyDay || _days.isEmpty ? RepeatSchedule.daily : _days.toSet(),
    };
    Navigator.of(context).pop(
      ScheduleSelection(
        repeatDays: days,
        everyEntry: everyEntry,
        activeWindow: window,
        triggerOnEntry: everyEntry ? 1 : _triggerOnEntry,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final invalidSameTime = _limitTime && _startMinute == _endMinute;
    final showDays = _frequency != AlarmFrequency.once;
    final showArrival = _frequency != AlarmFrequency.always;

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
                'How often it rings is separate from which days it is armed.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 16),
              Text(
                'How often',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 8),
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Frequency',
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<AlarmFrequency>(
                    value: _frequency,
                    isExpanded: true,
                    items: [
                      for (final freq in AlarmFrequency.values)
                        DropdownMenuItem(
                          value: freq,
                          child: Text(freq.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _frequency = value;
                        if (value == AlarmFrequency.always) {
                          _triggerOnEntry = 1;
                        }
                        if (value != AlarmFrequency.once && _days.isEmpty) {
                          _days.addAll(RepeatSchedule.daily);
                          _everyDay = true;
                        }
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _frequency.subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              if (showDays) ...[
                const Divider(height: 28),
                Text(
                  'Which days',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Armed on these weekdays only.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('Every day'),
                      icon: Icon(Icons.date_range, size: 18),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('Selected days'),
                      icon: Icon(Icons.edit_calendar_outlined, size: 18),
                    ),
                  ],
                  selected: {_everyDay},
                  onSelectionChanged: (next) {
                    if (next.isEmpty) return;
                    _setEveryDay(next.first);
                  },
                ),
                if (!_everyDay) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var day = 1; day <= 7; day++)
                        FilterChip(
                          label: Text(RepeatSchedule.shortName(day)),
                          selected: _days.contains(day),
                          onSelected: (_) => _toggleDay(day),
                        ),
                    ],
                  ),
                ],
              ],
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
              if (showArrival) ...[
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

class _AlertSheet extends StatefulWidget {
  const _AlertSheet({required this.initial});

  final AlertSelection initial;

  @override
  State<_AlertSheet> createState() => _AlertSheetState();
}

class _AlertSheetState extends State<_AlertSheet> {
  late AlertMode _mode = widget.initial.alertMode;
  late AlarmLength _length = widget.initial.alarmLength;

  bool get _isFullScreen => _mode == AlertMode.alarm;

  void _commit() {
    Navigator.of(context).pop(
      AlertSelection(
        alertMode: _mode,
        alarmLength: _length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Alert',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ListTile(
                selected: _mode == AlertMode.alarm,
                leading: Icon(Icons.alarm, color: scheme.primary),
                title: const Text('Full-screen alarm'),
                subtitle: const Text(
                  'Loops on the alarm channel, sounds on silent, and covers your lock screen.',
                ),
                trailing: _mode == AlertMode.alarm
                    ? Icon(Icons.check, color: scheme.primary)
                    : null,
                onTap: () => setState(() => _mode = AlertMode.alarm),
              ),
              ListTile(
                selected: _mode == AlertMode.notification,
                leading: Icon(Icons.notifications_outlined, color: scheme.primary),
                title: const Text('Notification only'),
                subtitle: const Text(
                  'Posts one standard notification and respects silent mode.',
                ),
                trailing: _mode == AlertMode.notification
                    ? Icon(Icons.check, color: scheme.primary)
                    : null,
                onTap: () => setState(() => _mode = AlertMode.notification),
              ),
              if (_isFullScreen) ...[
                const Divider(height: 24),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Alarm length',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<AlarmLength>(
                        isExpanded: true,
                        value: _length,
                        items: [
                          for (final option in AlarmLength.perAlarmOptions)
                            DropdownMenuItem(
                              value: option,
                              child: Text(option.label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _length = value);
                        },
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: Text(
                    _length.subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _commit,
                    child: const Text('Save alert'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

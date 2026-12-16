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
  bool everyEntry = false,
  TriggerType triggerType = TriggerType.arrive,
  required ActiveTimeWindow? activeWindow,
  required int triggerOnEntry,
  bool includeOnceWhenDefault = false,
  bool includeTriggerType = true,
}) {
  final isRepeating = everyEntry || repeatDays.isNotEmpty;
  final parts = <String>[
    if (includeTriggerType && triggerType == TriggerType.exit) 'On leaving',
    if (isRepeating || includeOnceWhenDefault)
      RepeatSchedule.describe(repeatDays, everyEntry: everyEntry),
    if (activeWindow != null) formatLocalizedTimeWindow(context, activeWindow),
    if (!everyEntry && triggerType == TriggerType.arrive && triggerOnEntry > 1)
      '${formatArrivalOrdinal(triggerOnEntry)} arrival',
  ];
  return parts.join(', ');
}

/// Selected schedule configuration returned by [showScheduleSheet].
class ScheduleSelection {
  const ScheduleSelection({
    required this.repeatDays,
    this.everyEntry = false,
    this.triggerType = TriggerType.arrive,
    this.activeWindow,
    this.triggerOnEntry = 1,
    this.autoEndOnExit = false,
  });

  final Set<int> repeatDays;
  final bool everyEntry;
  final TriggerType triggerType;
  final ActiveTimeWindow? activeWindow;
  final int triggerOnEntry;

  /// Opt-in (default false): stop the ringing alert or clear the arrival
  /// notification once the user leaves the zone. Ignored for exit triggers.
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
    useSafeArea: true,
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

enum _RepeatFrequency { once, oncePerDay, always }

class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet({required this.initial});

  final ScheduleSelection initial;

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  static const _defaultStartMinute = 16 * 60; // 16:00
  static const _defaultEndMinute = 19 * 60; // 19:00

  late TriggerType _triggerType = widget.initial.triggerType;
  late _RepeatFrequency _frequency = widget.initial.everyEntry
      ? _RepeatFrequency.always
      : (widget.initial.repeatDays.isEmpty
          ? _RepeatFrequency.once
          : _RepeatFrequency.oncePerDay);
  late final Set<int> _days = widget.initial.everyEntry &&
          widget.initial.repeatDays.isEmpty
      ? RepeatSchedule.daily.toSet()
      : widget.initial.repeatDays.toSet();
  late bool _limitTime = widget.initial.activeWindow != null;
  late int _startMinute =
      widget.initial.activeWindow?.startMinute ?? _defaultStartMinute;
  late int _endMinute =
      widget.initial.activeWindow?.endMinute ?? _defaultEndMinute;
  late int _triggerOnEntry =
      (widget.initial.everyEntry || widget.initial.triggerType == TriggerType.exit)
          ? 1
          : widget.initial.triggerOnEntry;
  late bool _autoEndOnExit =
      widget.initial.triggerType == TriggerType.arrive &&
          widget.initial.autoEndOnExit;

  bool get _everyEntry => _frequency == _RepeatFrequency.always;
  bool get _isExit => _triggerType == TriggerType.exit;

  void _setTriggerType(TriggerType next) {
    setState(() {
      _triggerType = next;
      if (next == TriggerType.exit) {
        _autoEndOnExit = false;
        _triggerOnEntry = 1;
      }
    });
  }

  void _setFrequency(_RepeatFrequency next) {
    setState(() {
      _frequency = next;
      if (next == _RepeatFrequency.once) {
        _days.clear();
      } else {
        if (_days.isEmpty) _days.addAll(RepeatSchedule.daily);
        if (next == _RepeatFrequency.always) _triggerOnEntry = 1;
      }
    });
  }

  void _toggleDay(int day) {
    setState(() {
      if (_days.contains(day)) {
        _days.remove(day);
        if (_days.isEmpty) {
          _frequency = _RepeatFrequency.once;
        }
      } else {
        _days.add(day);
      }
    });
  }

  Future<void> _onAutoEndChanged(bool value) async {
    if (!value) {
      setState(() => _autoEndOnExit = false);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop alarm when you leave?'),
        content: const Text(
          'If applied, your alarm will turn off when you leave your chosen area. '
          'If you pass through your stop while asleep, it will stop ringing on its own.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 20),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Enable'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _autoEndOnExit = true);
    }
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
    final selectedDays = switch (_frequency) {
      _RepeatFrequency.once => RepeatSchedule.once,
      _RepeatFrequency.oncePerDay => _days.toSet(),
      _RepeatFrequency.always =>
        RepeatSchedule.setEquals(_days, RepeatSchedule.daily)
            ? RepeatSchedule.daily
            : _days.toSet(),
    };
    Navigator.of(context).pop(
      ScheduleSelection(
        repeatDays: selectedDays,
        everyEntry: _everyEntry,
        triggerType: _triggerType,
        activeWindow: window,
        triggerOnEntry: (_everyEntry || _isExit) ? 1 : _triggerOnEntry,
        autoEndOnExit: _isExit ? false : _autoEndOnExit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final invalidSameTime = _limitTime && _startMinute == _endMinute;

    final frequencyHint = switch (_frequency) {
      _RepeatFrequency.once =>
        'Rings once, then deletes itself.',
      _RepeatFrequency.oncePerDay =>
        'Rings at most once per day on the selected days.',
      _RepeatFrequency.always => _isExit
          ? 'Rings every time you enter and leave on the selected days.'
          : 'Rings every time you leave and re-enter on the selected days.',
    };

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Schedule', style: textTheme.titleMedium),
              const SizedBox(height: 16),
              Text(
                'Trigger',
                style: textTheme.labelLarge?.copyWith(color: scheme.primary),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<TriggerType>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: TriggerType.arrive,
                      label: Text(
                        'Arriving',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                      icon: Icon(Icons.login, size: 18),
                    ),
                    ButtonSegment(
                      value: TriggerType.exit,
                      label: Text(
                        'Leaving',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                      icon: Icon(Icons.logout, size: 18),
                    ),
                  ],
                  selected: {_triggerType},
                  onSelectionChanged: (selection) =>
                      _setTriggerType(selection.first),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Frequency',
                style: textTheme.labelLarge?.copyWith(color: scheme.primary),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<_RepeatFrequency>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: _RepeatFrequency.once,
                      label: Text(
                        'Once',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: _RepeatFrequency.oncePerDay,
                      label: Text(
                        'Daily',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: _RepeatFrequency.always,
                      label: Text(
                        'Always',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  selected: {_frequency},
                  onSelectionChanged: (selection) =>
                      _setFrequency(selection.first),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                frequencyHint,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (_frequency != _RepeatFrequency.once) ...[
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
              const Divider(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active time window'),
                subtitle: const Text(
                  'Only trigger between these hours.',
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
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
              ],
              if (!_everyEntry && !_isExit) ...[
                const Divider(height: 28),
                Text(
                  'Trigger on arrival',
                  style: textTheme.labelLarge?.copyWith(color: scheme.primary),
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
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
              if (!_isExit) ...[
                const Divider(height: 28),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Stop when you leave'),
                  subtitle: const Text(
                    'Turns off the alarm automatically if you leave this area.',
                  ),
                  value: _autoEndOnExit,
                  onChanged: _onAutoEndChanged,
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

/// How often an alarm may ring, held as the set of weekdays it is armed on.
///
/// One field covers every choice the picker offers, in `DateTime.weekday`
/// numbering (1 = Monday … 7 = Sunday). Empty means once and then it is gone;
/// a single day is weekly; all seven is daily; anything else is a custom set.
///
/// Deliberately a set rather than an enum plus a payload. "Weekly" and "every
/// Tuesday and Thursday" differ only in how many days are in the set, and an
/// enum would have to carry the set anyway — then the two could disagree, and
/// the one the alarm actually fires on would be whichever the native side
/// happened to read.
abstract final class RepeatSchedule {
  /// Fires once, then deletes itself. The default, and what every alarm
  /// saved before repeats existed becomes on upgrade.
  static const Set<int> once = <int>{};

  static const Set<int> daily = {1, 2, 3, 4, 5, 6, 7};
  static const Set<int> weekdays = {1, 2, 3, 4, 5};
  static const Set<int> weekends = {6, 7};

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _longNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  /// Short name for weekday [day], 1 = Monday.
  static String shortName(int day) => _names[day - 1];

  /// How to say this schedule in a sentence.
  static String describe(Set<int> days, {bool everyEntry = false}) {
    if (everyEntry) {
      if (days.isEmpty || days.length == 7) return 'Always';
      return 'Always (${describe(days)})';
    }
    if (days.isEmpty) return 'Once';
    if (days.length == 7) return 'Every day';
    if (setEquals(days, weekdays)) return 'Weekdays';
    if (setEquals(days, weekends)) return 'Weekends';
    if (days.length == 1) return 'Every ${_longNames[days.first - 1]}';
    final sorted = days.toList()..sort();
    return sorted.map(shortName).join(', ');
  }

  /// Keeps only real weekday numbers, so a corrupt or hand-edited record
  /// cannot put an out-of-range day in front of the native side.
  static Set<int> sanitize(Iterable<int> days) =>
      days.where((d) => d >= 1 && d <= 7).toSet();

  static bool setEquals(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);
}

/// An optional time-of-day window (in minutes since midnight, 0..1439) during
/// which an alarm is allowed to trigger. Supports both same-day windows
/// (e.g. 09:00–17:00) and overnight windows (e.g. 22:00–06:00).
class ActiveTimeWindow {
  const ActiveTimeWindow({
    required this.startMinute,
    required this.endMinute,
  });

  final int startMinute;
  final int endMinute;

  int get startHour => startMinute ~/ 60;
  int get startMin => startMinute % 60;
  int get endHour => endMinute ~/ 60;
  int get endMin => endMinute % 60;

  /// Whether [minuteOfDay] (0..1439) falls inside this window.
  bool contains(int minuteOfDay) {
    if (startMinute < endMinute) {
      return minuteOfDay >= startMinute && minuteOfDay <= endMinute;
    }
    return minuteOfDay >= startMinute || minuteOfDay <= endMinute;
  }

  /// Resolves the ISO weekday (1 = Monday .. 7 = Sunday) that governs [now].
  /// For overnight windows (e.g. 22:00 to 06:00), times up to [endMinute]
  /// belong to the previous evening's weekday.
  int effectiveWeekday(DateTime now) {
    final minuteOfDay = now.hour * 60 + now.minute;
    if (startMinute > endMinute && minuteOfDay <= endMinute) {
      return now.weekday == 1 ? 7 : now.weekday - 1;
    }
    return now.weekday;
  }

  /// Concise 24-hour label, e.g. `16:00 to 19:00`.
  String format24h() =>
      '${_fmt(startMinute)} to ${_fmt(endMinute)}';

  static String _fmt(int minute) {
    final h = (minute ~/ 60).toString().padLeft(2, '0');
    final m = (minute % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Parses nullable start/end minutes, returning null if either is absent,
  /// out of range, or equal (which would represent no restriction).
  static ActiveTimeWindow? tryParse(Object? start, Object? end) {
    if (start is! num || end is! num) return null;
    final s = start.toInt();
    final e = end.toInt();
    if (s < 0 || s >= 24 * 60 || e < 0 || e >= 24 * 60 || s == e) {
      return null;
    }
    return ActiveTimeWindow(startMinute: s, endMinute: e);
  }

  @override
  bool operator ==(Object other) =>
      other is ActiveTimeWindow &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute;

  @override
  int get hashCode => Object.hash(startMinute, endMinute);
}

/// Formats an arrival ordinal like `1st`, `2nd`, `3rd`, `4th`.
String formatArrivalOrdinal(int n) {
  final suffix = switch (n % 100) {
    11 || 12 || 13 => 'th',
    _ => switch (n % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      },
  };
  return '$n$suffix';
}

/// Whether an alarm fires when arriving in or leaving the chosen area.
enum TriggerType {
  /// Triggers on crossing into the radius (default).
  arrive,

  /// Triggers on crossing out of the radius.
  exit;

  static TriggerType fromJson(Object? value) {
    return value == 'exit' ? TriggerType.exit : TriggerType.arrive;
  }
}

/// How an alarm alerts the user on arrival.
enum AlertMode {
  /// Full-screen looping alarm on STREAM_ALARM (sounds even on silent/DND).
  alarm,

  /// Standard dismissible Android notification on the notification channel.
  notification;

  static AlertMode fromJson(Object? value) {
    return value == 'notification' ? AlertMode.notification : AlertMode.alarm;
  }
}

class LocationAlarm {
  const LocationAlarm({
    required this.id,
    required this.label,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    required this.isActive,
    required this.createdAt,
    this.repeatDays = RepeatSchedule.once,
    this.everyEntry = false,
    this.alertMode = AlertMode.alarm,
    this.triggerType = TriggerType.arrive,
    this.activeWindow,
    this.triggerOnEntry = 1,
    this.autoEndOnExit = false,
  });

  final String id;

  /// What the user is here to do, in their words — "Buy medicine" — falling
  /// back to the name of the place when they do not type anything.
  final String label;

  final double latitude;
  final double longitude;
  final double radiusMeters;
  final bool isActive;
  final DateTime createdAt;

  /// Weekdays this alarm is armed on; see [RepeatSchedule].
  final Set<int> repeatDays;

  /// When true, rings on every crossing (multiple times per day allowed),
  /// rather than locking to once per calendar day.
  final bool everyEntry;

  /// Whether arrival rings a full-screen alarm or posts a regular notification.
  final AlertMode alertMode;

  /// Whether this alarm fires when arriving in or leaving the area.
  final TriggerType triggerType;

  /// Optional time-of-day window during which the alarm may trigger.
  final ActiveTimeWindow? activeWindow;

  /// Which arrival into the zone triggers the alarm (1 = first entry).
  final int triggerOnEntry;

  /// When true (opt-in only, never default), automatically stops the ringing
  /// alarm or clears the arrival notification once the user leaves the area.
  /// Ignored for [TriggerType.exit] alarms.
  final bool autoEndOnExit;

  bool get repeats => everyEntry || repeatDays.isNotEmpty;
  bool get isNotificationOnly => alertMode == AlertMode.notification;
  bool get isExitTrigger => triggerType == TriggerType.exit;

  /// Effective auto-stop setting: only meaningful for arrival alarms.
  bool get effectiveAutoEndOnExit => autoEndOnExit && !isExitTrigger;

  /// How this alarm's repeat schedule reads in the list.
  String get scheduleLabel =>
      RepeatSchedule.describe(repeatDays, everyEntry: everyEntry);

  /// Compact summary of trigger type, repeat schedule, active time window, and
  /// entry threshold.
  String get scheduleSummary {
    final parts = <String>[
      if (isExitTrigger) 'On leaving',
      if (repeats) scheduleLabel,
      if (activeWindow != null) activeWindow!.format24h(),
      if (!everyEntry && !isExitTrigger && triggerOnEntry > 1)
        '${formatArrivalOrdinal(triggerOnEntry)} arrival',
    ];
    return parts.isEmpty ? '' : parts.join(', ');
  }

  static int sanitizeTriggerOnEntry(int? value) =>
      (value ?? 1).clamp(1, 10);

  LocationAlarm copyWith({
    String? label,
    double? latitude,
    double? longitude,
    double? radiusMeters,
    bool? isActive,
    Set<int>? repeatDays,
    bool? everyEntry,
    AlertMode? alertMode,
    TriggerType? triggerType,
    ActiveTimeWindow? activeWindow,
    bool clearActiveWindow = false,
    int? triggerOnEntry,
    bool? autoEndOnExit,
  }) {
    final nextEveryEntry = everyEntry ?? this.everyEntry;
    final nextTriggerType = triggerType ?? this.triggerType;
    final nextAutoEnd = nextTriggerType == TriggerType.exit
        ? false
        : (autoEndOnExit ?? this.autoEndOnExit);
    final nextTriggerOnEntry =
        (nextEveryEntry || nextTriggerType == TriggerType.exit)
            ? 1
            : (triggerOnEntry ?? this.triggerOnEntry);
    return LocationAlarm(
      id: id,
      label: label ?? this.label,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      radiusMeters: radiusMeters ?? this.radiusMeters,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      repeatDays: repeatDays ?? this.repeatDays,
      everyEntry: nextEveryEntry,
      alertMode: alertMode ?? this.alertMode,
      triggerType: nextTriggerType,
      activeWindow: clearActiveWindow ? null : (activeWindow ?? this.activeWindow),
      triggerOnEntry: nextTriggerOnEntry,
      autoEndOnExit: nextAutoEnd,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'latitude': latitude,
        'longitude': longitude,
        'radiusMeters': radiusMeters,
        'isActive': isActive,
        'createdAt': createdAt.toIso8601String(),
        // Sorted so an unchanged alarm serialises identically every time,
        // which keeps a rewrite of the list from looking like an edit.
        'repeatDays': (repeatDays.toList()..sort()),
        if (everyEntry) 'everyEntry': true,
        'alertMode': alertMode.name,
        if (isExitTrigger) 'triggerType': triggerType.name,
        if (activeWindow != null) ...{
          'activeStartMinute': activeWindow!.startMinute,
          'activeEndMinute': activeWindow!.endMinute,
        },
        if (!everyEntry && !isExitTrigger && triggerOnEntry > 1)
          'triggerOnEntry': triggerOnEntry,
        if (effectiveAutoEndOnExit) 'autoEndOnExit': true,
      };

  factory LocationAlarm.fromJson(Map<String, dynamic> json) {
    final everyEntry = json['everyEntry'] == true;
    final triggerType = TriggerType.fromJson(json['triggerType']);
    final autoEndOnExit =
        triggerType == TriggerType.arrive && json['autoEndOnExit'] == true;
    return LocationAlarm(
      id: json['id'] as String,
      label: json['label'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radiusMeters: (json['radiusMeters'] as num).toDouble(),
      isActive: json['isActive'] as bool,
      createdAt: DateTime.parse(json['createdAt'] as String),
      // Absent on every alarm saved before repeats existed, which is
      // exactly what those alarms were: one-shot.
      repeatDays: RepeatSchedule.sanitize(
        (json['repeatDays'] as List<dynamic>? ?? const [])
            .map((d) => (d as num).toInt()),
      ),
      everyEntry: everyEntry,
      alertMode: AlertMode.fromJson(json['alertMode']),
      triggerType: triggerType,
      activeWindow: ActiveTimeWindow.tryParse(
        json['activeStartMinute'],
        json['activeEndMinute'],
      ),
      triggerOnEntry: (everyEntry || triggerType == TriggerType.exit)
          ? 1
          : sanitizeTriggerOnEntry((json['triggerOnEntry'] as num?)?.toInt()),
      autoEndOnExit: autoEndOnExit,
    );
  }
}

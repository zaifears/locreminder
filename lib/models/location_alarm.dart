/// Weekdays an alarm is armed on, in `DateTime.weekday` numbering
/// (1 = Monday … 7 = Sunday).
///
/// Empty means a one-shot (fire once, then delete) when [LocationAlarm.everyEntry]
/// is false. With Always / once-per-day, the set is the day filter (all seven
/// = every day). Frequency itself is [LocationAlarm.everyEntry], not this set.
abstract final class RepeatSchedule {
  /// One-shot: empty day filter. What alarms saved before repeats existed use.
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

  /// How to say the day filter alone (no frequency).
  static String describeDays(Set<int> days) {
    if (days.isEmpty || days.length == 7) return 'every day';
    if (setEquals(days, weekdays)) return 'weekdays';
    if (setEquals(days, weekends)) return 'weekends';
    if (days.length == 1) return _longNames[days.first - 1];
    final sorted = days.toList()..sort();
    return sorted.map(shortName).join(', ');
  }

  /// How to say this schedule in a sentence.
  ///
  /// Frequency (Once / Once per day / Always) is separate from which
  /// weekdays the alarm is armed on.
  static String describe(Set<int> days, {bool everyEntry = false}) {
    if (!everyEntry && days.isEmpty) return 'Once';
    final freq = everyEntry ? 'Always' : 'Once per day';
    // Legacy Always records cleared days; treat that as every day.
    final armed = days.isEmpty ? daily : days;
    return '$freq · ${describeDays(armed)}';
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

/// How long a full-screen alarm may ring before it stops on its own.
///
/// [useDefault] is per-alarm only: follow Settings → Alarm length. Global
/// settings never store [useDefault]; they use a concrete value (initially
/// [seconds10]).
enum AlarmLength {
  useDefault('default', 'Default'),
  seconds5('5', '5 seconds'),
  seconds10('10', '10 seconds'),
  seconds15('15', '15 seconds'),
  seconds30('30', '30 seconds'),
  geofence('geofence', 'Geofence'),
  indefinite('indefinite', 'Indefinite');

  const AlarmLength(this.value, this.label);

  final String value;
  final String label;

  /// Concrete lengths shown in Settings (excludes [useDefault]).
  static const List<AlarmLength> globalOptions = [
    seconds5,
    seconds10,
    seconds15,
    seconds30,
    geofence,
    indefinite,
  ];

  /// Per-alarm picker: [useDefault] first, then the concrete options.
  static const List<AlarmLength> perAlarmOptions = [
    useDefault,
    seconds5,
    seconds10,
    seconds15,
    seconds30,
    geofence,
    indefinite,
  ];

  static AlarmLength fromValue(String? raw) {
    for (final option in AlarmLength.values) {
      if (option.value == raw) return option;
    }
    // Absent / unknown on an alarm → follow the global setting.
    return AlarmLength.useDefault;
  }

  /// Global settings never accept [useDefault]; unknown falls back to 10s.
  static AlarmLength fromGlobalValue(String? raw) {
    for (final option in globalOptions) {
      if (option.value == raw) return option;
    }
    return AlarmLength.seconds10;
  }

  bool get isTimed => switch (this) {
        AlarmLength.seconds5 ||
        AlarmLength.seconds10 ||
        AlarmLength.seconds15 ||
        AlarmLength.seconds30 =>
          true,
        AlarmLength.useDefault ||
        AlarmLength.geofence ||
        AlarmLength.indefinite =>
          false,
      };

  String get subtitle => switch (this) {
        AlarmLength.useDefault =>
          'Uses the Alarm length from Settings.',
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
    this.activeWindow,
    this.triggerOnEntry = 1,
    this.autoEndOnExit = true,
    this.alarmLength = AlarmLength.useDefault,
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

  /// When true, rings on every geofence re-entry (leave then enter), including
  /// multiple times the same day, still limited to [repeatDays] when that set
  /// is non-empty. Ignores [triggerOnEntry] and the once-per-day lock.
  final bool everyEntry;

  /// Whether arrival rings a full-screen alarm or posts a regular notification.
  final AlertMode alertMode;

  /// Optional time-of-day window during which the alarm may trigger.
  final ActiveTimeWindow? activeWindow;

  /// Which arrival into the zone triggers the alarm (1 = first entry).
  final int triggerOnEntry;

  /// When true, stops a ringing full-screen alarm / clears the arrival
  /// notification once the user leaves this alarm's radius.
  final bool autoEndOnExit;

  /// Full-screen ring cut-off. Ignored for [AlertMode.notification].
  final AlarmLength alarmLength;

  bool get repeats => everyEntry || repeatDays.isNotEmpty;
  bool get isNotificationOnly => alertMode == AlertMode.notification;

  /// How this alarm's schedule reads in the list.
  String get scheduleLabel =>
      RepeatSchedule.describe(repeatDays, everyEntry: everyEntry);

  /// Compact summary of schedule, active time window, and entry threshold.
  String get scheduleSummary {
    final parts = <String>[
      if (everyEntry || repeats) scheduleLabel,
      if (activeWindow != null) activeWindow!.format24h(),
      if (!everyEntry && triggerOnEntry > 1)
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
    ActiveTimeWindow? activeWindow,
    bool clearActiveWindow = false,
    int? triggerOnEntry,
    bool? autoEndOnExit,
    AlarmLength? alarmLength,
  }) {
    return LocationAlarm(
      id: id,
      label: label ?? this.label,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      radiusMeters: radiusMeters ?? this.radiusMeters,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      repeatDays: repeatDays ?? this.repeatDays,
      everyEntry: everyEntry ?? this.everyEntry,
      alertMode: alertMode ?? this.alertMode,
      activeWindow: clearActiveWindow ? null : (activeWindow ?? this.activeWindow),
      triggerOnEntry: triggerOnEntry ?? this.triggerOnEntry,
      autoEndOnExit: autoEndOnExit ?? this.autoEndOnExit,
      alarmLength: alarmLength ?? this.alarmLength,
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
        // Once = empty days; Always / once-per-day keep their day filter.
        'repeatDays': repeatDays.toList()..sort(),
        if (everyEntry) 'everyEntry': true,
        'alertMode': alertMode.name,
        if (activeWindow != null) ...{
          'activeStartMinute': activeWindow!.startMinute,
          'activeEndMinute': activeWindow!.endMinute,
        },
        if (!everyEntry && triggerOnEntry > 1) 'triggerOnEntry': triggerOnEntry,
        // Default is on; only persist the off case so older records without
        // the key keep the same default when this build reads them.
        if (!autoEndOnExit) 'autoEndOnExit': false,
        // Default is "follow Settings"; only persist an explicit override.
        if (alarmLength != AlarmLength.useDefault) 'alarmLength': alarmLength.value,
      };

  factory LocationAlarm.fromJson(Map<String, dynamic> json) {
    final everyEntry = json['everyEntry'] == true;
    final parsedDays = RepeatSchedule.sanitize(
      (json['repeatDays'] as List<dynamic>? ?? const [])
          .map((d) => (d as num).toInt()),
    );
    return LocationAlarm(
      id: json['id'] as String,
      label: json['label'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radiusMeters: (json['radiusMeters'] as num).toDouble(),
      isActive: json['isActive'] as bool,
      createdAt: DateTime.parse(json['createdAt'] as String),
      // Once = empty days. Legacy Always cleared days — treat as every day.
      // Absent repeatDays on old one-shots stays empty.
      repeatDays: everyEntry && parsedDays.isEmpty
          ? RepeatSchedule.daily
          : parsedDays,
      everyEntry: everyEntry,
      alertMode: AlertMode.fromJson(json['alertMode']),
      activeWindow: ActiveTimeWindow.tryParse(
        json['activeStartMinute'],
        json['activeEndMinute'],
      ),
      triggerOnEntry: everyEntry
          ? 1
          : sanitizeTriggerOnEntry(
              (json['triggerOnEntry'] as num?)?.toInt(),
            ),
      // Absent key (legacy) means on — matching the product default.
      autoEndOnExit: json['autoEndOnExit'] != false,
      alarmLength: AlarmLength.fromValue(json['alarmLength'] as String?),
    );
  }
}

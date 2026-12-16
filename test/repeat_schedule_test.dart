import 'package:flutter_test/flutter_test.dart';
import 'package:locreminder/models/location_alarm.dart';

LocationAlarm _alarm({Set<int> repeatDays = RepeatSchedule.once}) => LocationAlarm(
      id: 'abc123',
      label: 'Buy medicine',
      latitude: 23.8103,
      longitude: 90.4125,
      radiusMeters: 500,
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1, 8, 30),
      repeatDays: repeatDays,
    );

void main() {
  group('RepeatSchedule.describe', () {
    test('names the presets the picker offers', () {
      expect(RepeatSchedule.describe(RepeatSchedule.once), 'Once');
      expect(RepeatSchedule.describe(RepeatSchedule.daily), 'Every day');
      expect(RepeatSchedule.describe(RepeatSchedule.weekdays), 'Weekdays');
      expect(RepeatSchedule.describe(RepeatSchedule.weekends), 'Weekends');
    });

    test('a single day reads as a weekly repeat', () {
      expect(RepeatSchedule.describe({2}), 'Every Tuesday');
      expect(RepeatSchedule.describe({7}), 'Every Sunday');
    });

    test('an arbitrary set lists its days in week order', () {
      // Deliberately out of order going in: the set has no order of its own,
      // so the label has to impose one or it changes between rebuilds.
      expect(RepeatSchedule.describe({5, 1, 3}), 'Mon, Wed, Fri');
    });
  });

  group('sanitize', () {
    test('drops days outside 1..7', () {
      expect(RepeatSchedule.sanitize([0, 1, 5, 8, -3, 7]), {1, 5, 7});
    });

    test('an empty or entirely invalid list becomes once', () {
      expect(RepeatSchedule.sanitize([]), RepeatSchedule.once);
      expect(RepeatSchedule.sanitize([0, 99]), RepeatSchedule.once);
    });
  });

  group('LocationAlarm JSON', () {
    test('round-trips a repeating alarm', () {
      final restored = LocationAlarm.fromJson(
        _alarm(repeatDays: {1, 3, 5}).toJson(),
      );
      expect(restored.repeatDays, {1, 3, 5});
      expect(restored.repeats, isTrue);
      expect(restored.label, 'Buy medicine');
    });

    test('serialises the days in a stable order', () {
      final json = _alarm(repeatDays: {5, 1, 3}).toJson();
      expect(json['repeatDays'], [1, 3, 5]);
    });

    test('an alarm saved before repeats existed loads as one-shot', () {
      // Exactly what is on disk for every user upgrading from 1.8.0 and
      // earlier: no repeatDays key at all.
      final legacy = {
        'id': 'legacy',
        'label': 'Bus stop',
        'latitude': 23.8103,
        'longitude': 90.4125,
        'radiusMeters': 500.0,
        'isActive': true,
        'createdAt': '2026-01-01T08:30:00.000Z',
      };

      final restored = LocationAlarm.fromJson(legacy);

      expect(restored.repeatDays, RepeatSchedule.once);
      expect(restored.repeats, isFalse);
      expect(restored.scheduleLabel, 'Once');
    });

    test('a corrupt repeatDays value cannot reach the native side', () {
      final json = _alarm().toJson()..['repeatDays'] = [0, 3, 9];
      expect(LocationAlarm.fromJson(json).repeatDays, {3});
    });
  });

  group('copyWith', () {
    test('changes the schedule without touching anything else', () {
      final updated = _alarm().copyWith(repeatDays: RepeatSchedule.daily);
      expect(updated.repeatDays, RepeatSchedule.daily);
      expect(updated.label, 'Buy medicine');
      expect(updated.radiusMeters, 500);
      expect(updated.isActive, isTrue);
    });

    test('leaves the schedule alone when not asked to change it', () {
      final updated = _alarm(repeatDays: {6}).copyWith(isActive: false);
      expect(updated.repeatDays, {6});
      expect(updated.isActive, isFalse);
    });

    test('updates location, label, and radius while preserving other fields', () {
      final updated = _alarm().copyWith(
        label: 'New destination',
        latitude: 22.3569,
        longitude: 91.7832,
        radiusMeters: 1000,
      );
      expect(updated.label, 'New destination');
      expect(updated.latitude, 22.3569);
      expect(updated.longitude, 91.7832);
      expect(updated.radiusMeters, 1000);
      expect(updated.id, 'abc123');
      expect(updated.isActive, isTrue);
    });

    test('clears activeWindow when clearActiveWindow is true', () {
      final withWindow = _alarm().copyWith(
        activeWindow: const ActiveTimeWindow(startMinute: 960, endMinute: 1140),
      );
      expect(withWindow.activeWindow, isNotNull);
      final cleared = withWindow.copyWith(clearActiveWindow: true);
      expect(cleared.activeWindow, isNull);
    });
  });

  group('ActiveTimeWindow', () {
    test('checks same-day windows inclusively', () {
      const w = ActiveTimeWindow(startMinute: 16 * 60, endMinute: 19 * 60);
      expect(w.format24h(), '16:00 to 19:00');
      expect(w.contains(15 * 60 + 59), isFalse);
      expect(w.contains(16 * 60), isTrue);
      expect(w.contains(17 * 60 + 30), isTrue);
      expect(w.contains(19 * 60), isTrue);
      expect(w.contains(19 * 60 + 1), isFalse);
    });

    test('checks overnight windows across midnight and rolls weekday back before endMinute', () {
      const w = ActiveTimeWindow(startMinute: 22 * 60, endMinute: 6 * 60);
      expect(w.format24h(), '22:00 to 06:00');
      expect(w.contains(21 * 60 + 59), isFalse);
      expect(w.contains(22 * 60), isTrue);
      expect(w.contains(0), isTrue);
      expect(w.contains(5 * 60 + 59), isTrue);
      expect(w.contains(6 * 60), isTrue);
      expect(w.contains(6 * 60 + 1), isFalse);

      // 2026-12-04 is Friday (5); 2026-12-05 is Saturday (6); 2026-12-07 is Monday (1).
      expect(w.effectiveWeekday(DateTime(2026, 12, 4, 23, 0)), 5);
      expect(w.effectiveWeekday(DateTime(2026, 12, 5, 1, 30)), 5);
      expect(w.effectiveWeekday(DateTime(2026, 12, 4, 5, 0)), 4);
      expect(w.effectiveWeekday(DateTime(2026, 12, 7, 2, 0)), 7);
    });

    test('tryParse rejects equal, null, or out-of-range values', () {
      expect(ActiveTimeWindow.tryParse(null, 600), isNull);
      expect(ActiveTimeWindow.tryParse(600, 600), isNull);
      expect(ActiveTimeWindow.tryParse(-1, 600), isNull);
      expect(ActiveTimeWindow.tryParse(600, 1440), isNull);
      expect(
        ActiveTimeWindow.tryParse(960, 1140),
        const ActiveTimeWindow(startMinute: 960, endMinute: 1140),
      );
    });
  });

  group('AlertMode, triggerOnEntry, and scheduleSummary', () {
    test('round-trips alertMode, activeWindow, and triggerOnEntry in JSON', () {
      final original = _alarm(repeatDays: RepeatSchedule.weekdays).copyWith(
        alertMode: AlertMode.notification,
        activeWindow: const ActiveTimeWindow(startMinute: 960, endMinute: 1140),
        triggerOnEntry: 2,
      );
      final restored = LocationAlarm.fromJson(original.toJson());
      expect(restored.alertMode, AlertMode.notification);
      expect(restored.isNotificationOnly, isTrue);
      expect(restored.activeWindow, const ActiveTimeWindow(startMinute: 960, endMinute: 1140));
      expect(restored.triggerOnEntry, 2);
      expect(restored.scheduleSummary, 'Weekdays, 16:00 to 19:00, 2nd arrival');
    });

    test('legacy JSON defaults to alarm mode, any time, and 1st arrival', () {
      final legacy = {
        'id': 'legacy2',
        'label': 'Station',
        'latitude': 23.8103,
        'longitude': 90.4125,
        'radiusMeters': 500.0,
        'isActive': true,
        'createdAt': '2026-01-01T08:30:00.000Z',
      };
      final restored = LocationAlarm.fromJson(legacy);
      expect(restored.alertMode, AlertMode.alarm);
      expect(restored.isNotificationOnly, isFalse);
      expect(restored.activeWindow, isNull);
      expect(restored.triggerOnEntry, 1);
      expect(restored.scheduleSummary, isEmpty);
    });

    test('formatArrivalOrdinal handles 1st, 2nd, 3rd, 4th, 11th', () {
      expect(formatArrivalOrdinal(1), '1st');
      expect(formatArrivalOrdinal(2), '2nd');
      expect(formatArrivalOrdinal(3), '3rd');
      expect(formatArrivalOrdinal(4), '4th');
      expect(formatArrivalOrdinal(11), '11th');
    });
  });

  group('Always mode (everyEntry)', () {
    test('describe formats Always with all days or selected days', () {
      expect(
        RepeatSchedule.describe(RepeatSchedule.daily, everyEntry: true),
        'Always',
      );
      expect(
        RepeatSchedule.describe(RepeatSchedule.once, everyEntry: true),
        'Always',
      );
      expect(
        RepeatSchedule.describe(RepeatSchedule.weekdays, everyEntry: true),
        'Always (Weekdays)',
      );
    });

    test('round-trips everyEntry with days and clears triggerOnEntry', () {
      final original = _alarm(repeatDays: RepeatSchedule.weekdays).copyWith(
        everyEntry: true,
        triggerOnEntry: 3,
      );
      final json = original.toJson();
      expect(json['everyEntry'], isTrue);
      expect(json['repeatDays'], [1, 2, 3, 4, 5]);
      expect(json.containsKey('triggerOnEntry'), isFalse);

      final restored = LocationAlarm.fromJson(json);
      expect(restored.everyEntry, isTrue);
      expect(restored.repeats, isTrue);
      expect(restored.triggerOnEntry, 1);
      expect(restored.scheduleLabel, 'Always (Weekdays)');
      expect(restored.scheduleSummary, 'Always (Weekdays)');
    });

    test('legacy JSON without everyEntry loads as false', () {
      final restored = LocationAlarm.fromJson(_alarm().toJson());
      expect(restored.everyEntry, isFalse);
      expect(restored.repeats, isFalse);
    });
  });

  group('TriggerType (on leaving)', () {
    test('defaults to arrive and omits triggerType in JSON', () {
      final alarm = _alarm();
      expect(alarm.triggerType, TriggerType.arrive);
      expect(alarm.isExitTrigger, isFalse);
      expect(alarm.toJson().containsKey('triggerType'), isFalse);
    });

    test('round-trips exit trigger and disables autoEndOnExit & triggerOnEntry', () {
      final original = _alarm(repeatDays: RepeatSchedule.daily).copyWith(
        triggerType: TriggerType.exit,
        autoEndOnExit: true,
        triggerOnEntry: 3,
      );
      expect(original.isExitTrigger, isTrue);
      expect(original.autoEndOnExit, isFalse);
      expect(original.effectiveAutoEndOnExit, isFalse);
      expect(original.triggerOnEntry, 1);
      expect(original.scheduleSummary, 'On leaving, Every day');

      final json = original.toJson();
      expect(json['triggerType'], 'exit');
      expect(json.containsKey('autoEndOnExit'), isFalse);
      expect(json.containsKey('triggerOnEntry'), isFalse);

      final restored = LocationAlarm.fromJson(json);
      expect(restored.triggerType, TriggerType.exit);
      expect(restored.isExitTrigger, isTrue);
      expect(restored.autoEndOnExit, isFalse);
      expect(restored.triggerOnEntry, 1);
    });
  });

  group('autoEndOnExit (opt-in only)', () {
    test('defaults to false and omits the key in JSON', () {
      final alarm = _alarm();
      expect(alarm.autoEndOnExit, isFalse);
      expect(alarm.effectiveAutoEndOnExit, isFalse);
      expect(alarm.toJson().containsKey('autoEndOnExit'), isFalse);
    });

    test('persists true when explicitly enabled on an arrival alarm', () {
      final original = _alarm().copyWith(autoEndOnExit: true);
      final json = original.toJson();
      expect(json['autoEndOnExit'], isTrue);
      final restored = LocationAlarm.fromJson(json);
      expect(restored.autoEndOnExit, isTrue);
      expect(restored.effectiveAutoEndOnExit, isTrue);
    });

    test('legacy JSON without autoEndOnExit loads as false', () {
      final legacy = {
        'id': 'legacy-auto',
        'label': 'Shop',
        'latitude': 23.8103,
        'longitude': 90.4125,
        'radiusMeters': 500.0,
        'isActive': true,
        'createdAt': '2026-01-01T08:30:00.000Z',
      };
      expect(LocationAlarm.fromJson(legacy).autoEndOnExit, isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:locreminder/models/location_alarm.dart';

void main() {
  group('AlarmLength', () {
    test('fromValue maps every stored option including default', () {
      expect(AlarmLength.fromValue('default'), AlarmLength.useDefault);
      expect(AlarmLength.fromValue('5'), AlarmLength.seconds5);
      expect(AlarmLength.fromValue('10'), AlarmLength.seconds10);
      expect(AlarmLength.fromValue('15'), AlarmLength.seconds15);
      expect(AlarmLength.fromValue('30'), AlarmLength.seconds30);
      expect(AlarmLength.fromValue('geofence'), AlarmLength.geofence);
      expect(AlarmLength.fromValue('indefinite'), AlarmLength.indefinite);
    });

    test('fromValue defaults unknown or null to useDefault', () {
      expect(AlarmLength.fromValue(null), AlarmLength.useDefault);
      expect(AlarmLength.fromValue(''), AlarmLength.useDefault);
      expect(AlarmLength.fromValue('90'), AlarmLength.useDefault);
    });

    test('fromGlobalValue rejects default and unknown → 10 seconds', () {
      expect(AlarmLength.fromGlobalValue(null), AlarmLength.seconds10);
      expect(AlarmLength.fromGlobalValue('default'), AlarmLength.seconds10);
      expect(AlarmLength.fromGlobalValue('15'), AlarmLength.seconds15);
      expect(AlarmLength.fromGlobalValue('geofence'), AlarmLength.geofence);
    });

    test('per-alarm options lead with Default; global options exclude it', () {
      expect(AlarmLength.perAlarmOptions.first, AlarmLength.useDefault);
      expect(AlarmLength.globalOptions.contains(AlarmLength.useDefault), isFalse);
      expect(
        AlarmLength.globalOptions.map((e) => e.label).toList(),
        [
          '5 seconds',
          '10 seconds',
          '15 seconds',
          '30 seconds',
          'Geofence',
          'Indefinite',
        ],
      );
    });
  });

  group('LocationAlarm.alarmLength', () {
    LocationAlarm alarm({AlarmLength length = AlarmLength.useDefault}) =>
        LocationAlarm(
          id: '1',
          label: 'Test',
          latitude: 0,
          longitude: 0,
          radiusMeters: 100,
          isActive: true,
          createdAt: DateTime.utc(2026, 1, 1),
          alarmLength: length,
        );

    test('defaults to useDefault and omits key from JSON', () {
      final a = alarm();
      expect(a.alarmLength, AlarmLength.useDefault);
      expect(a.toJson().containsKey('alarmLength'), isFalse);
    });

    test('round-trips a concrete override', () {
      final original = alarm(length: AlarmLength.seconds15);
      final json = original.toJson();
      expect(json['alarmLength'], '15');
      expect(LocationAlarm.fromJson(json).alarmLength, AlarmLength.seconds15);
    });

    test('legacy records without the key follow Settings (useDefault)', () {
      final legacy = alarm().toJson();
      legacy.remove('alarmLength');
      expect(LocationAlarm.fromJson(legacy).alarmLength, AlarmLength.useDefault);
    });
  });
}

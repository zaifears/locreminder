import 'package:flutter_test/flutter_test.dart';
import 'package:locreminder/data/speed_camera_sets.dart';
import 'package:locreminder/models/location_alarm.dart';
import 'package:locreminder/services/alarm_set_service.dart';

LocationAlarm _manual(String label) => LocationAlarm(
      id: 'manual-$label',
      label: label,
      latitude: 1,
      longitude: 2,
      radiusMeters: 100,
      isActive: true,
      createdAt: DateTime.utc(2026, 1, 1),
    );

void main() {
  group('AlarmSetService', () {
    test('Bellevue catalog has corridor and school sites', () {
      expect(SpeedCameraSets.bellevue, hasLength(10));
      expect(
        SpeedCameraSets.bellevue.where((s) => s.isSchoolZone),
        hasLength(3),
      );
      expect(
        SpeedCameraSets.bellevue.where((s) => !s.isSchoolZone),
        hasLength(7),
      );
    });

    test('Seattle catalog includes school zones and arterials', () {
      expect(SpeedCameraSets.seattle.length, greaterThan(70));
      expect(
        SpeedCameraSets.seattle.where((s) => s.label.startsWith('Seattle speed:')),
        hasLength(4),
      );
      expect(
        SpeedCameraSets.seattle.where((s) => s.isSchoolZone),
        hasLength(70),
      );
    });

    test('isEnabled is false until every catalog label exists', () {
      expect(AlarmSetService.isEnabled(const [], SpeedCameraSets.bellevueId), isFalse);

      final partial = [
        LocationAlarm(
          id: '1',
          label: SpeedCameraSets.bellevue.first.label,
          latitude: 0,
          longitude: 0,
          radiusMeters: 300,
          isActive: true,
          createdAt: DateTime.utc(2026, 1, 1),
          everyEntry: true,
        ),
      ];
      expect(AlarmSetService.isEnabled(partial, SpeedCameraSets.bellevueId), isFalse);
    });

    test('enable uses school window on school sites and 24/7 on corridors', () {
      var n = 0;
      final change = AlarmSetService.enable(
        [_manual('Keep me')],
        SpeedCameraSets.bellevueId,
        now: DateTime.utc(2026, 6, 1),
        newId: () => 'id-${n++}',
      );

      expect(change.added, hasLength(10));
      final schools = change.added.where(
        (a) => a.label.startsWith('Bellevue school:'),
      );
      final corridors = change.added.where(
        (a) => a.label.startsWith('Bellevue speed:'),
      );
      expect(schools, hasLength(3));
      expect(corridors, hasLength(7));

      for (final alarm in schools) {
        expect(alarm.everyEntry, isTrue);
        expect(alarm.repeatDays, RepeatSchedule.weekdays);
        expect(alarm.activeWindow, AlarmSetService.schoolWindow);
        expect(alarm.autoEndOnExit, isTrue);
      }
      for (final alarm in corridors) {
        expect(alarm.everyEntry, isTrue);
        expect(alarm.repeatDays, RepeatSchedule.daily);
        expect(alarm.activeWindow, isNull);
      }
      expect(AlarmSetService.isEnabled(change.alarms, SpeedCameraSets.bellevueId), isTrue);
    });

    test('Seattle school sites get weekdays 7-17', () {
      var n = 0;
      final change = AlarmSetService.enable(
        const [],
        SpeedCameraSets.seattleId,
        newId: () => 's-${n++}',
      );
      final school = change.added.firstWhere(
        (a) => a.label.startsWith('Seattle school:'),
      );
      final arterial = change.added.firstWhere(
        (a) => a.label.startsWith('Seattle speed:'),
      );
      expect(school.repeatDays, RepeatSchedule.weekdays);
      expect(school.activeWindow, AlarmSetService.schoolWindow);
      expect(arterial.repeatDays, RepeatSchedule.daily);
      expect(arterial.activeWindow, isNull);
    });

    test('refreshSchedules updates existing school windows and coords', () {
      final site = SpeedCameraSets.bellevue.firstWhere((s) => s.isSchoolZone);
      final stale = LocationAlarm(
        id: '1',
        label: site.label,
        latitude: 1,
        longitude: 2,
        radiusMeters: 300,
        isActive: true,
        createdAt: DateTime.utc(2026, 1, 1),
        repeatDays: RepeatSchedule.daily,
        everyEntry: true,
      );
      final change = AlarmSetService.refreshSchedules(
        [stale],
        SpeedCameraSets.bellevueId,
      );
      expect(change.added, isEmpty);
      expect(change.updated, hasLength(1));
      expect(change.updated.single.repeatDays, RepeatSchedule.weekdays);
      expect(change.updated.single.activeWindow, AlarmSetService.schoolWindow);
      expect(change.updated.single.latitude, site.latitude);
      expect(change.updated.single.longitude, site.longitude);
      expect(change.alarms, hasLength(1));
    });

    test('enable is idempotent for labels already present', () {
      final first = AlarmSetService.enable(
        const [],
        SpeedCameraSets.bellevueId,
        newId: () => 'a',
      );
      var n = 0;
      final second = AlarmSetService.enable(
        first.alarms,
        SpeedCameraSets.bellevueId,
        newId: () => 'b-${n++}',
      );
      expect(second.added, isEmpty);
      expect(second.alarms, hasLength(10));
    });

    test('disable removes only exact catalog labels', () {
      final enabled = AlarmSetService.enable(
        [_manual('Keep me'), _manual('Bellevue speed: 148th Ave NE (edited)')],
        SpeedCameraSets.bellevueId,
        newId: () => DateTime.now().microsecondsSinceEpoch.toString(),
      );
      final renamed = enabled.alarms.map((a) {
        if (a.label == SpeedCameraSets.bellevue.first.label) {
          return a.copyWith(label: '${a.label} renamed');
        }
        return a;
      }).toList();

      final change = AlarmSetService.disable(renamed, SpeedCameraSets.bellevueId);
      expect(change.removed, hasLength(9));
      expect(
        change.alarms.map((a) => a.label),
        containsAll([
          'Keep me',
          'Bellevue speed: 148th Ave NE (edited)',
          '${SpeedCameraSets.bellevue.first.label} renamed',
        ]),
      );
      expect(AlarmSetService.isEnabled(change.alarms, SpeedCameraSets.bellevueId), isFalse);
    });
  });
}

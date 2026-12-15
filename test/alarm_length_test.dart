import 'package:flutter_test/flutter_test.dart';
import 'package:locreminder/widgets/alarm_length_section.dart';

void main() {
  group('AlarmLength', () {
    test('fromValue maps every stored option', () {
      expect(AlarmLength.fromValue('5'), AlarmLength.seconds5);
      expect(AlarmLength.fromValue('10'), AlarmLength.seconds10);
      expect(AlarmLength.fromValue('15'), AlarmLength.seconds15);
      expect(AlarmLength.fromValue('30'), AlarmLength.seconds30);
      expect(AlarmLength.fromValue('geofence'), AlarmLength.geofence);
      expect(AlarmLength.fromValue('indefinite'), AlarmLength.indefinite);
    });

    test('fromValue defaults unknown or null to geofence', () {
      expect(AlarmLength.fromValue(null), AlarmLength.geofence);
      expect(AlarmLength.fromValue(''), AlarmLength.geofence);
      expect(AlarmLength.fromValue('90'), AlarmLength.geofence);
    });

    test('labels match the settings dropdown', () {
      expect(AlarmLength.values.map((e) => e.label).toList(), [
        '5 seconds',
        '10 seconds',
        '15 seconds',
        '30 seconds',
        'Geofence',
        'Indefinite',
      ]);
    });
  });
}

import '../data/speed_camera_sets.dart';
import '../models/location_alarm.dart';

/// Result of enabling or disabling a predefined alarm set.
class AlarmSetChange {
  const AlarmSetChange({
    required this.alarms,
    required this.added,
    required this.updated,
    required this.removed,
  });

  final List<LocationAlarm> alarms;
  final List<LocationAlarm> added;

  /// Existing catalog alarms whose schedule was brought back in line with
  /// the set definition (school window vs 24/7).
  final List<LocationAlarm> updated;
  final List<LocationAlarm> removed;

  int get changedCount => added.length + updated.length + removed.length;
}

/// Create / delete alarms for predefined sets by exact catalog label.
abstract final class AlarmSetService {
  static final ActiveTimeWindow schoolWindow = ActiveTimeWindow(
    startMinute: SpeedCameraSets.schoolWindowStartMinute,
    endMinute: SpeedCameraSets.schoolWindowEndMinute,
  );

  /// True when every catalog label for [setId] is present (exact match).
  static bool isEnabled(List<LocationAlarm> alarms, String setId) {
    final labels = _labelsFor(setId);
    if (labels.isEmpty) return false;
    final existing = alarms.map((a) => a.label).toSet();
    return labels.every(existing.contains);
  }

  /// Refreshes schedule on existing exact catalog labels only (no creates).
  static AlarmSetChange refreshSchedules(
    List<LocationAlarm> alarms,
    String setId,
  ) {
    final siteByLabel = {
      for (final s in SpeedCameraSets.sitesFor(setId)) s.label: s,
    };
    final updated = <LocationAlarm>[];
    final next = <LocationAlarm>[];

    for (final alarm in alarms) {
      final site = siteByLabel[alarm.label];
      if (site == null) {
        next.add(alarm);
        continue;
      }
      final synced = _withCatalogSchedule(alarm, site);
      if (_scheduleDiffers(alarm, synced)) {
        updated.add(synced);
        next.add(synced);
      } else {
        next.add(alarm);
      }
    }

    return AlarmSetChange(
      alarms: next,
      added: const [],
      updated: updated,
      removed: const [],
    );
  }

  /// Adds missing catalog sites and refreshes schedule on existing exact
  /// catalog labels (school = weekdays 7–17; corridor = Always, every day).
  static AlarmSetChange enable(
    List<LocationAlarm> alarms,
    String setId, {
    DateTime? now,
    String Function()? newId,
  }) {
    final refreshed = refreshSchedules(alarms, setId);
    final sites = SpeedCameraSets.sitesFor(setId);
    final existingLabels = refreshed.alarms.map((a) => a.label).toSet();
    final createdAt = now ?? DateTime.now();
    final idFactory =
        newId ?? () => DateTime.now().microsecondsSinceEpoch.toString();

    final added = <LocationAlarm>[];
    for (final site in sites) {
      if (existingLabels.contains(site.label)) continue;
      added.add(
        _withCatalogSchedule(
          LocationAlarm(
            id: idFactory(),
            label: site.label,
            latitude: site.latitude,
            longitude: site.longitude,
            radiusMeters: SpeedCameraSets.defaultRadiusMeters,
            isActive: true,
            createdAt: createdAt,
          ),
          site,
        ),
      );
      existingLabels.add(site.label);
    }

    return AlarmSetChange(
      alarms: [...refreshed.alarms, ...added],
      added: added,
      updated: refreshed.updated,
      removed: const [],
    );
  }

  /// Removes alarms whose label exactly matches a catalog entry for [setId].
  /// Renamed alarms are kept.
  static AlarmSetChange disable(List<LocationAlarm> alarms, String setId) {
    final labels = _labelsFor(setId);
    if (labels.isEmpty) {
      return AlarmSetChange(
        alarms: alarms,
        added: const [],
        updated: const [],
        removed: const [],
      );
    }

    final kept = <LocationAlarm>[];
    final removed = <LocationAlarm>[];
    for (final alarm in alarms) {
      if (labels.contains(alarm.label)) {
        removed.add(alarm);
      } else {
        kept.add(alarm);
      }
    }

    return AlarmSetChange(
      alarms: kept,
      added: const [],
      updated: const [],
      removed: removed,
    );
  }

  static LocationAlarm _withCatalogSchedule(
    LocationAlarm alarm,
    SpeedCameraSite site,
  ) {
    // Keep exact catalog pins on the published camera sites (coords can move
    // when the catalog is corrected).
    if (site.isSchoolZone) {
      return alarm.copyWith(
        latitude: site.latitude,
        longitude: site.longitude,
        repeatDays: RepeatSchedule.weekdays,
        everyEntry: true,
        autoEndOnExit: true,
        activeWindow: schoolWindow,
        triggerOnEntry: 1,
      );
    }
    return alarm.copyWith(
      latitude: site.latitude,
      longitude: site.longitude,
      repeatDays: RepeatSchedule.daily,
      everyEntry: true,
      autoEndOnExit: true,
      clearActiveWindow: true,
      triggerOnEntry: 1,
    );
  }

  static bool _scheduleDiffers(LocationAlarm a, LocationAlarm b) =>
      a.latitude != b.latitude ||
      a.longitude != b.longitude ||
      a.everyEntry != b.everyEntry ||
      a.autoEndOnExit != b.autoEndOnExit ||
      a.triggerOnEntry != b.triggerOnEntry ||
      a.activeWindow != b.activeWindow ||
      a.repeatDays.length != b.repeatDays.length ||
      !a.repeatDays.containsAll(b.repeatDays);

  static Set<String> _labelsFor(String setId) =>
      SpeedCameraSets.sitesFor(setId).map((s) => s.label).toSet();
}

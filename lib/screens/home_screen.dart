import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../main.dart';
import '../models/location_alarm.dart';
import '../data/speed_camera_sets.dart';
import '../services/alarm_repository.dart';
import '../services/alarm_set_service.dart';
import '../services/native_bridge.dart';
import '../services/offline_maps.dart';
import '../services/permission_service.dart';
import '../services/unit_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_drawer.dart';
import '../widgets/map_pin.dart';
import '../widgets/map_tiles.dart';
import '../widgets/offline_notice.dart';
import '../widgets/schedule_sheet.dart';
import 'location_picker_screen.dart';
import 'reliability_screen.dart';

/// Formats a metre distance the way a person would say it, in the chosen unit.
String formatDistance(double metres, [DistanceUnit unit = DistanceUnit.km]) =>
    formatDistanceWithUnit(metres, unit);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _defaultPosition = LatLng(23.8103, 90.4125); // Dhaka

  // The alarm sheet's resting and full sizes, shared with the map controls so
  // the two cannot drift apart.
  static const _sheetCollapsed = 0.13;
  static const _sheetExpanded = 0.62;
  // Past this the sheet owns the screen and the map controls step aside.
  static const _controlsFadeAt = 0.30;
  /// Ceiling for any transient message, in seconds.
  static const _maxNoticeSeconds = 5;

  final _repository = AlarmRepository();
  final _nativeBridge = NativeBridge();
  final _permissionService = PermissionService();
  final _mapController = MapController();

  List<LocationAlarm> _alarms = [];
  LatLng _initialPosition = _defaultPosition;
  LatLng? _userLocation;
  double? _userAccuracy;
  double? _userSpeed;
  PermissionStatusSummary? _permissions;
  bool _loading = true;
  bool _locating = false;
  MapStyle _mapStyle = MapStyle.standard;

  /// How far the alarm sheet is drawn up, as a fraction of screen height.
  /// Held as a [ValueNotifier] so dragging the sheet updates only the floating
  /// map controls without rebuilding [FlutterMap] at 60–120 fps.
  final ValueNotifier<double> _sheetExtent = ValueNotifier(_sheetCollapsed);
  bool _alarmRinging = false;

  /// Keeps the blue dot and the distance on each alarm card moving while the
  /// app is open and something is armed.
  ///
  /// It reads the fix the watch service has already taken rather than asking
  /// the platform for one of its own, so watching your own progress costs no
  /// battery beyond what the alarm was spending anyway. Without it the dot
  /// was frozen wherever it stood when the screen was opened — which nobody
  /// notices while the map is drawing, and everybody notices when the map is
  /// blank and this readout is the only thing left saying how far the stop
  /// still is.
  Timer? _tracker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void dispose() {
    _stopTracking();
    _sheetExtent.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconcileTriggeredAlarms();
      _refreshRingingState();
      _refreshPermissions();
      _locateUser();
      _updateTracking();
    } else {
      // Nothing on screen to follow. The native watch service carries on
      // regardless — it is the thing that actually rings.
      _stopTracking();
      if (state == AppLifecycleState.paused) {
        // Release decoded RGBA map tiles while backgrounded so low-RAM phones
        // are less likely to evict our background watch process.
        PaintingBinding.instance.imageCache.clear();
      }
    }
  }

  /// Follows the user's position while, and only while, there is something
  /// armed to follow it for.
  void _updateTracking() {
    if (_alarms.any((a) => a.isActive)) {
      _tracker ??= Timer.periodic(
        const Duration(seconds: 5),
        (_) => _locateUser(),
      );
    } else {
      _stopTracking();
    }
  }

  void _stopTracking() {
    _tracker?.cancel();
    _tracker = null;
  }

  /// Everything the map needs before it can be shown.
  ///
  /// The `finally` is the point: each step here talks to storage or to the
  /// platform, and anything that throws on the way used to leave `_loading`
  /// true forever — a permanent spinner instead of a map, on a device where
  /// one of these calls happens to misbehave. Clearing the flag regardless
  /// means the worst case is a map missing some state, which the app already
  /// recovers from on the next resume.
  Future<void> _bootstrap() async {
    try {
      final style = await MapStyleStore.load();
      if (mounted) setState(() => _mapStyle = style);
      var alarms = await _repository.loadAll();
      alarms = await _syncEnabledAlarmSetSchedules(alarms);
      if (mounted) setState(() => _alarms = alarms);
      await _reconcileTriggeredAlarms();
      await _refreshRingingState();
      await _refreshPermissions();
      await _locateUser();
      _updateTracking();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Refresh school/corridor schedules on existing catalog alarms after an
  /// upgrade. Does not create new sites — turn the set on again for those.
  Future<List<LocationAlarm>> _syncEnabledAlarmSetSchedules(
    List<LocationAlarm> alarms,
  ) async {
    var next = alarms;
    final touched = <LocationAlarm>[];
    for (final setId in [
      SpeedCameraSets.bellevueId,
      SpeedCameraSets.seattleId,
    ]) {
      final change = AlarmSetService.refreshSchedules(next, setId);
      if (change.updated.isEmpty) continue;
      next = change.alarms;
      touched.addAll(change.updated);
    }
    if (touched.isEmpty) return alarms;

    for (final alarm in touched) {
      if (!alarm.isActive) continue;
      try {
        await _nativeBridge.addAlarm(alarm);
      } on PlatformException catch (_) {}
    }
    await _repository.saveAll(next);
    return next;
  }

  Future<void> _refreshPermissions() async {
    final status = await _permissionService.currentStatus();
    if (mounted) setState(() => _permissions = status);
  }

  /// Shows a transient message, replacing any message already on screen.
  ///
  /// Every notice goes through here for two reasons. SnackBars *queue* by
  /// default, so a burst of them plays back one after another and the last is
  /// still sitting there long after the action that caused it — which reads
  /// as a stuck message rather than a slow one. And the longest message needs
  /// a ceiling: [_maxNoticeSeconds] is long enough to read a two-line
  /// sentence and short enough not to outstay the moment.
  void _notify(String message, {SnackBarAction? action, int seconds = 3}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 90),
        duration: Duration(seconds: seconds.clamp(1, _maxNoticeSeconds)),
      ),
    );
  }

  /// Keeps the native watch service running exactly while something is armed.
  /// Called after every change to the alarm list so the service never lingers
  /// with nothing to watch, and never stops while an alarm still needs it.
  Future<void> _syncLocationWatch() async {
    final shouldWatch = _alarms.any((a) => a.isActive);
    _updateTracking();
    try {
      if (shouldWatch) {
        await _nativeBridge.startLocationWatch();
      } else {
        await _nativeBridge.stopLocationWatch();
      }
    } on PlatformException catch (e) {
      if (shouldWatch) {
        _notify(
          'Background tracking could not start (${e.code}). Alarms may be '
          'delayed — check permissions in Settings.',
          seconds: 5,
        );
      }
    }
  }

  /// Updates the blue dot, and on [recenter] moves the map to it.
  ///
  /// A tap on the locate button asks for a *fresh* fix: the cached one the
  /// background refresh uses can be hours stale or missing entirely, which
  /// made the button appear to do nothing at all right after a reboot.
  Future<void> _locateUser({bool recenter = false}) async {
    if (recenter && _locating) return;
    if (recenter) setState(() => _locating = true);

    try {
      final fix = recenter
          ? await _nativeBridge.getCurrentLocation()
          : await _nativeBridge.getLastKnownLocation();
      final latitude = fix?['latitude'] as double?;
      final longitude = fix?['longitude'] as double?;

      if (latitude == null || longitude == null) {
        if (recenter && mounted) await _reportLocateFailure();
        return;
      }
      if (!mounted) return;

      final located = LatLng(latitude, longitude);
      final accuracy = (fix?['accuracy'] as num?)?.toDouble();
      // Five times a minute, most of them reporting the same fix the watch
      // service has not replaced yet. Rebuilding the map for one of those is
      // work for no visible change.
      final moved = _userLocation != located || _userAccuracy != accuracy;
      if (moved) {
        setState(() {
          _userLocation = located;
          _userAccuracy = accuracy;
          _userSpeed = (fix?['speed'] as num?)?.toDouble();
          _initialPosition = located;
        });
      }
      if (recenter) _moveToVisibleCentre(located, 15);
    } catch (_) {
      // Keep the default position; the user can still pan and search.
      if (recenter && mounted) await _reportLocateFailure();
    } finally {
      if (recenter && mounted) setState(() => _locating = false);
    }
  }

  /// Says why locating failed, and offers the fix when it is the usual one.
  Future<void> _reportLocateFailure() async {
    final locationOn = await _nativeBridge.isLocationEnabled();
    if (!mounted) return;

    _notify(
      locationOn
          ? "Couldn't get a location fix. Try again outdoors."
          : 'Location is switched off.',
      action: locationOn
          ? null
          : SnackBarAction(
              label: 'Turn on',
              onPressed: _nativeBridge.openLocationSettings,
            ),
    );
  }

  /// If an alarm fired while the app wasn't running, the native side already
  /// consumed it from its own store. Reflect that here so the list doesn't
  /// show a "still active" alarm that has already rung.
  Future<void> _reconcileTriggeredAlarms() async {
    if (_alarms.isEmpty) return;
    final activeIds = (await _nativeBridge.getActiveAlarmIds()).toSet();
    final triggeredLabels = <String>[];
    final reconciled = _alarms.map((alarm) {
      if (alarm.isActive && !activeIds.contains(alarm.id)) {
        triggeredLabels.add(alarm.label);
        return alarm.copyWith(isActive: false);
      }
      return alarm;
    }).toList();

    if (triggeredLabels.isNotEmpty && mounted) {
      setState(() => _alarms = reconciled);
      await _repository.saveAll(_alarms);
      await _syncLocationWatch();
      _notify('Already rang: ${triggeredLabels.join(', ')}');
    }
  }

  Future<void> _refreshRingingState() async {
    final ringing = await _nativeBridge.isAlarmRinging();
    if (mounted) setState(() => _alarmRinging = ringing);
  }

  Future<void> _stopAlarm() async {
    await _nativeBridge.stopAlarm();
    await _reconcileTriggeredAlarms();
    await _refreshRingingState();
  }

  /// Opens the picker. [fromSearch] is set by the search field at the top of
  /// the map, which is a request to type — so the keyboard comes up with the
  /// screen rather than waiting for a second tap on a field the user has in
  /// effect already tapped.
  ///
  /// The pin starts at the centre of the home map's current view, not at GPS,
  /// so panning the map first is how you aim the new alarm.
  Future<void> _addAlarm({bool fromSearch = false}) async {
    LatLng viewCenter;
    try {
      viewCenter = _mapController.camera.center;
    } catch (_) {
      viewCenter = _initialPosition;
    }

    final picked = await Navigator.of(context).push<PickedLocation>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          initialCenter: viewCenter,
          autofocusSearch: fromSearch,
          travelSpeed: _userSpeed,
        ),
      ),
    );
    if (picked == null || !mounted) return;

    final alarm = LocationAlarm(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: picked.label,
      latitude: picked.latitude,
      longitude: picked.longitude,
      radiusMeters: picked.radiusMeters,
      isActive: true,
      createdAt: DateTime.now(),
      repeatDays: picked.repeatDays,
      everyEntry: picked.everyEntry,
      alertMode: picked.alertMode,
      activeWindow: picked.activeWindow,
      triggerOnEntry: picked.everyEntry ? 1 : picked.triggerOnEntry,
      autoEndOnExit: picked.autoEndOnExit,
      alarmLength: picked.alarmLength,
    );

    final registered = await _register(alarm);
    if (!registered || !mounted) return;

    setState(() => _alarms = [..._alarms, alarm]);
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();
    unawaited(_saveOfflineArea(alarm));
    _moveToVisibleCentre(
      LatLng(alarm.latitude, alarm.longitude),
      zoomForRadius(alarm.radiusMeters),
    );
    if (!mounted) return;

    final here = _userLocation;
    final alreadyInside = here != null &&
        const Distance()(here, LatLng(alarm.latitude, alarm.longitude)) <=
            alarm.radiusMeters;

    final scheduleText = formatLocalizedSchedule(
      context,
      repeatDays: alarm.repeatDays,
      everyEntry: alarm.everyEntry,
      activeWindow: alarm.activeWindow,
      triggerOnEntry: alarm.triggerOnEntry,
    );
    final suffix = scheduleText.isNotEmpty ? ' ($scheduleText)' : '';
    _notify(
      alreadyInside
          ? "Alarm set — but you're already inside this area, so it will ring "
              'when you leave and come back.'
          : 'Alarm set for ${alarm.label}$suffix',
      seconds: alreadyInside ? 5 : 3,
    );
  }

  Future<void> _saveOfflineArea(LocationAlarm alarm) async {
    if (!await OfflineMaps.prefetchEnabled()) return;
    await OfflineMaps.saveArea(
      latitude: alarm.latitude,
      longitude: alarm.longitude,
      radiusMetres: alarm.radiusMeters,
      urlTemplate: _mapStyle.urlTemplate,
    );
  }

  /// Registers the alarm natively, surfacing failures instead of leaving an
  /// alarm that looks armed in the list but the watcher never learned about.
  Future<bool> _register(LocationAlarm alarm) async {
    try {
      await _nativeBridge.addAlarm(alarm);
      return true;
    } on PlatformException catch (e) {
      _notify('Could not set alarm: ${e.message ?? e.code}', seconds: 5);
      return false;
    }
  }

  /// Turns a predefined speed-camera set on or off from the drawer.
  Future<bool> _toggleAlarmSet(String setId, bool enable) async {
    final title = SpeedCameraSets.titleFor(setId);
    if (enable) {
      var seq = 0;
      final base = DateTime.now().microsecondsSinceEpoch;
      final change = AlarmSetService.enable(
        _alarms,
        setId,
        newId: () => '${base}_${seq++}',
      );
      if (change.added.isEmpty && change.updated.isEmpty) {
        _notify('$title already on');
        return true;
      }

      final registered = <LocationAlarm>[];
      for (final alarm in [...change.added, ...change.updated]) {
        final ok = await _register(alarm);
        if (!ok) {
          for (final done in registered) {
            try {
              await _nativeBridge.removeAlarm(done.id);
            } on PlatformException catch (_) {}
          }
          return false;
        }
        registered.add(alarm);
      }
      if (!mounted) return false;

      setState(() => _alarms = change.alarms);
      await _repository.saveAll(_alarms);
      await _syncLocationWatch();
      for (final alarm in change.added) {
        unawaited(_saveOfflineArea(alarm));
      }
      final parts = <String>[
        if (change.added.isNotEmpty) 'Added ${change.added.length}',
        if (change.updated.isNotEmpty) 'updated ${change.updated.length}',
      ];
      _notify('${parts.join(', ')} $title');
      return true;
    }

    final change = AlarmSetService.disable(_alarms, setId);
    if (change.removed.isEmpty) {
      _notify('$title already off');
      return true;
    }

    for (final alarm in change.removed) {
      try {
        await _nativeBridge.removeAlarm(alarm.id);
      } on PlatformException catch (_) {}
    }
    if (!mounted) return false;

    setState(() => _alarms = change.alarms);
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();
    _notify('Removed ${change.removed.length} $title');
    return true;
  }

  Future<void> _toggleAlarm(LocationAlarm alarm) async {
    if (alarm.isActive) {
      try {
        await _nativeBridge.removeAlarm(alarm.id);
      } on PlatformException catch (_) {
        // Removal failing still leaves the alarm paused in the UI; the
        // native store is reconciled on the next resume anyway.
      }
    } else {
      final registered = await _register(alarm);
      if (!registered) return;
    }
    if (!mounted) return;

    final updated = alarm.copyWith(isActive: !alarm.isActive);
    setState(() {
      _alarms = _alarms.map((a) => a.id == alarm.id ? updated : a).toList();
    });
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();
  }

  Future<void> _deleteAlarm(LocationAlarm alarm) async {
    final index = _alarms.indexWhere((a) => a.id == alarm.id);
    try {
      await _nativeBridge.removeAlarm(alarm.id);
    } on PlatformException catch (_) {
      // Same reasoning as _toggleAlarm: the delete still stands on this side,
      // and the next resume reconciles the native store. Letting this throw
      // instead left the row on screen with no explanation.
    }
    if (!mounted) return;

    setState(() => _alarms = _alarms.where((a) => a.id != alarm.id).toList());
    _notify(
      'Deleted ${alarm.label}',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _restoreAlarm(alarm, index),
      ),
      seconds: 5,
    );
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();
  }

  /// Opens the picker pre-populated with [alarm]'s current values so the
  /// user can change any field — including the location itself.
  ///
  /// On save the old native alarm is removed and a new one registered under
  /// the same ID, which is indistinguishable from a delete + create to the
  /// watch service. Keeping the ID preserves the alarm's position in the
  /// list and its creation timestamp.
  ///
  /// Suggested by @kiinami — https://github.com/zaifears/locreminder/issues/10
  Future<void> _editAlarm(LocationAlarm alarm) async {
    final picked = await Navigator.of(context).push<PickedLocation>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          initialCenter: LatLng(alarm.latitude, alarm.longitude),
          travelSpeed: _userSpeed,
          editingAlarm: alarm,
        ),
      ),
    );
    if (picked == null || !mounted) return;

    final updated = alarm.copyWith(
      label: picked.label,
      latitude: picked.latitude,
      longitude: picked.longitude,
      radiusMeters: picked.radiusMeters,
      repeatDays: picked.repeatDays,
      everyEntry: picked.everyEntry,
      alertMode: picked.alertMode,
      activeWindow: picked.activeWindow,
      clearActiveWindow: picked.activeWindow == null,
      triggerOnEntry: picked.everyEntry ? 1 : picked.triggerOnEntry,
      autoEndOnExit: picked.autoEndOnExit,
      alarmLength: picked.alarmLength,
    );

    // Nothing changed — no work to do.
    if (updated.label == alarm.label &&
        updated.latitude == alarm.latitude &&
        updated.longitude == alarm.longitude &&
        updated.radiusMeters == alarm.radiusMeters &&
        updated.alertMode == alarm.alertMode &&
        updated.activeWindow == alarm.activeWindow &&
        updated.everyEntry == alarm.everyEntry &&
        updated.autoEndOnExit == alarm.autoEndOnExit &&
        updated.alarmLength == alarm.alarmLength &&
        updated.triggerOnEntry == alarm.triggerOnEntry &&
        updated.repeatDays.length == alarm.repeatDays.length &&
        updated.repeatDays.containsAll(alarm.repeatDays)) {
      return;
    }

    // Register the updated alarm on the native side. AlarmStore.save()
    // replaces by ID and clears ArrivalState so arrival is evaluated fresh.
    if (alarm.isActive) {
      final registered = await _register(updated);
      if (!registered || !mounted) return;
    }

    setState(() {
      _alarms = _alarms.map((a) => a.id == alarm.id ? updated : a).toList();
    });
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();

    // Re-fetch offline map tiles when the location or radius changed.
    if (updated.latitude != alarm.latitude ||
        updated.longitude != alarm.longitude ||
        updated.radiusMeters != alarm.radiusMeters) {
      unawaited(_saveOfflineArea(updated));
    }

    _moveToVisibleCentre(
      LatLng(updated.latitude, updated.longitude),
      zoomForRadius(updated.radiusMeters),
    );
    if (!mounted) return;

    final here = _userLocation;
    final alreadyInside = updated.isActive &&
        here != null &&
        const Distance()(here, LatLng(updated.latitude, updated.longitude)) <=
            updated.radiusMeters;

    final scheduleText = formatLocalizedSchedule(
      context,
      repeatDays: updated.repeatDays,
      everyEntry: updated.everyEntry,
      activeWindow: updated.activeWindow,
      triggerOnEntry: updated.triggerOnEntry,
    );
    final suffix = scheduleText.isNotEmpty ? ' ($scheduleText)' : '';
    _notify(
      alreadyInside
          ? "Alarm updated — but you're already inside this area, so it will ring "
              'when you leave and come back.'
          : 'Updated ${updated.label}$suffix',
      seconds: alreadyInside ? 5 : 3,
    );
  }

  Future<void> _restoreAlarm(LocationAlarm alarm, int index) async {
    if (alarm.isActive) {
      final registered = await _register(alarm);
      if (!registered) return;
    }
    if (!mounted) return;

    setState(() {
      final restored = [..._alarms];
      restored.insert(index.clamp(0, restored.length), alarm);
      _alarms = restored;
    });
    await _repository.saveAll(_alarms);
    await _syncLocationWatch();
  }

  double _mapControlsBottomInset(BuildContext context, double extent) {
    final height = MediaQuery.of(context).size.height;
    final clamped = extent.clamp(_sheetCollapsed, _controlsFadeAt);
    return height * clamped + 12;
  }

  Future<void> _pickMapStyle() async {
    final picked = await showMapStyleSheet(context, _mapStyle);
    if (picked == null || !mounted) return;
    setState(() => _mapStyle = picked);
    await MapStyleStore.save(picked);
  }

  void _focusAlarm(LocationAlarm alarm) {
    _moveToVisibleCentre(
      LatLng(alarm.latitude, alarm.longitude),
      zoomForRadius(alarm.radiusMeters),
    );
  }

  static const _topBarHeight = 72.0;

  void _moveToVisibleCentre(LatLng point, double zoom) {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final height = media.size.height;
    final visibleTop = media.padding.top + _topBarHeight;
    final visibleBottom = height * (1 - _sheetExtent.value);
    final visibleCentre = (visibleTop + visibleBottom) / 2;
    _mapController.move(
      point,
      zoom,
      offset: Offset(0, visibleCentre - height / 2),
    );
  }

  double? _distanceTo(LocationAlarm alarm) {
    final here = _userLocation;
    if (here == null) return null;
    // latlong2's Distance is a pure-Dart haversine, so this needs no plugin.
    return const Distance()(here, LatLng(alarm.latitude, alarm.longitude));
  }

  List<Marker> get _markers {
    final markers = _alarms
        .map(
          (alarm) => Marker(
            point: LatLng(alarm.latitude, alarm.longitude),
            width: 44,
            height: 44,
            // Puts the pin's tip on the coordinate. flutter_map's alignment
            // says where the widget sits *relative to the point*:
            // topCenter places the whole pin above it, so its bottom edge
            // (the tip) lands on the coordinate. bottomCenter, which this
            // used to be, hung the pin below the point with its head on the
            // coordinate, so the tip drifted 44 px off the spot and appeared
            // to slide across the map on every zoom.
            alignment: Alignment.topCenter,
            // Counter-rotate against the map so two-finger rotation doesn't
            // spin the pins — they stay upright like real map pins. The
            // rotation origin is opposite the alignment, i.e. the tip.
            rotate: true,
            child: GestureDetector(
              onTap: () => _showAlarmPreview(alarm),
              onLongPress: () => _editAlarm(alarm),
              child: MapPin(
                size: 44,
                color: alarm.isActive
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.outline,
                borderColor: Theme.of(context).colorScheme.surface,
              ),
            ),
          ),
        )
        .toList();

    final userLocation = _userLocation;
    if (userLocation != null) {
      markers.add(
        Marker(
          point: userLocation,
          width: 22,
          height: 22,
          rotate: true,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTheme.userPosition,
              border: Border.all(color: AppTheme.userPositionRing, width: 3),
              boxShadow: const [
                BoxShadow(
                  blurRadius: 6,
                  offset: Offset(0, 2),
                  color: Colors.black38,
                ),
              ],
            ),
          ),
        ),
      );
    }
    return markers;
  }

  void _showAlarmPreview(LocationAlarm alarm) {
    final unit = LocReminderApp.unitOf(context).value;
    final distance = _distanceTo(alarm);
    _notify(
      distance == null
          ? '${alarm.label} · rings within ${formatRadiusWithUnit(alarm.radiusMeters, unit)}'
          : '${alarm.label} · ${formatDistance(distance, unit)} away',
    );
  }

  List<CircleMarker> get _circles {
    final circles = _alarms
        .where((a) => a.isActive)
        .map(
          (alarm) => CircleMarker(
            point: LatLng(alarm.latitude, alarm.longitude),
            radius: alarm.radiusMeters,
            useRadiusInMeter: true,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
            borderColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
            borderStrokeWidth: 2,
          ),
        )
        .toList();

    // How sure the fix actually is. Without this the dot claims a precision
    // it may not have — indoors it can be hundreds of metres out, which
    // matters here, because that is also roughly the scale of the radius
    // people pick. Below the dot's own size it would just be noise.
    final here = _userLocation;
    final accuracy = _userAccuracy;
    if (here != null && accuracy != null && accuracy > 30) {
      circles.insert(
        0,
        CircleMarker(
          point: here,
          radius: accuracy,
          useRadiusInMeter: true,
          color: AppTheme.userPosition.withValues(alpha: 0.10),
          borderColor: AppTheme.userPosition.withValues(alpha: 0.35),
          borderStrokeWidth: 1,
        ),
      );
    }
    return circles;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      drawer: AppDrawer(
        alarms: _alarms,
        onAlarmSetToggle: _toggleAlarmSet,
      ),
      body: Builder(
        builder: (context) => Stack(
          children: [
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _initialPosition,
                initialZoom: 14,
                // Without these flutter_map's zoom clamp is a no-op and a
                // fast pinch can drive the camera to negative infinity; see
                // [mapMinZoom].
                minZoom: mapMinZoom,
                maxZoom: mapMaxZoom,
              ),
              children: [
                buildTileLayer(context, style: _mapStyle),
                CircleLayer(circles: _circles),
                MarkerLayer(markers: _markers),
              ],
            ),
            // Sits just above the collapsed alarm sheet so the required OSM
            // credit stays visible.
            Positioned(
              left: 8,
              bottom: MediaQuery.of(context).size.height * 0.13 + 6,
              child: MapAttribution(style: _mapStyle),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Column(
                  children: [
                    _buildTopBar(context),
                    if (_alarmRinging) _buildRingingBanner(context),
                    if (!_alarmRinging) _buildPermissionWarning(context),
                    const OfflineNotice(),
                  ],
                ),
              ),
            ),
            _buildMapControls(context),
            _buildAlarmSheet(context),
          ],
        ),
      ),
    );
  }

  /// The map controls, positioned in the stack rather than handed to
  /// [Scaffold.floatingActionButton].
  ///
  /// The slot would be the obvious home for them, but a floating SnackBar is
  /// laid out *above* whatever occupies it, and this is a 240-pixel column of
  /// three buttons, not one. Every message the app showed was therefore
  /// launched into the middle of the map, nowhere near the bottom edge people
  /// look at. Owning the position here puts messages back where they belong.
  ///
  /// They ride just above the collapsed sheet and get out of the way as it is
  /// dragged open: past that point the user is reading the list, not working
  /// the map, and buttons floating over the rows are just something to hit by
  /// accident.
  Widget _buildMapControls(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<double>(
      valueListenable: _sheetExtent,
      builder: (context, extent, _) {
        final hidden = extent > _controlsFadeAt;
        return Positioned(
          right: 16,
          bottom: _mapControlsBottomInset(context, extent),
          child: IgnorePointer(
            ignoring: hidden,
            child: AnimatedOpacity(
              opacity: hidden ? 0 : 1,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FloatingActionButton.small(
                    heroTag: 'style',
                    tooltip: 'Map style',
                    backgroundColor: scheme.surface,
                    foregroundColor: scheme.primary,
                    onPressed: _pickMapStyle,
                    child: const Icon(Icons.layers_outlined),
                  ),
                  const SizedBox(height: 12),
                  FloatingActionButton.small(
                    heroTag: 'locate',
                    tooltip: 'Centre on my location',
                    backgroundColor: scheme.surface,
                    foregroundColor: scheme.primary,
                    onPressed:
                        _locating ? null : () => _locateUser(recenter: true),
                    child: _locating
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.primary,
                            ),
                          )
                        : const Icon(Icons.my_location),
                  ),
                  const SizedBox(height: 12),
                  FloatingActionButton.extended(
                    heroTag: 'add',
                    onPressed: _addAlarm,
                    icon: const Icon(Icons.add_location_alt),
                    label: const Text('Add alarm'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Material(
            elevation: 3,
            color: Theme.of(context).colorScheme.surface,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: 'Menu',
              icon: const Icon(Icons.menu),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              button: true,
              label: 'Search for a destination',
              excludeSemantics: true,
              child: Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(16),
                color: Theme.of(context).colorScheme.surface,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _addAlarm(fromSearch: true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Icon(
                          Icons.search,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Search for a destination',
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Android silently revokes background permissions for apps that haven't
  /// been opened recently, which stops alarms without any visible sign. For
  /// an alarm app that failure mode is the worst one, so it gets a
  /// permanent, unmissable banner.
  Widget _buildPermissionWarning(BuildContext context) {
    final permissions = _permissions;
    if (permissions == null) return const SizedBox.shrink();
    final activeAlarms = _alarms.where((a) => a.isActive).toList();
    if (activeAlarms.isEmpty) return const SizedBox.shrink();

    final needsFullScreen = activeAlarms.any((a) => !a.isNotificationOnly);
    final missing = <String>[
      if (!permissions.locationServiceEnabled) 'location services',
      if (!permissions.foregroundLocationGranted) 'location access',
      if (!permissions.backgroundLocationGranted) '"Allow all the time"',
      if (!permissions.notificationsGranted) 'notifications',
      if (needsFullScreen && !permissions.fullScreenIntentAllowed)
        'full-screen alarm access',
      if (!permissions.batteryOptimizationDisabled) 'unrestricted battery access',
    ];
    if (missing.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your alarms will not ring',
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Missing ${missing.join(', ')}.',
                  style: TextStyle(color: scheme.onErrorContainer, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ReliabilityScreen()),
            ),
            child: const Text('Fix'),
          ),
        ],
      ),
    );
  }

  Widget _buildRingingBanner(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.alarm, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Alarm ringing',
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          FilledButton(onPressed: _stopAlarm, child: const Text('Stop')),
        ],
      ),
    );
  }

  Widget _buildAlarmSheet(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeCount = _alarms.where((a) => a.isActive).length;

    // Listens rather than polls: the notification fires on every drag frame,
    // which is what lets the map controls track the sheet instead of snapping
    // once it settles.
    return NotificationListener<DraggableScrollableNotification>(
      onNotification: (notification) {
        if (notification.extent != _sheetExtent.value) {
          _sheetExtent.value = notification.extent;
        }
        return false;
      },
      child: DraggableScrollableSheet(
        initialChildSize: _sheetCollapsed,
        minChildSize: _sheetCollapsed,
        maxChildSize: _sheetExpanded,
        builder: (context, scrollController) {
          return Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              boxShadow: [
                BoxShadow(
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                  color: scheme.shadow.withValues(alpha: 0.16),
                ),
              ],
            ),
          child: CustomScrollView(
            controller: scrollController,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: scheme.outlineVariant,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      if (_alarms.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 4, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'No alarms yet',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Tap "Add alarm" to search for where you\'re heading, '
                                'then choose how close you want to be before it rings.',
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            children: [
                              Text(
                                '${_alarms.length} ${_alarms.length == 1 ? 'alarm' : 'alarms'}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const Spacer(),
                              if (activeCount > 0)
                                Text(
                                  '$activeCount armed',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
              ),
              if (_alarms.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: ValueListenableBuilder<DistanceUnit>(
                    valueListenable: LocReminderApp.unitOf(context),
                    builder: (context, unit, _) => SliverList.builder(
                      itemCount: _alarms.length,
                      itemBuilder: (context, index) {
                        final alarm = _alarms[index];
                        return _AlarmCard(
                          alarm: alarm,
                          distanceMetres: _distanceTo(alarm),
                          unit: unit,
                          onTap: () => _focusAlarm(alarm),
                          onToggle: () => _toggleAlarm(alarm),
                          onEdit: () => _editAlarm(alarm),
                          onDelete: () => _deleteAlarm(alarm),
                        );
                      },
                    ),
                  ),
                ),
              if (_alarms.isNotEmpty)
                const SliverToBoxAdapter(
                  child: SizedBox(height: 24),
                ),
            ],
          ),
        );
      },
      ),
    );
  }
}

class _AlarmCard extends StatelessWidget {
  const _AlarmCard({
    required this.alarm,
    required this.distanceMetres,
    required this.onTap,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    this.unit = DistanceUnit.km,
  });

  final LocationAlarm alarm;
  final double? distanceMetres;
  final DistanceUnit unit;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radiusLabel = formatRadiusWithUnit(alarm.radiusMeters, unit);
    final distance = distanceMetres;

    final scheduleText = formatLocalizedSchedule(
      context,
      repeatDays: alarm.repeatDays,
      everyEntry: alarm.everyEntry,
      activeWindow: alarm.activeWindow,
      triggerOnEntry: alarm.triggerOnEntry,
    );
    final scheduleClause = scheduleText.isNotEmpty ? ', $scheduleText' : '';

    final verb = alarm.isNotificationOnly ? 'notifies' : 'rings';
    final verbCap = alarm.isNotificationOnly ? 'Notifies' : 'Rings';
    final String subtitle;
    if (!alarm.isActive) {
      subtitle = 'Paused, $verb within $radiusLabel$scheduleClause';
    } else if (distance == null) {
      subtitle = '$verbCap within $radiusLabel$scheduleClause';
    } else {
      subtitle =
          '${formatDistance(distance, unit)} away · $verb within $radiusLabel$scheduleClause';
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor:
              alarm.isActive ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          child: Icon(
            !alarm.isActive
                ? Icons.notifications_off
                : alarm.isNotificationOnly
                    ? Icons.notifications_outlined
                    : (alarm.repeats ? Icons.repeat : Icons.notifications_active),
            color: alarm.isActive ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
          ),
        ),
        title: Text(alarm.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(
              value: alarm.isActive,
              onChanged: (_) => onToggle(),
            ),
            PopupMenuButton<String>(
              tooltip: 'Alarm actions',
              onSelected: (action) {
                if (action == 'edit') onEdit();
                if (action == 'delete') onDelete();
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'edit',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit'),
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_outline),
                    title: Text('Delete'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

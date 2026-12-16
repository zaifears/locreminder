import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../main.dart';
import '../models/location_alarm.dart';
import '../models/place_result.dart';
import '../services/coordinate_input.dart';
import '../services/geocoding_service.dart';
import '../services/offline_maps.dart';
import '../services/radius_advice.dart';
import '../services/unit_controller.dart';
import '../widgets/custom_radius_dialog.dart';
import '../widgets/map_pin.dart';
import '../widgets/map_tiles.dart';
import '../widgets/schedule_sheet.dart';

class PickedLocation {
  const PickedLocation({
    required this.label,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    required this.repeatDays,
    this.everyEntry = false,
    this.alertMode = AlertMode.alarm,
    this.triggerType = TriggerType.arrive,
    this.activeWindow,
    this.triggerOnEntry = 1,
    this.autoEndOnExit = false,
  });

  final String label;
  final double latitude;
  final double longitude;
  final double radiusMeters;

  /// Weekdays the alarm is armed on; empty means once. See [RepeatSchedule].
  final Set<int> repeatDays;

  /// Ring on every crossing (Always mode) rather than once per day.
  final bool everyEntry;

  /// Full-screen alarm or regular notification.
  final AlertMode alertMode;

  /// Whether this alarm fires when arriving or leaving.
  final TriggerType triggerType;

  /// Optional time-of-day window during which the alarm triggers.
  final ActiveTimeWindow? activeWindow;

  /// Which arrival into the zone triggers the alarm (1 = first entry).
  final int triggerOnEntry;

  /// Opt-in (default false): stop the ringing alarm when leaving the area.
  final bool autoEndOnExit;
}

/// Full-screen destination picker: search by name, or drag the map under a
/// fixed centre crosshair. Replaces blind tapping — you can look up "Dhaka
/// Airport" instead of hunting for it on the map.
class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({
    super.key,
    required this.initialCenter,
    this.autofocusSearch = false,
    this.travelSpeed,
    this.editingAlarm,
  });

  final LatLng initialCenter;

  /// Whether to raise the keyboard on arrival.
  ///
  /// True when the user tapped the search field on the map, where they have
  /// already said what they want to do and a second tap to summon the
  /// keyboard is pure friction. False when they tapped "Add alarm", which
  /// asks for a place on the map, not a name.
  final bool autofocusSearch;

  /// The user's current speed in metres per second, where it is known.
  /// Decides the starting radius: see [minimumRadiusForSpeed].
  final double? travelSpeed;

  /// When non-null the picker is editing an existing alarm rather than
  /// creating a new one. All fields are pre-populated from this value.
  final LocationAlarm? editingAlarm;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen>
    with SingleTickerProviderStateMixin {
  final _mapController = MapController();

  /// Drives double-tap zoom, which this screen does itself so it can zoom
  /// around the pin. See [_zoomAroundPin].
  late final AnimationController _zoomAnimation;
  double _zoomFrom = 0;
  double _zoomTo = 0;

  // Raw pointer bookkeeping for double-tap zoom. A Listener sees pointers
  // without joining the gesture arena, so the map's own drag and pinch
  // handling is untouched by any of this.
  int _activePointers = 0;
  bool _touchWasMultiFinger = false;
  Offset? _pointerDownAt;
  Duration? _pointerDownTime;
  Offset? _lastTapAt;
  Duration? _lastTapTime;
  final _geocoder = GeocodingService();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  /// What the alarm is *for*, in the user's words. Left empty on purpose.
  ///
  /// The place name is offered as the hint rather than written into the
  /// field, so there is nothing to clear before typing "Buy medicine" and
  /// nothing for a reverse-geocode landing 700ms later to overwrite. Empty
  /// simply means "call it after the place", which [_confirm] resolves.
  final _labelController = TextEditingController();

  Set<int> _repeatDays = RepeatSchedule.once;
  bool _everyEntry = false;
  AlertMode _alertMode = AlertMode.alarm;
  TriggerType _triggerType = TriggerType.arrive;
  ActiveTimeWindow? _activeWindow;
  int _triggerOnEntry = 1;
  bool _autoEndOnExit = false;
  MapStyle _mapStyle = MapStyle.standard;

  late LatLng _center = widget.initialCenter;
  List<PlaceResult> _results = const [];
  bool _searching = false;
  bool _showResults = false;
  bool _searchFailed = false;
  Timer? _searchDebounce;

  /// Counts searches so a slow answer to an old query cannot overwrite a
  /// fast answer to the current one.
  ///
  /// Two requests can be in flight at once — the debounce makes it unlikely,
  /// not impossible — and nothing guaranteed they came back in order. Losing
  /// that race means the results for "kam" replacing the results for
  /// "kamalapur", which reads as the search being broken.
  int _searchSeq = 0;

  /// The push transition, while this screen is waiting for it to finish so it
  /// can raise the keyboard. See [_focusSearchOnceSettled].
  Animation<double>? _routeAnimation;
  bool _focusListenerAttached = false;

  /// Set when what has been typed is a coordinate pair rather than a name.
  ///
  /// Held separately from [_results] because it is not a search result: it
  /// needs no server, cannot fail, and is offered instead of a search rather
  /// than alongside one.
  LatLng? _coordinateMatch;

  String? _address;
  bool _resolvingAddress = false;
  Timer? _addressDebounce;
  int _addressSeq = 0;

  late double _radius = _initialRadius();
  String? _chosenName;

  /// Whether the starting radius was raised because of [widget.travelSpeed],
  /// which is worth explaining rather than silently doing.
  late final double? _speedFloor = minimumRadiusForSpeed(widget.travelSpeed);

  /// Opens wider than the 500m default when the user is moving fast enough
  /// that 500m could be crossed between two location checks. Defaulting to
  /// the safe value and explaining it beats showing a hint next to a slider
  /// already sitting on a number that will not work.
  double _initialRadius() {
    const fallback = 500.0;
    final floor = minimumRadiusForSpeed(widget.travelSpeed);
    return floor == null || floor < fallback ? fallback : floor;
  }

  @override
  void initState() {
    super.initState();
    _zoomAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(_onZoomTick);
    final alarm = widget.editingAlarm;
    if (alarm != null) {
      _center = LatLng(alarm.latitude, alarm.longitude);
      _labelController.text = alarm.label;
      _radius = alarm.radiusMeters;
      _repeatDays = alarm.repeatDays;
      _everyEntry = alarm.everyEntry;
      _alertMode = alarm.alertMode;
      _triggerType = alarm.triggerType;
      _activeWindow = alarm.activeWindow;
      _triggerOnEntry = (alarm.everyEntry || alarm.isExitTrigger)
          ? 1
          : alarm.triggerOnEntry;
      _autoEndOnExit = alarm.effectiveAutoEndOnExit;
      _chosenName = alarm.label;
    }
    _resolveAddress();
    // Follows whatever the map screen is showing, rather than asking again.
    MapStyleStore.load().then((style) {
      if (mounted) setState(() => _mapStyle = style);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.autofocusSearch) _focusSearchOnceSettled();
  }

  /// Raises the keyboard, but not until this screen has finished sliding in.
  ///
  /// `autofocus: true` looks like the right answer and is not. It asks for
  /// focus during the first build, which happens while the push transition is
  /// still running, and Android's input method will not open for a field that
  /// takes focus mid-animation — it hands over the cursor and no keyboard.
  /// Tapping the field again asks the IME directly and it obeys, which is why
  /// this looked like "the search box needs two taps".
  ///
  /// Waiting for the animation to finish and asking then is the whole fix.
  void _focusSearchOnceSettled() {
    if (_focusListenerAttached) return;

    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) {
      // Already settled — pushed without a transition, or restored.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
      return;
    }

    _focusListenerAttached = true;
    _routeAnimation = animation;
    animation.addStatusListener(_onRouteAnimation);
  }

  void _onRouteAnimation(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _detachFocusListener();
    if (mounted) _searchFocus.requestFocus();
  }

  void _detachFocusListener() {
    if (!_focusListenerAttached) return;
    _focusListenerAttached = false;
    _routeAnimation?.removeStatusListener(_onRouteAnimation);
    _routeAnimation = null;
  }

  @override
  void dispose() {
    _detachFocusListener();
    _zoomAnimation.dispose();
    _searchDebounce?.cancel();
    _addressDebounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _labelController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    if (query.trim().length < 3) {
      _searchSeq++;
      setState(() {
        _results = const [];
        _coordinateMatch = null;
        _searching = false;
        _showResults = false;
      });
      return;
    }

    // Checked before anything is sent anywhere. A coordinate is already the
    // answer a search would come back with, so asking a server to confirm it
    // would be a request that can fail for a question that cannot.
    final typed = parseCoordinates(query);
    if (typed != null) {
      _searchSeq++;
      setState(() {
        _coordinateMatch = typed;
        _results = const [];
        _searching = false;
        _searchFailed = false;
        _showResults = true;
      });
      return;
    }

    setState(() {
      _coordinateMatch = null;
      _showResults = true;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 600), () async {
      final seq = ++_searchSeq;
      setState(() => _searching = true);
      // Biased towards what the map is showing, which is the best guess
      // available at what part of the world the user means.
      final outcome = await _geocoder.search(query, near: _center);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = outcome.results;
        _searchFailed = !outcome.reachedService;
        _searching = false;
      });
    });
  }

  void _selectResult(PlaceResult place) {
    _searchFocus.unfocus();
    _addressDebounce?.cancel();
    _addressSeq++;
    final target = LatLng(place.latitude, place.longitude);
    _mapController.move(target, zoomForRadius(_radius));
    setState(() {
      _center = target;
      _chosenName = place.shortName;
      _address = place.displayName;
      _resolvingAddress = false;
      _showResults = false;
      _searchController.text = place.shortName;
    });
  }

  /// Moves to a coordinate the user typed.
  ///
  /// Unlike [_selectResult] this does not name the place, because a number is
  /// not a name. It asks for the address instead, which fills one in when
  /// there is a connection to ask over and leaves the coordinates showing
  /// when there is not — either way the pin is exactly where it was asked to
  /// be, which is the whole point of typing one.
  void _selectCoordinate(LatLng target) {
    _searchFocus.unfocus();
    _mapController.move(target, zoomForRadius(_radius));
    setState(() {
      _center = target;
      _chosenName = null;
      _address = null;
      _showResults = false;
      _coordinateMatch = null;
    });
    _resolveAddress();
  }

  void _onMapMoved(MapCamera camera, bool hasGesture) {
    final previous = _center;
    _center = camera.center;
    if (!hasGesture) return;
    // A pinch zooms around the pin now, so it reports a gesture without the
    // spot moving. Keep the name search gave the place rather than trading
    // it for a reverse-geocoded street address just because the user zoomed
    // in to check it. ~1 cm, far below one pixel at any zoom the map allows.
    if ((previous.latitude - camera.center.latitude).abs() < 1e-7 &&
        (previous.longitude - camera.center.longitude).abs() < 1e-7) {
      return;
    }
    // The user dragged the map, so whatever name came from search no longer
    // describes the pin — fall back to reverse geocoding the new centre.
    _chosenName = null;
    _addressDebounce?.cancel();
    _addressDebounce = Timer(const Duration(milliseconds: 700), _resolveAddress);
  }

  /// Zooms by [delta] levels around the pin, never around the finger or the
  /// cursor.
  ///
  /// flutter_map's own double-tap and scroll-wheel zoom keep the point under
  /// the finger still, which on an ordinary map is right. Here the pin is
  /// fixed and the map moves under it, so zooming around anything but the
  /// pin quietly moves the place the alarm will be set at: search for a
  /// station, double-tap to look closer, and the pin is on the next street.
  void _zoomAroundPin(double delta, {required bool animate}) {
    final camera = _mapController.camera;
    final target = (camera.zoom + delta).clamp(mapMinZoom, mapMaxZoom);
    if (!target.isFinite || target == camera.zoom) return;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      _zoomAnimation.stop();
      _mapController.move(camera.center, target);
      return;
    }
    _zoomFrom = camera.zoom;
    _zoomTo = target;
    _zoomAnimation.forward(from: 0);
  }

  void _onZoomTick() {
    final t = Curves.fastOutSlowIn.transform(_zoomAnimation.value);
    _mapController.move(
      _mapController.camera.center,
      _zoomFrom + (_zoomTo - _zoomFrom) * t,
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    // A finger on the map takes over from any zoom still animating.
    if (_zoomAnimation.isAnimating) _zoomAnimation.stop();
    _activePointers++;
    if (_activePointers > 1) {
      _touchWasMultiFinger = true;
      return;
    }
    _touchWasMultiFinger = false;
    _pointerDownAt = event.position;
    _pointerDownTime = event.timeStamp;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_activePointers > 0) _activePointers--;
    final downAt = _pointerDownAt;
    final downTime = _pointerDownTime;
    if (_activePointers > 0 ||
        _touchWasMultiFinger ||
        downAt == null ||
        downTime == null) {
      return;
    }

    final isTap = (event.position - downAt).distance < kTouchSlop &&
        event.timeStamp - downTime < kLongPressTimeout;
    if (!isTap) {
      // A drag, or the drag half of a double-tap-drag zoom, which
      // flutter_map handles (around the centre) by itself.
      _lastTapTime = null;
      _lastTapAt = null;
      return;
    }

    final lastTime = _lastTapTime;
    final lastAt = _lastTapAt;
    if (lastTime != null &&
        lastAt != null &&
        downTime - lastTime < kDoubleTapTimeout &&
        (downAt - lastAt).distance < kDoubleTapSlop) {
      _lastTapTime = null;
      _lastTapAt = null;
      _zoomAroundPin(1, animate: true);
      return;
    }
    _lastTapTime = event.timeStamp;
    _lastTapAt = event.position;
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (_activePointers > 0) _activePointers--;
    _lastTapTime = null;
    _lastTapAt = null;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      // The same rate flutter_map's own wheel zoom uses.
      _zoomAroundPin(-event.scrollDelta.dy * 0.005, animate: false);
    }
  }

  /// Names the spot under the pin, when there is anything to name it with.
  ///
  /// Skipped outright once the map has established there is no connection.
  /// Reverse geocoding is a request to a server like any other, and without
  /// one it spends ten seconds timing out — ten seconds during which the
  /// panel says "Finding this place…" about a place it is not going to find,
  /// every single time the map is nudged. Showing the coordinates straight
  /// away is both faster and truer.
  Future<void> _resolveAddress() async {
    final seq = ++_addressSeq;
    if (OfflineMaps.offline.value) {
      if (!mounted) return;
      setState(() {
        _address = null;
        _resolvingAddress = false;
      });
      return;
    }
    setState(() => _resolvingAddress = true);
    final address = await _geocoder.reverse(_center.latitude, _center.longitude);
    if (!mounted || seq != _addressSeq) return;
    if (address != null && OfflineMaps.offline.value) {
      OfflineMaps.markOnline();
    }
    setState(() {
      _address = address;
      _resolvingAddress = false;
    });
  }

  /// The pin's position, written out.
  ///
  /// Shown where the address would be when there is nothing to show one from,
  /// which offline is always: reverse geocoding is a request to a server like
  /// any other. "Dropped pin" said nothing at all; coordinates at least say
  /// exactly where the alarm is going, and can be read back against any other
  /// map later.
  String get _coordinateLabel =>
      formatCoordinates(_center.latitude, _center.longitude);

  /// What to call this place when the user does not name the task themselves.
  /// One getter so the hint and the fallback can never drift apart.
  String get _placeName {
    final chosen = _chosenName?.trim();
    if (chosen != null && chosen.isNotEmpty) return chosen;
    final first = _address?.split(',').first.trim();
    if (first != null && first.isNotEmpty) return first;
    return 'Destination';
  }

  void _confirm() {
    final typed = _labelController.text.trim();
    Navigator.of(context).pop(
      PickedLocation(
        label: typed.isNotEmpty ? typed : _placeName,
        latitude: _center.latitude,
        longitude: _center.longitude,
        radiusMeters: _radius,
        repeatDays: _repeatDays,
        everyEntry: _everyEntry,
        alertMode: _alertMode,
        triggerType: _triggerType,
        activeWindow: _activeWindow,
        triggerOnEntry:
            (_everyEntry || _triggerType == TriggerType.exit) ? 1 : _triggerOnEntry,
        autoEndOnExit:
            _triggerType == TriggerType.arrive && _autoEndOnExit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      // Not a plain Stack: [_PickerLayout] sizes the map from the panel's
      // measured height so the pin lands in the middle of the visible map.
      body: CustomMultiChildLayout(
        delegate: _PickerLayout(),
        children: [
          LayoutId(
            id: _PickerSlot.map,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onPointerDown,
                  onPointerUp: _onPointerUp,
                  onPointerCancel: _onPointerCancel,
                  onPointerSignal: _onPointerSignal,
                  child: FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: _center,
                      initialZoom: widget.editingAlarm != null
                          ? zoomForRadius(widget.editingAlarm!.radiusMeters)
                          : 15,
                      // See [mapMinZoom]: unbounded zoom is what lets a fast
                      // pinch put a non-finite value into the camera.
                      minZoom: mapMinZoom,
                      maxZoom: mapMaxZoom,
                      interactionOptions:
                          const InteractionOptions(flags: _pickerGestures),
                      onPositionChanged: _onMapMoved,
                      onTap: (_, __) => _searchFocus.unfocus(),
                    ),
                    children: [
                      buildTileLayer(context, style: _mapStyle),
                      _RadiusCircle(radius: _radius, color: scheme.primary),
                    ],
                  ),
                ),

                // Fixed centre crosshair: the map moves under it, so the pin
                // is always exactly where the alarm will be placed. It shares
                // the map's box, so "centre" means the same point to both.
                IgnorePointer(
                  child: Center(
                    child: Padding(
                      // Lifts the pin by its own height so its tip — not its
                      // middle — rests exactly on the map centre, matching
                      // the circle.
                      padding: const EdgeInsets.only(bottom: _pinSize),
                      child: Semantics(
                        label: 'Destination pin at map center. '
                            'Pan the map to adjust location.',
                        child: MapPin(
                          size: _pinSize,
                          color: scheme.primary,
                          borderColor: scheme.surface,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          LayoutId(id: _PickerSlot.search, child: _buildSearchBar(context)),
          if (_showResults)
            LayoutId(
              id: _PickerSlot.results,
              child: _buildResultsOverlay(context),
            ),
          // The credit rides directly on top of the panel rather than at a
          // fixed offset from the bottom of the screen, so a taller panel can
          // never slide over it: covering the OpenStreetMap credit is a
          // licence problem, not a layout one.
          LayoutId(
            id: _PickerSlot.attribution,
            child: Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6),
              child: MapAttribution(style: _mapStyle),
            ),
          ),
          LayoutId(id: _PickerSlot.panel, child: _buildBottomPanel(context)),
        ],
      ),
    );
  }

  /// Explains a radius that was widened for the speed the user is travelling
  /// at, and warns if they then drag it back below what that speed needs.
  ///
  /// Silent when standing still or walking, which is most of the time: a note
  /// that is always on screen is one nobody reads when it matters.
  Widget _buildSpeedNote(BuildContext context, DistanceUnit unit) {
    final floor = _speedFloor;
    final speed = widget.travelSpeed;
    if (floor == null || speed == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final tooTight = _radius < floor;
    final asText = formatRadiusWithUnit(floor, unit);
    final speedText = unit == DistanceUnit.miles
        ? '${milesPerHour(speed)} mph'
        : '${kilometresPerHour(speed)} km/h';

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            tooTight ? Icons.warning_amber_rounded : Icons.speed,
            size: 16,
            color: tooTight ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tooTight
                  ? "You're moving at $speedText. Below "
                      '$asText the alarm can pass your stop between location '
                      'checks.'
                  : "You're moving at $speedText, so "
                      'this starts at $asText to give the alarm room to catch '
                      'you.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tooTight ? scheme.error : scheme.onSurfaceVariant,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(16),
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  onChanged: _onSearchChanged,
                  onTap: () {
                    if (_results.isNotEmpty) setState(() => _showResults = true);
                  },
                  decoration: const InputDecoration(
                    hintText: 'Search for a place or address',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              if (_searching)
                const Padding(
                  padding: EdgeInsets.only(right: 14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (_searchController.text.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _results = const [];
                      _showResults = false;
                    });
                  },
                )
              else
                const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: Icon(Icons.search),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultsOverlay(BuildContext context) {
    final media = MediaQuery.of(context);
    // Dynamically calculate available height between top search bar and keyboard/bottom insets
    final availableHeight = media.size.height -
        76 -
        media.viewInsets.bottom -
        media.padding.top -
        media.padding.bottom -
        24;
    final maxHeight = availableHeight.clamp(140.0, 320.0);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 76, 12, 12),
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(16),
          color: Theme.of(context).colorScheme.surface,
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: _buildResultsBody(context),
          ),
        ),
      ),
    );
  }

  /// What sits inside the results panel: a typed coordinate, a spinner, an
  /// explanation of why there is nothing, or the results themselves.
  ///
  /// Four states written as four returns rather than nested conditionals in
  /// the widget tree, which is where they were heading.
  Widget _buildResultsBody(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final typed = _coordinateMatch;
    if (typed != null) {
      return ListTile(
        leading: Icon(Icons.my_location, color: scheme.primary),
        title: Text(formatCoordinates(typed.latitude, typed.longitude)),
        subtitle: const Text('Go to these coordinates · needs no connection'),
        onTap: () => _selectCoordinate(typed),
      );
    }

    if (_searching && _results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          children: [
            Icon(
              _searchFailed ? Icons.wifi_off : Icons.search_off,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _searchFailed
                    ? "Couldn't reach the search service — searching by name "
                        'needs a connection. Drag the map to the spot instead, '
                        'or type its coordinates: the alarm itself works '
                        'without one.'
                    : 'No places found. Try a different search.',
              ),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: _results.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final place = _results[index];
        return ListTile(
          leading: const Icon(Icons.place_outlined),
          title: Text(
            place.shortName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: place.context.isEmpty
              ? null
              : Text(
                  place.context,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
          onTap: () => _selectResult(place),
        );
      },
    );
  }

  Widget _buildBottomPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final customAboveSlider = _radius > sliderMaxRadiusMeters;
    return Material(
      elevation: 12,
      color: scheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.place, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _resolvingAddress
                          ? Text(
                              'Finding this place…',
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                            )
                          : Text(
                              _address ?? _coordinateLabel,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _labelController,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  maxLength: 60,
                  decoration: InputDecoration(
                    labelText: 'Remind me to',
                    hintText: _resolvingAddress ? 'Buy medicine…' : _placeName,
                    prefixIcon: const Icon(Icons.edit_note),
                    counterText: '',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                _buildScheduleRow(context),
                _buildAlertModeRow(context),
                const SizedBox(height: 4),
                ValueListenableBuilder<DistanceUnit>(
                  valueListenable: LocReminderApp.unitOf(context),
                  builder: (context, unit, _) {
                    final formattedRadius = formatRadiusWithUnit(_radius, unit);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Remind me within',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            Semantics(
                              button: true,
                              label: 'Custom radius, currently $formattedRadius',
                              excludeSemantics: true,
                              child: Tooltip(
                                message: 'Tap to enter a custom radius',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => _pickCustomRadius(unit),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            formattedRadius,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: scheme.primary,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.edit_outlined,
                                            size: 16,
                                            color: scheme.primary,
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
                        if (customAboveSlider)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Custom distance set above slider range.',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    setState(() => _radius = sliderMaxRadiusMeters);
                                    _mapController.move(
                                      _center,
                                      zoomForRadius(sliderMaxRadiusMeters),
                                    );
                                  },
                                  child: const Text('Use slider'),
                                ),
                              ],
                            ),
                          )
                        else
                          Slider(
                            value: _radius.clamp(
                              minAlarmRadiusMeters,
                              sliderMaxRadiusMeters,
                            ),
                            min: minAlarmRadiusMeters,
                            max: sliderMaxRadiusMeters,
                            divisions: 29,
                            onChanged: (value) => setState(() => _radius = value),
                          ),
                        _buildSpeedNote(context, unit),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _confirm,
                    icon: Icon(widget.editingAlarm != null
                        ? Icons.check
                        : Icons.alarm_add),
                    label: Text(widget.editingAlarm != null
                        ? 'Save changes'
                        : 'Set alarm here'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScheduleRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final summary = formatLocalizedSchedule(
      context,
      repeatDays: _repeatDays,
      everyEntry: _everyEntry,
      triggerType: _triggerType,
      activeWindow: _activeWindow,
      triggerOnEntry: _triggerOnEntry,
      includeOnceWhenDefault: true,
    );
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _pickSchedule,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(Icons.schedule, size: 20, color: scheme.primary),
              const SizedBox(width: 12),
              Text('Schedule', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  summary,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAlertModeRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isNotify = _alertMode == AlertMode.notification;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _pickAlertMode,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(
                isNotify ? Icons.notifications_outlined : Icons.alarm,
                size: 20,
                color: scheme.primary,
              ),
              const SizedBox(width: 12),
              Text('Alert', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isNotify ? 'Notification only' : 'Full-screen alarm',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSchedule() async {
    _searchFocus.unfocus();
    final picked = await showScheduleSheet(
      context,
      ScheduleSelection(
        repeatDays: _repeatDays,
        everyEntry: _everyEntry,
        triggerType: _triggerType,
        activeWindow: _activeWindow,
        triggerOnEntry: _triggerOnEntry,
        autoEndOnExit: _autoEndOnExit,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _repeatDays = picked.repeatDays;
      _everyEntry = picked.everyEntry;
      _triggerType = picked.triggerType;
      _activeWindow = picked.activeWindow;
      _triggerOnEntry = (picked.everyEntry || picked.triggerType == TriggerType.exit)
          ? 1
          : picked.triggerOnEntry;
      _autoEndOnExit =
          picked.triggerType == TriggerType.arrive && picked.autoEndOnExit;
    });
  }

  Future<void> _pickAlertMode() async {
    _searchFocus.unfocus();
    final picked = await showAlertModeSheet(context, _alertMode);
    if (picked == null || !mounted) return;
    setState(() => _alertMode = picked);
  }

  Future<void> _pickCustomRadius(DistanceUnit unit) async {
    _searchFocus.unfocus();
    final picked = await showCustomRadiusDialog(
      context,
      currentMeters: _radius,
      unit: unit,
    );
    if (picked == null || !mounted) return;
    setState(() => _radius = picked);
    _mapController.move(_center, zoomForRadius(picked));
  }
}

/// The radius circle under the picker's fixed crosshair.
///
/// It reads the centre from the live [MapCamera] rather than being handed a
/// coordinate by the screen, because the screen only learns the new centre
/// through `onPositionChanged` and rebuilding the whole picker on every frame
/// of a drag to pass it down would be wasteful. Taking it from the camera
/// here rebuilds one layer instead — and fixes the circle drifting off the
/// crosshair mid-drag and snapping back once the address lookup settled,
/// which made the pin look like it was not where the alarm would go.
/// The centre pin's height, which is also how far it is lifted so its tip,
/// not its middle, sits on the map centre. One value so the two cannot drift.
const double _pinSize = 52;

/// The gestures the picker's map handles itself. Each one either moves the
/// map on purpose (dragging, flinging) or zooms around the map centre, which
/// is the pin (pinching, double-tap-and-drag).
///
/// Left out, because flutter_map does them around the fingers or the cursor
/// and that silently moves the spot under the pin:
/// - two-finger panning while pinching ([InteractiveFlag.pinchMove]);
/// - rotating, which turns the map around the fingers' midpoint;
/// - double-tap and scroll-wheel zoom, which this screen re-implements
///   around the pin in [_LocationPickerScreenState._zoomAroundPin].
const int _pickerGestures = InteractiveFlag.drag |
    InteractiveFlag.flingAnimation |
    InteractiveFlag.pinchZoom |
    InteractiveFlag.doubleTapDragZoom;

enum _PickerSlot { map, search, results, attribution, panel }

/// Lays the picker out so the pin sits in the middle of the map the user can
/// actually see, not the middle of the screen.
///
/// The pin is drawn at the centre of the map widget, because that centre is
/// the coordinate the alarm is saved at. When the map filled the whole
/// screen, that centre was the middle of the screen, and the bottom panel
/// covers roughly the lower 40% of it. The pin therefore sat low, pressed
/// against the panel with the lower half of its radius circle hidden, and on
/// shorter phones it was behind the panel entirely. Choosing a search result
/// moved the place to that same spot.
///
/// So the map is sized rather than shifted. It still starts at the top of
/// the screen, under the search bar, and is made exactly tall enough that its
/// centre falls halfway between the bottom of the search bar and the top of
/// the panel. The extra height runs under the opaque panel, where it is never
/// seen. The pin shares the map's box, so its tip is still exactly the camera
/// centre, and every gesture and every `move` stays in the map's own terms.
class _PickerLayout extends MultiChildLayoutDelegate {
  /// The bottom panel's top corner radius: the map must reach this far under
  /// the panel so it, and not blank background, shows behind the corners.
  static const double _panelCorner = 28;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(size);

    final searchHeight = layoutChild(_PickerSlot.search, loose).height;
    positionChild(_PickerSlot.search, Offset.zero);

    // The credit is measured before the panel so the panel is capped short
    // of it and can never push it off screen.
    final credit = layoutChild(_PickerSlot.attribution, loose);
    final panelMax = (size.height - credit.height).clamp(0.0, size.height);
    final panelHeight = layoutChild(
      _PickerSlot.panel,
      BoxConstraints(maxWidth: size.width, maxHeight: panelMax),
    ).height;
    final panelTop = size.height - panelHeight;
    positionChild(_PickerSlot.panel, Offset(0, panelTop));
    positionChild(_PickerSlot.attribution, Offset(0, panelTop - credit.height));

    // A box from y = 0 whose centre is (searchHeight + panelTop) / 2.
    final mapHeight = searchHeight > _panelCorner
        ? searchHeight + panelTop
        : panelTop + _panelCorner;
    layoutChild(
      _PickerSlot.map,
      BoxConstraints.tightFor(width: size.width, height: mapHeight),
    );
    positionChild(_PickerSlot.map, Offset.zero);

    if (hasChild(_PickerSlot.results)) {
      layoutChild(_PickerSlot.results, loose);
      positionChild(_PickerSlot.results, Offset.zero);
    }
  }

  @override
  bool shouldRelayout(_PickerLayout oldDelegate) => false;
}

class _RadiusCircle extends StatelessWidget {
  const _RadiusCircle({required this.radius, required this.color});

  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CircleLayer(
      circles: [
        CircleMarker(
          point: MapCamera.of(context).center,
          radius: radius,
          useRadiusInMeter: true,
          color: color.withValues(alpha: 0.12),
          borderColor: color.withValues(alpha: 0.7),
          borderStrokeWidth: 2,
        ),
      ],
    );
  }
}

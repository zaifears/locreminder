import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/unit_controller.dart';

const double minAlarmRadiusMeters = 100.0;
const double sliderMaxRadiusMeters = 3000.0;
const double maxCustomRadiusMeters = 100000.0;

/// Dialog for entering a custom trigger radius between 100 m and 100 km
/// (or 330 ft and 62.14 mi), capped to at most 2 decimal places for km/mi
/// and whole numbers for m/ft.
Future<double?> showCustomRadiusDialog(
  BuildContext context, {
  required double currentMeters,
  required DistanceUnit unit,
}) {
  return showDialog<double>(
    context: context,
    builder: (context) => _CustomRadiusDialog(
      currentMeters: currentMeters,
      unit: unit,
    ),
  );
}

class _CustomRadiusDialog extends StatefulWidget {
  const _CustomRadiusDialog({
    required this.currentMeters,
    required this.unit,
  });

  final double currentMeters;
  final DistanceUnit unit;

  @override
  State<_CustomRadiusDialog> createState() => _CustomRadiusDialogState();
}

class _CustomRadiusDialogState extends State<_CustomRadiusDialog> {
  static final _decimalFilter =
      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}$'));
  static final _integerFilter = FilteringTextInputFormatter.digitsOnly;

  late bool _useLargeUnit;
  late double _backingMeters = widget.currentMeters;
  bool _userEdited = false;
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _useLargeUnit = widget.unit == DistanceUnit.miles
        ? widget.currentMeters >= 400
        : widget.currentMeters >= 1000;
    _controller = TextEditingController(text: _formatForInput(_backingMeters));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _largeUnitLabel => widget.unit == DistanceUnit.miles ? 'mi' : 'km';
  String get _smallUnitLabel => widget.unit == DistanceUnit.miles ? 'ft' : 'm';

  String _formatForInput(double metres) {
    if (widget.unit == DistanceUnit.miles && !_useLargeUnit) {
      // Match formatRadiusWithUnit's 10-ft rounding at the 100 m floor (330 ft)
      // so the pre-filled value never contradicts the helper range.
      final feet = metres <= minAlarmRadiusMeters + 0.5
          ? 330
          : (metres * feetPerMetre).round();
      return '$feet';
    }
    if (!_useLargeUnit) {
      return metres.round().toString();
    }
    final value = widget.unit == DistanceUnit.miles
        ? metres / metresPerMile
        : metres / 1000;
    final fixed = value.toStringAsFixed(2);
    if (fixed.endsWith('.00')) return value.round().toString();
    if (fixed.endsWith('0')) return value.toStringAsFixed(1);
    return fixed;
  }

  double? _parseToMeters(String raw) {
    final parsed = double.tryParse(raw.trim());
    if (parsed == null || !parsed.isFinite || parsed <= 0) return null;
    return switch ((widget.unit, _useLargeUnit)) {
      (DistanceUnit.km, true) => parsed * 1000,
      (DistanceUnit.km, false) => parsed,
      (DistanceUnit.miles, true) => parsed * metresPerMile,
      (DistanceUnit.miles, false) => parsed / feetPerMetre,
    };
  }

  void _switchUnit(bool useLarge) {
    if (_useLargeUnit == useLarge) return;
    if (_userEdited) {
      final typedMeters = _parseToMeters(_controller.text);
      if (typedMeters != null) _backingMeters = typedMeters;
    }
    setState(() {
      _useLargeUnit = useLarge;
      _userEdited = false;
      _controller.text = _formatForInput(_backingMeters);
      _errorText = null;
    });
  }

  void _submit() {
    final meters = _userEdited ? _parseToMeters(_controller.text) : _backingMeters;
    if (meters == null) {
      setState(() => _errorText = 'Enter a valid number.');
      return;
    }
    // Allow conversion tolerance at 330 ft (~100.58 m) and 62.14 mi (~100,004 m).
    if (meters < minAlarmRadiusMeters - 1.0 ||
        meters > maxCustomRadiusMeters + 15.0) {
      final rangeHint = widget.unit == DistanceUnit.miles
          ? 'Enter between 330 ft and 62.14 mi.'
          : 'Enter between 100 m and 100 km.';
      setState(() => _errorText = rangeHint);
      return;
    }
    Navigator.of(context).pop(
      meters.clamp(minAlarmRadiusMeters, maxCustomRadiusMeters),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unitSuffix = _useLargeUnit ? _largeUnitLabel : _smallUnitLabel;
    final helper = switch ((widget.unit, _useLargeUnit)) {
      (DistanceUnit.miles, true) => '0.25 to 62.14 mi (up to 2 decimals)',
      (DistanceUnit.miles, false) => '330 to 328080 ft (whole feet)',
      (DistanceUnit.km, true) => '0.1 to 100 km (up to 2 decimals)',
      (DistanceUnit.km, false) => '100 to 100000 m (whole metres)',
    };

    return AlertDialog(
      title: const Text('Custom radius'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(_smallUnitLabel)),
              ButtonSegment(value: true, label: Text(_largeUnitLabel)),
            ],
            selected: {_useLargeUnit},
            showSelectedIcon: false,
            onSelectionChanged: (sel) => _switchUnit(sel.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.numberWithOptions(decimal: _useLargeUnit),
            inputFormatters: [_useLargeUnit ? _decimalFilter : _integerFilter],
            textInputAction: TextInputAction.done,
            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            onChanged: (_) {
              _userEdited = true;
              if (_errorText != null) setState(() => _errorText = null);
            },
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Radius',
              suffixText: unitSuffix,
              helperText: helper,
              errorText: _errorText,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

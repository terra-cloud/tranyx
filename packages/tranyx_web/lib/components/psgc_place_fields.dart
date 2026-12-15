import 'dart:convert';
import 'dart:js_interop';

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:shared/shared.dart';
import 'package:web/web.dart' as web;

import '../client/tranyx_app.dart';
import '../services/web_interop.dart';

/// Province, city, and barangay for a listing. Barangays load for the chosen city only.
class PsgcPlaceFields extends StatefulComponent {
  final TranyxAppState state;
  const PsgcPlaceFields({required this.state, super.key});

  @override
  State<PsgcPlaceFields> createState() => _PsgcPlaceFieldsState();
}

class _PsgcPlaceFieldsState extends State<PsgcPlaceFields> {
  List<Map<String, String>> _barangays = [];
  String _loadedCity = '';
  String _note = '';

  Future<void> _loadBarangays(String cityCode) async {
    if (cityCode.isEmpty || cityCode == _loadedCity) return;
    _loadedCity = cityCode;
    try {
      final resp = await web.window.fetch('/psgc/b/$cityCode.json'.toJS).toDart;
      if (resp.status != 200) {
        if (mounted) setState(() => _note = 'Barangay list for this city did not load.');
        return;
      }
      final decoded = jsonDecode((await resp.text().toDart).toDart);
      final rows = <Map<String, String>>[];
      if (decoded is List) {
        for (final item in decoded) {
          if (item is! Map) continue;
          final code = '${item['c'] ?? ''}'.trim();
          final name = '${item['n'] ?? ''}'.trim();
          if (code.isEmpty || name.isEmpty) continue;
          rows.add({'c': code, 'n': name});
        }
      }
      if (!mounted || component.state.areaCityCode != cityCode) return;
      component.state.areaBarangayRequired = rows.isNotEmpty;
      setState(() {
        _barangays = rows;
        _note = rows.isEmpty ? 'This city has no barangay list.' : '';
      });
    } catch (_) {
      if (mounted) setState(() => _note = 'Barangay list for this city did not load.');
    }
  }

  void _clearPin() {
    final s = component.state;
    s.pickupLat = null;
    s.pickupLng = null;
    s.pickupAddress = '';
  }

  @override
  Component build(BuildContext context) {
    final s = component.state;
    final isDark = s.isDark;
    final cities = psgcCitiesIn(s.areaProvinceName);
    if (s.areaCityCode.isNotEmpty && s.areaCityCode != _loadedCity) {
      Future.microtask(() => _loadBarangays(s.areaCityCode));
    }
    final fieldClass =
        'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors';
    return div(classes: 'space-y-3 mb-4', [
      label(classes: 'block text-sm font-semibold ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
        Component.text('Province, city, and barangay'),
      ]),
      p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
        Component.text('The map stays inside the city you pick. House number and street stay private.'),
      ]),
      select(
        classes: fieldClass,
        events: {
          'change': (e) {
            final name = getInputValue(e.target);
            final match = psgcCatalog.where((place) => place.provinceName == name);
            s.setState(() {
              s.areaProvinceName = name;
              s.areaProvinceCode = match.isEmpty ? '' : match.first.provinceCode;
              s.areaCityName = '';
              s.areaCityCode = '';
              s.areaBarangayName = '';
              s.areaBarangayCode = '';
              s.areaBarangayRequired = false;
              _clearPin();
            });
            setState(() {
              _barangays = [];
              _loadedCity = '';
              _note = '';
            });
          },
        },
        [
          option(value: '', selected: s.areaProvinceName.isEmpty, [Component.text('Province')]),
          for (final name in psgcProvinceNames())
            option(value: name, selected: s.areaProvinceName == name, [Component.text(name)]),
        ],
      ),
      select(
        classes: fieldClass,
        events: {
          'change': (e) {
            final code = getInputValue(e.target);
            final match = cities.where((place) => place.cityCode == code);
            s.setState(() {
              s.areaCityCode = code;
              s.areaCityName = match.isEmpty ? '' : match.first.cityName;
              s.areaBarangayName = '';
              s.areaBarangayCode = '';
              s.areaBarangayRequired = false;
              _clearPin();
            });
            setState(() {
              _barangays = [];
              _loadedCity = '';
            });
          },
        },
        [
          option(value: '', selected: s.areaCityCode.isEmpty, [Component.text('City or municipality')]),
          for (final place in cities)
            option(value: place.cityCode, selected: s.areaCityCode == place.cityCode, [Component.text(place.cityName)]),
        ],
      ),
      select(
        classes: fieldClass,
        events: {
          'change': (e) {
            final code = getInputValue(e.target);
            final match = _barangays.where((row) => row['c'] == code);
            s.setState(() {
              s.areaBarangayCode = code;
              s.areaBarangayName = match.isEmpty ? '' : (match.first['n'] ?? '');
            });
          },
        },
        [
          option(value: '', selected: s.areaBarangayCode.isEmpty, [Component.text('Barangay')]),
          for (final row in _barangays)
            option(value: row['c'] ?? '', selected: s.areaBarangayCode == row['c'], [Component.text(row['n'] ?? '')]),
        ],
      ),
      input(
        classes: fieldClass,
        attributes: {
          'value': s.streetLine,
          'placeholder': 'House no., building, street (optional, kept private)',
          'autocomplete': 'off',
        },
        events: {
          'input': (e) => s.setState(() => s.streetLine = getInputValue(e.target)),
        },
      ),
      if (_note.isNotEmpty) p(classes: 'text-xs text-amber-500', [Component.text(_note)]),
    ]);
  }
}

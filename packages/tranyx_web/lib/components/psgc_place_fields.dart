import 'dart:convert';
import 'dart:js_interop';

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:shared/shared.dart';
import 'package:web/web.dart' as web;

import '../client/tranyx_app.dart';
import '../services/web_interop.dart';

/// Barangays for one province, keyed by city code. One fetch per province.
final Map<String, Map<String, List<Map<String, String>>>> psgcBarangayCache = {};
final Map<String, Future<void>> _psgcBarangayLoads = {};

Future<void> psgcEnsureProvinceBarangays(String provinceCode) {
  if (provinceCode.isEmpty || psgcBarangayCache.containsKey(provinceCode)) {
    return Future.value();
  }
  return _psgcBarangayLoads.putIfAbsent(provinceCode, () async {
    try {
      final resp = await web.window.fetch('/psgc/b/$provinceCode.json'.toJS).toDart;
      if (resp.status != 200) {
        _psgcBarangayLoads.remove(provinceCode);
        return;
      }
      psgcBarangayCache[provinceCode] = _parseProvinceBarangays((await resp.text().toDart).toDart);
    } catch (_) {
      _psgcBarangayLoads.remove(provinceCode);
    }
  });
}

Map<String, List<Map<String, String>>> _parseProvinceBarangays(String text) {
  final decoded = jsonDecode(text);
  final table = <String, List<Map<String, String>>>{};
  if (decoded is! Map) return table;
  for (final entry in decoded.entries) {
    final rows = <Map<String, String>>[];
    final value = entry.value;
    if (value is List) {
      for (final item in value) {
        if (item is! Map) continue;
        final code = '${item['c'] ?? ''}'.trim();
        final name = '${item['n'] ?? ''}'.trim();
        if (code.isEmpty || name.isEmpty) continue;
        rows.add({'c': code, 'n': name});
      }
    }
    table['${entry.key}'] = rows;
  }
  return table;
}

/// Province, city, and barangay for a listing. The province file loads once and stays in memory.
class PsgcPlaceFields extends StatefulComponent {
  final TranyxAppState state;
  const PsgcPlaceFields({required this.state, super.key});

  @override
  State<PsgcPlaceFields> createState() => _PsgcPlaceFieldsState();
}

class _PsgcPlaceFieldsState extends State<PsgcPlaceFields> {
  List<Map<String, String>> _barangays = [];
  String _note = '';
  String _loadingProvince = '';
  String _shownCity = '';

  void _applyCity(String provinceCode, String cityCode) {
    final rows = cityCode.isEmpty ? const <Map<String, String>>[] : (psgcBarangayCache[provinceCode]?[cityCode] ?? const <Map<String, String>>[]);
    _shownCity = cityCode;
    component.state.areaBarangayRequired = rows.isNotEmpty;
    setState(() {
      _barangays = rows;
      _note = provinceCode.isNotEmpty && cityCode.isNotEmpty && !psgcBarangayCache.containsKey(provinceCode)
          ? ''
          : (cityCode.isNotEmpty && rows.isEmpty && psgcBarangayCache.containsKey(provinceCode) ? 'This city has no barangay list.' : '');
    });
  }

  Future<void> _ensureProvince(String provinceCode) async {
    if (provinceCode.isEmpty) return;
    await psgcEnsureProvinceBarangays(provinceCode);
    if (!mounted || component.state.areaProvinceCode != provinceCode) return;
    if (!psgcBarangayCache.containsKey(provinceCode)) {
      setState(() => _note = 'Barangay list for this province did not load.');
      return;
    }
    _applyCity(provinceCode, component.state.areaCityCode);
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
    if (s.areaProvinceCode.isNotEmpty && !psgcBarangayCache.containsKey(s.areaProvinceCode) && _loadingProvince != s.areaProvinceCode) {
      _loadingProvince = s.areaProvinceCode;
      final code = s.areaProvinceCode;
      Future.microtask(() => _ensureProvince(code));
    } else if (s.areaCityCode.isNotEmpty && _shownCity != s.areaCityCode && psgcBarangayCache.containsKey(s.areaProvinceCode)) {
      _shownCity = s.areaCityCode;
      final provinceCode = s.areaProvinceCode;
      final cityCode = s.areaCityCode;
      Future.microtask(() => _applyCity(provinceCode, cityCode));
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
            final provinceCode = match.isEmpty ? '' : match.first.provinceCode;
            s.setState(() {
              s.areaProvinceName = name;
              s.areaProvinceCode = provinceCode;
              s.areaCityName = '';
              s.areaCityCode = '';
              s.areaBarangayName = '';
              s.areaBarangayCode = '';
              s.areaBarangayRequired = false;
              _clearPin();
            });
            setState(() {
              _barangays = [];
              _note = '';
            });
            _ensureProvince(provinceCode);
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
            _applyCity(s.areaProvinceCode, code);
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

// Browser-only MapLibre interop.
import 'map_bounds.dart';
// Conditionally exported from map_interop.dart — never compiled on server.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop_unsafe';
import 'dart:js_interop';
import 'package:web/web.dart';

// ── MapLibre loader ────────────────────────────────────────────────────────────

/// Waits until `window.maplibregl` is available (MapLibre loaded from the page `<head>`).
Future<void> ensureMapLibreLoaded() async {
  // Fast path — MapLibre already loaded on window
  final existing = window.getProperty<JSAny?>('maplibregl'.toJS);
  if (existing != null) return;

  // Check if a script is already in the document (either from index.html or previous call)
  final existingScript = document.querySelector('script[src*="maplibre-gl"]');
  if (existingScript != null) {
    // Just wait until window.maplibregl becomes available (max 10 seconds)
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (window.getProperty<JSAny?>('maplibregl'.toJS) != null) return;
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  // Slow path — inject dynamically if missing
  final head = document.head!;

  if (document.querySelector('link[href*="maplibre-gl"]') == null) {
    final lnk = document.createElement('link') as HTMLLinkElement;
    lnk.rel = 'stylesheet';
    lnk.href = 'https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl.css';
    head.appendChild(lnk);
  }

  final completer = Completer<void>();
  final scr = document.createElement('script') as HTMLScriptElement;
  scr.src = 'https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl.js';
  scr.onLoad.listen((_) => completer.complete());
  head.appendChild(scr);

  await completer.future;
}

// ── Helper: wait for a DOM element ────────────────────────────────────────────

Future<bool> _waitForElement(String id, {int maxWaitMs = 3000}) async {
  final deadline = DateTime.now().add(Duration(milliseconds: maxWaitMs));
  while (DateTime.now().isBefore(deadline)) {
    if (document.getElementById(id) != null) return true;
    await Future.delayed(const Duration(milliseconds: 50));
  }
  return false;
}

class GeolocationResult {
  final double? lat;
  final double? lng;
  final String? error;
  final int? errorCode;
  final bool isSuccess;

  const GeolocationResult.success(double this.lat, double this.lng)
      : error = null,
        errorCode = null,
        isSuccess = true;

  const GeolocationResult.failure(this.error, [this.errorCode])
      : lat = null,
        lng = null,
        isSuccess = false;
}

// ── Geolocation ───────────────────────────────────────────────────────────────

Future<GeolocationResult> getDetailedCurrentPosition({int timeoutMs = 12000}) async {
  final completer = Completer<GeolocationResult>();
  try {
    final options = PositionOptions(
      enableHighAccuracy: true,
      timeout: timeoutMs,
      maximumAge: 0,
    );
    window.navigator.geolocation.getCurrentPosition(
      ((GeolocationPosition pos) {
        final c = pos.coords;
        if (!completer.isCompleted) {
          completer.complete(GeolocationResult.success(c.latitude, c.longitude));
        }
      }).toJS,
      ((GeolocationPositionError err) {
        String msg;
        switch (err.code) {
          case 1:
            msg = 'Location permission is denied in browser. Please click the site settings / lock icon in your address bar and allow Location.';
            break;
          case 2:
            msg = 'GPS signal unavailable. Please ensure device or OS Location Services are turned on.';
            break;
          case 3:
            msg = 'Location request timed out. Please try again.';
            break;
          default:
            msg = err.message.isNotEmpty ? err.message : 'Unable to retrieve location.';
        }
        if (!completer.isCompleted) {
          completer.complete(GeolocationResult.failure(msg, err.code));
        }
      }).toJS,
      options,
    );
  } catch (e) {
    if (!completer.isCompleted) {
      completer.complete(GeolocationResult.failure('Location error: $e'));
    }
  }
  return completer.future;
}

Future<({double lat, double lng})?> getCurrentPosition({int timeoutMs = 10000}) async {
  final res = await getDetailedCurrentPosition(timeoutMs: timeoutMs);
  if (res.isSuccess && res.lat != null && res.lng != null) {
    return (lat: res.lat!, lng: res.lng!);
  }
  return null;
}

int watchPosition(void Function(double lat, double lng) onUpdate) {
  return window.navigator.geolocation.watchPosition(
    ((GeolocationPosition pos) {
      final c = pos.coords;
      onUpdate(c.latitude, c.longitude);
    }).toJS,
  );
}

void clearWatch(int id) => window.navigator.geolocation.clearWatch(id);

// ── MapLibre map lifecycle ─────────────────────────────────────────────────────

JSObject? _map(String id) => window.getProperty<JSObject?>('__lmap_$id'.toJS);

Future<void> initMap(
  String elementId,
  double lat,
  double lng,
  double zoom, {
  bool isDark = true,
  double pitch = 0,
  double bearing = 0,
  bool keyboard = true,
}) async {
  final found = await _waitForElement(elementId);
  if (!found) {
    print('ERROR: Map element with ID "$elementId" was not found in the DOM.');
    return;
  }

  final maplibregl = window.getProperty<JSObject?>('maplibregl'.toJS);
  if (maplibregl == null) {
    print('ERROR: window.maplibregl is not defined when initializing map.');
    return;
  }

  // Destroy any stale map on this element
  final mapKey = '__lmap_$elementId'.toJS;
  final old = window.getProperty<JSObject?>(mapKey);
  if (old != null) {
    try {
      old.callMethod<JSAny?>('remove'.toJS);
    } catch (_) {}
    window.setProperty(mapKey, null);
  }

  try {
    // OpenFreeMap vector tile style provides comprehensive OpenStreetMap data including
    // barangays, villages, subdivisions, building footprints, and crisp typography.
    final vectorStyleUrl = isDark
        ? 'https://tiles.openfreemap.org/styles/dark'
        : 'https://tiles.openfreemap.org/styles/liberty';

    final opts = JSObject();
    opts.setProperty('container'.toJS, elementId.toJS);
    opts.setProperty('style'.toJS, vectorStyleUrl.toJS);
    opts.setProperty('_isDark'.toJS, isDark.toJS);
    opts.setProperty('keyboard'.toJS, keyboard.toJS);

    // MapLibre expects center as [lng, lat]
    opts.setProperty('center'.toJS, [lng.toJS, lat.toJS].toJS);
    opts.setProperty('zoom'.toJS, zoom.toJS);
    opts.setProperty('pitch'.toJS, pitch.toJS);
    opts.setProperty('bearing'.toJS, bearing.toJS);

    final m = window.callMethod<JSObject>('_createMap'.toJS, opts);
    window.setProperty(mapKey, m);
    print('DEBUG: MapLibre vector map successfully created on element ID "$elementId".');
  } catch (e) {
    print('ERROR: Failed during initMap execution for element ID "$elementId": $e');
    rethrow;
  }
}

void onMapClick(String elementId, void Function(double lat, double lng) onTap) {
  final m = _map(elementId);
  if (m == null) return;
  m.callMethod<JSAny?>(
    'on'.toJS,
    'click'.toJS,
    ((JSObject e) {
      final ll = e.getProperty<JSObject>('lngLat'.toJS);
      final lat = ll.getProperty<JSNumber>('lat'.toJS).toDartDouble;
      final lng = ll.getProperty<JSNumber>('lng'.toJS).toDartDouble;
      onTap(lat, lng);
    }).toJS,
  );
}

void setMarker(
  String elementId,
  String markerId,
  double lat,
  double lng,
  String? popupText,
) {
  final m = _map(elementId);
  if (m == null) return;

  final storeKey = '__lmarker_${elementId}_$markerId'.toJS;
  final existing = window.getProperty<JSObject?>(storeKey);

  if (existing != null) {
    existing.callMethod<JSAny?>('setLngLat'.toJS, [lng.toJS, lat.toJS].toJS);
    if (popupText != null) {
      final popup = existing.callMethod<JSObject?>('getPopup'.toJS);
      if (popup != null) {
        popup.callMethod<JSAny?>('setHTML'.toJS, popupText.toJS);
      } else {
        final newPopup = window.callMethod<JSObject>('_createPopup'.toJS);
        newPopup.callMethod<JSAny?>('setHTML'.toJS, popupText.toJS);
        existing.callMethod<JSAny?>('setPopup'.toJS, newPopup);
      }
    }
  } else {
    final marker = window.callMethod<JSObject>('_createMarker'.toJS);
    marker.callMethod<JSObject>('setLngLat'.toJS, [lng.toJS, lat.toJS].toJS);

    if (popupText != null) {
      final popup = window.callMethod<JSObject>('_createPopup'.toJS);
      popup.callMethod<JSAny?>('setHTML'.toJS, popupText.toJS);
      marker.callMethod<JSObject>('setPopup'.toJS, popup);
      marker.callMethod<JSAny?>('addTo'.toJS, m);
      // Toggle to open the popup immediately
      marker.callMethod<JSAny?>('togglePopup'.toJS);
    } else {
      marker.callMethod<JSAny?>('addTo'.toJS, m);
    }

    window.setProperty(storeKey, marker);
  }
}

void removeMarker(String elementId, String markerId) {
  final storeKey = '__lmarker_${elementId}_$markerId'.toJS;
  final existing = window.getProperty<JSObject?>(storeKey);
  if (existing != null) {
    existing.callMethod<JSAny?>('remove'.toJS);
    window.setProperty(storeKey, null);
  }
}

void drawRoute(String elementId, List<List<double>> points, String color) {
  final m = _map(elementId);
  if (m == null) return;

  final routeKey = '__lroute_$elementId'.toJS;
  final existing = window.getProperty<JSObject?>(routeKey);
  if (existing != null) {
    try {
      final sourceId = existing.getProperty<JSString>('sourceId'.toJS);
      final layerId = existing.getProperty<JSString>('layerId'.toJS);
      if (m.callMethod<JSBoolean>('getLayer'.toJS, layerId).toDart) {
        m.callMethod<JSAny?>('removeLayer'.toJS, layerId);
      }
      if (m.callMethod<JSBoolean>('getSource'.toJS, sourceId).toDart) {
        m.callMethod<JSAny?>('removeSource'.toJS, sourceId);
      }
    } catch (_) {}
    window.setProperty(routeKey, null);
  }

  // Convert [[lat, lng], ...] to [[lng, lat], ...] for MapLibre
  final rawCoords = points.map((p) => [p[1].toJS, p[0].toJS].toJS).toList().toJS;

  final geojson = JSObject();
  geojson.setProperty('type'.toJS, 'Feature'.toJS);
  geojson.setProperty('properties'.toJS, JSObject());

  final geom = JSObject();
  geom.setProperty('type'.toJS, 'LineString'.toJS);
  geom.setProperty('coordinates'.toJS, rawCoords);
  geojson.setProperty('geometry'.toJS, geom);

  final sourceId = 'route_straight_$elementId';
  final layerId = 'route_straight_layer_$elementId';

  final srcOpts = JSObject();
  srcOpts.setProperty('type'.toJS, 'geojson'.toJS);
  srcOpts.setProperty('data'.toJS, geojson);
  m.callMethod<JSAny?>('addSource'.toJS, sourceId.toJS, srcOpts);

  final paintOpts = JSObject();
  paintOpts.setProperty('line-color'.toJS, color.toJS);
  paintOpts.setProperty('line-width'.toJS, 5.toJS);
  paintOpts.setProperty('line-opacity'.toJS, 0.85.toJS);

  final layoutOpts = JSObject();
  layoutOpts.setProperty('line-join'.toJS, 'round'.toJS);
  layoutOpts.setProperty('line-cap'.toJS, 'round'.toJS);

  final layerOpts = JSObject();
  layerOpts.setProperty('id'.toJS, layerId.toJS);
  layerOpts.setProperty('type'.toJS, 'line'.toJS);
  layerOpts.setProperty('source'.toJS, sourceId.toJS);
  layerOpts.setProperty('paint'.toJS, paintOpts);
  layerOpts.setProperty('layout'.toJS, layoutOpts);

  m.callMethod<JSAny?>('addLayer'.toJS, layerOpts);

  final routeTracker = JSObject();
  routeTracker.setProperty('sourceId'.toJS, sourceId.toJS);
  routeTracker.setProperty('layerId'.toJS, layerId.toJS);
  window.setProperty(routeKey, routeTracker);

  // Store metadata for restoring route across theme switches
  final routeData = JSObject();
  routeData.setProperty('sourceId'.toJS, sourceId.toJS);
  routeData.setProperty('layerId'.toJS, layerId.toJS);
  routeData.setProperty('rawCoords'.toJS, rawCoords);
  routeData.setProperty('color'.toJS, color.toJS);
  routeData.setProperty('lineWidth'.toJS, 5.toJS);
  routeData.setProperty('lineOpacity'.toJS, 0.85.toJS);
  m.setProperty('_lastRoute'.toJS, routeData);
  window.setProperty('${routeKey}_data'.toJS, routeData);

  // Fit bounds
  final bounds = window.callMethod<JSObject>('_createLngLatBounds'.toJS);
  for (final p in points) {
    bounds.callMethod<JSAny?>('extend'.toJS, [p[1].toJS, p[0].toJS].toJS);
  }
  final fitOpts = JSObject();
  fitOpts.setProperty('padding'.toJS, 40.toJS);
  m.callMethod<JSAny?>('fitBounds'.toJS, bounds, fitOpts);
}

Future<Map<String, dynamic>?> drawOSRMRoute(
  String elementId,
  double fromLat,
  double fromLng,
  double toLat,
  double toLng,
  String color, [
  double? midLat,
  double? midLng,
]) async {
  final fn = window.getProperty<JSFunction?>('_osrmRoute'.toJS);
  if (fn == null) return null;
  final args = [
    elementId.toJS,
    fromLat.toJS,
    fromLng.toJS,
    toLat.toJS,
    toLng.toJS,
    color.toJS,
    midLat?.toJS,
    midLng?.toJS,
  ].toJS;
  final promise = fn.callAsFunction(null, args) as JSPromise;
  final res = await promise.toDart;
  if (res == null) return null;
  final jsonStr = (res as JSString).toDart;
  try {
    final decoded = jsonDecode(jsonStr);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

void speakText(String text) {
  final fn = window.getProperty<JSFunction?>('speakText'.toJS);
  if (fn == null) return;
  fn.callAsFunction(null, text.toJS);
}

void panTo(String elementId, double lat, double lng, {double? bearing, double? pitch, double? zoom}) {
  final m = _map(elementId);
  if (m == null) return;

  final opts = JSObject();
  opts.setProperty('center'.toJS, [lng.toJS, lat.toJS].toJS);
  if (bearing != null) {
    opts.setProperty('bearing'.toJS, bearing.toJS);
  }
  if (pitch != null) {
    opts.setProperty('pitch'.toJS, pitch.toJS);
  }
  if (zoom != null) {
    opts.setProperty('zoom'.toJS, zoom.toJS);
  }
  opts.setProperty('duration'.toJS, 1000.toJS); // 1s smooth camera glide

  m.callMethod<JSAny?>('easeTo'.toJS, opts);
}

({double lat, double lng})? getMapCenter(String elementId) {
  final m = _map(elementId);
  if (m == null) return null;
  final ll = m.callMethod<JSObject>('getCenter'.toJS);
  return (
    lat: ll.getProperty<JSNumber>('lat'.toJS).toDartDouble,
    lng: ll.getProperty<JSNumber>('lng'.toJS).toDartDouble,
  );
}

void invalidateMapSize(String elementId) {
  _map(elementId)?.callMethod<JSAny?>('resize'.toJS);
}

void destroyMap(String elementId) {
  final m = _map(elementId);
  if (m == null) return;

  // Clean up any route if present
  final routeKey = '__lroute_$elementId'.toJS;
  final route = window.getProperty<JSObject?>(routeKey);
  if (route != null) {
    try {
      final sourceId = route.getProperty<JSString>('sourceId'.toJS);
      final layerId = route.getProperty<JSString>('layerId'.toJS);
      if (m.callMethod<JSBoolean>('getLayer'.toJS, layerId).toDart) {
        m.callMethod<JSAny?>('removeLayer'.toJS, layerId);
      }
      if (m.callMethod<JSBoolean>('getSource'.toJS, sourceId).toDart) {
        m.callMethod<JSAny?>('removeSource'.toJS, sourceId);
      }
    } catch (_) {}
    window.setProperty(routeKey, null);
  }

  m.callMethod<JSAny?>('remove'.toJS);
  window.setProperty('__lmap_$elementId'.toJS, null);
}

void clearRoute(String elementId) {
  final m = _map(elementId);
  if (m == null) return;

  final routeKey = '__lroute_$elementId'.toJS;
  final route = window.getProperty<JSObject?>(routeKey);
  if (route != null) {
    try {
      final sourceId = route.getProperty<JSString>('sourceId'.toJS);
      final layerId = route.getProperty<JSString>('layerId'.toJS);
      if (m.callMethod<JSBoolean>('getLayer'.toJS, layerId).toDart) {
        m.callMethod<JSAny?>('removeLayer'.toJS, layerId);
      }
      if (m.callMethod<JSBoolean>('getSource'.toJS, sourceId).toDart) {
        m.callMethod<JSAny?>('removeSource'.toJS, sourceId);
      }
    } catch (_) {}
    window.setProperty(routeKey, null);
  }
}

// ── Reverse Geocoding (Nominatim) ─────────────────────────────────────────────

Future<String> reverseGeocode(double lat, double lng) async {
  try {
    final url = 'https://nominatim.openstreetmap.org/reverse?format=json&lat=$lat&lon=$lng&addressdetails=1';
    final resp = await window.fetch(url.toJS).toDart;
    final jsonText = await resp.text().toDart;
    final decoded = jsonDecode(jsonText.toDart);
    if (decoded is Map) {
      final addr = decoded['address'];
      if (addr is Map) {
        final road = addr['road'] ?? addr['pedestrian'] ?? addr['street'] ?? addr['subdivision'];
        final brgy = addr['village'] ?? addr['suburb'] ?? addr['neighbourhood'] ?? addr['quarter'] ?? addr['residential'] ?? addr['city_district'];
        final city = addr['city'] ?? addr['municipality'] ?? addr['town'] ?? addr['county'];
        final province = addr['state'] ?? addr['province'];
        final parts = [
          if (road != null && road.toString().isNotEmpty) road,
          if (brgy != null && brgy.toString().isNotEmpty) (brgy.toString().toLowerCase().startsWith('barangay') || brgy.toString().toLowerCase().startsWith('brgy') ? brgy : 'Brgy. $brgy'),
          if (city != null && city.toString().isNotEmpty) city,
          if (province != null && province.toString().isNotEmpty && province != city) province,
        ];
        if (parts.isNotEmpty) {
          return parts.join(', ');
        }
      }
      return (decoded['display_name'] as String?) ?? '$lat, $lng';
    }
    return '$lat, $lng';
  } catch (_) {
    return '$lat, $lng';
  }
}

Future<MapAreaBounds?> boundsForPlace(String query) async {
  try {
    final url =
        'https://nominatim.openstreetmap.org/search?format=json&q=${Uri.encodeComponent(query)}&limit=1&countrycodes=ph&addressdetails=0';
    final resp = await window.fetch(url.toJS).toDart;
    final decoded = jsonDecode((await resp.text().toDart).toDart);
    if (decoded is! List || decoded.isEmpty || decoded.first is! Map) return null;
    final box = (decoded.first as Map)['boundingbox'];
    if (box is! List || box.length < 4) return null;
    final south = double.tryParse('${box[0]}');
    final north = double.tryParse('${box[1]}');
    final west = double.tryParse('${box[2]}');
    final east = double.tryParse('${box[3]}');
    if (south == null || north == null || west == null || east == null) return null;
    if (south > north || west > east) return null;
    return MapAreaBounds(south: south, north: north, west: west, east: east);
  } catch (_) {
    return null;
  }
}

void limitMapToBounds(String elementId, MapAreaBounds box) {
  final m = _map(elementId);
  if (m == null) return;
  final bounds = window.callMethod<JSObject>('_createLngLatBounds'.toJS);
  bounds.callMethod<JSAny?>('extend'.toJS, [box.west.toJS, box.south.toJS].toJS);
  bounds.callMethod<JSAny?>('extend'.toJS, [box.east.toJS, box.north.toJS].toJS);
  m.callMethod<JSAny?>('setMaxBounds'.toJS, bounds);
  final fitOpts = JSObject();
  fitOpts.setProperty('padding'.toJS, 32.toJS);
  m.callMethod<JSAny?>('fitBounds'.toJS, bounds, fitOpts);
}

void clearMapBounds(String elementId) {
  final m = _map(elementId);
  if (m == null) return;
  try {
    m.callMethod<JSAny?>('setMaxBounds'.toJS, null);
  } catch (_) {}
}

Future<List<Map<String, dynamic>>> searchAddress(String query, {MapAreaBounds? within}) async {
  try {
    final box = within == null
        ? ''
        : '&viewbox=${within.west},${within.north},${within.east},${within.south}&bounded=1';
    final url =
        'https://nominatim.openstreetmap.org/search?format=json&q=${Uri.encodeComponent(query)}&limit=7&addressdetails=1&countrycodes=ph$box';
    final resp = await window.fetch(url.toJS).toDart;
    final jsonText = await resp.text().toDart;
    final text = jsonText.toDart;
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return decoded.map((item) {
        final m = Map<String, dynamic>.from(item as Map);
        final addr = m['address'];
        if (addr is Map) {
          final road = addr['road'] ?? addr['pedestrian'] ?? addr['street'] ?? addr['subdivision'];
          final brgy = addr['village'] ?? addr['suburb'] ?? addr['neighbourhood'] ?? addr['quarter'] ?? addr['residential'] ?? addr['city_district'];
          final city = addr['city'] ?? addr['municipality'] ?? addr['town'] ?? addr['county'];
          final parts = [
            if (road != null && road.toString().isNotEmpty) road,
            if (brgy != null && brgy.toString().isNotEmpty) (brgy.toString().toLowerCase().startsWith('barangay') || brgy.toString().toLowerCase().startsWith('brgy') ? brgy : 'Brgy. $brgy'),
            if (city != null && city.toString().isNotEmpty) city,
          ];
          if (parts.isNotEmpty) {
            m['formatted_name'] = parts.join(', ');
          }
        }
        return m;
      }).where((item) {
        if (within == null) return true;
        final lat = double.tryParse('${item['lat']}');
        final lng = double.tryParse('${item['lon']}');
        if (lat == null || lng == null) return false;
        return within.contains(lat, lng);
      }).toList();
    }
    return [];
  } catch (e) {
    print('ERROR searching address: $e');
    return [];
  }
}

// ── OSM Navigation ────────────────────────────────────────────────────────────

void openOSMNavigation(double destLat, double destLng) {
  window.open(
    'https://www.openstreetmap.org/directions?engine=fossgis_osrm_car&route=;$destLat,$destLng',
    '_blank',
  );
}


void setupMapInteractionListener(
  String elementId,
  void Function() onInteractionStart,
  void Function() onInteractionEnd,
) {
  final m = _map(elementId);
  if (m == null) return;

  m.callMethod<JSAny?>(
    'on'.toJS,
    'dragstart'.toJS,
    (() {
      onInteractionStart();
    }).toJS,
  );
  m.callMethod<JSAny?>(
    'on'.toJS,
    'zoomstart'.toJS,
    (() {
      onInteractionStart();
    }).toJS,
  );
  m.callMethod<JSAny?>(
    'on'.toJS,
    'dragend'.toJS,
    (() {
      onInteractionEnd();
    }).toJS,
  );
  m.callMethod<JSAny?>(
    'on'.toJS,
    'zoomend'.toJS,
    (() {
      onInteractionEnd();
    }).toJS,
  );
}

void setMapTheme(String elementId, {required bool isDark}) {
  final fn = window.getProperty<JSFunction?>('_setMapTheme'.toJS);
  if (fn != null) {
    fn.callAsFunction(null, elementId.toJS, isDark.toJS);
  }
}

void updateAllMapsTheme({required bool isDark}) {
  final fn = window.getProperty<JSFunction?>('_setAllMapsTheme'.toJS);
  if (fn != null) {
    fn.callAsFunction(null, isDark.toJS);
  }
}


/// Rectangle from the map search provider. Nominatim's `boundingbox` is south, north, west, east.
class MapAreaBounds {
  final double south;
  final double north;
  final double west;
  final double east;

  const MapAreaBounds({required this.south, required this.north, required this.west, required this.east});

  bool contains(double lat, double lng) {
    return lat >= south && lat <= north && lng >= west && lng <= east;
  }
}

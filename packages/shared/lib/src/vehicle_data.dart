import 'enums.dart';

class VehicleSpecDatabase {
  static const Map<VehicleType, Map<String, List<String>>>
  modelsByTypeAndBrand = {
    VehicleType.car: {
      'Toyota': ['Vios', 'Wigo', 'Corolla Altis', 'Camry', 'Yaris', 'Prius'],
      'Honda': ['Civic', 'City', 'Brio', 'Accord'],
      'Mitsubishi': ['Mirage G4', 'Mirage Hatchback'],
      'Nissan': ['Almera', 'Sylphy'],
      'Hyundai': ['Accent', 'Elantra', 'Ioniq 5'],
      'Suzuki': ['Dzire', 'Swift', 'Celerio'],
      'Mazda': ['Mazda 3', 'Mazda 2', 'Mazda 6'],
      'Kia': ['Soluto', 'Rio'],
    },
    VehicleType.suv: {
      'Toyota': [
        'Fortuner',
        'Land Cruiser',
        'RAV4',
        'Rush',
        'Corolla Cross',
        'Raize',
        'Prado',
      ],
      'Honda': ['CR-V', 'HR-V', 'BR-V'],
      'Mitsubishi': ['Montero Sport', 'Outlander', 'Pajero'],
      'Ford': ['Everest', 'Territory', 'Explorer'],
      'Nissan': ['Terra', 'Patrol', 'X-Trail'],
      'Hyundai': ['Tucson', 'Santa Fe', 'Creta', 'Palisade'],
      'Isuzu': ['mu-X'],
      'Chevrolet': ['Trailblazer', 'Suburban'],
    },
    VehicleType.van: {
      'Toyota': ['Hiace', 'Alphard', 'Avanza', 'Veloz', 'Innova'],
      'Nissan': ['NV350 Urvan'],
      'Hyundai': ['Starex', 'Staria'],
      'Mitsubishi': ['L300', 'Adventure'],
      'Kia': ['Carnival'],
      'Foton': ['Transvan'],
      'Honda': ['Odyssey'],
    },
    VehicleType.truck: {
      'Toyota': ['Hilux'],
      'Mitsubishi': ['Triton', 'Strada'],
      'Ford': ['Ranger', 'Ranger Raptor', 'F-150'],
      'Nissan': ['Navara'],
      'Isuzu': ['D-Max'],
      'Chevrolet': ['Colorado'],
      'Mazda': ['BT-50'],
    },
    VehicleType.motorcycle: {
      'Honda': [
        'Click 125i',
        'Beat',
        'ADV 160',
        'PCX 160',
        'CBR150R',
        'Wave 110',
        'TMX 125',
      ],
      'Yamaha': [
        'NMAX',
        'Aerox',
        'Mio Sporty',
        'Sniper 155',
        'XMAX',
        'Fazzio',
        'Gravis',
      ],
      'Suzuki': ['Raider R150', 'Burgman Street', 'Smash', 'Gixxer', 'Address'],
      'Kawasaki': ['Ninja 400', 'Barako II', 'W175', 'Rouser NS200'],
      'Vespa': ['Primavera', 'GTS 300', 'Sprint 150', 'S 125'],
      'Kymco': ['Like 150i', 'KRV 180', 'Super 8'],
    },
    // Brands commonly sold or available in the Philippines. Body style stays on this type.
    VehicleType.electric: {
      'BYD': ['Atto 3', 'Dolphin', 'Seal', 'Sealion 6', 'Sealion 7', 'Seagull', 'Han', 'Tang'],
      'Tesla': ['Model 3', 'Model Y', 'Model S', 'Model X'],
      'MG': ['MG4', 'ZS EV', 'Marvel R', 'Cyberster'],
      'Nissan': ['Leaf', 'Ariya'],
      'Hyundai': ['Ioniq 5', 'Ioniq 6', 'Kona Electric'],
      'Kia': ['EV5', 'EV6', 'EV9', 'Niro EV'],
      'BMW': ['iX1', 'iX3', 'i4', 'iX', 'i5'],
      'Mercedes-Benz': ['EQA', 'EQB', 'EQE', 'EQS'],
      'Volvo': ['EX30', 'EX40', 'EC40', 'EX90'],
      'Porsche': ['Taycan', 'Macan Electric'],
      'VinFast': ['VF 3', 'VF 5', 'VF 6', 'VF 7', 'VF 8'],
      'GAC Aion': ['Aion Y', 'Aion ES', 'Aion S', 'Hyptec HT'],
      'Geely': ['Geometry C', 'EX2', 'EX5'],
      'Chery': ['eQ7'],
      'Omoda': ['E5'],
      'Jaecoo': ['J7', 'EJ6'],
      'Zeekr': ['X', '001', '7X'],
      'Wuling': ['Air EV', 'Bingo', 'Mini EV'],
      'Ora': ['Good Cat', '03'],
      'Changan': ['Lumin', 'Deepal S07', 'Nevo A05'],
      'Xpeng': ['G6', 'G9', 'P7'],
    },
  };

  static List<int> getYearsForModel(String model) {
    // Generate years from 2015 to 2026 as standard for all listed models
    return List<int>.generate(12, (index) => 2026 - index);
  }
}

/// One line a renter sees for an electric listing.
class EvSpecLine {
  final String label;
  final String value;
  const EvSpecLine(this.label, this.value);
}

/// EV specs stored on the listing as a single `evSpecs` map.
///
/// Shown when the vehicle type is Electric, or when fuel type is Electric.
/// Hybrid keeps the fuel field and does not require this map.
class EvSpecs {
  static const connectors = [
    'Type 2',
    'CCS2',
    'Type 2 + CCS2',
    'GB/T',
    'CHAdeMO',
    'Type 2 + CHAdeMO',
  ];
  static const drivetrains = ['FWD', 'RWD', 'AWD'];

  static const double maxBatteryKwh = 500;
  static const double maxRangeKm = 2000;
  static const double maxAcKw = 100;
  static const double maxDcKw = 1000;
  static const double maxMotorKw = 2000;

  static bool needsSpecs(VehicleType type, String? fuelType) {
    return type == VehicleType.electric || (fuelType ?? '').trim().toLowerCase() == 'electric';
  }

  static String fieldText(dynamic specs, String key) {
    if (specs is! Map) return '';
    final v = specs[key];
    if (v == null) return '';
    if (v is num) return _fmt(v);
    return v.toString();
  }

  /// Null when this listing is not an EV. Battery, range, and connector are required.
  /// Max AC, max DC, motor power, and drivetrain are optional.
  static String? validate({
    required bool required,
    required String batteryKwh,
    required String rangeKm,
    required String connector,
    required String maxAcKw,
    required String maxDcKw,
    required String motorPowerKw,
    required String drivetrain,
  }) {
    if (!required) return null;
    final battery = batteryKwh.trim();
    final range = rangeKm.trim();
    final port = connector.trim();
    final ac = maxAcKw.trim();
    final dc = maxDcKw.trim();
    final motor = motorPowerKw.trim();
    final drive = drivetrain.trim();
    if (battery.isEmpty || range.isEmpty || port.isEmpty) {
      return 'Electric listings need battery capacity (kWh), range per full charge (km), and a charging port.';
    }
    final batteryErr = _numError('Battery capacity', battery, EvSpecs.maxBatteryKwh, greaterThanZero: true);
    if (batteryErr != null) return batteryErr;
    final rangeErr = _numError('Range per full charge', range, EvSpecs.maxRangeKm, greaterThanZero: true);
    if (rangeErr != null) return rangeErr;
    if (port.length > 40) return 'Choose a charging port.';
    final acErr = _numError('Max AC charging', ac, EvSpecs.maxAcKw, greaterThanZero: false);
    if (acErr != null) return acErr;
    final dcErr = _numError('Max DC fast charging', dc, EvSpecs.maxDcKw, greaterThanZero: false);
    if (dcErr != null) return dcErr;
    final motorErr = _numError('Motor power', motor, EvSpecs.maxMotorKw, greaterThanZero: false);
    if (motorErr != null) return motorErr;
    if (drive.length > 20) return 'Choose a drivetrain.';
    return null;
  }

  static Map<String, dynamic>? toMap({
    required bool required,
    required String batteryKwh,
    required String rangeKm,
    required String connector,
    required String maxAcKw,
    required String maxDcKw,
    required String motorPowerKw,
    required String drivetrain,
  }) {
    if (!required) return null;
    if (validate(
          required: required,
          batteryKwh: batteryKwh,
          rangeKm: rangeKm,
          connector: connector,
          maxAcKw: maxAcKw,
          maxDcKw: maxDcKw,
          motorPowerKw: motorPowerKw,
          drivetrain: drivetrain,
        ) !=
        null) {
      return null;
    }
    if (batteryKwh.trim().isEmpty) return null;
    final map = <String, dynamic>{
      'batteryKwh': _store(batteryKwh),
      'rangeKm': _store(rangeKm),
      'connector': connector.trim(),
    };
    if (maxAcKw.trim().isNotEmpty) map['maxAcKw'] = _store(maxAcKw);
    if (maxDcKw.trim().isNotEmpty) map['maxDcKw'] = _store(maxDcKw);
    if (motorPowerKw.trim().isNotEmpty) map['motorPowerKw'] = _store(motorPowerKw);
    if (drivetrain.trim().isNotEmpty) map['drivetrain'] = drivetrain.trim();
    return map;
  }

  static List<EvSpecLine> linesFrom(dynamic raw) {
    if (raw is! Map) return const [];
    final lines = <EvSpecLine>[];
    void numLine(String key, String label, String unit) {
      final n = _readNum(raw[key]);
      if (n == null || n < 0) return;
      lines.add(EvSpecLine(label, '${_fmt(n)} $unit'));
    }

    numLine('batteryKwh', 'Battery', 'kWh');
    numLine('rangeKm', 'Range', 'km');
    final connector = raw['connector']?.toString().trim() ?? '';
    if (connector.isNotEmpty) lines.add(EvSpecLine('Charging port', connector));
    numLine('maxAcKw', 'Max AC charging', 'kW');
    numLine('maxDcKw', 'Max DC fast charging', 'kW');
    numLine('motorPowerKw', 'Motor power', 'kW');
    final drive = raw['drivetrain']?.toString().trim() ?? '';
    if (drive.isNotEmpty) lines.add(EvSpecLine('Drivetrain', drive));
    return lines;
  }

  static String? _numError(String label, String raw, double max, {required bool greaterThanZero}) {
    if (raw.isEmpty) return null;
    final n = double.tryParse(raw);
    if (n == null || n.isNaN || n.isInfinite || n < 0 || n > max) {
      return '$label must be a number from 0 to ${_fmt(max)}.';
    }
    if (greaterThanZero && n <= 0) return '$label must be greater than 0.';
    return null;
  }

  static num _store(String raw) {
    final n = double.parse(raw.trim());
    if (n == n.roundToDouble()) return n.toInt();
    return n;
  }

  static num? _readNum(dynamic v) {
    if (v is num) return v;
    if (v is String) return num.tryParse(v.trim());
    return null;
  }

  static String _fmt(num n) {
    if (n == n.roundToDouble()) return n.toInt().toString();
    return n.toString();
  }
}

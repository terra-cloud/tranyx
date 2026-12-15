import 'package:test/test.dart';
import 'package:shared/shared.dart';

void main() {
  group('EvSpecs', () {
    test('Electric type lists the common Philippine EV brands', () {
      final brands = VehicleSpecDatabase.modelsByTypeAndBrand[VehicleType.electric]!;
      expect(brands['BYD'], contains('Seal'));
      expect(brands['Tesla'], contains('Model Y'));
      expect(brands['Nissan'], contains('Leaf'));
      expect(brands.keys, containsAll(['MG', 'Hyundai', 'VinFast', 'GAC Aion', 'Omoda', 'Ora', 'Xpeng']));
    });

    test('battery, range, and connector are required for an electric listing', () {
      expect(
        EvSpecs.validate(
          required: true,
          batteryKwh: '',
          rangeKm: '420',
          connector: 'CCS2',
          maxAcKw: '',
          maxDcKw: '',
          motorPowerKw: '',
          drivetrain: '',
        ),
        isNotNull,
      );
      final map = EvSpecs.toMap(
        required: true,
        batteryKwh: '60.5',
        rangeKm: '420',
        connector: 'CCS2',
        maxAcKw: '',
        maxDcKw: '150',
        motorPowerKw: '',
        drivetrain: 'RWD',
      );
      expect(map, {
        'batteryKwh': 60.5,
        'rangeKm': 420,
        'connector': 'CCS2',
        'maxDcKw': 150,
        'drivetrain': 'RWD',
      });
      expect(EvSpecs.linesFrom(map).map((l) => '${l.label}=${l.value}'), [
        'Battery=60.5 kWh',
        'Range=420 km',
        'Charging port=CCS2',
        'Max DC fast charging=150 kW',
        'Drivetrain=RWD',
      ]);
    });

    test('a gasoline listing stores no evSpecs, and a negative number is rejected', () {
      expect(EvSpecs.needsSpecs(VehicleType.car, 'Gasoline'), isFalse);
      expect(EvSpecs.needsSpecs(VehicleType.car, 'Electric'), isTrue);
      expect(EvSpecs.needsSpecs(VehicleType.electric, 'Electric'), isTrue);
      expect(
        EvSpecs.toMap(
          required: false,
          batteryKwh: '',
          rangeKm: '',
          connector: '',
          maxAcKw: '',
          maxDcKw: '',
          motorPowerKw: '',
          drivetrain: '',
        ),
        isNull,
      );
      expect(
        EvSpecs.validate(
          required: true,
          batteryKwh: '-1',
          rangeKm: '420',
          connector: 'CCS2',
          maxAcKw: '',
          maxDcKw: '',
          motorPowerKw: '',
          drivetrain: '',
        ),
        isNotNull,
      );
    });

    test('VehicleRental round-trips evSpecs', () {
      final rental = VehicleRental(
        id: 'ev1',
        hostId: 'h',
        hostName: 'Host',
        brand: 'BYD',
        model: 'Seal',
        year: 2025,
        type: VehicleType.electric,
        plateNumber: 'EV 1234',
        vehicleValue: 1,
        ltoCrNumber: 'CR',
        ltoOrNumber: 'OR',
        insuranceProvider: 'N/A',
        insurancePolicyNumber: 'N/A',
        interiorPhotoUrl: '',
        frontPhotoUrl: '',
        backPhotoUrl: '',
        contractType: 'tranyx',
        contractTerms: '',
        price12h: 0,
        priceDaily: 2000,
        priceWeekly: 0,
        priceMonthly: 0,
        extensionRatePerHour: 0,
        latePenaltyRatePerHour: 0,
        status: 'Available',
        fuelType: 'Electric',
        evSpecs: {'batteryKwh': 82, 'rangeKm': 520, 'connector': 'GB/T'},
        pickupAddress: 'BGC',
        pickupLat: 0,
        pickupLng: 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );
      final restored = VehicleRental.fromMap(rental.toMap(), 'ev1');
      expect(restored.type, VehicleType.electric);
      expect(restored.evSpecs, {'batteryKwh': 82, 'rangeKm': 520, 'connector': 'GB/T'});
    });
  });
}

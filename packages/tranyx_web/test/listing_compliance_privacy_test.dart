import 'package:test/test.dart';
import 'package:tranyx_web/client/utils/listing_privacy.dart';

void main() {
  test('splitListingCompliance keeps vehicle secrets off the public map', () {
    final split = splitListingCompliance('rentals', {
      'brand': 'Toyota',
      'plateNumber': 'NAB 1234',
      'ltoCrNumber': 'CR-1',
      'ltoOrNumber': 'OR-1',
      'insurancePolicyNumber': 'POL-1',
      'driverLicenseNumber': 'N01-23-456789',
      'gpsTrackerId': 'GPS-99',
      'signatureHash': '0xabc',
      'insuranceProvider': 'Standard',
    });
    expect(split.publicFields['brand'], 'Toyota');
    expect(split.publicFields['insuranceProvider'], 'Standard');
    expect(split.publicFields.containsKey('plateNumber'), isFalse);
    expect(split.publicFields.containsKey('gpsTrackerId'), isFalse);
    expect(split.publicFields.containsKey('signatureHash'), isFalse);
    expect(split.privateFields['plateNumber'], 'NAB 1234');
    expect(split.privateFields['driverLicenseNumber'], 'N01-23-456789');
  });

  test('splitListingCompliance strips property signatureHash only', () {
    final split = splitListingCompliance('properties', {
      'title': 'Studio',
      'signatureHash': '0xprop',
    });
    expect(split.publicFields['title'], 'Studio');
    expect(split.publicFields.containsKey('signatureHash'), isFalse);
    expect(split.privateFields['signatureHash'], '0xprop');
  });
}

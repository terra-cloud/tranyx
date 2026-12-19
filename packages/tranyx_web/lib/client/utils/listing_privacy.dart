import 'package:shared/shared.dart';

/// Guest-visible listing summary. Exact address and coordinates are not on the public document.
const String kPublicAddressMask = 'Brgy. *****, ****';

const Set<String> kExactListingLocationKeys = {
  'address',
  'landmark',
  'location',
  'streetLine',
  'pickupAddress',
  'pickupLat',
  'pickupLng',
  'destinationAddress',
  'destinationLat',
  'destinationLng',
  'latitude',
  'longitude',
  'lat',
  'lng',
  'nyxianLat',
  'nyxianLng',
  'currentLocationLat',
  'currentLocationLng',
  'trackingLat',
  'trackingLng',
  'routeHistory',
};

class ListingLocationSplit {
  final Map<String, dynamic> publicFields;
  final Map<String, dynamic> privateFields;
  const ListingLocationSplit(this.publicFields, this.privateFields);
}

/// Owner/staff-only vehicle compliance and contract-signature fields.
const Set<String> kVehicleComplianceKeys = {
  'plateNumber',
  'ltoCrNumber',
  'ltoOrNumber',
  'insurancePolicyNumber',
  'driverLicenseNumber',
  'gpsTrackerId',
  'signatureHash',
};

const Set<String> kPropertyComplianceKeys = {
  'signatureHash',
};

Set<String> listingComplianceKeys(String collection) {
  if (collection == 'rentals') return kVehicleComplianceKeys;
  if (collection == 'properties') return kPropertyComplianceKeys;
  return const {};
}

ListingLocationSplit splitListingLocation(Map data) {
  final publicFields = Map<String, dynamic>.from(data);
  final privateFields = <String, dynamic>{};
  for (final key in kExactListingLocationKeys) {
    if (!publicFields.containsKey(key)) continue;
    final value = publicFields.remove(key);
    if (value != null) privateFields[key] = value;
  }
  const addressKeys = {'address', 'landmark', 'location', 'pickupAddress', 'destinationAddress'};
  if (privateFields.keys.any(addressKeys.contains)) {
    publicFields['addressPublic'] = kPublicAddressMask;
  }
  final areaKey = listingAreaKey(data);
  if (areaKey.isNotEmpty) {
    publicFields['areaKey'] = areaKey;
    publicFields['cityCode'] = areaKey;
    final provinceCode = psgcProvinceCodeForCity(areaKey);
    if (provinceCode.isNotEmpty) publicFields['provinceCode'] = provinceCode;
  }
  return ListingLocationSplit(publicFields, privateFields);
}

/// Pulls compliance / signature fields off a public listing write.
ListingLocationSplit splitListingCompliance(String collection, Map data) {
  final publicFields = Map<String, dynamic>.from(data);
  final privateFields = <String, dynamic>{};
  for (final key in listingComplianceKeys(collection)) {
    if (!publicFields.containsKey(key)) continue;
    final value = publicFields.remove(key);
    if (value != null) privateFields[key] = value;
  }
  return ListingLocationSplit(publicFields, privateFields);
}

bool viewerIsSignedIn(String? uid) => uid != null && uid.isNotEmpty;

/// Guests always see the masked barangay summary. Signed-in viewers see the exact address.
String listingAddressForViewer(Map doc, {required bool signedIn}) {
  if (!signedIn) return kPublicAddressMask;
  for (final key in ['address', 'pickupAddress', 'location']) {
    final value = doc[key];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return doc['addressPublic'] as String? ?? kPublicAddressMask;
}

bool listingMapAllowed({required bool signedIn}) => signedIn;

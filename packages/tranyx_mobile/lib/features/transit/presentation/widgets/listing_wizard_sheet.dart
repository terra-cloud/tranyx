import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared/shared.dart';
import 'package:tranyx_mobile/core/theme/app_colors.dart';
import 'package:tranyx_mobile/core/theme/ui_helpers.dart';
import 'package:tranyx_mobile/core/providers/theme_provider.dart';
import 'package:tranyx_mobile/features/auth/providers/auth_provider.dart';
import 'package:tranyx_mobile/features/transit/providers/transit_repository.dart';
import 'package:tranyx_mobile/features/profile/presentation/widgets/history_pane.dart' as hp;

class ListingWizardSheet extends ConsumerStatefulWidget {
  final bool isProperty;
  final Map<String, dynamic>? initialItem;

  const ListingWizardSheet({
    super.key,
    required this.isProperty,
    this.initialItem,
  });

  @override
  ConsumerState<ListingWizardSheet> createState() => _ListingWizardSheetState();
}

class _ListingWizardSheetState extends ConsumerState<ListingWizardSheet> {
  int _step = 1;
  int? _lastScrolledStep;
  ScrollController? _activeScrollController;
  bool _isProcessing = false;
  String? _error;

  bool get _isEditMode => widget.initialItem != null;

  // STEP 1 FIELDS (Specs)
  // Vehicle
  VehicleType _selectedVehicleType = VehicleType.car;
  String _fuelType = 'Gasoline';
  String _transmission = 'Automatic';
  final _batteryKwhController = TextEditingController();
  final _rangeKmController = TextEditingController();
  String _connector = '';
  final _maxAcKwController = TextEditingController();
  final _maxDcKwController = TextEditingController();
  final _motorPowerKwController = TextEditingController();
  String _drivetrain = '';
  final _brandController = TextEditingController();
  final _modelController = TextEditingController();
  final _yearController = TextEditingController();
  final _plateController = TextEditingController();
  final _gpsTrackerController = TextEditingController();

  // LTO Registration & Comprehensive Insurance Compliance
  final _ltoCrController = TextEditingController();
  final _ltoOrController = TextEditingController();
  final _insuranceProviderController = TextEditingController(text: 'N/A');
  final _insurancePolicyController = TextEditingController();
  final _vehicleValueController = TextEditingController();

  // Property
  PropertyCategory _selectedPropertyCategory = PropertyCategory.residential;
  PropertyType _selectedPropertyType = PropertyType.house;
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final List<String> _selectedAmenities = [];
  final List<String> _amenitiesList = [
    'WiFi',
    'Aircon',
    'Parking',
    'Furnished',
    'Gym',
    'Swimming Pool',
  ];

  // STEP 2 FIELDS (Pricing & Location)
  final _priceDailyController = TextEditingController();
  final _price12hController = TextEditingController();
  final _priceWeeklyController = TextEditingController();
  final _priceMonthlyController = TextEditingController();
  final _carWashFeeController = TextEditingController();
  final _deliveryFeeController = TextEditingController();
  final _extensionPenaltyController = TextEditingController();
  final _addressController = TextEditingController();

  // Vehicle Driver services
  bool _offersDriver = false;
  final _driverDailyPriceController = TextEditingController();
  final _driverNoteController = TextEditingController();
  final _driverLicenseController = TextEditingController();

  // Property Escrows
  final _securityDepositController = TextEditingController();
  final _advancePaymentController = TextEditingController();

  // STEP 3 FIELDS (Photos & Contract)
  final _photoUrl1Controller = TextEditingController(); // Interior
  final _photoUrl2Controller = TextEditingController(); // Front / Exterior
  final _photoUrl3Controller = TextEditingController(); // Back (vehicle only)

  String _contractType = 'Tranyx Standard';
  final _customTermsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initialItem != null) {
      final item = widget.initialItem!;
      if (widget.isProperty) {
        _titleController.text = item['title'] as String? ?? '';
        _descriptionController.text = item['description'] as String? ?? '';
        final catStr = item['category'] as String? ?? 'residential';
        _selectedPropertyCategory = PropertyCategory.values.firstWhere(
          (c) => c.name == catStr,
          orElse: () => PropertyCategory.residential,
        );
        final typeStr = item['type'] as String? ?? 'house';
        _selectedPropertyType = PropertyType.values.firstWhere(
          (t) => t.name == typeStr,
          orElse: () => PropertyType.house,
        );
        final rawAmenities = item['amenities'] as List? ?? [];
        _selectedAmenities.addAll(rawAmenities.map((e) => e.toString()));

        final monthly = (item['priceMonthly'] as num?)?.toDouble() ?? 0.0;
        final weekly = (item['priceWeekly'] as num?)?.toDouble() ?? 0.0;
        final daily = (item['priceDaily'] as num?)?.toDouble() ?? 0.0;
        _priceMonthlyController.text = monthly > 0 ? monthly.toStringAsFixed(0) : '';
        _priceWeeklyController.text = weekly > 0 ? weekly.toStringAsFixed(0) : '';
        _priceDailyController.text = daily > 0 ? daily.toStringAsFixed(0) : '';

        final secDeposit = (item['securityDepositAmount'] as num?)?.toDouble() ?? 0.0;
        _securityDepositController.text = secDeposit.toStringAsFixed(0);

        final advAmount = (item['advanceAmount'] as num?)?.toDouble() ?? 0.0;
        _advancePaymentController.text = advAmount.toStringAsFixed(0);

        _addressController.text = item['address'] as String? ?? '';

        final photos = (item['photoUrls'] as List?)?.map((e) => e.toString()).toList() ?? [];
        if (photos.isNotEmpty) _photoUrl1Controller.text = photos[0];
        if (photos.length > 1) _photoUrl2Controller.text = photos[1];

        _contractType = item['contractType'] as String? ?? 'Tranyx Standard';
        _customTermsController.text = item['contractTerms'] as String? ?? '';
      } else {
        final typeStr = (item['type'] ?? item['vehicleType'] ?? 'car').toString();
        _selectedVehicleType = VehicleType.values.firstWhere(
          (t) => t.name == typeStr,
          orElse: () => VehicleType.car,
        );
        _fuelType = (item['fuelType'] as String?)?.isNotEmpty == true
            ? item['fuelType'] as String
            : 'Gasoline';
        if (_selectedVehicleType == VehicleType.electric) _fuelType = 'Electric';
        final specs = item['evSpecs'];
        _batteryKwhController.text = EvSpecs.fieldText(specs, 'batteryKwh');
        _rangeKmController.text = EvSpecs.fieldText(specs, 'rangeKm');
        _connector = EvSpecs.fieldText(specs, 'connector');
        _maxAcKwController.text = EvSpecs.fieldText(specs, 'maxAcKw');
        _maxDcKwController.text = EvSpecs.fieldText(specs, 'maxDcKw');
        _motorPowerKwController.text = EvSpecs.fieldText(specs, 'motorPowerKw');
        _drivetrain = EvSpecs.fieldText(specs, 'drivetrain');
        _transmission = (item['transmission'] as String?)?.isNotEmpty == true
            ? item['transmission'] as String
            : 'Automatic';
        _brandController.text = item['brand'] as String? ?? '';
        _modelController.text = (item['model'] ?? item['vehicleModel'] ?? '').toString();
        final yr = (item['year'] as num?)?.toInt();
        _yearController.text = yr != null && yr > 0 ? yr.toString() : '';
        _plateController.text = item['plateNumber'] as String? ?? '';
        _gpsTrackerController.text = item['gpsTrackerId'] as String? ?? '';

        _ltoCrController.text = item['ltoCrNumber'] as String? ?? '';
        _ltoOrController.text = item['ltoOrNumber'] as String? ?? '';
        _insuranceProviderController.text =
            (item['insuranceProvider'] as String?)?.isNotEmpty == true
                ? item['insuranceProvider'] as String
                : 'N/A';
        _insurancePolicyController.text = item['insurancePolicyNumber'] as String? ?? '';
        final val = (item['vehicleValue'] as num?)?.toDouble() ?? 0.0;
        _vehicleValueController.text = val > 0 ? val.toStringAsFixed(0) : '';

        final daily = (item['priceDaily'] as num?)?.toDouble() ?? 0.0;
        final hourly12 = (item['price12h'] as num?)?.toDouble() ?? 0.0;
        final weekly = (item['priceWeekly'] as num?)?.toDouble() ?? 0.0;
        final monthly = (item['priceMonthly'] as num?)?.toDouble() ?? 0.0;
        final extPenalty = (item['extensionRatePerHour'] as num?)?.toDouble() ?? 0.0;

        _priceDailyController.text = daily > 0 ? daily.toStringAsFixed(0) : '';
        _price12hController.text = hourly12 > 0 ? hourly12.toStringAsFixed(0) : '';
        _priceWeeklyController.text = weekly > 0 ? weekly.toStringAsFixed(0) : '';
        _priceMonthlyController.text = monthly > 0 ? monthly.toStringAsFixed(0) : '';
        final wash = VehiclePricingRules.readAddonFee(item['carWashFee']);
        final deliveryFee = VehiclePricingRules.readAddonFee(item['deliveryFee']);
        _carWashFeeController.text = wash > 0 ? wash.toStringAsFixed(0) : '';
        _deliveryFeeController.text = deliveryFee > 0 ? deliveryFee.toStringAsFixed(0) : '';
        _extensionPenaltyController.text =
            extPenalty > 0 ? extPenalty.toStringAsFixed(0) : '';
        _addressController.text =
            (item['pickupAddress'] ?? item['location'] ?? '').toString();

        _offersDriver = item['offersDriver'] == true;
        final drvPrice = (item['driverDailyPrice'] as num?)?.toDouble() ?? 0.0;
        _driverDailyPriceController.text =
            drvPrice > 0 ? drvPrice.toStringAsFixed(0) : '';
        _driverNoteController.text = item['driverNote'] as String? ?? '';
        _driverLicenseController.text = item['driverLicenseNumber'] as String? ?? '';

        _photoUrl1Controller.text =
            (item['interiorPhotoUrl'] ?? item['photoUrl'] ?? '').toString();
        _photoUrl2Controller.text =
            (item['frontPhotoUrl'] ?? item['photoUrl'] ?? '').toString();
        _photoUrl3Controller.text =
            (item['backPhotoUrl'] ?? item['photoUrl'] ?? '').toString();

        final cType = (item['contractType'] as String?) ?? 'Tranyx Standard';
        _contractType = cType == 'custom' || cType == 'Custom Contract'
            ? 'Custom Contract'
            : 'Tranyx Standard';
        _customTermsController.text =
            (item['contractTerms'] ?? item['legalTerms'] ?? '').toString();
      }
    } else {
      if (widget.isProperty) {
        _photoUrl1Controller.text =
            'https://images.unsplash.com/photo-1522708323590-d24dbb6b0267?auto=format&fit=crop&w=600&q=80';
        _photoUrl2Controller.text =
            'https://images.unsplash.com/photo-1564013799919-ab600027ffc6?auto=format&fit=crop&w=600&q=80';
      } else {
        _photoUrl1Controller.text =
            'https://images.unsplash.com/photo-1542282088-fe8426682b8f?auto=format&fit=crop&w=600&q=80';
        _photoUrl2Controller.text =
            'https://images.unsplash.com/photo-1503376780353-7e6692767b70?auto=format&fit=crop&w=600&q=80';
        _photoUrl3Controller.text =
            'https://images.unsplash.com/photo-1549399542-7e3f8b79c341?auto=format&fit=crop&w=600&q=80';
      }
      _addressController.text = '1280 Silicon Ave, BGC, Metro Manila';
    }
  }

  @override
  void dispose() {
    _batteryKwhController.dispose();
    _rangeKmController.dispose();
    _maxAcKwController.dispose();
    _maxDcKwController.dispose();
    _motorPowerKwController.dispose();
    _brandController.dispose();
    _modelController.dispose();
    _yearController.dispose();
    _plateController.dispose();
    _gpsTrackerController.dispose();
    _ltoCrController.dispose();
    _ltoOrController.dispose();
    _insuranceProviderController.dispose();
    _insurancePolicyController.dispose();
    _vehicleValueController.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _priceDailyController.dispose();
    _price12hController.dispose();
    _priceWeeklyController.dispose();
    _priceMonthlyController.dispose();
    _carWashFeeController.dispose();
    _deliveryFeeController.dispose();
    _extensionPenaltyController.dispose();
    _addressController.dispose();
    _driverDailyPriceController.dispose();
    _driverNoteController.dispose();
    _driverLicenseController.dispose();
    _securityDepositController.dispose();
    _advancePaymentController.dispose();
    _photoUrl1Controller.dispose();
    _photoUrl2Controller.dispose();
    _photoUrl3Controller.dispose();
    _customTermsController.dispose();
    super.dispose();
  }

  double get _listingFee => 0.0; // Vehicle & Property listings are 100% FREE (0% upfront fee)

  void _scrollToTop(ScrollController scrollController, {bool immediate = false}) {
    void doScroll() {
      if (scrollController.hasClients) {
        if (immediate) {
          scrollController.jumpTo(0);
        } else {
          scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      }
    }

    doScroll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      doScroll();
      Future.delayed(const Duration(milliseconds: 50), doScroll);
      Future.delayed(const Duration(milliseconds: 150), doScroll);
    });
  }

  /// Validates a Philippine LTO plate number (standard or MV File format).
  bool _isValidPhilippinePlate(String plate) {
    final cleaned = plate.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (cleaned.isEmpty) return false;
    // Standard LTO format: 1–5 letters + 1–5 digits (e.g. ABC-1234)
    if (RegExp(r'^[A-Z]{1,5}\d{1,5}$').hasMatch(cleaned)) return true;
    // MV File Number: 9–12 consecutive digits
    if (RegExp(r'^\d{9,12}$').hasMatch(cleaned)) return true;
    return false;
  }

  /// Auto-formats a plate number string as the user types.
  String _formatPlateNumber(String val) {
    final cleaned = val.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9\s-]'), '');
    final digitsOnly = cleaned.replaceAll(RegExp(r'\D'), '');
    final lettersDigitsOnly = cleaned.replaceAll(RegExp(r'[\s-]'), '');

    if (lettersDigitsOnly.isEmpty) return '';

    // MV File Number style (starts with digit)
    if (RegExp(r'^\d').hasMatch(lettersDigitsOnly)) {
      if (digitsOnly.length > 4) {
        return '${digitsOnly.substring(0, 4)}-${digitsOnly.substring(4, digitsOnly.length > 11 ? 11 : digitsOnly.length)}';
      }
      return digitsOnly;
    }

    // Standard plate format (starts with letters)
    final letterMatch = RegExp(r'^[A-Z]+').firstMatch(lettersDigitsOnly);
    if (letterMatch != null) {
      final letters = letterMatch.group(0)!;
      final truncLetters = letters.substring(0, letters.length > 5 ? 5 : letters.length);
      final digits = lettersDigitsOnly.substring(letters.length);
      final truncDigits = digits.substring(0, digits.length > 5 ? 5 : digits.length);
      return truncDigits.isNotEmpty ? '$truncLetters-$truncDigits' : truncLetters;
    }
    return cleaned;
  }

  String? _evSpecsError() {
    return EvSpecs.validate(
      required: EvSpecs.needsSpecs(_selectedVehicleType, _fuelType),
      batteryKwh: _batteryKwhController.text,
      rangeKm: _rangeKmController.text,
      connector: _connector,
      maxAcKw: _maxAcKwController.text,
      maxDcKw: _maxDcKwController.text,
      motorPowerKw: _motorPowerKwController.text,
      drivetrain: _drivetrain,
    );
  }

  Map<String, dynamic>? _evSpecsMap() {
    return EvSpecs.toMap(
      required: EvSpecs.needsSpecs(_selectedVehicleType, _fuelType),
      batteryKwh: _batteryKwhController.text,
      rangeKm: _rangeKmController.text,
      connector: _connector,
      maxAcKw: _maxAcKwController.text,
      maxDcKw: _maxDcKwController.text,
      motorPowerKw: _motorPowerKwController.text,
      drivetrain: _drivetrain,
    );
  }

  bool _validateStep1(ScrollController scrollController) {
    setState(() => _error = null);
    if (widget.isProperty) {
      final title = _titleController.text.trim();
      final desc = _descriptionController.text.trim();

      if (title.isEmpty) {
        setState(() => _error = 'Please enter a listing title.');
        return false;
      }
      if (desc.isEmpty) {
        setState(() => _error = 'Please enter a description.');
        return false;
      }
      if (checkProfanity(title) || checkProfanity(desc)) {
        setState(
          () => _error =
              'Title or description contains inappropriate language.',
        );
        return false;
      }
    } else {
      final brand = _brandController.text.trim();
      final model = _modelController.text.trim();
      final plate = _plateController.text.trim();

      if (brand.isEmpty || model.isEmpty || plate.isEmpty) {
        setState(() => _error = 'Please fill out all vehicle specifications.');
        return false;
      }

      if (!_isValidPhilippinePlate(plate)) {
        setState(
          () => _error =
              'Please enter a valid Philippine plate (e.g. ABC-1234, ABC 1234, or 1234-5678901).',
        );
        return false;
      }

      if (checkProfanity(brand) ||
          checkProfanity(model) ||
          checkProfanity(plate)) {
        setState(
          () => _error =
              'Specifications contain inappropriate language.',
        );
        return false;
      }
      final evError = _evSpecsError();
      if (evError != null) {
        setState(() => _error = evError);
        return false;
      }
    }
    return true;
  }

  bool _validateStep2(ScrollController scrollController) {
    setState(() => _error = null);
    if (widget.isProperty) {
      final monthly = double.tryParse(_priceMonthlyController.text.trim()) ?? 0.0;
      final weekly = double.tryParse(_priceWeeklyController.text.trim()) ?? 0.0;
      final daily = double.tryParse(_priceDailyController.text.trim()) ?? 0.0;

      final pricingResult = PropertyPricingRules.validate(
        priceDaily: daily,
        priceWeekly: weekly,
        priceMonthly: monthly,
      );
      if (!pricingResult.isValid) {
        setState(() => _error = pricingResult.errorMessage);
        return false;
      }
      if (_addressController.text.trim().isEmpty) {
        setState(() => _error = 'Please enter the property address.');
        return false;
      }
    } else {
      final daily = double.tryParse(_priceDailyController.text.trim());
      if (daily == null || daily <= 0) {
        setState(() => _error = 'Please enter a valid daily rate.');
        return false;
      }
      final hourly12 = double.tryParse(_price12hController.text.trim()) ?? 0.0;
      final weekly = double.tryParse(_priceWeeklyController.text.trim()) ?? 0.0;
      final monthly = double.tryParse(_priceMonthlyController.text.trim()) ?? 0.0;

      final pricingResult = VehiclePricingRules.validate(
        priceDaily: daily,
        price12h: hourly12,
        priceWeekly: weekly,
        priceMonthly: monthly,
      );
      if (!pricingResult.isValid) {
        setState(() => _error = pricingResult.errorMessage);
        return false;
      }
      final addonError = VehiclePricingRules.addonFeeError('Car Wash Fee', _carWashFeeController.text) ??
          VehiclePricingRules.addonFeeError('Delivery Fee', _deliveryFeeController.text);
      if (addonError != null) {
        setState(() => _error = addonError);
        return false;
      }

      if (_addressController.text.trim().isEmpty) {
        setState(() => _error = 'Please enter the vehicle pickup address.');
        return false;
      }
    }
    return true;
  }

  void _submitListing(ScrollController scrollController) async {
    final userProfile = ref.read(userProfileProvider).value;
    if (userProfile == null) return;

    setState(() {
      _isProcessing = true;
      _error = null;
    });

    if (_photoUrl1Controller.text.trim().isEmpty) {
      setState(() {
        _isProcessing = false;
        _error = 'Please provide the Interior photo URL.';
      });
      return;
    }
    if (_photoUrl2Controller.text.trim().isEmpty) {
      setState(() {
        _isProcessing = false;
        _error = 'Please provide the Front / Exterior photo URL.';
      });
      return;
    }
    if (!widget.isProperty && _photoUrl3Controller.text.trim().isEmpty) {
      setState(() {
        _isProcessing = false;
        _error = 'Please provide the Back photo URL.';
      });
      return;
    }

    if (_contractType == 'Custom Contract' && checkProfanity(_customTermsController.text.trim())) {
      setState(() {
        _isProcessing = false;
        _error = 'Your custom terms contain inappropriate language. Please review and try again.';
      });
      return;
    }

    final fee = _listingFee;

    if (!_isEditMode && fee > 0 && userProfile.tyxBalance < fee) {
      setState(() {
        _isProcessing = false;
        _error =
            'Insufficient balance for listing fee. Required: ${fee.toStringAsFixed(2)} TYXBIT, Available: ${userProfile.tyxBalance.toStringAsFixed(2)} TYXBIT';
      });
      return;
    }

    try {
      final repo = ref.read(transitRepositoryProvider);

      if (widget.isProperty) {
        final monthly =
            double.tryParse(_priceMonthlyController.text.trim()) ?? 0.0;
        final weekly =
            double.tryParse(_priceWeeklyController.text.trim()) ?? 0.0;
        final daily = double.tryParse(_priceDailyController.text.trim()) ?? 0.0;

        final pricingResult = PropertyPricingRules.validate(
          priceDaily: daily,
          priceWeekly: weekly,
          priceMonthly: monthly,
        );
        if (!pricingResult.isValid) {
          setState(() {
            _isProcessing = false;
            _error = pricingResult.errorMessage;
          });
          return;
        }

        final depositAmt =
            double.tryParse(_securityDepositController.text.trim()) ?? 0.0;
        final advanceAmt =
            double.tryParse(_advancePaymentController.text.trim()) ?? 0.0;
        final depositMonths = monthly > 0 ? (depositAmt / monthly).round() : 0;

        final property = PropertyRental(
          id: _isEditMode ? (widget.initialItem!['id'] as String) : '',
          hostId: userProfile.uid,
          hostName: userProfile.name,
          hostPhotoUrl: userProfile.photoUrl ?? '',
          title: _titleController.text.trim(),
          description: _descriptionController.text.trim(),
          type: _selectedPropertyType,
          category: _selectedPropertyCategory,
          priceMonthly: monthly,
          priceWeekly: weekly,
          priceDaily: daily,
          depositMonths: depositMonths,
          securityDepositAmount: depositAmt,
          advanceAmount: advanceAmt,
          address: _addressController.text.trim(),
          latitude: (widget.initialItem?['latitude'] as num?)?.toDouble() ??
              (14.5995 + (DateTime.now().millisecond % 100) * 0.0001),
          longitude: (widget.initialItem?['longitude'] as num?)?.toDouble() ??
              (120.9842 + (DateTime.now().microsecond % 100) * 0.0001),
          photoUrls: [
            _photoUrl1Controller.text.trim(),
            _photoUrl2Controller.text.trim(),
          ].where((url) => url.isNotEmpty).toList(),
          amenities: _selectedAmenities,
          status: 'Available',
          contractType: _contractType,
          contractTerms: _contractType == 'Custom Contract'
              ? _customTermsController.text.trim()
              : 'Standard Peer-to-Peer Property Lease Terms. Payment is held securely in Tranyx Smart Escrow.',
          createdAt: DateTime.now(),
        );

        if (_isEditMode) {
          await repo.updatePropertyRental(widget.initialItem!['id'] as String, property);
        } else {
          await repo.createPropertyRental(property);
        }
      } else {
        final daily = double.tryParse(_priceDailyController.text.trim()) ?? 0.0;
        final hourly12 =
            double.tryParse(_price12hController.text.trim()) ?? 0.0;
        final weekly =
            double.tryParse(_priceWeeklyController.text.trim()) ?? 0.0;
        final monthly =
            double.tryParse(_priceMonthlyController.text.trim()) ?? 0.0;

        final pricingResult = VehiclePricingRules.validate(
          priceDaily: daily,
          price12h: hourly12,
          priceWeekly: weekly,
          priceMonthly: monthly,
        );
        if (!pricingResult.isValid) {
          setState(() {
            _isProcessing = false;
            _error = pricingResult.errorMessage;
          });
          return;
        }
        final addonError = VehiclePricingRules.addonFeeError('Car Wash Fee', _carWashFeeController.text) ??
            VehiclePricingRules.addonFeeError('Delivery Fee', _deliveryFeeController.text);
        if (addonError != null) {
          setState(() {
            _isProcessing = false;
            _error = addonError;
          });
          return;
        }

        final extPenalty =
            double.tryParse(_extensionPenaltyController.text.trim()) ??
            (daily / 24 * 1.5);

        final rental = VehicleRental(
          id: _isEditMode ? (widget.initialItem!['id'] as String) : '',
          hostId: userProfile.uid,
          hostName: userProfile.name,
          type: _selectedVehicleType,
          brand: _brandController.text.trim(),
          model: _modelController.text.trim(),
          year:
              int.tryParse(_yearController.text.trim()) ?? DateTime.now().year,
          plateNumber: _plateController.text.trim(),
          fuelType: _fuelType,
          transmission: _transmission,
          evSpecs: _evSpecsMap(),
          interiorPhotoUrl: _photoUrl1Controller.text.trim(),
          frontPhotoUrl: _photoUrl2Controller.text.trim(),
          backPhotoUrl: _photoUrl3Controller.text.trim(),
          price12h: hourly12,
          priceDaily: daily,
          priceWeekly: weekly,
          priceMonthly: monthly,
          extensionRatePerHour: extPenalty,
          latePenaltyRatePerHour: extPenalty,
          pickupAddress: _addressController.text.trim(),
          pickupLat: (widget.initialItem?['pickupLat'] as num?)?.toDouble() ??
              (14.5995 + (DateTime.now().millisecond % 100) * 0.0001),
          pickupLng: (widget.initialItem?['pickupLng'] as num?)?.toDouble() ??
              (120.9842 + (DateTime.now().microsecond % 100) * 0.0001),
          status: 'Available',
          createdAt: DateTime.now(),
          vehicleValue: double.tryParse(_vehicleValueController.text.trim()) ?? 0,
          ltoCrNumber: _ltoCrController.text.trim().isNotEmpty
              ? _ltoCrController.text.trim().toUpperCase()
              : 'PENDING',
          ltoOrNumber: _ltoOrController.text.trim().isNotEmpty
              ? _ltoOrController.text.trim().toUpperCase()
              : 'PENDING',
          insuranceProvider: _insuranceProviderController.text.trim().isNotEmpty
              ? _insuranceProviderController.text.trim()
              : 'N/A',
          insurancePolicyNumber: _insurancePolicyController.text.trim().isNotEmpty
              ? _insurancePolicyController.text.trim().toUpperCase()
              : 'N/A',
          contractType: _contractType,
          contractTerms: _contractType == 'Custom Contract'
              ? _customTermsController.text.trim()
              : 'Standard Peer-to-Peer Vehicle Rental Terms. Payment is held securely in Tranyx Smart Escrow.',
          offersDriver: _offersDriver,
          driverDailyPrice:
              double.tryParse(_driverDailyPriceController.text.trim()) ?? 0.0,
          driverNote: _driverNoteController.text.trim(),
          driverLicenseNumber: _driverLicenseController.text.trim(),
          carWashFee: VehiclePricingRules.parseAddonFee(_carWashFeeController.text),
          deliveryFee: VehiclePricingRules.parseAddonFee(_deliveryFeeController.text),
        );

        final mapData = rental.toMap();
        if (_gpsTrackerController.text.trim().isNotEmpty) {
          mapData['gpsTrackerId'] = _gpsTrackerController.text.trim();
        }

        if (_isEditMode) {
          await repo.updateRental(widget.initialItem!['id'] as String, mapData);
        } else {
          await repo.createRentalFromMap(mapData);
        }
      }

      ref.invalidate(userProfileProvider);
      ref.invalidate(realtimeRentalsProvider);
      ref.invalidate(realtimePropertiesProvider);
      ref.invalidate(userTransactionsProvider);
      ref.invalidate(hp.userTransactionsProvider(userProfile.uid));

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isEditMode
                  ? '${widget.isProperty ? "Property" : "Vehicle"} listing updated successfully!'
                  : '${widget.isProperty ? "Property" : "Vehicle"} listed successfully! Posting fee deducted.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _error = 'Error listing: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(themeModeProvider);
    final userProfile = ref.watch(userProfileProvider).value;

    if (userProfile == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return PopScope(
      canPop: _step == 1 && !_isProcessing,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isProcessing) return;
        if (_step > 1) {
          FocusScope.of(context).unfocus();
          setState(() {
            _step--;
          });
          if (_activeScrollController != null) {
            _scrollToTop(_activeScrollController!, immediate: true);
          }
        }
      },
      child: DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          _activeScrollController = scrollController;
          if (_lastScrolledStep != _step) {
            _lastScrolledStep = _step;
            _scrollToTop(scrollController, immediate: true);
          }
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: Column(
            children: [
              // Pull bar
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 12, bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey[600],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEditMode
                                ? (widget.isProperty
                                    ? 'Edit Property Listing'
                                    : 'Edit Vehicle Listing')
                                : (widget.isProperty
                                    ? 'List a Property'
                                    : 'List a Vehicle'),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Step $_step of 3',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        _step == 1 ? Icons.close : Icons.arrow_back_ios_new_rounded,
                      ),
                      onPressed: () {
                        if (_step == 1) {
                          Navigator.pop(context);
                        } else {
                          FocusScope.of(context).unfocus();
                          setState(() => _step--);
                          _scrollToTop(scrollController, immediate: true);
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              Expanded(
                child: ListView(
                  key: ValueKey('listing_wizard_step_$_step'),
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  children: [
                    if (_step == 1) ...[
                      // STEP 1: Specs / Specifications
                      if (widget.isProperty) ...[
                        const Text(
                          'PROPERTY CATEGORY',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<PropertyCategory>(
                          initialValue: _selectedPropertyCategory,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedPropertyCategory = val;
                                // Reset type to first compatible
                                _selectedPropertyType = PropertyType.values
                                    .firstWhere((t) => t.category == val);
                              });
                            }
                          },
                          items: PropertyCategory.values.map((c) {
                            return DropdownMenuItem(
                              value: c,
                              child: Text(c.label),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 16),

                        const Text(
                          'PROPERTY TYPE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<PropertyType>(
                          initialValue: _selectedPropertyType,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedPropertyType = val;
                              });
                            }
                          },
                          items: PropertyType.values
                              .where(
                                (t) => t.category == _selectedPropertyCategory,
                              )
                              .map((t) {
                                return DropdownMenuItem(
                                  value: t,
                                  child: Text(t.label),
                                );
                              })
                              .toList(),
                        ),
                        const SizedBox(height: 16),

                        UIHelpers.buildTextField(
                          Icons.title,
                          "Listing Title (e.g. Cozy Condo in BGC)",
                          isDarkMode,
                          controller: _titleController,
                        ),
                        const SizedBox(height: 16),

                        UIHelpers.buildTextField(
                          Icons.description,
                          "Description / Specs / Rules...",
                          isDarkMode,
                          controller: _descriptionController,
                          maxLines: 4,
                        ),
                        const SizedBox(height: 20),

                        const Text(
                          'AMENITIES',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: _amenitiesList.map((amenity) {
                            final active = _selectedAmenities.contains(amenity);
                            return GestureDetector(
                              onTap: () {
                                setState(() {
                                  if (active) {
                                    _selectedAmenities.remove(amenity);
                                  } else {
                                    _selectedAmenities.add(amenity);
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? AppColors.indigo.withValues(alpha: 0.2)
                                      : (isDarkMode
                                            ? AppColors.darkCard
                                            : Colors.white),
                                  border: Border.all(
                                    color: active
                                        ? AppColors.indigo
                                        : (isDarkMode
                                              ? AppColors.darkBorder
                                              : AppColors.lightBorder),
                                    width: active ? 2 : 1,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  amenity,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: active
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: active
                                        ? AppColors.indigo
                                        : (isDarkMode
                                              ? Colors.white
                                              : Colors.black),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ] else ...[
                        const Text(
                          'VEHICLE TYPE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<VehicleType>(
                          initialValue: _selectedVehicleType,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedVehicleType = val;
                                _brandController.text = '';
                                _modelController.text = '';
                                _yearController.text = '';
                                if (val == VehicleType.electric) _fuelType = 'Electric';
                              });
                            }
                          },
                          items: VehicleType.values.map((t) {
                            return DropdownMenuItem(
                              value: t,
                              child: Text(t.name.toUpperCase()),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 16),

                        const Text(
                          'FUEL TYPE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          key: ValueKey('fuel-${_selectedVehicleType.name}-$_fuelType'),
                          initialValue: _fuelType,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _fuelType = val);
                            }
                          },
                          items: (_selectedVehicleType == VehicleType.electric
                                  ? ['Electric']
                                  : ['Gasoline', 'Diesel', 'Electric', 'Hybrid'])
                              .map((f) {
                                return DropdownMenuItem(
                                  value: f,
                                  child: Text(f),
                                );
                              })
                              .toList(),
                        ),
                        const SizedBox(height: 16),

                        const Text(
                          'TRANSMISSION',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _transmission,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _transmission = val);
                            }
                          },
                          items: ['Automatic', 'Manual'].map((t) {
                            return DropdownMenuItem(value: t, child: Text(t));
                          }).toList(),
                        ),
                        if (EvSpecs.needsSpecs(_selectedVehicleType, _fuelType)) ...[
                          const SizedBox(height: 16),
                          const Text(
                            'ELECTRIC VEHICLE SPECS',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Battery, range, and charging port are required. The rest are optional.',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDarkMode ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 8),
                          UIHelpers.buildTextField(
                            Icons.battery_charging_full,
                            'Battery capacity (kWh)',
                            isDarkMode,
                            controller: _batteryKwhController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                          const SizedBox(height: 12),
                          UIHelpers.buildTextField(
                            Icons.route,
                            'Range per full charge (km)',
                            isDarkMode,
                            controller: _rangeKmController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: _connector.isEmpty ? null : _connector,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                              hintText: 'Charging port',
                            ),
                            items: [
                              ...EvSpecs.connectors,
                              if (_connector.isNotEmpty && !EvSpecs.connectors.contains(_connector)) _connector,
                            ].map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                            onChanged: (val) {
                              if (val != null) setState(() => _connector = val);
                            },
                          ),
                          const SizedBox(height: 12),
                          UIHelpers.buildTextField(
                            Icons.electrical_services,
                            'Max AC charging (kW, optional)',
                            isDarkMode,
                            controller: _maxAcKwController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                          const SizedBox(height: 12),
                          UIHelpers.buildTextField(
                            Icons.bolt,
                            'Max DC fast charging (kW, optional)',
                            isDarkMode,
                            controller: _maxDcKwController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                          const SizedBox(height: 12),
                          UIHelpers.buildTextField(
                            Icons.speed,
                            'Motor power (kW, optional)',
                            isDarkMode,
                            controller: _motorPowerKwController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: _drivetrain.isEmpty ? null : _drivetrain,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                              hintText: 'Drivetrain (optional)',
                            ),
                            items: [
                              ...EvSpecs.drivetrains,
                              if (_drivetrain.isNotEmpty && !EvSpecs.drivetrains.contains(_drivetrain)) _drivetrain,
                            ].map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                            onChanged: (val) => setState(() => _drivetrain = val ?? ''),
                          ),
                        ],
                        const SizedBox(height: 16),

                        // ── Brand Dropdown ──────────────────────────────
                        const Text(
                          'BRAND',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _brandController.text.isEmpty ? null : _brandController.text,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                            hintText: 'Select Brand',
                          ),
                          items: (VehicleSpecDatabase.modelsByTypeAndBrand[_selectedVehicleType]?.keys.toList() ?? [])
                              .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _brandController.text = val;
                                _modelController.text = '';
                                _yearController.text = '';
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 16),

                        // ── Model Dropdown ──────────────────────────────
                        const Text(
                          'MODEL',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _modelController.text.isEmpty ? null : _modelController.text,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                            hintText: _brandController.text.isEmpty ? 'Select Brand first' : 'Select Model',
                          ),
                          items: _brandController.text.isEmpty
                              ? []
                              : (VehicleSpecDatabase.modelsByTypeAndBrand[_selectedVehicleType]?[_brandController.text] ?? [])
                                  .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                                  .toList(),
                          onChanged: _brandController.text.isEmpty
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setState(() {
                                      _modelController.text = val;
                                      _yearController.text = '';
                                    });
                                  }
                                },
                        ),
                        const SizedBox(height: 16),

                        // ── Year Dropdown ───────────────────────────────
                        const Text(
                          'YEAR',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _yearController.text.isEmpty ? null : _yearController.text,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                            hintText: _modelController.text.isEmpty ? 'Select Model first' : 'Select Year',
                          ),
                          items: _modelController.text.isEmpty
                              ? []
                              : VehicleSpecDatabase.getYearsForModel(_modelController.text)
                                  .map((y) => DropdownMenuItem(value: y.toString(), child: Text(y.toString())))
                                  .toList(),
                          onChanged: _modelController.text.isEmpty
                              ? null
                              : (val) {
                                  if (val != null) setState(() => _yearController.text = val);
                                },
                        ),
                        const SizedBox(height: 16),

                        // ── Plate Number (with auto-format) ─────────────
                        UIHelpers.buildTextField(
                          Icons.credit_card,
                          'Plate Number (e.g. ABC-1234)',
                          isDarkMode,
                          controller: _plateController,
                          onChanged: (v) {
                            final formatted = _formatPlateNumber(v);
                            if (_plateController.text != formatted) {
                              _plateController.value = _plateController.value.copyWith(
                                text: formatted,
                                selection: TextSelection.collapsed(offset: formatted.length),
                              );
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                        UIHelpers.buildTextField(
                          Icons.gps_fixed,
                          'GPS Hardware Tracker ID (Optional)',
                          isDarkMode,
                          controller: _gpsTrackerController,
                        ),
                        const SizedBox(height: 20),

                        // ── LTO Registration & Insurance Compliance ─────────
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDarkMode
                                ? Colors.purple.withValues(alpha: 0.08)
                                : Colors.purple.withValues(alpha: 0.04),
                            border: Border.all(
                              color: isDarkMode
                                  ? Colors.purple.withValues(alpha: 0.2)
                                  : Colors.purple.withValues(alpha: 0.15),
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.verified_user_rounded,
                                    size: 18,
                                    color: isDarkMode ? Colors.purpleAccent : Colors.purple,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'LTO Registration & Insurance',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: isDarkMode ? Colors.white : Colors.black87,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Official registration and insurance details are automatically embedded into your legally binding P2P rental agreement.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade500,
                                ),
                              ),
                              const SizedBox(height: 14),

                              UIHelpers.buildTextField(
                                Icons.description,
                                'LTO Certificate of Registration (CR No.)',
                                isDarkMode,
                                controller: _ltoCrController,
                              ),
                              const SizedBox(height: 12),

                              UIHelpers.buildTextField(
                                Icons.receipt_long,
                                'LTO Official Receipt (OR No.)',
                                isDarkMode,
                                controller: _ltoOrController,
                              ),
                              const SizedBox(height: 12),

                              UIHelpers.buildTextField(
                                Icons.price_check,
                                'Insured Vehicle Market Value (₱)',
                                isDarkMode,
                                controller: _vehicleValueController,
                                keyboardType: TextInputType.number,
                              ),
                              const SizedBox(height: 12),

                              const Text(
                                'COMPREHENSIVE INSURANCE PROVIDER',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey,
                                ),
                              ),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<String>(
                                initialValue: _insuranceProviderController.text.isEmpty
                                    ? 'N/A'
                                    : _insuranceProviderController.text,
                                decoration: InputDecoration(
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => _insuranceProviderController.text = val);
                                  }
                                },
                                items: [
                                  'N/A',
                                  'Standard Insurance',
                                  'Malayan Insurance',
                                  'FPG Insurance',
                                  'Pioneer Insurance',
                                  'Mercantile Insurance',
                                  'Alpha Insurance',
                                  'Charter Ping An',
                                  'Other Provider',
                                ].map((p) {
                                  return DropdownMenuItem(
                                    value: p,
                                    child: Text(
                                      p == 'N/A'
                                          ? 'N/A (Compulsory Third Party / CTPL Only)'
                                          : p,
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 12),

                              UIHelpers.buildTextField(
                                Icons.policy,
                                'Insurance Policy Reference Number',
                                isDarkMode,
                                controller: _insurancePolicyController,
                              ),
                            ],
                          ),
                        ),

                      ],
                    ] else if (_step == 2) ...[
                      // STEP 2: Pricing & Location
                      if (widget.isProperty) ...[
                        const Text(
                          'RENTAL RATES (PROVIDE AT LEAST ONE)',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        UIHelpers.buildTextField(
                          Icons.wb_sunny_outlined,
                          "Daily Rental Rate (₱)",
                          isDarkMode,
                          controller: _priceDailyController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 12),
                        UIHelpers.buildTextField(
                          Icons.calendar_view_week,
                          "Weekly Rental Rate (₱)",
                          isDarkMode,
                          controller: _priceWeeklyController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 12),
                        UIHelpers.buildTextField(
                          Icons.calendar_month,
                          "Monthly Rental Rate (₱)",
                          isDarkMode,
                          controller: _priceMonthlyController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'SECURITY DEPOSIT & ADVANCE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        UIHelpers.buildTextField(
                          Icons.security,
                          "Security Deposit Amount (₱, Optional)",
                          isDarkMode,
                          controller: _securityDepositController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Text(
                              'Quick Deposit:',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () => _securityDepositController.text = '0',
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: isDarkMode
                                      ? AppColors.darkCard
                                      : Colors.grey[200],
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'None (₱0)',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            for (int m in [1, 2]) ...[
                              GestureDetector(
                                onTap: () {
                                  final monthly =
                                      double.tryParse(
                                        _priceMonthlyController.text,
                                      ) ??
                                      0.0;
                                  if (monthly > 0) {
                                    _securityDepositController.text =
                                        (monthly * m).toInt().toString();
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  margin: const EdgeInsets.only(right: 6),
                                  decoration: BoxDecoration(
                                    color: isDarkMode
                                        ? AppColors.darkCard
                                        : Colors.grey[200],
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '$m Mo. Rent',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        UIHelpers.buildTextField(
                          Icons.payment,
                          "Advance Payment Amount (₱, Optional)",
                          isDarkMode,
                          controller: _advancePaymentController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 16),
                      ] else ...[
                        ListenableBuilder(
                          listenable: _priceDailyController,
                          builder: (context, _) {
                            final daily = double.tryParse(_priceDailyController.text.trim()) ?? 0.0;
                            final min12h = (daily * VehiclePricingRules.min12hMultiplier).ceil();
                            final minWeekly = (daily * VehiclePricingRules.minWeeklyMultiplier).ceil();
                            final minMonthly = (daily * VehiclePricingRules.minMonthlyMultiplier).ceil();

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                UIHelpers.buildTextField(
                                  Icons.monetization_on,
                                  "Daily Rental Rate (₱, Required)",
                                  isDarkMode,
                                  controller: _priceDailyController,
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: 16),
                                UIHelpers.buildTextField(
                                  Icons.monetization_on_outlined,
                                  daily > 0
                                      ? "12-Hour Rental Rate (Optional, min. ₱$min12h)"
                                      : "12-Hour Rental Rate (Optional)",
                                  isDarkMode,
                                  controller: _price12hController,
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: 16),
                                UIHelpers.buildTextField(
                                  Icons.monetization_on_outlined,
                                  daily > 0
                                      ? "Weekly Rental Rate (Optional, min. ₱$minWeekly)"
                                      : "Weekly Rental Rate (Optional)",
                                  isDarkMode,
                                  controller: _priceWeeklyController,
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: 16),
                                UIHelpers.buildTextField(
                                  Icons.monetization_on_outlined,
                                  daily > 0
                                      ? "Monthly Rental Rate (Optional, min. ₱$minMonthly)"
                                      : "Monthly Rental Rate (Optional)",
                                  isDarkMode,
                                  controller: _priceMonthlyController,
                                  keyboardType: TextInputType.number,
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        UIHelpers.buildTextField(
                          Icons.local_car_wash_outlined,
                          "Car Wash Fee (Optional, ₱)",
                          isDarkMode,
                          controller: _carWashFeeController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 12),
                        UIHelpers.buildTextField(
                          Icons.local_shipping_outlined,
                          "Delivery Fee (Optional, ₱)",
                          isDarkMode,
                          controller: _deliveryFeeController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Leave blank or 0 if you do not charge it. Car wash is added to every booking. Delivery is added only when the renter chooses delivery.',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDarkMode ? Colors.white54 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 16),
                        UIHelpers.buildTextField(
                          Icons.timer,
                          "Late Return Extension Penalty (Per Hour)",
                          isDarkMode,
                          controller: _extensionPenaltyController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 16),

                        // Driver options
                        SwitchListTile(
                          title: const Text(
                            'Offer Personal Driver Services',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: const Text(
                            'Host provides driver / acts as driver',
                          ),
                          value: _offersDriver,
                          onChanged: (val) =>
                              setState(() => _offersDriver = val),
                        ),
                        const SizedBox(height: 8),

                        if (_offersDriver) ...[
                          UIHelpers.buildTextField(
                            Icons.monetization_on_outlined,
                            "Driver Daily Cost (₱)",
                            isDarkMode,
                            controller: _driverDailyPriceController,
                            keyboardType: TextInputType.number,
                          ),
                          const SizedBox(height: 16),
                          UIHelpers.buildTextField(
                            Icons.badge,
                            "Driver License Number",
                            isDarkMode,
                            controller: _driverLicenseController,
                          ),
                          const SizedBox(height: 16),
                          UIHelpers.buildTextField(
                            Icons.note,
                            "Driver Experience Note (e.g. 5 yrs clean record)",
                            isDarkMode,
                            controller: _driverNoteController,
                          ),
                          const SizedBox(height: 16),
                        ],
                      ],

                      UIHelpers.buildTextField(
                        Icons.location_on,
                        widget.isProperty
                            ? "Property Physical Address"
                            : "Handover Pickup Location",
                        isDarkMode,
                        controller: _addressController,
                      ),
                    ] else ...[
                      // STEP 3: Photos & Legal
                      const Text(
                        'PHOTOS (IMAGE URLS)',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 8),
                      UIHelpers.buildTextField(
                        Icons.camera_alt,
                        "Interior Photo URL",
                        isDarkMode,
                        controller: _photoUrl1Controller,
                      ),
                      const SizedBox(height: 16),
                      UIHelpers.buildTextField(
                        Icons.camera,
                        "Front / Exterior Photo URL",
                        isDarkMode,
                        controller: _photoUrl2Controller,
                      ),
                      const SizedBox(height: 16),
                      if (!widget.isProperty) ...[
                        UIHelpers.buildTextField(
                          Icons.camera_alt_outlined,
                          "Back Photo URL",
                          isDarkMode,
                          controller: _photoUrl3Controller,
                        ),
                        const SizedBox(height: 16),
                      ],

                      const Text(
                        'CONTRACT TYPE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: _contractType,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _contractType = val);
                          }
                        },
                        items: ['Tranyx Standard', 'Custom Contract'].map((c) {
                          return DropdownMenuItem(value: c, child: Text(c));
                        }).toList(),
                      ),
                      const SizedBox(height: 16),

                      if (_contractType == 'Custom Contract') ...[
                        UIHelpers.buildTextField(
                          Icons.gavel,
                          "Custom Lease Agreement Terms...",
                          isDarkMode,
                          controller: _customTermsController,
                          maxLines: 4,
                        ),
                        const SizedBox(height: 16),
                      ],
                      Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDarkMode ? Colors.black26 : Colors.grey[50],
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isDarkMode
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ESTIMATED EARNINGS & PAYOUTS',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.indigo,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (widget.isProperty) ...[
                                if ((double.tryParse(_priceDailyController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    'Daily Rental',
                                    double.tryParse(_priceDailyController.text) ?? 0.0,
                                    commissionRate: 0.07,
                                  ),
                                if ((double.tryParse(_priceWeeklyController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    'Weekly Rental',
                                    double.tryParse(_priceWeeklyController.text) ?? 0.0,
                                    commissionRate: 0.07,
                                  ),
                                if ((double.tryParse(_priceMonthlyController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    'Monthly Rental',
                                    double.tryParse(_priceMonthlyController.text) ?? 0.0,
                                    commissionRate: 0.07,
                                  ),
                                if ((double.tryParse(_securityDepositController.text) ?? 0.0) > 0)
                                  _buildBreakdownRow(
                                    'Security Deposit (Refundable)',
                                    double.tryParse(_securityDepositController.text) ?? 0.0,
                                    isGreen: true,
                                  ),
                              ] else ...[
                                if ((double.tryParse(_price12hController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    '12-Hour Rental',
                                    double.tryParse(_price12hController.text) ?? 0.0,
                                  ),
                                _buildPayoutRow(
                                  'Daily Rental (Base)',
                                  double.tryParse(_priceDailyController.text) ?? 0.0,
                                ),
                                if ((double.tryParse(_priceWeeklyController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    'Weekly Rental',
                                    double.tryParse(_priceWeeklyController.text) ?? 0.0,
                                  ),
                                if ((double.tryParse(_priceMonthlyController.text) ?? 0.0) > 0)
                                  _buildPayoutRow(
                                    'Monthly Rental',
                                    double.tryParse(_priceMonthlyController.text) ?? 0.0,
                                  ),
                              ],
                              const Divider(height: 24),
                              const Text(
                                'POSTING FEES',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.indigo,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (widget.isProperty) ...[
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: const [
                                    Text(
                                      'Property Listing Fee (Free Tier)',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                    Text(
                                      '₱ 0.00 (100% Free)',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: Colors.green,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Publishing your property is 100% free. TRANYX only collects a 7% commission upon a successful completed transaction.',
                                  style: TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ] else ...[
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: const [
                                    Text(
                                      'Vehicle Listing Fee (Free Tier)',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                    Text(
                                      '₱ 0.00 (100% Free)',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: Colors.green,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Publishing your vehicle is 100% free. TRANYX only collects a 3% platform commission upon a successful completed transaction.',
                                  style: TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    const SizedBox(height: 16),
                    if (_error != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          border: Border.all(
                            color: Colors.red.withValues(alpha: 0.3),
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _error!,
                                style: const TextStyle(
                                  color: Colors.red,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ] else ...[
                      const SizedBox(height: 16),
                    ],

                    // Controls
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (_step > 1)
                          IconButton(
                            icon: const Icon(Icons.arrow_back),
                            onPressed: () {
                              setState(() => _step--);
                              _scrollToTop(scrollController, immediate: true);
                            },
                          )
                        else
                          const SizedBox(width: 48),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 16),
                            child: _isProcessing
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : UIHelpers.buildPrimaryButton(
                                  _step == 3
                                      ? (_isEditMode
                                          ? 'Save Changes'
                                          : 'Publish Listing')
                                      : 'Next Step',
                                  () {
                                     if (_step == 1) {
                                       if (_validateStep1(scrollController)) {
                                         FocusScope.of(context).unfocus();
                                         setState(() => _step = 2);
                                         _scrollToTop(scrollController, immediate: true);
                                       }
                                     } else if (_step == 2) {
                                       if (_validateStep2(scrollController)) {
                                         FocusScope.of(context).unfocus();
                                         setState(() => _step = 3);
                                         _scrollToTop(scrollController, immediate: true);
                                       }
                                     } else {
                                      _submitListing(scrollController);
                                    }
                                  },
                                  isDarkMode,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 48),
                  ],
                ),
              ),
            ],
          ),
        ), // close Container
        ); // close Padding
      },
    ),
  );
}

  Widget _buildBreakdownRow(String label, double amount, {bool isGreen = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: Colors.grey)),
          Text(
            '₱ ${amount.toStringAsFixed(2)}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: isGreen ? Colors.green : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPayoutRow(String label, double amount, {double commissionRate = 0.03}) {
    final commission = amount * commissionRate;
    final payout = amount - commission;
    final pct = (commissionRate * 100).toInt();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
              Text(
                'Rate: ₱ ${amount.toStringAsFixed(2)} | Comm ($pct%): - ₱ ${commission.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
          Text(
            '₱ ${payout.toStringAsFixed(2)} Net',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}

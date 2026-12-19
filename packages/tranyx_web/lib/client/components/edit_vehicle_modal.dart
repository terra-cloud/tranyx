import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:shared/shared.dart';
import 'package:web/web.dart' as web;
import '../tranyx_app.dart';
import '../../components/ui_helpers.dart';
import '../../components/map_picker.dart';
import '../../components/psgc_place_fields.dart';
import '../../services/web_interop.dart';
import '../../services/firebase_service.dart';
import 'contract_viewer.dart';
import '../../components/pdf_source_guard.dart';
import 'pdf_viewer_modal.dart';

class EditVehicleModalComponent extends StatefulComponent {
  final TranyxAppState appState;
  const EditVehicleModalComponent({required this.appState, super.key});

  @override
  State<EditVehicleModalComponent> createState() => _EditVehicleModalState();
}

class _EditVehicleModalState extends State<EditVehicleModalComponent> {
  int _step = 1;
  int? _lastScrolledStep;
  bool _isEnteringStep2 = false;
  String? _rentalId;

  void _scrollToTop() {
    if (!_multiStep) return;
    void doScroll() {
      try {
        (web.document.activeElement as web.HTMLElement?)?.blur();
      } catch (_) {}

      final container = web.document.getElementById('edit-vehicle-modal-container');
      if (container != null) {
        container.scrollTop = 0;
        container.scrollLeft = 0;
      }

      final topAnchor = web.document.getElementById('edit-vehicle-modal-top');
      if (topAnchor != null) {
        try {
          topAnchor.scrollIntoView();
        } catch (_) {}
      }

      if (_step == 2) {
        final pricingTop = web.document.getElementById('edit-step-2-pricing-top');
        if (pricingTop != null) {
          try {
            pricingTop.scrollIntoView();
          } catch (_) {}
        }
      }
    }

    doScroll();
    Future.microtask(doScroll);
    Future.delayed(Duration.zero, doScroll);
    Future.delayed(const Duration(milliseconds: 20), doScroll);
    Future.delayed(const Duration(milliseconds: 50), doScroll);
    Future.delayed(const Duration(milliseconds: 100), doScroll);
    Future.delayed(const Duration(milliseconds: 200), doScroll);
    Future.delayed(const Duration(milliseconds: 350), doScroll);
    Future.delayed(const Duration(milliseconds: 500), doScroll);
    Future.delayed(const Duration(milliseconds: 750), doScroll);
    Future.delayed(const Duration(milliseconds: 1000), doScroll);
    Future.delayed(const Duration(milliseconds: 1500), doScroll);
  }

  void _onEnterStep(int targetStep) {
    if (!_multiStep) return;
    if (targetStep == 2) {
      _isEnteringStep2 = true;
      _scrollToTop();
      for (int ms in [150, 300, 500, 750, 1000, 1300]) {
        Future.delayed(Duration(milliseconds: ms), () {
          if (_isEnteringStep2 && _step == 2) {
            final container = web.document.getElementById('edit-vehicle-modal-container');
            if (container != null && container.scrollTop > 10) {
              container.scrollTop = 0;
            }
          }
        });
      }
      Future.delayed(const Duration(milliseconds: 1600), () {
        _isEnteringStep2 = false;
      });
    } else {
      _isEnteringStep2 = false;
      _scrollToTop();
    }
  }

  // Form Fields
  VehicleType _selectedType = VehicleType.car;
  String _brand = '';
  String _model = '';
  String _year = '';
  String _plateNumber = '';
  String _fuelType = 'Gasoline';
  String _transmission = 'Automatic';
  String _batteryKwh = '';
  String _rangeKm = '';
  String _connector = '';
  String _maxAcKw = '';
  String _maxDcKw = '';
  String _motorPowerKw = '';
  String _drivetrain = '';

  // Pricing
  String _price12h = '';
  String _priceDaily = '';
  String _priceWeekly = '';
  String _priceMonthly = '';
  String _extensionPenaltyPerHour = '';
  String _carWashFee = '';
  String _deliveryFee = '';

  // Location
  String _pickupAddress = '';
  double? _pickupLat;
  double? _pickupLng;

  // Driver Services
  bool _offersDriver = false;
  String _driverDailyPrice = '';
  String _driverNote = '';
  String _driverLicenseNumber = '';

  String _contractType = 'Tranyx Standard';
  String _customTerms = '';
  String? _uploadedFileName;
  int? _uploadedFileSize;
  bool _showPreview = false;

  // Images
  final List<String> _imageUrls = ['', '', ''];
  final List<bool> _isUploadingImage = [false, false, false];

  bool _isSubmitting = false;
  String? _error;
  String _gpsTrackerId = '';

  // LTO Registration & Comprehensive Insurance Compliance
  String _ltoCrNumber = '';
  String _ltoOrNumber = '';
  String _insuranceProvider = 'N/A';
  String _insurancePolicyNumber = '';
  String _vehicleValue = '';

  @override
  void initState() {
    super.initState();
    _lastScrolledStep = null;
    _scrollToTop();
    final r = component.appState.selectedRentalData;
    if (r != null) {
      _rentalId = r['id']?.toString();
      _brand = r['brand']?.toString() ?? '';
      _model = r['model']?.toString() ?? '';
      _year = (r['year'] ?? '').toString();
      _plateNumber = r['plateNumber']?.toString() ?? '';

      final typeStr = r['type']?.toString() ?? r['vehicleType']?.toString() ?? '';
      _selectedType = VehicleType.values.firstWhere(
        (v) => v.name == typeStr || typeStr.endsWith('.${v.name}'),
        orElse: () => VehicleType.car,
      );

      _fuelType = r['fuelType']?.toString() ?? 'Gasoline';
      if (_selectedType == VehicleType.electric) _fuelType = 'Electric';
      _transmission = r['transmission']?.toString() ?? 'Automatic';
      final specs = r['evSpecs'];
      _batteryKwh = EvSpecs.fieldText(specs, 'batteryKwh');
      _rangeKm = EvSpecs.fieldText(specs, 'rangeKm');
      _connector = EvSpecs.fieldText(specs, 'connector');
      _maxAcKw = EvSpecs.fieldText(specs, 'maxAcKw');
      _maxDcKw = EvSpecs.fieldText(specs, 'maxDcKw');
      _motorPowerKw = EvSpecs.fieldText(specs, 'motorPowerKw');
      _drivetrain = EvSpecs.fieldText(specs, 'drivetrain');
      _gpsTrackerId = r['gpsTrackerId']?.toString() ?? '';

      // Compliance
      _ltoCrNumber = r['ltoCrNumber']?.toString() ?? '';
      _ltoOrNumber = r['ltoOrNumber']?.toString() ?? '';
      _insuranceProvider = r['insuranceProvider']?.toString() ?? 'N/A';
      _insurancePolicyNumber = r['insurancePolicyNumber']?.toString() ?? '';
      final valNum = (r['vehicleValue'] as num?)?.toDouble() ?? 0.0;
      _vehicleValue = valNum > 0 ? valNum.toStringAsFixed(0) : '';

      // Pricing
      final daily = (r['priceDaily'] as num?)?.toDouble() ?? (r['dailyRate'] as num?)?.toDouble() ?? 0.0;
      final p12h = (r['price12h'] as num?)?.toDouble() ?? 0.0;
      final weekly = (r['priceWeekly'] as num?)?.toDouble() ?? 0.0;
      final monthly = (r['priceMonthly'] as num?)?.toDouble() ?? 0.0;
      final ext = (r['extensionRatePerHour'] as num?)?.toDouble() ?? (r['latePenaltyRatePerHour'] as num?)?.toDouble() ?? 0.0;

      _priceDaily = daily > 0 ? daily.toStringAsFixed(0) : '';
      _price12h = p12h > 0 ? p12h.toStringAsFixed(0) : '';
      _priceWeekly = weekly > 0 ? weekly.toStringAsFixed(0) : '';
      _priceMonthly = monthly > 0 ? monthly.toStringAsFixed(0) : '';
      _extensionPenaltyPerHour = ext > 0 ? ext.toStringAsFixed(0) : '';
      final wash = VehiclePricingRules.readAddonFee(r['carWashFee']);
      final delivery = VehiclePricingRules.readAddonFee(r['deliveryFee']);
      _carWashFee = wash > 0 ? _feeFieldText(wash) : '';
      _deliveryFee = delivery > 0 ? _feeFieldText(delivery) : '';

      // Driver
      _offersDriver = r['offersDriver'] == true;
      final drvPrice = (r['driverDailyPrice'] as num?)?.toDouble() ?? 0.0;
      _driverDailyPrice = drvPrice > 0 ? drvPrice.toStringAsFixed(0) : '';
      _driverNote = r['driverNote']?.toString() ?? '';
      _driverLicenseNumber = r['driverLicenseNumber']?.toString() ?? '';

      // Location
      _pickupAddress = r['pickupAddress']?.toString() ?? '';
      _pickupLat = (r['pickupLat'] as num?)?.toDouble();
      _pickupLng = (r['pickupLng'] as num?)?.toDouble();

      component.appState.pickupAddress = _pickupAddress;
      component.appState.pickupLat = _pickupLat;
      component.appState.pickupLng = _pickupLng;

      // Legal
      _contractType = r['contractType']?.toString() ?? 'Tranyx Standard';
      _customTerms = r['contractTerms']?.toString() ?? '';
      if (CustomContractHelper.isCustomPdf(_customTerms)) {
        _uploadedFileName = CustomContractHelper.extractFileName(_customTerms);
      }

      // Images
      final interior = r['interiorPhotoUrl']?.toString() ?? r['interiorPhoto']?.toString() ?? '';
      final front = r['frontPhotoUrl']?.toString() ?? r['frontPhoto']?.toString() ?? r['photoUrl']?.toString() ?? '';
      final back = r['backPhotoUrl']?.toString() ?? r['backPhoto']?.toString() ?? '';

      _imageUrls[0] = interior;
      _imageUrls[1] = front;
      _imageUrls[2] = back;

      final extra = r['extraPhotos'];
      if (extra is List) {
        for (final ep in extra) {
          final s = ep?.toString() ?? '';
          if (s.isNotEmpty && s != 'null') {
            _imageUrls.add(s);
            _isUploadingImage.add(false);
          }
        }
      }
    }
    unawaited(_loadOwnerCompliance());
  }

  Future<void> _loadOwnerCompliance() async {
    final id = _rentalId;
    if (id == null || id.isEmpty) return;
    final compliance = await component.appState.firestore.getListingCompliance('rentals/$id');
    if (compliance == null || !mounted) return;
    setState(() {
      _plateNumber = compliance['plateNumber']?.toString() ?? _plateNumber;
      _gpsTrackerId = compliance['gpsTrackerId']?.toString() ?? _gpsTrackerId;
      _ltoCrNumber = compliance['ltoCrNumber']?.toString() ?? _ltoCrNumber;
      _ltoOrNumber = compliance['ltoOrNumber']?.toString() ?? _ltoOrNumber;
      _insurancePolicyNumber = compliance['insurancePolicyNumber']?.toString() ?? _insurancePolicyNumber;
      _driverLicenseNumber = compliance['driverLicenseNumber']?.toString() ?? _driverLicenseNumber;
    });
  }

  void _submit() async {
    final mapAddress = component.appState.pickupAddress;
    final mapLat = component.appState.pickupLat;
    final mapLng = component.appState.pickupLng;

    if (mapAddress.isEmpty) {
      setState(() => _error = 'Please select and confirm a vehicle pickup location on the map picker (Step 2).');
      return;
    }

    _pickupAddress = mapAddress;
    _pickupLat = mapLat;
    _pickupLng = mapLng;

    if (_brand.isEmpty || _model.isEmpty || _year.isEmpty || _plateNumber.isEmpty) {
      setState(() => _error = 'Please fill out all vehicle details.');
      return;
    }
    final evError = _evSpecsError();
    if (evError != null) {
      setState(() => _error = evError);
      return;
    }

    if (component.appState.checkProfanity(_brand) ||
        component.appState.checkProfanity(_model) ||
        component.appState.checkProfanity(_pickupAddress) ||
        (_contractType == 'Custom Contract' && component.appState.checkProfanity(_customTerms))) {
      setState(() => _error = 'Your listing details contain inappropriate language. Please review and try again.');
      return;
    }

    if (!_isValidPhilippinePlate(_plateNumber)) {
      setState(
        () => _error = 'Please enter a valid Philippine Plate Number (e.g. ABC-1234, MC-12345) or MV File Number.',
      );
      return;
    }

    final daily = double.tryParse(_priceDaily) ?? 0.0;
    final p12h = double.tryParse(_price12h) ?? 0.0;
    final weekly = double.tryParse(_priceWeekly) ?? 0.0;
    final monthly = double.tryParse(_priceMonthly) ?? 0.0;

    final pricingValidation = VehiclePricingRules.validate(
      priceDaily: daily,
      price12h: p12h,
      priceWeekly: weekly,
      priceMonthly: monthly,
    );
    if (!pricingValidation.isValid) {
      setState(() => _error = pricingValidation.errorMessage);
      return;
    }
    final addonError = _addonFeeError();
    if (addonError != null) {
      setState(() => _error = addonError);
      return;
    }
    if (_contractType == 'Custom Contract' && _customTerms.trim().isEmpty) {
      setState(() => _error = 'Please enter your custom contract terms.');
      return;
    }

    if (_imageUrls.length < 3 || _imageUrls[0].isEmpty || _imageUrls[1].isEmpty || _imageUrls[2].isEmpty) {
      setState(() => _error = 'Please upload all required photos (Interior, Front, and Back) before saving.');
      return;
    }

    if (_isUploadingImage.any((uploading) => uploading)) {
      setState(() => _error = 'Please wait for all image uploads to finish.');
      return;
    }

    if (_rentalId == null || _rentalId!.isEmpty) {
      setState(() => _error = 'Invalid vehicle listing ID.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final hostId = component.appState.userProfile?.uid;
      if (hostId == null) throw FirebaseException('Not logged in', 403);

      final user = component.appState.userProfile;
      if (user == null) throw Exception('User profile not loaded.');

      final existingData = component.appState.selectedRentalData ?? <String, dynamic>{};
      final existingCreatedAtMs = existingData['createdAt'];
      final existingCreatedAt = existingCreatedAtMs is int
          ? DateTime.fromMillisecondsSinceEpoch(existingCreatedAtMs)
          : (existingCreatedAtMs is DateTime ? existingCreatedAtMs : DateTime.now());

      final updatedRental = VehicleRental(
        id: _rentalId!,
        hostId: hostId,
        hostName: user.name,
        hostPhotoUrl: existingData['hostPhotoUrl'] as String? ?? user.photoUrl,
        type: _selectedType,
        brand: _brand,
        model: _model,
        year: int.tryParse(_year) ?? DateTime.now().year,
        plateNumber: _plateNumber,
        fuelType: _fuelType,
        transmission: _transmission,
        evSpecs: _evSpecsMap(),
        interiorPhotoUrl: _imageUrls.isNotEmpty ? _imageUrls[0] : '',
        frontPhotoUrl: _imageUrls.length > 1 ? _imageUrls[1] : '',
        backPhotoUrl: _imageUrls.length > 2 ? _imageUrls[2] : '',
        price12h: double.tryParse(_price12h) ?? 0,
        priceDaily: daily,
        priceWeekly: double.tryParse(_priceWeekly) ?? 0,
        priceMonthly: double.tryParse(_priceMonthly) ?? 0,
        extensionRatePerHour: double.tryParse(_extensionPenaltyPerHour) ?? (daily / 24 * 1.5),
        latePenaltyRatePerHour: double.tryParse(_extensionPenaltyPerHour) ?? (daily / 24 * 1.5),
        pickupAddress: _pickupAddress.isNotEmpty ? _pickupAddress : 'Default Garage',
        pickupLat: _pickupLat ?? 14.5995,
        pickupLng: _pickupLng ?? 120.9842,
        status: existingData['status'] as String? ?? 'Available',
        acceptingBookings: existingData['acceptingBookings'] as bool? ?? true,
        createdAt: existingCreatedAt,
        vehicleValue: double.tryParse(_vehicleValue) ?? 0,
        ltoCrNumber: _ltoCrNumber.trim().isNotEmpty ? _ltoCrNumber.trim() : 'PENDING',
        ltoOrNumber: _ltoOrNumber.trim().isNotEmpty ? _ltoOrNumber.trim() : 'PENDING',
        insuranceProvider: _insuranceProvider.trim().isNotEmpty ? _insuranceProvider.trim() : 'N/A',
        insurancePolicyNumber: _insurancePolicyNumber.trim().isNotEmpty ? _insurancePolicyNumber.trim() : 'N/A',
        contractType: _contractType,
        contractTerms: _contractType == 'Custom Contract' ? _customTerms : 'Standard P2P terms',
        offersDriver: _offersDriver,
        driverDailyPrice: double.tryParse(_driverDailyPrice) ?? 0.0,
        driverNote: _driverNote,
        driverLicenseNumber: _driverLicenseNumber,
        carWashFee: VehiclePricingRules.parseAddonFee(_carWashFee),
        deliveryFee: VehiclePricingRules.parseAddonFee(_deliveryFee),
      );

      final extraPhotosList = _imageUrls.length > 3
          ? _imageUrls.sublist(3).where((url) => url.isNotEmpty).toList()
          : <String>[];

      // Save changes without charging fee (strictly checks that 0 reservation/booking records exist)
      await component.appState.firestore.updateVehicleRental(
        _rentalId!,
        updatedRental,
        gpsTrackerId: _gpsTrackerId.trim(),
        extraPhotos: extraPhotosList,
        area: component.appState.areaCodeFields(),
      );

      // Update local state cache and close modal
      component.appState.setState(() {
        final idx = component.appState.realtimeRentals.indexWhere((r) => r['id'] == _rentalId);
        if (idx != -1) {
          component.appState.realtimeRentals[idx] = {
            ...component.appState.realtimeRentals[idx],
            ...updatedRental.toMap(),
            'id': _rentalId!,
            'extraPhotos': extraPhotosList,
            if (_gpsTrackerId.trim().isNotEmpty) 'gpsTrackerId': _gpsTrackerId.trim(),
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          };
        }
        component.appState.showEditVehicleModal = false;
        component.appState.selectedRentalData = null;
      });

      component.appState.alertDialog(
        'Listing Updated',
        'Your vehicle listing "${updatedRental.brand} ${updatedRental.model}" has been successfully updated and is live.',
      );
    } catch (e) {
      setState(() {
        _isSubmitting = false;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  void _handleNext() {
    setState(() => _error = null);

    if (_step == 1) {
      if (_brand.trim().isEmpty || _model.trim().isEmpty || _year.trim().isEmpty || _plateNumber.trim().isEmpty) {
        setState(() => _error = 'Please fill out all vehicle specifications.');
        return;
      }
      if (int.tryParse(_year) == null) {
        setState(() => _error = 'Year must be a valid number.');
        return;
      }
      if (!_isValidPhilippinePlate(_plateNumber)) {
        setState(
          () => _error = 'Please enter a valid Philippine Plate Number (e.g. ABC-1234, MC-12345) or MV File Number.',
        );
        return;
      }
      final evError = _evSpecsError();
      if (evError != null) {
        setState(() => _error = evError);
        return;
      }
    } else if (_step == 2) {
      final daily = double.tryParse(_priceDaily) ?? 0;
      if (daily <= 0) {
        setState(() => _error = 'Please provide a valid daily rate.');
        return;
      }
      final p12h = double.tryParse(_price12h) ?? 0.0;
      final weekly = double.tryParse(_priceWeekly) ?? 0.0;
      final monthly = double.tryParse(_priceMonthly) ?? 0.0;

      final pricingValidation = VehiclePricingRules.validate(
        priceDaily: daily,
        price12h: p12h,
        priceWeekly: weekly,
        priceMonthly: monthly,
      );
      if (!pricingValidation.isValid) {
        setState(() => _error = pricingValidation.errorMessage);
        return;
      }
      final addonError = _addonFeeError();
      if (addonError != null) {
        setState(() => _error = addonError);
        return;
      }
      if (_offersDriver) {
        final drvPrice = double.tryParse(_driverDailyPrice) ?? 0;
        if (drvPrice <= 0) {
          setState(() => _error = 'Please enter a valid driver daily rate.');
          return;
        }
        final cleanedLicense = _driverLicenseNumber.replaceAll(RegExp(r'[\s-]'), '');
        if (cleanedLicense.length != 11) {
          setState(() => _error = 'Please enter a valid Driver\'s License Number (11 characters).');
          return;
        }
        if (_driverNote.trim().isEmpty) {
          setState(() => _error = 'Please provide a driver note.');
          return;
        }
      }
      if (component.appState.pickupAddress.isEmpty) {
        setState(() => _error = 'Please select and confirm a vehicle location on the map picker.');
        return;
      }
      _pickupAddress = component.appState.pickupAddress;
      _pickupLat = component.appState.pickupLat;
      _pickupLng = component.appState.pickupLng;
    }

    final nextStep = _step + 1;
    setState(() => _step = nextStep);
    _onEnterStep(nextStep);
  }

  // W36 page mode: every former wizard step renders as one section on a single page.
  bool get _multiStep => false;

  /// Validates the old step 1 and step 2 gates in order, then runs the existing submit.
  void _publish() {
    if (_isSubmitting) return;
    setState(() => _error = null);
    for (var i = 1; i <= 2; i++) {
      _step = i;
      _handleNext();
      if (_error != null) {
        _step = i;
        return;
      }
    }
    _submit();
  }

  Component _pageHead(bool isDark) {
    return div(classes: 'max-w-3xl mx-auto w-full mb-6 space-y-3', [
      h1(
        classes: 'm-0 text-[28px] md:text-[32px] leading-10 font-bold tracking-tight ${isDark ? "text-zinc-50" : "text-[#18181b]"}',
        [Component.text('Edit listing')],
      ),
      p(classes: 'm-0 text-[15px] leading-[22px] ${isDark ? "text-zinc-400" : "text-[#52525b]"}', [
        Component.text('Update the details below. Every field stays editable on one page.'),
      ]),
    ]);
  }

  @override
  Component build(BuildContext context) {
    if (!component.appState.showEditVehicleModal) {
      _lastScrolledStep = null;
      _isEnteringStep2 = false;
      return div([]);
    }
    final isDark = component.appState.isDark;

    if (_lastScrolledStep != _step) {
      _lastScrolledStep = _step;
      _onEnterStep(_step);
    }

    return div(
      classes: 'rw-page animate-fade-in',
      [
      _pageHead(isDark),
        div(
          id: 'edit-vehicle-modal-container',
          classes:
              'rw-wizard rw-wizard-page w-full max-w-3xl mx-auto rounded-3xl relative flex flex-col ${isDark ? "bg-zinc-900 border border-zinc-800" : "bg-white"}',
          events: {
            'wheel': (e) => _isEnteringStep2 = false,
            'touchmove': (e) => _isEnteringStep2 = false,
            'scroll': (e) {
              if (_isEnteringStep2 && _step == 2) {
                final container = web.document.getElementById('edit-vehicle-modal-container');
                if (container != null && container.scrollTop > 30) {
                  container.scrollTop = 0;
                }
              }
            },
          },
          [
            // Header
            div(
              classes:
                  'flex items-center justify-between p-6 border-b ${isDark ? "bg-zinc-900/90 border-zinc-800" : "bg-white/90 border-zinc-100"} backdrop-blur-md',
              [
                div([
                  span(classes: 'rw-badge', [Component.text('List / Edit vehicle')]),
                  h2(classes: 'text-2xl font-bold', [Component.text('Edit Vehicle Listing')]),
                  p(classes: 'text-sm ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                    Component.text('Free Edit (No fees)'),
                  ]),
                ]),
                button(
                  classes: 'p-2 rounded-full hover:bg-zinc-100 dark:hover:bg-zinc-800 transition-colors cursor-pointer border-0 bg-transparent',
                  events: {
                    'click': (e) => component.appState.setState(() => component.appState.showEditVehicleModal = false),
                  },
                  [lIcon('x', cls: 'w-6 h-6')],
                ),
              ],
            ),

            // Body
            div(classes: 'p-6 flex-1 space-y-6', [
              div(id: 'edit-vehicle-modal-top', classes: 'h-0 w-full p-0 m-0 overflow-hidden', []),

              ...[
                // Step 1: Specs
                h3(classes: 'text-lg font-bold mb-4', [Component.text('Vehicle Specifications')]),

                div(classes: 'mb-4', [
                  label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                    Component.text('Vehicle Type'),
                  ]),
                  select(
                    classes:
                        'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                    events: {
                      'change': (e) {
                        final selected = VehicleType.values.firstWhere((v) => v.name == getInputValue(e.target));
                        setState(() {
                          _selectedType = selected;
                          _brand = '';
                          _model = '';
                          _year = '';
                          if (selected == VehicleType.electric) _fuelType = 'Electric';
                        });
                      },
                    },
                    [
                      for (final t in VehicleType.values)
                        option(value: t.name, selected: _selectedType == t, [Component.text(t.name.toUpperCase())]),
                    ],
                  ),
                ]),

                div(classes: 'grid grid-cols-2 gap-4 mb-4', [
                  div(classes: '', [
                    label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                      Component.text('Engine / Fuel Type'),
                    ]),
                    select(
                      classes:
                          'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                      events: {
                        'change': (e) {
                          setState(() {
                            _fuelType = getInputValue(e.target);
                          });
                        },
                      },
                      [
                        if (_selectedType == VehicleType.electric)
                          option(value: 'Electric', selected: true, [Component.text('Electric')])
                        else ...[
                          option(value: 'Gasoline', selected: _fuelType == 'Gasoline', [Component.text('Gasoline')]),
                          option(value: 'Diesel', selected: _fuelType == 'Diesel', [Component.text('Diesel')]),
                          option(value: 'Electric', selected: _fuelType == 'Electric', [Component.text('Electric')]),
                          option(value: 'Hybrid', selected: _fuelType == 'Hybrid', [Component.text('Hybrid')]),
                        ],
                      ],
                    ),
                  ]),
                  div(classes: '', [
                    label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                      Component.text('Transmission'),
                    ]),
                    select(
                      classes:
                          'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                      events: {
                        'change': (e) {
                          setState(() {
                            _transmission = getInputValue(e.target);
                          });
                        },
                      },
                      [
                        option(value: 'Automatic', selected: _transmission == 'Automatic', [Component.text('Automatic')]),
                        option(value: 'Manual', selected: _transmission == 'Manual', [Component.text('Manual')]),
                      ],
                    ),
                  ]),
                ]),

                if (EvSpecs.needsSpecs(_selectedType, _fuelType)) _evSpecFields(isDark),

                div(classes: 'grid grid-cols-2 gap-4', [
                  _selectField(
                    'Brand',
                    _brand,
                    VehicleSpecDatabase.modelsByTypeAndBrand[_selectedType]?.keys.toList() ?? [],
                    false,
                    (v) => setState(() {
                      _brand = v;
                      _model = '';
                      _year = '';
                    }),
                    isDark,
                    placeholder: 'Select Brand',
                  ),

                  _selectField(
                    'Model',
                    _model,
                    _brand.isEmpty ? [] : (VehicleSpecDatabase.modelsByTypeAndBrand[_selectedType]?[_brand] ?? []),
                    _brand.isEmpty,
                    (v) => setState(() {
                      _model = v;
                      _year = '';
                    }),
                    isDark,
                    placeholder: 'Select Model',
                  ),

                  _selectField(
                    'Year',
                    _year,
                    _model.isEmpty ? [] : VehicleSpecDatabase.getYearsForModel(_model).map((y) => y.toString()).toList(),
                    _model.isEmpty,
                    (v) => setState(() => _year = v),
                    isDark,
                    placeholder: 'Select Year',
                  ),

                  _inputField(
                    'Plate Number',
                    _plateNumber,
                    (v) => setState(() => _plateNumber = _formatPlateNumber(v)),
                    isDark,
                    placeholder: 'ABC-1234',
                  ),
                ]),

                // GPS Tracker Registry
                div(
                  classes:
                      'mt-4 p-4 rounded-xl border ${isDark ? "bg-zinc-800/30 border-zinc-700" : "bg-blue-50 border-blue-200"}',
                  [
                    div(classes: 'flex items-center gap-2 mb-2', [
                      lIcon('map-pin', cls: 'w-4 h-4 ${isDark ? "text-blue-400" : "text-blue-500"}'),
                      label(classes: 'text-sm font-semibold ${isDark ? "text-blue-300" : "text-blue-700"}', [
                        Component.text('GPS Tracker ID (Optional)'),
                      ]),
                    ]),
                    _inputField(
                      'GPS Device Serial / Tracker ID',
                      _gpsTrackerId,
                      (v) => setState(() => _gpsTrackerId = v.trim()),
                      isDark,
                      placeholder: 'e.g. TFL-2024-XXXXX',
                    ),
                  ],
                ),

                // LTO Registration & Insurance Compliance
                div(
                  classes:
                      'mt-4 p-5 rounded-2xl border ${isDark ? "bg-zinc-900/60 border-zinc-800" : "bg-purple-50/50 border-purple-100"} space-y-4',
                  [
                    div(classes: 'flex items-center gap-2 mb-1', [
                      lIcon('shield-check', cls: 'w-4 h-4 text-purple-400'),
                      h4(classes: 'text-sm font-bold ${isDark ? "text-purple-300" : "text-purple-800"}', [
                        Component.text('LTO Registration & Insurance Compliance'),
                      ]),
                    ]),
                    div(classes: 'grid grid-cols-1 md:grid-cols-2 gap-4', [
                      _inputField(
                        'LTO Certificate of Registration (CR)',
                        _ltoCrNumber,
                        (v) => setState(() => _ltoCrNumber = v.toUpperCase()),
                        isDark,
                        placeholder: 'e.g. CR-12345678',
                      ),
                      _inputField(
                        'LTO Official Receipt (OR)',
                        _ltoOrNumber,
                        (v) => setState(() => _ltoOrNumber = v.toUpperCase()),
                        isDark,
                        placeholder: 'e.g. OR-87654321',
                      ),
                      _inputField(
                        'Insured Vehicle Value (₱)',
                        _vehicleValue,
                        (v) => setState(() => _vehicleValue = v),
                        isDark,
                        placeholder: 'e.g. 1500000',
                        type: InputType.number,
                      ),
                      div([
                        label(
                          classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}',
                          [Component.text('Comprehensive Insurance Provider')],
                        ),
                        select(
                          classes:
                              'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors text-sm',
                          events: {'change': (e) => setState(() => _insuranceProvider = getInputValue(e.target))},
                          [
                            option(value: 'N/A', selected: _insuranceProvider == 'N/A', [
                              Component.text('N/A (Compulsory Third Party / CTPL Only)'),
                            ]),
                            option(value: 'Standard Insurance', selected: _insuranceProvider == 'Standard Insurance', [
                              Component.text('Standard Insurance'),
                            ]),
                            option(value: 'Malayan Insurance', selected: _insuranceProvider == 'Malayan Insurance', [
                              Component.text('Malayan Insurance'),
                            ]),
                            option(value: 'FPG Insurance', selected: _insuranceProvider == 'FPG Insurance', [
                              Component.text('FPG Insurance'),
                            ]),
                            option(value: 'Pioneer Insurance', selected: _insuranceProvider == 'Pioneer Insurance', [
                              Component.text('Pioneer Insurance'),
                            ]),
                            option(value: 'Mercantile Insurance', selected: _insuranceProvider == 'Mercantile Insurance', [
                              Component.text('Mercantile Insurance'),
                            ]),
                            option(value: 'Alpha Insurance', selected: _insuranceProvider == 'Alpha Insurance', [
                              Component.text('Alpha Insurance'),
                            ]),
                            option(value: 'Charter Ping An', selected: _insuranceProvider == 'Charter Ping An', [
                              Component.text('Charter Ping An'),
                            ]),
                            option(value: 'Other Provider', selected: _insuranceProvider == 'Other Provider', [
                              Component.text('Other Provider'),
                            ]),
                          ],
                        ),
                      ]),
                      div(classes: 'col-span-1 md:col-span-2', [
                        _inputField(
                          'Insurance Policy Reference No.',
                          _insurancePolicyNumber,
                          (v) => setState(() => _insurancePolicyNumber = v.toUpperCase()),
                          isDark,
                          placeholder: 'e.g. POL-2026-98765',
                        ),
                      ]),
                    ]),
                  ],
                ),
              ],
            div(classes: 'rw-sep', []),
            ...[
                // Step 2: Pricing & Location
                div(id: 'edit-step-2-pricing-top', classes: 'h-0 w-full p-0 m-0 overflow-hidden', []),
                h3(classes: 'text-lg font-bold mb-4', [Component.text('Pricing & Location')]),
                () {
                  final curDaily = double.tryParse(_priceDaily) ?? 0.0;
                  final min12h = curDaily > 0 ? (curDaily * 0.4).toStringAsFixed(0) : '';
                  final minWeekly = curDaily > 0 ? (curDaily * 3.5).toStringAsFixed(0) : '';
                  final minMonthly = curDaily > 0 ? (curDaily * 12.0).toStringAsFixed(0) : '';

                  return div(classes: 'grid grid-cols-2 gap-4', [
                    _inputField(
                      'Daily Rate (Required)',
                      _priceDaily,
                      (v) => setState(() => _priceDaily = v),
                      isDark,
                      placeholder: '2500',
                      type: InputType.number,
                    ),
                    _inputField(
                      curDaily > 0 ? '12-Hour Rate (Min ₱$min12h)' : '12-Hour Rate (Optional)',
                      _price12h,
                      (v) => setState(() => _price12h = v),
                      isDark,
                      placeholder: curDaily > 0 ? (curDaily * 0.5).toStringAsFixed(0) : '1500',
                      type: InputType.number,
                    ),
                    _inputField(
                      curDaily > 0 ? 'Weekly Rate (Min ₱$minWeekly)' : 'Weekly Rate (Optional)',
                      _priceWeekly,
                      (v) => setState(() => _priceWeekly = v),
                      isDark,
                      placeholder: minWeekly.isNotEmpty ? minWeekly : '15000',
                      type: InputType.number,
                    ),
                    _inputField(
                      curDaily > 0 ? 'Monthly Rate (Min ₱$minMonthly)' : 'Monthly Rate (Optional)',
                      _priceMonthly,
                      (v) => setState(() => _priceMonthly = v),
                      isDark,
                      placeholder: minMonthly.isNotEmpty ? minMonthly : '50000',
                      type: InputType.number,
                    ),
                  ]);
                }(),
                div(classes: 'grid grid-cols-1 sm:grid-cols-2 gap-4 mt-4', [
                  _inputField(
                    'Car Wash Fee (Optional)',
                    _carWashFee,
                    (v) => setState(() => _carWashFee = v),
                    isDark,
                    placeholder: '0',
                    type: InputType.number,
                  ),
                  _inputField(
                    'Delivery Fee (Optional)',
                    _deliveryFee,
                    (v) => setState(() => _deliveryFee = v),
                    isDark,
                    placeholder: '0',
                    type: InputType.number,
                  ),
                ]),
                p(classes: 'text-xs mt-2 ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                  Component.text(
                    'Leave blank or 0 if you do not charge it. Car wash is added to every booking. Delivery is added only when the renter chooses delivery.',
                  ),
                ]),
                div(classes: 'mt-4', [
                  _inputField(
                    'Late Penalty (Per Hour)',
                    _extensionPenaltyPerHour,
                    (v) => setState(() => _extensionPenaltyPerHour = v),
                    isDark,
                    placeholder: 'e.g. 200',
                    type: InputType.number,
                  ),
                ]),

                // Driver services option
                div(classes: 'mt-6 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} pt-6', [
                  div(classes: 'flex items-center justify-between mb-4', [
                    label(classes: 'block text-sm font-semibold ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                      Component.text('Offer Driver Services (Chauffeur-Driven)'),
                    ]),
                    input<bool>(
                      type: InputType.checkbox,
                      classes: 'rounded border-zinc-300 text-purple-600 focus:ring-purple-500 w-5 h-5 cursor-pointer',
                      checked: _offersDriver,
                      onChange: (val) => setState(() => _offersDriver = val),
                    ),
                  ]),
                  if (_offersDriver) ...[
                    div(classes: 'grid grid-cols-2 gap-4 mb-4', [
                      _inputField(
                        'Driver Daily Rate (TYX)',
                        _driverDailyPrice,
                        (v) => setState(() => _driverDailyPrice = v),
                        isDark,
                        placeholder: '500',
                        type: InputType.number,
                      ),
                      div(classes: '', [
                        label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                          Component.text('Driver\'s License Number'),
                        ]),
                        input(
                          classes:
                              'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                          attributes: {'value': _driverLicenseNumber, 'placeholder': 'e.g. N01-23-456789'},
                          events: {
                            'input': (e) {
                              final val = getInputValue(e.target);
                              final formatted = _formatLicenseNumber(val);
                              setInputValue(e.target, formatted);
                              setState(() => _driverLicenseNumber = formatted);
                            },
                          },
                        ),
                      ]),
                    ]),
                    div(classes: 'mb-4', [
                      label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                        Component.text('Driver Notes / Details'),
                      ]),
                      textarea(
                        classes:
                            'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                        rows: 3,
                        attributes: {
                          'placeholder': 'e.g. Professional driver with clean record.',
                        },
                        events: {'input': (e) => setState(() => _driverNote = getInputValue(e.target))},
                        [Component.text(_driverNote)],
                      ),
                    ]),
                  ],
                ]),

                div(classes: 'mt-6 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} pt-6', [
                  label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                    Component.text('Set Vehicle Pickup Location'),
                  ]),
                  PsgcPlaceFields(state: component.appState),
                  MapPickerComponent(state: component.appState),
                ]),
              ],
            div(classes: 'rw-sep', []),
            ...[
                // Step 3: Photos & Legal
                h3(classes: 'text-lg font-bold mb-4', [Component.text('Photos & Legal Terms')]),
                div(classes: 'space-y-4 mb-6', [
                  div(classes: 'grid grid-cols-3 gap-3', [
                    for (int i = 0; i < _imageUrls.length; i++)
                      _photoUploadPlaceholder(
                        i == 0
                            ? 'Interior'
                            : i == 1
                            ? 'Front'
                            : i == 2
                            ? 'Back'
                            : 'Extra Photo ${i - 2}',
                        _imageUrls[i],
                        i,
                        isDark,
                      ),
                  ]),
                  button(
                    classes:
                        'px-4 py-2.5 rounded-xl font-bold text-xs flex items-center justify-center gap-2 border '
                        '${isDark ? "border-zinc-700 hover:bg-zinc-800 bg-zinc-800/30 text-purple-400 hover:text-purple-300" : "border-zinc-300 hover:bg-zinc-50 bg-zinc-50/20 text-purple-600 hover:text-purple-700"} transition-all cursor-pointer',
                    events: {
                      'click': (_) {
                        setState(() {
                          _imageUrls.add('');
                          _isUploadingImage.add(false);
                        });
                      },
                    },
                    [
                      lIcon('plus', cls: 'w-4 h-4'),
                      Component.text('Add More Photos'),
                    ],
                  ),
                ]),

                div(classes: 'mb-4', [
                  label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                    Component.text('Contract Type'),
                  ]),
                  select(
                    classes:
                        'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                    events: {'change': (e) => setState(() => _contractType = getInputValue(e.target))},
                    [
                      option(value: 'Tranyx Standard', selected: _contractType == 'Tranyx Standard', [
                        Component.text('Tranyx Standard'),
                      ]),
                      option(value: 'Custom Contract', selected: _contractType == 'Custom Contract', [
                        Component.text('Custom Contract'),
                      ]),
                    ],
                  ),
                ]),

                if (_contractType == 'Standard' || _contractType == 'Tranyx Standard') ...[
                  div(
                    classes: 'p-4 rounded-xl border border-zinc-200 dark:border-zinc-800 bg-zinc-50 dark:bg-zinc-900/50',
                    [
                      div(classes: 'flex items-center justify-between mb-2', [
                        div(classes: 'flex items-center gap-2', [
                          lIcon('file-text', cls: 'w-5 h-5 text-purple-600 dark:text-purple-400'),
                          span(classes: 'font-bold text-sm', [Component.text('Standard Vehicle Rental Agreement')]),
                        ]),
                        button(
                          classes:
                              'text-xs text-purple-600 dark:text-purple-400 font-bold hover:underline bg-transparent border-0 cursor-pointer',
                          events: {'click': (_) => setState(() => _showPreview = !_showPreview)},
                          [Component.text(_showPreview ? 'Hide Terms' : 'View Full Terms')],
                        ),
                      ]),
                      if (_showPreview)
                        ContractViewerComponent(
                          appState: component.appState,
                          contractType: _contractType,
                          customTerms: _customTerms,
                          vehicleRental: VehicleRental(
                            id: _rentalId ?? '',
                            hostId: '',
                            hostName: component.appState.userProfile?.name ?? 'Owner',
                            brand: _brand,
                            model: _model,
                            year: int.tryParse(_year) ?? 2022,
                            plateNumber: _plateNumber,
                            type: _selectedType,
                            vehicleValue: double.tryParse(_vehicleValue) ?? 0,
                            ltoCrNumber: _ltoCrNumber.trim().isNotEmpty ? _ltoCrNumber.trim() : 'PENDING',
                            ltoOrNumber: _ltoOrNumber.trim().isNotEmpty ? _ltoOrNumber.trim() : 'PENDING',
                            insuranceProvider: _insuranceProvider.trim().isNotEmpty ? _insuranceProvider.trim() : 'N/A',
                            insurancePolicyNumber: _insurancePolicyNumber.trim().isNotEmpty ? _insurancePolicyNumber.trim() : 'N/A',
                            contractType: 'Tranyx Standard',
                            contractTerms: '',
                            price12h: double.tryParse(_price12h) ?? 0,
                            priceDaily: double.tryParse(_priceDaily) ?? 0,
                            priceWeekly: double.tryParse(_priceWeekly) ?? 0,
                            priceMonthly: double.tryParse(_priceMonthly) ?? 0,
                            extensionRatePerHour: double.tryParse(_extensionPenaltyPerHour) ?? 0,
                            latePenaltyRatePerHour: double.tryParse(_extensionPenaltyPerHour) ?? 0,
                            carWashFee: VehiclePricingRules.parseAddonFee(_carWashFee),
                            deliveryFee: VehiclePricingRules.parseAddonFee(_deliveryFee),
                            status: 'Available',
                            fuelType: _fuelType,
                            transmission: _transmission,
                            pickupAddress: _pickupAddress.isNotEmpty ? _pickupAddress : component.appState.pickupAddress,
                            pickupLat: _pickupLat ?? component.appState.pickupLat ?? 0.0,
                            pickupLng: _pickupLng ?? component.appState.pickupLng ?? 0.0,
                            createdAt: DateTime.now(),
                            interiorPhotoUrl: '',
                            frontPhotoUrl: '',
                            backPhotoUrl: '',
                          ),
                        ),
                    ],
                  ),
                ] else ...[
                  div(classes: 'mt-4 space-y-3', [
                    div(classes: 'flex items-center justify-between', [
                      label(classes: 'block text-sm font-semibold ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                        Component.text('Custom Contract & Rental Terms'),
                      ]),
                      span(classes: 'text-xs text-zinc-500', [
                        Component.text('PDF Document or Plain Text'),
                      ]),
                    ]),

                    // If a PDF is attached, display the clean, interactive Document Card
                    if (CustomContractHelper.isCustomPdf(_customTerms)) ...[
                      div(
                        classes:
                            'p-4 rounded-2xl border flex flex-col sm:flex-row items-start sm:items-center justify-between gap-3 '
                            '${isDark ? "bg-zinc-900 border-zinc-800" : "bg-zinc-50 border-zinc-200"}',
                        [
                          div(classes: 'flex items-center gap-3 min-w-0', [
                            div(classes: 'p-2.5 rounded-xl bg-red-500/10 text-red-400 shrink-0 border border-red-500/20', [
                              lIcon('file-text', cls: 'w-6 h-6'),
                            ]),
                            div(classes: 'min-w-0', [
                              p(classes: 'text-[11px] font-bold uppercase text-purple-400', [
                                Component.text('Attached PDF Contract'),
                              ]),
                              p(classes: 'text-sm font-bold truncate ${isDark ? "text-white" : "text-zinc-900"}', [
                                Component.text(_uploadedFileName ?? CustomContractHelper.extractFileName(_customTerms)),
                              ]),
                              p(classes: 'text-[11px] text-zinc-500', [
                                Component.text(
                                  _uploadedFileSize != null
                                      ? CustomContractHelper.formatFileSize(_uploadedFileSize!)
                                      : 'PDF Document Ready',
                                ),
                              ]),
                            ]),
                          ]),
                          div(classes: 'flex items-center gap-2 w-full sm:w-auto shrink-0', [
                            button(
                              classes:
                                  'px-3 py-1.5 rounded-xl text-xs font-bold bg-purple-600 hover:bg-purple-700 text-white transition-colors flex items-center gap-1.5 cursor-pointer border-0',
                              events: {
                                'click': (_) => component.appState.openPdfViewer(
                                      CustomContractHelper.extractPdfSource(_customTerms),
                                      _uploadedFileName ?? CustomContractHelper.extractFileName(_customTerms),
                                    ),
                              },
                              [lIcon('eye', cls: 'w-3.5 h-3.5'), Component.text('View')],
                            ),
                            label(
                              classes:
                                  'px-3 py-1.5 rounded-xl text-xs font-bold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-zinc-300" : "border-zinc-300 hover:bg-zinc-100 text-zinc-700"} cursor-pointer transition-colors',
                              attributes: {'for': 'edit-vehicle-contract-upload'},
                              [Component.text('Replace PDF')],
                            ),
                            button(
                              classes:
                                  'p-2 rounded-xl hover:bg-red-500/10 text-zinc-400 hover:text-red-400 transition-colors border-0 cursor-pointer',
                              events: {
                                'click': (_) {
                                  setState(() {
                                    _customTerms = '';
                                    _uploadedFileName = null;
                                    _uploadedFileSize = null;
                                  });
                                },
                              },
                              [lIcon('trash-2', cls: 'w-4 h-4')],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ] else ...[
                      // Upload PDF Box
                      div(
                        classes:
                            'p-5 rounded-2xl border-2 border-dashed flex flex-col items-center justify-center text-center gap-2 '
                            '${isDark ? "border-zinc-700 bg-zinc-900/40" : "border-zinc-300 bg-zinc-50"}',
                        [
                          div(classes: 'p-3 rounded-2xl bg-purple-500/10 text-purple-400', [
                            lIcon('file-text', cls: 'w-7 h-7'),
                          ]),
                          p(classes: 'text-sm font-bold ${isDark ? "text-white" : "text-zinc-900"}', [
                            Component.text('Upload Custom Contract (PDF)'),
                          ]),
                          p(classes: 'text-xs text-zinc-400 max-w-sm', [
                            Component.text('Upload your official rental agreement document. Accepted format: .pdf (Max 700 KB).'),
                          ]),
                          label(
                            classes:
                                'mt-2 px-4 py-2 rounded-xl text-xs font-bold bg-purple-600 hover:bg-purple-700 text-white cursor-pointer transition-colors flex items-center gap-2 shadow-lg shadow-purple-500/20',
                            attributes: {'for': 'edit-vehicle-contract-upload'},
                            [
                              lIcon('upload', cls: 'w-4 h-4'),
                              Component.text('Choose PDF Document'),
                            ],
                          ),
                        ],
                      ),

                      div(classes: 'text-center py-1', [
                        span(classes: 'text-xs text-zinc-500', [Component.text('— OR enter plain text terms below —')]),
                      ]),

                      textarea(
                        classes:
                            'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors h-32 resize-none text-sm',
                        attributes: {'placeholder': 'Enter specific rules, conditions, fuel policies, etc.'},
                        events: {'input': (e) => setState(() => _customTerms = getInputValue(e.target))},
                        [Component.text(_customTerms)],
                      ),
                    ],

                    // Hidden file input with strict validation
                    input(
                      type: InputType.file,
                      classes: 'hidden',
                      attributes: {
                        'id': 'edit-vehicle-contract-upload',
                        'accept': '.pdf,application/pdf',
                        'style': 'display: none;',
                      },
                      events: {
                        'change': (e) {
                          final targetObj = e.target as JSObject?;
                          if (targetObj != null && targetObj.hasProperty('files'.toJS).toDart) {
                            final filesObj = targetObj.getProperty<JSObject>('files'.toJS);
                            if (filesObj.hasProperty('length'.toJS).toDart) {
                              final len = (filesObj.getProperty('length'.toJS) as JSNumber).toDartInt;
                              if (len > 0) {
                                final file = filesObj.callMethod<JSObject?>('item'.toJS, 0.toJS);
                                if (file != null) {
                                  final name = (file.getProperty('name'.toJS) as JSString).toDart;
                                  final lowerName = name.toLowerCase();

                                  String mimeType = '';
                                  if (file.hasProperty('type'.toJS).toDart) {
                                    mimeType = (file.getProperty('type'.toJS) as JSString?)?.toDart.toLowerCase() ?? '';
                                  }

                                  // Strict PDF-only check
                                  final bool isPdfMime = mimeType.isEmpty || mimeType == 'application/pdf' || mimeType == 'application/x-pdf';
                                  final bool isPdfExt = lowerName.endsWith('.pdf');

                                  if (!isPdfExt || !isPdfMime) {
                                    if (targetObj.hasProperty('value'.toJS).toDart) {
                                      targetObj.setProperty('value'.toJS, ''.toJS);
                                    }
                                    setState(() => _error = 'Invalid file type. Only authentic PDF documents (.pdf) are allowed.');
                                    return;
                                  }

                                  final size = (file.getProperty('size'.toJS) as JSNumber).toDartInt;
                                  if (size > kLeasePdfMaxBytes) {
                                    if (targetObj.hasProperty('value'.toJS).toDart) {
                                      targetObj.setProperty('value'.toJS, ''.toJS);
                                    }
                                    setState(() => _error = 'This PDF is too large (${CustomContractHelper.formatFileSize(size)}). Lease PDFs are limited to ${formatPdfLimit()} — compress it or upload a shorter version.');
                                    return;
                                  }

                                  final reader = web.FileReader();
                                  reader.readAsDataURL(file as web.Blob);
                                  reader.onLoadEnd.listen((_) {
                                    final jsResult = reader.result;
                                    String dataUrl = '';
                                    if (jsResult != null) {
                                      try {
                                        dataUrl = (jsResult as JSString).toDart;
                                      } catch (_) {
                                        dataUrl = jsResult.toString();
                                      }
                                    }

                                    // Magic byte check for PDF (%PDF base64 begins with JVBERi)
                                    if (!isSafePdfDataUrl(dataUrl)) {
                                      if (targetObj.hasProperty('value'.toJS).toDart) {
                                        targetObj.setProperty('value'.toJS, ''.toJS);
                                      }
                                      setState(() => _error = 'File content is not a valid PDF document. Only authentic PDF files (.pdf) are permitted.');
                                      return;
                                    }

                                    final docId = 'doc_contract_${DateTime.now().millisecondsSinceEpoch}';

                                    // Cache in memory for instant previewing
                                    PdfViewerModalComponent.cachePdfSource(docId, dataUrl);

                                    // Asynchronously store document in contract_documents
                                    component.appState.firestore.setDocument('contract_documents/$docId', {
                                      'id': docId,
                                      'hostId': component.appState.userProfile?.uid ?? '',
                                      'listingType': 'vehicle',
                                      'fileName': name,
                                      'fileSize': size,
                                      'mimeType': 'application/pdf',
                                      'uploadedAt': DateTime.now().millisecondsSinceEpoch,
                                      'dataUrl': dataUrl,
                                    }).catchError((Object e) {
                                    if (!mounted) return;
                                    setState(() {
                                      _uploadedFileName = null;
                                      _customTerms = '';
                                      _error = 'Could not save the lease PDF, so it was not attached. Please try again.';
                                    });
                                  });

                                    setState(() {
                                      _error = null;
                                      _uploadedFileName = name;
                                      _uploadedFileSize = size;
                                      _customTerms = CustomContractHelper.formatCleanTerms(
                                        fileName: name,
                                        documentId: docId,
                                      );
                                    });
                                  });
                                }
                              }
                            }
                          }
                        },
                      },
                    ),
                  ]),
                ],
              ],
            ]),

            // Footer
            div(
              classes:
                  'p-6 border-t ${isDark ? "border-zinc-800" : "border-zinc-100"} flex flex-col gap-4',
              [
                if (_error != null)
                  div(
                    classes: 'p-4 rounded-xl bg-red-500/10 border border-red-500/20 text-red-500 text-sm font-medium',
                    [Component.text(_error!)],
                  ),
                div(classes: 'flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3 w-full', [
                  if (_multiStep && _step > 1)
                    button(
                      classes:
                          'w-full sm:w-auto px-6 py-3 sm:py-2 rounded-xl font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-zinc-300" : "border-zinc-300 hover:bg-zinc-50 text-zinc-700"} transition-colors cursor-pointer bg-transparent',
                      events: {
                        'click': (e) {
                          final prevStep = _step - 1;
                          setState(() => _step = prevStep);
                          _onEnterStep(prevStep);
                        },
                      },
                      [Component.text('Back')],
                    )
                  else
                    div(classes: 'hidden sm:block', []),

                  if (_multiStep && _step < 3)
                    button(
                      classes:
                          'w-full sm:w-auto px-8 py-3 sm:py-2 rounded-xl font-bold text-white logo-gradient hover:opacity-90 transition-opacity border-0 outline-none cursor-pointer',
                      events: {'click': (e) => _handleNext()},
                      [Component.text('Continue')],
                    )
                  else
                    button(
                      classes:
                          'w-full sm:w-auto px-8 py-3.5 sm:py-2 rounded-xl font-bold text-white bg-indigo-600 hover:bg-indigo-700 transition-colors flex items-center justify-center gap-2 border-0 outline-none cursor-pointer shadow-lg shadow-indigo-500/20 text-base sm:text-sm',
                      events: {'click': (e) => _publish()},
                      disabled: _isSubmitting,
                      [
                        if (_isSubmitting) lIcon('loader', cls: 'w-4 h-4 animate-spin'),
                        Component.text(_isSubmitting ? 'Saving Changes...' : 'Save Changes'),
                      ],
                    ),
                ]),
              ],
            ),
          ],
        ),
      ],
    );
  }

  String? _addonFeeError() {
    return VehiclePricingRules.addonFeeError('Car Wash Fee', _carWashFee) ??
        VehiclePricingRules.addonFeeError('Delivery Fee', _deliveryFee);
  }

  String? _evSpecsError() {
    return EvSpecs.validate(
      required: EvSpecs.needsSpecs(_selectedType, _fuelType),
      batteryKwh: _batteryKwh,
      rangeKm: _rangeKm,
      connector: _connector,
      maxAcKw: _maxAcKw,
      maxDcKw: _maxDcKw,
      motorPowerKw: _motorPowerKw,
      drivetrain: _drivetrain,
    );
  }

  Map<String, dynamic>? _evSpecsMap() {
    return EvSpecs.toMap(
      required: EvSpecs.needsSpecs(_selectedType, _fuelType),
      batteryKwh: _batteryKwh,
      rangeKm: _rangeKm,
      connector: _connector,
      maxAcKw: _maxAcKw,
      maxDcKw: _maxDcKw,
      motorPowerKw: _motorPowerKw,
      drivetrain: _drivetrain,
    );
  }

  Component _evSpecFields(bool isDark) {
    return div(
      classes: 'mt-4 mb-4 p-4 rounded-xl border ${isDark ? "bg-zinc-800/30 border-zinc-700" : "bg-emerald-50 border-emerald-200"}',
      [
        p(classes: 'text-sm font-semibold mb-1 ${isDark ? "text-emerald-300" : "text-emerald-800"}', [
          Component.text('Electric vehicle specs'),
        ]),
        p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-600"} mb-3', [
          Component.text('Battery, range, and charging port are required so renters can see them. The rest are optional.'),
        ]),
        div(classes: 'grid grid-cols-1 md:grid-cols-2 gap-4', [
          _inputField('Battery capacity (kWh)', _batteryKwh, (v) => setState(() => _batteryKwh = v), isDark, placeholder: 'e.g. 60.5'),
          _inputField('Range per full charge (km)', _rangeKm, (v) => setState(() => _rangeKm = v), isDark, placeholder: 'e.g. 420'),
          _selectField('Charging port', _connector, EvSpecs.connectors, false, (v) => setState(() => _connector = v), isDark, placeholder: 'Select port'),
          _inputField('Max AC charging (kW, optional)', _maxAcKw, (v) => setState(() => _maxAcKw = v), isDark, placeholder: 'e.g. 11'),
          _inputField('Max DC fast charging (kW, optional)', _maxDcKw, (v) => setState(() => _maxDcKw = v), isDark, placeholder: 'e.g. 150'),
          _inputField('Motor power (kW, optional)', _motorPowerKw, (v) => setState(() => _motorPowerKw = v), isDark, placeholder: 'e.g. 150'),
          _selectField('Drivetrain (optional)', _drivetrain, EvSpecs.drivetrains, false, (v) => setState(() => _drivetrain = v), isDark, placeholder: 'Select drivetrain'),
        ]),
      ],
    );
  }

  String _feeFieldText(double n) {
    return n == n.truncateToDouble() ? n.toStringAsFixed(0) : n.toString();
  }

  Component _inputField(
    String labelText,
    String val,
    Function(String) onChanged,
    bool isDark, {
    String placeholder = '',
    InputType type = InputType.text,
  }) {
    return div(classes: 'mb-4', [
      label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
        Component.text(labelText),
      ]),
      input(
        type: type,
        classes:
            'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
        attributes: {'value': val, 'placeholder': placeholder},
        events: {'input': (e) => onChanged(getInputValue(e.target))},
      ),
    ]);
  }

  Component _selectField(
    String labelText,
    String val,
    List<String> optionsList,
    bool disabled,
    Function(String) onChanged,
    bool isDark, {
    String placeholder = '',
  }) {
    return div(classes: 'mb-4', [
      label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
        Component.text(labelText),
      ]),
      select(
        classes:
            'w-full p-3 rounded-xl border ${disabled ? "opacity-50 cursor-not-allowed " : ""}${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
        attributes: disabled ? {'disabled': 'true'} : {},
        events: {'change': (e) => onChanged(getInputValue(e.target))},
        [
          option(value: '', selected: val.isEmpty, [Component.text(placeholder)]),
          for (final opt in optionsList) option(value: opt, selected: val == opt, [Component.text(opt)]),
        ],
      ),
    ]);
  }

  void _handleFileSelected(web.Event event, int index) async {
    try {
      final files = await readFilesFromEvent(event);
      if (files.isEmpty) return;

      setState(() {
        _isUploadingImage[index] = true;
        _error = null;
      });

      final file = files.first;
      final token = SessionStorage.idToken;
      final url = await ImgBBService(
        currentFirebaseConfig,
        idToken: token,
        onTokenRefresh: component.appState.handleTokenRefresh,
      ).uploadImageBytes(file.bytes, file.name);

      if (url != null) {
        setState(() {
          _imageUrls[index] = url;
        });
      } else {
        setState(() {
          _error = 'Failed to upload image. Please try again.';
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Error uploading image: $e';
      });
    } finally {
      setState(() {
        _isUploadingImage[index] = false;
      });
    }
  }

  Component _photoUploadPlaceholder(String labelText, String currentUrl, int index, bool isDark) {
    final isUploading = _isUploadingImage[index];

    return div(
      classes:
          'relative aspect-video rounded-2xl overflow-hidden border border-dashed group ${isDark ? "border-zinc-800 bg-zinc-900/30" : "border-zinc-200 bg-zinc-50/50"}',
      [
        input(
          type: InputType.file,
          classes: 'hidden',
          attributes: {
            'id': 'file-input-edit-veh-$index',
            'accept': 'image/*',
            'style': 'display: none;',
          },
          events: {
            'change': (e) {
              _handleFileSelected(e, index);
            },
          },
        ),

        if (currentUrl.isNotEmpty) ...[
          img(
            src: currentUrl,
            classes: 'w-full h-full object-cover',
            attributes: {'alt': labelText},
          ),
          div(
            classes:
                'absolute inset-0 bg-black/60 opacity-0 group-hover:opacity-100 transition-opacity flex items-center justify-center gap-4 z-20',
            [
              button(
                classes:
                    'p-2 rounded-full bg-white/20 hover:bg-white/40 text-white transition-colors cursor-pointer border-none outline-none',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    e.preventDefault();
                    component.appState.showFullScreenPhoto(currentUrl);
                  }
                },
                [lIcon('eye', cls: 'w-5 h-5')],
              ),
              label(
                classes:
                    'p-2 rounded-full bg-white/20 hover:bg-white/40 text-white transition-colors cursor-pointer',
                attributes: {
                  'for': 'file-input-edit-veh-$index',
                },
                [lIcon('edit-2', cls: 'w-5 h-5')],
              ),
              button(
                classes:
                    'p-2 rounded-full bg-red-600/80 hover:bg-red-600 text-white transition-colors cursor-pointer border-none outline-none',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    e.preventDefault();
                    setState(() {
                      if (index >= 3) {
                        _imageUrls.removeAt(index);
                        _isUploadingImage.removeAt(index);
                      } else {
                        _imageUrls[index] = '';
                      }
                    });
                  }
                },
                [lIcon('trash-2', cls: 'w-5 h-5')],
              ),
            ],
          ),
        ] else ...[
          label(
            classes:
                'w-full h-full flex flex-col items-center justify-center cursor-pointer transition-colors hover:opacity-90',
            attributes: {
              'for': 'file-input-edit-veh-$index',
            },
            [
              lIcon('camera', cls: 'w-6 h-6 mb-2 ${isDark ? "text-zinc-500" : "text-zinc-400"}'),
              p(classes: 'text-xs font-semibold ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                Component.text(labelText),
              ]),
            ],
          ),
        ],

        if (isUploading)
          div(
            classes:
                'absolute inset-0 bg-black/60 flex flex-col items-center justify-center text-white backdrop-blur-[2px] z-30 animate-fade-in',
            [
              lIcon('loader', cls: 'w-6 h-6 animate-spin mb-2 text-purple-400'),
              p(classes: 'text-xs font-semibold', [Component.text('Uploading...')]),
            ],
          ),
      ],
    );
  }

  bool _isValidPhilippinePlate(String plate) {
    final clean = plate.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    final carOld = RegExp(r'^[A-Z]{3}\d{3}$');
    final carNew = RegExp(r'^[A-Z]{3}\d{4}$');
    final mcOld = RegExp(r'^[A-Z]{2}\d{4}$');
    final mcNew = RegExp(r'^[A-Z]{2}\d{5}$');
    final mvFile = RegExp(r'^\d{4}-\d{7,}$');
    return carOld.hasMatch(clean) ||
        carNew.hasMatch(clean) ||
        mcOld.hasMatch(clean) ||
        mcNew.hasMatch(clean) ||
        mvFile.hasMatch(plate.trim());
  }

  String _formatPlateNumber(String val) {
    final cleaned = val.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (cleaned.length <= 3) return cleaned;
    if (cleaned.length <= 7) {
      return '${cleaned.substring(0, 3)}-${cleaned.substring(3)}';
    }
    return val.toUpperCase();
  }

  String _formatLicenseNumber(String val) {
    final cleaned = val.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.length > 11) {
      final limited = cleaned.substring(0, 11);
      return _insertLicenseHyphens(limited);
    }
    return _insertLicenseHyphens(cleaned);
  }

  String _insertLicenseHyphens(String val) {
    if (val.length <= 3) return val;
    if (val.length <= 5) {
      return '${val.substring(0, 3)}-${val.substring(3)}';
    }
    return '${val.substring(0, 3)}-${val.substring(3, 5)}-${val.substring(5)}';
  }
}

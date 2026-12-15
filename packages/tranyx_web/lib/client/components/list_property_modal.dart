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

class ListPropertyModalComponent extends StatefulComponent {
  final TranyxAppState appState;
  const ListPropertyModalComponent({required this.appState, super.key});

  @override
  State<ListPropertyModalComponent> createState() => _ListPropertyModalState();
}

class _ListPropertyModalState extends State<ListPropertyModalComponent> {
  int _step = 1;

  @override
  void initState() {
    super.initState();
    component.appState.pickupAddress = '';
    component.appState.pickupLat = null;
    component.appState.pickupLng = null;
  }

  // Form Fields
  PropertyType _selectedType = PropertyType.house;
  PropertyCategory _selectedCategory = PropertyCategory.residential;
  String _title = '';
  String _description = '';
  final List<String> _amenities = [];

  // Pricing
  String _priceDaily = '';
  String _priceWeekly = '';
  String _priceMonthly = '';
  DepositType _depositType = DepositType.fixed;
  String _depositValue = '1000';
  String _advanceAmount = '0';

  // Location
  String _address = '';
  double? _latitude;
  double? _longitude;

  String _contractType = 'Tranyx Standard';
  String _customTerms = '';
  String? _uploadedFileName;
  int? _uploadedFileSize;
  bool _showPreview = false;

  // Images
  final List<String> _imageUrls = ['', '']; // Requires Interior, Front/Exterior
  final List<bool> _isUploadingImage = [false, false];
  final List<String> _extraImageUrls = [];
  final List<bool> _isUploadingExtraImage = [];

  bool _isSubmitting = false;
  String? _error;

  final List<String> _amenitiesList = ['WiFi', 'Aircon', 'Parking', 'Furnished', 'Gym', 'Swimming Pool'];

  void _submit() async {
    final mapAddress = component.appState.pickupAddress;
    final mapLat = component.appState.pickupLat;
    final mapLng = component.appState.pickupLng;

    if (mapAddress.isEmpty) {
      setState(() => _error = 'Please select and confirm property location on the map (Step 2).');
      return;
    }

    _address = mapAddress;
    _latitude = mapLat;
    _longitude = mapLng;

    if (_title.trim().isEmpty || _description.trim().isEmpty) {
      setState(() => _error = 'Please fill out property title and description.');
      return;
    }

    if (component.appState.checkProfanity(_title) ||
        component.appState.checkProfanity(_description) ||
        (_contractType == 'Custom Contract' && component.appState.checkProfanity(_customTerms))) {
      setState(
        () => _error =
            'Your title, description, or custom terms contain inappropriate language. Please review and try again.',
      );
      return;
    }

    final daily = double.tryParse(_priceDaily) ?? 0.0;
    final weekly = double.tryParse(_priceWeekly) ?? 0.0;
    final monthly = double.tryParse(_priceMonthly) ?? 0.0;

    final pricingValidation = PropertyPricingRules.validate(
      priceDaily: daily,
      priceWeekly: weekly,
      priceMonthly: monthly,
    );
    if (!pricingValidation.isValid) {
      setState(() => _error = pricingValidation.errorMessage);
      return;
    }

    if (_contractType == 'Custom Contract' && _customTerms.trim().isEmpty) {
      setState(() => _error = 'Please enter your custom contract terms.');
      return;
    }

    if (_imageUrls[0].isEmpty) {
      setState(() => _error = 'Please upload the Interior photo (Required).');
      return;
    }
    if (_imageUrls[1].isEmpty) {
      setState(() => _error = 'Please upload the Front/Exterior photo (Required).');
      return;
    }

    final finalPhotos = [
      _imageUrls[0],
      _imageUrls[1],
      ..._extraImageUrls,
    ];

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final hostId = component.appState.userProfile?.uid;
      if (hostId == null) throw FirebaseException('Not logged in', 403);

      final user = component.appState.userProfile;
      if (user == null) throw Exception('User profile not loaded.');

      final currentToken = SessionStorage.idToken;
      if (currentToken == null || currentToken.isEmpty) {
        await component.appState.handleTokenRefresh();
      }

      final dVal = double.tryParse(_depositValue) ?? 0.0;
      final advanceAmt = double.tryParse(_advanceAmount) ?? 0.0;

      final allowedDurations = <String>[];
      if (daily > 0) allowedDurations.add('DAILY');
      if (weekly > 0) allowedDurations.add('WEEKLY');
      if (monthly > 0) allowedDurations.add('MONTHLY');
      if (allowedDurations.isEmpty) allowedDurations.addAll(['DAILY', 'WEEKLY', 'MONTHLY']);

      final property = PropertyRental(
        id: '',
        hostId: hostId,
        hostName: user.name,
        hostPhotoUrl: user.photoUrl,
        title: _title.trim(),
        description: _description.trim(),
        type: _selectedType,
        category: _selectedCategory,
        priceMonthly: monthly,
        priceWeekly: weekly,
        priceDaily: daily,
        depositMonths: monthly > 0 && _depositType == DepositType.fixed ? (dVal / monthly).round() : 0,
        securityDepositAmount: _depositType == DepositType.fixed ? dVal : null,
        advanceAmount: advanceAmt,
        depositType: _depositType,
        depositValue: dVal,
        isListingFeeWaived: true,
        allowedDurations: allowedDurations,
        address: _address,
        latitude: _latitude ?? 14.5995,
        longitude: _longitude ?? 120.9842,
        photoUrls: finalPhotos,
        amenities: _amenities,
        status: 'Available',
        contractType: _contractType,
        contractTerms: _contractType == 'Custom Contract' ? _customTerms : 'Standard P2P Lease terms',
        createdAt: DateTime.now(),
        allowChat: false,
      );

      // Create property listing
      await component.appState.firestore.createPropertyRental(property, area: component.appState.areaCodeFields());

      // Reload profile & transactions promptly
      await component.appState.loadUserProfile();
      await component.appState.loadTransactions();

      // Close modal
      component.appState.setState(() {
        component.appState.showListPropertyModal = false;
      });
    } catch (e) {
      setState(() {
        _isSubmitting = false;
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }
  }

  void _handleNext() {
    setState(() => _error = null);

    if (_step == 1) {
      if (_title.trim().isEmpty) {
        setState(() => _error = 'Please enter a listing title.');
        return;
      }
      if (_description.trim().isEmpty) {
        setState(() => _error = 'Please enter a description.');
        return;
      }
    } else if (_step == 2) {
      final daily = double.tryParse(_priceDaily) ?? 0.0;
      final weekly = double.tryParse(_priceWeekly) ?? 0.0;
      final monthly = double.tryParse(_priceMonthly) ?? 0.0;

      final pricingValidation = PropertyPricingRules.validate(
        priceDaily: daily,
        priceWeekly: weekly,
        priceMonthly: monthly,
      );
      if (!pricingValidation.isValid) {
        setState(() => _error = pricingValidation.errorMessage);
        return;
      }
      if (component.appState.areaCityCode.isEmpty) {
        setState(() => _error = 'Choose the province and city for this property.');
        return;
      }
      if (component.appState.areaBarangayRequired && component.appState.areaBarangayCode.isEmpty) {
        setState(() => _error = 'Choose the barangay for this property.');
        return;
      }
      if (component.appState.pickupAddress.isEmpty) {
        setState(() => _error = 'Please select and confirm property location on the map.');
        return;
      }
      _address = component.appState.pickupAddress;
      _latitude = component.appState.pickupLat;
      _longitude = component.appState.pickupLng;
    }

    setState(() => _step++);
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
        div(classes: 'inline-flex p-1 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-800" : "bg-white border-[#e4e4e7]"}', [
          for (final opt in const [('Vehicle', 'vehicle'), ('Property', 'property')])
            button(
              classes:
                  'h-9 px-4 text-sm font-semibold rounded-lg border-0 cursor-pointer transition-colors '
                  '${opt.$2 == 'property' ? (isDark ? "bg-zinc-800 text-white shadow-sm" : "bg-[#f4f4f5] text-[#18181b] shadow-sm") : (isDark ? "bg-transparent text-zinc-400" : "bg-transparent text-[#52525b]")}',
              attributes: {'type': 'button', 'aria-pressed': opt.$2 == 'property' ? 'true' : 'false'},
              events: {
                'click': (_) {
                  if (opt.$2 == 'property') return;
                  component.appState.setState(() {
                    component.appState.showListVehicleModal = opt.$2 == 'vehicle';
                    component.appState.showListPropertyModal = opt.$2 == 'property';
                  });
                },
              },
              [Component.text(opt.$1)],
            ),
        ]),
      h1(
        classes: 'm-0 text-[28px] md:text-[32px] leading-10 font-bold tracking-tight ${isDark ? "text-zinc-50" : "text-[#18181b]"}',
        [Component.text('Listing wizard')],
      ),
      p(classes: 'm-0 text-[15px] leading-[22px] ${isDark ? "text-zinc-400" : "text-[#52525b]"}', [
        Component.text('List or edit a vehicle and a property — one page per listing, publish when ready.'),
      ]),
    ]);
  }

  @override
  Component build(BuildContext context) {
    if (!component.appState.showListPropertyModal) return div([]);
    final isDark = component.appState.isDark;

    return div(classes: 'rw-page animate-fade-in', [
      _pageHead(isDark),
      div(
        classes:
            'rw-wizard rw-wizard-page w-full max-w-3xl mx-auto rounded-3xl relative flex flex-col ${isDark ? "bg-zinc-900 border border-zinc-800 text-white" : "bg-white text-zinc-900"}',
        [
          // Header
          div(
            classes:
                'flex items-center justify-between p-6 border-b ${isDark ? "bg-zinc-900/90 border-zinc-800" : "bg-white/90 border-zinc-100"} backdrop-blur-md',
            [
              div([
                span(classes: 'rw-badge', [Component.text('List / Edit property')]),
                h2(classes: 'text-2xl font-bold', [Component.text('List a Property')]),
                p(classes: 'text-sm ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                  Component.text('Details, amenities, pricing, map location and lease template on one page.'),
                ]),
              ]),
              button(
                classes: 'p-2 rounded-full hover:bg-zinc-100 dark:hover:bg-zinc-800 transition-colors',
                events: {
                  'click': (_) => component.appState.setState(() => component.appState.showListPropertyModal = false),
                },
                [lIcon('x', cls: 'w-6 h-6')],
              ),
            ],
          ),

          // Body
          div(classes: 'p-6 flex-1 space-y-6', [
            ...[
              // Step 1: Specifications
              h3(classes: 'text-lg font-bold mb-4', [Component.text('Property Details')]),

              div(classes: 'grid grid-cols-2 gap-4 mb-4', [
                div([
                  label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                    Component.text('Property Category'),
                  ]),
                  select(
                    classes:
                        'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none cursor-pointer',
                    events: {
                      'change': (e) {
                        setState(() {
                          _selectedCategory = PropertyCategory.values.firstWhere(
                            (c) => c.name == getInputValue(e.target),
                          );
                          // Auto-select first type that belongs to the new category
                          _selectedType = PropertyType.values.firstWhere((t) => t.category == _selectedCategory);
                        });
                      },
                    },
                    [
                      for (final c in PropertyCategory.values)
                        option(value: c.name, selected: _selectedCategory == c, [Component.text(c.label)]),
                    ],
                  ),
                ]),

                div([
                  label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                    Component.text('Property Type'),
                  ]),
                  select(
                    classes:
                        'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none cursor-pointer',
                    events: {
                      'change': (e) {
                        setState(() {
                          _selectedType = PropertyType.values.firstWhere((t) => t.name == getInputValue(e.target));
                        });
                      },
                    },
                    [
                      for (final t in PropertyType.values.where((t) => t.category == _selectedCategory))
                        option(value: t.name, selected: _selectedType == t, [Component.text(t.label)]),
                    ],
                  ),
                ]),
              ]),

              _inputField(
                'Listing Title',
                _title,
                (v) => setState(() => _title = v),
                isDark,
                placeholder: 'e.g. Cozy 1BR Condo with Balcony in BGC',
              ),

              div(classes: 'mb-4', [
                label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                  Component.text('Description'),
                ]),
                textarea(
                  classes:
                      'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors h-28 resize-none',
                  attributes: {
                    'placeholder': 'Provide details about the space, proximity to key locations, house rules...',
                  },
                  events: {'input': (e) => setState(() => _description = getInputValue(e.target))},
                  [Component.text(_description)],
                ),
              ]),

              // Amenities Checklist
              div(classes: 'mb-4', [
                label(classes: 'block text-sm font-semibold mb-3 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                  Component.text('Amenities'),
                ]),
                div(classes: 'grid grid-cols-2 md:grid-cols-3 gap-3', [
                  for (final amenity in _amenitiesList)
                    label(
                      classes:
                          'flex items-center gap-2.5 p-3 rounded-xl border cursor-pointer transition-colors ${_amenities.contains(amenity) ? "border-purple-500/40 bg-purple-500/10 text-purple-400 font-semibold" : (isDark ? "border-zinc-800 hover:border-zinc-700 text-zinc-400" : "border-zinc-200 hover:border-zinc-300 text-zinc-600")}',
                      [
                        input(
                          type: InputType.checkbox,
                          classes: 'hidden',
                          checked: _amenities.contains(amenity),
                          onChange: (val) {
                            setState(() {
                              if (val == true) {
                                _amenities.add(amenity);
                              } else {
                                _amenities.remove(amenity);
                              }
                            });
                          },
                        ),
                        lIcon(
                          amenity == 'WiFi'
                              ? 'wifi'
                              : amenity == 'Aircon'
                              ? 'wind'
                              : amenity == 'Parking'
                              ? 'car'
                              : amenity == 'Furnished'
                              ? 'armchair'
                              : amenity == 'Gym'
                              ? 'dumbbell'
                              : 'waves',
                          cls: 'w-4 h-4',
                        ),
                        span([Component.text(amenity)]),
                      ],
                    ),
                ]),
              ]),
            ],
            div(classes: 'rw-sep', []),
            ...[
              // Step 2: Pricing & Location
              h3(classes: 'text-lg font-bold mb-4', [Component.text('Pricing & Deposit Terms')]),
              () {
                final curDaily = double.tryParse(_priceDaily) ?? 0.0;
                final minWeekly = curDaily > 0 ? (curDaily * PropertyPricingRules.minWeeklyMultiplier).toStringAsFixed(0) : '';
                final minMonthly = curDaily > 0 ? (curDaily * PropertyPricingRules.minMonthlyMultiplier).toStringAsFixed(0) : '';

                return div(classes: 'grid grid-cols-1 md:grid-cols-3 gap-4 mb-6', [
                  _inputField(
                    'Daily Rate (₱/day)',
                    _priceDaily,
                    (v) => setState(() => _priceDaily = v),
                    isDark,
                    placeholder: 'e.g. 1500',
                    type: InputType.number,
                  ),
                  _inputField(
                    curDaily > 0 ? 'Weekly Rate (Min ₱$minWeekly)' : 'Weekly Rate (₱/week)',
                    _priceWeekly,
                    (v) => setState(() => _priceWeekly = v),
                    isDark,
                    placeholder: minWeekly.isNotEmpty ? minWeekly : 'e.g. 8000',
                    type: InputType.number,
                  ),
                  _inputField(
                    curDaily > 0 ? 'Monthly Rent (Min ₱$minMonthly)' : 'Monthly Rent (₱/month)',
                    _priceMonthly,
                    (v) => setState(() => _priceMonthly = v),
                    isDark,
                    placeholder: minMonthly.isNotEmpty ? minMonthly : 'e.g. 30000',
                    type: InputType.number,
                  ),
                ]);
              }(),

              // Security Deposit Policy Selector
              div(classes: 'p-4 rounded-xl border mb-6 ${isDark ? "bg-zinc-900/60 border-zinc-800" : "bg-zinc-50 border-zinc-200"}', [
                label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-200" : "text-zinc-800"}', [
                  Component.text('Security Deposit Policy'),
                ]),
                p(classes: 'text-xs mb-3 ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                  Component.text('Held securely in escrow as non-revenue trust funds and refunded upon inspection.'),
                ]),
                div(classes: 'flex flex-wrap gap-2 mb-3', [
                  button(
                    classes:
                        'px-3 py-1.5 text-xs font-bold rounded-lg border transition-all cursor-pointer '
                        '${_depositType == DepositType.fixed ? "bg-purple-500 text-white border-purple-500" : (isDark ? "bg-zinc-800 border-zinc-700 text-zinc-300 hover:bg-zinc-700" : "bg-white border-zinc-300 text-zinc-700 hover:bg-zinc-100")}',
                    events: {'click': (_) => setState(() => _depositType = DepositType.fixed)},
                    [Component.text('Fixed Amount (₱)')],
                  ),
                  button(
                    classes:
                        'px-3 py-1.5 text-xs font-bold rounded-lg border transition-all cursor-pointer '
                        '${_depositType == DepositType.percentage ? "bg-purple-500 text-white border-purple-500" : (isDark ? "bg-zinc-800 border-zinc-700 text-zinc-300 hover:bg-zinc-700" : "bg-white border-zinc-300 text-zinc-700 hover:bg-zinc-100")}',
                    events: {'click': (_) => setState(() => _depositType = DepositType.percentage)},
                    [Component.text('Percentage of Rent (%)')],
                  ),
                  button(
                    classes:
                        'px-3 py-1.5 text-xs font-bold rounded-lg border transition-all cursor-pointer '
                        '${_depositType == DepositType.none ? "bg-purple-500 text-white border-purple-500" : (isDark ? "bg-zinc-800 border-zinc-700 text-zinc-300 hover:bg-zinc-700" : "bg-white border-zinc-300 text-zinc-700 hover:bg-zinc-100")}',
                    events: {'click': (_) => setState(() {
                      _depositType = DepositType.none;
                      _depositValue = '0';
                    })},
                    [Component.text('No Deposit (₱0)')],
                  ),
                ]),
                if (_depositType != DepositType.none)
                  div(classes: 'grid grid-cols-1 md:grid-cols-2 gap-4 mt-2', [
                    _inputField(
                      _depositType == DepositType.fixed ? 'Deposit Amount (₱)' : 'Deposit Rate (%)',
                      _depositValue,
                      (v) => setState(() => _depositValue = v),
                      isDark,
                      placeholder: _depositType == DepositType.fixed ? '1000' : '20',
                      type: InputType.number,
                    ),
                    _inputField(
                      'Advance Rent (₱, Optional)',
                      _advanceAmount,
                      (v) => setState(() => _advanceAmount = v),
                      isDark,
                      placeholder: '0',
                      type: InputType.number,
                    ),
                  ]),
              ]),

              div(classes: 'p-4 rounded-xl bg-emerald-500/10 border border-emerald-500/20 mb-6', [
                div(classes: 'flex justify-between text-sm mb-1', [
                  span(classes: isDark ? 'text-zinc-300' : 'text-zinc-700', [
                    Component.text('Property Listing Fee (Free Tier)'),
                  ]),
                  span(classes: 'font-bold text-emerald-400', [Component.text('₱0.00 (100% Free)')]),
                ]),
                p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
                  Component.text(
                    'Posting your property is completely free. TRANYX only retains a 7% success commission upon completed rental term.',
                  ),
                ]),
              ]),

              div(classes: 'mt-6 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} pt-6', [
                label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                  Component.text('Set Property Map Location'),
                ]),
                p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"} mb-3', [
                  Component.text('Confirm property exact location by panning the map below.'),
                ]),
                PsgcPlaceFields(state: component.appState),
                MapPickerComponent(state: component.appState),
              ]),
            ],
            div(classes: 'rw-sep', []),
            ...[
              // Step 3: Photos & Contracts
              h3(classes: 'text-lg font-bold mb-4', [Component.text('Photos & Legal')]),
              p(classes: 'text-sm mb-4 ${isDark ? "text-zinc-400" : "text-zinc-600"}', [
                Component.text('Upload required photos representing: Interior and Front/Exterior.'),
              ]),
              div(classes: 'grid grid-cols-2 gap-4 mb-6', [
                _photoUploadPlaceholder('Interior (Required)', _imageUrls[0], 0, isDark),
                _photoUploadPlaceholder('Front/Exterior (Required)', _imageUrls[1], 1, isDark),
              ]),

              // Extra Photos Section
              div(classes: 'mb-6', [
                label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                  Component.text('Additional Photos (Optional)'),
                ]),
                div(classes: 'grid grid-cols-3 gap-3', [
                  for (int i = 0; i < _extraImageUrls.length; i++)
                    div(
                      classes:
                          'relative aspect-video rounded-2xl overflow-hidden border group ${isDark ? "border-zinc-800" : "border-zinc-200"}',
                      [
                        img(
                          src: _extraImageUrls[i],
                          classes: 'w-full h-full object-cover',
                        ),
                        div(
                          classes:
                              'absolute inset-0 bg-black/60 opacity-0 group-hover:opacity-100 transition-opacity flex items-center justify-center gap-3 z-10',
                          [
                            button(
                              classes:
                                  'p-1.5 rounded-full bg-white/20 hover:bg-white/40 text-white transition-colors cursor-pointer border-none outline-none',
                              events: {
                                'click': (e) {
                                  e.stopPropagation();
                                  e.preventDefault();
                                  component.appState.showFullScreenPhoto(_extraImageUrls[i]);
                                }
                              },
                              [lIcon('eye', cls: 'w-4 h-4')],
                            ),
                            button(
                              classes:
                                  'p-1.5 rounded-full bg-red-600/80 hover:bg-red-600 text-white transition-colors cursor-pointer border-none outline-none',
                              events: {
                                'click': (e) {
                                  e.stopPropagation();
                                  e.preventDefault();
                                  setState(() {
                                    _extraImageUrls.removeAt(i);
                                  });
                                }
                              },
                              [lIcon('trash-2', cls: 'w-4 h-4')],
                            ),
                          ],
                        ),
                      ],
                    ),

                  // Add Photo Button / Placeholder
                  _extraPhotoUploadPlaceholder(isDark),
                ]),
              ]),

              div(classes: 'mb-4', [
                label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                  Component.text('Contract Lease Type'),
                ]),
                select(
                  classes:
                      'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors',
                  events: {'change': (e) => setState(() => _contractType = getInputValue(e.target))},
                  [
                    option(value: 'Tranyx Standard', selected: _contractType == 'Tranyx Standard', [
                      Component.text('Tranyx Standard Lease'),
                    ]),
                    option(value: 'Custom Contract', selected: _contractType == 'Custom Contract', [
                      Component.text('Custom Contract Terms'),
                    ]),
                  ],
                ),
              ]),

              if (_contractType == 'Tranyx Standard') ...[
                div(
                  classes: 'p-4 rounded-xl border border-zinc-200 dark:border-zinc-800 bg-zinc-50 dark:bg-zinc-900/50',
                  [
                    div(classes: 'flex items-center justify-between mb-2', [
                      div(classes: 'flex items-center gap-3', [
                        lIcon('file-text', cls: 'w-5 h-5 text-blue-500'),
                        h4(classes: 'font-bold', [Component.text('Tranyx Standard Lease Agreement')]),
                      ]),
                      button(
                        classes: 'text-xs text-blue-500 hover:underline',
                        events: {'click': (_) => setState(() => _showPreview = !_showPreview)},
                        [Component.text(_showPreview ? 'Hide Preview' : 'View Contract')],
                      ),
                    ]),
                    p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"} mb-2', [
                      Component.text(
                        'By proceeding, you agree to compile under our standard P2P Rental Agreement underwritten by our partner legal firm.',
                      ),
                    ]),
                    if (_showPreview)
                      ContractViewerComponent(
                        appState: component.appState,
                        propertyRental: PropertyRental(
                          id: '',
                          hostId: '',
                          hostName: component.appState.userProfile?.name ?? 'Owner',
                          title: _title,
                          description: _description,
                          type: _selectedType,
                          category: _selectedCategory,
                          priceMonthly: double.tryParse(_priceMonthly) ?? 0,
                          priceWeekly: double.tryParse(_priceWeekly) ?? 0,
                          priceDaily: double.tryParse(_priceDaily) ?? 0,
                          depositMonths: 0,
                          securityDepositAmount: _depositType == DepositType.fixed ? double.tryParse(_depositValue) : null,
                          depositType: _depositType,
                          depositValue: double.tryParse(_depositValue) ?? 0.0,
                          advanceAmount: double.tryParse(_advanceAmount) ?? 0.0,
                          isListingFeeWaived: true,
                          address: _address.isNotEmpty ? _address : component.appState.pickupAddress,
                          latitude: _latitude ?? component.appState.pickupLat ?? 0.0,
                          longitude: _longitude ?? component.appState.pickupLng ?? 0.0,
                          photoUrls: [],
                          amenities: _amenities,
                          status: 'Available',
                          contractType: 'Tranyx Standard',
                          contractTerms: '',
                          createdAt: DateTime.now(),
                        ),
                      ),
                  ],
                ),
              ] else ...[
                div(classes: 'mt-4 space-y-3', [
                  div(classes: 'flex items-center justify-between', [
                    label(classes: 'block text-sm font-semibold ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
                      Component.text('Custom Lease Terms & Rules'),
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
                            attributes: {'for': 'property-custom-contract-upload'},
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
                          Component.text('Upload Custom Lease Agreement (PDF)'),
                        ]),
                        p(classes: 'text-xs text-zinc-400 max-w-sm', [
                          Component.text('Upload your official lease agreement or house rules. Accepted format: .pdf (Max 700 KB).'),
                        ]),
                        label(
                          classes:
                              'mt-2 px-4 py-2 rounded-xl text-xs font-bold bg-purple-600 hover:bg-purple-700 text-white cursor-pointer transition-colors flex items-center gap-2 shadow-lg shadow-purple-500/20',
                          attributes: {'for': 'property-custom-contract-upload'},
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
                      attributes: {
                        'placeholder':
                            'Enter your custom property lease terms, house rules, water/electricity billing agreements...',
                      },
                      events: {'input': (e) => setState(() => _customTerms = getInputValue(e.target))},
                      [Component.text(_customTerms)],
                    ),
                  ],

                  // Hidden file input with strict validation
                  input(
                    type: InputType.file,
                    classes: 'hidden',
                    attributes: {
                      'id': 'property-custom-contract-upload',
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
                                    'listingType': 'property',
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

              Builder(
                builder: (context) {
                  final monthlyRate = double.tryParse(_priceMonthly) ?? 0.0;
                  final weeklyRate = double.tryParse(_priceWeekly) ?? 0.0;
                  final dailyRate = double.tryParse(_priceDaily) ?? 0.0;
                  final dVal = double.tryParse(_depositValue) ?? 0.0;

                  // Commission (7% deducted from rent on completion)
                  final commissionMonthly = monthlyRate * 0.07;
                  final payoutMonthly = monthlyRate - commissionMonthly;

                  final commissionWeekly = weeklyRate * 0.07;
                  final payoutWeekly = weeklyRate - commissionWeekly;

                  final commissionDaily = dailyRate * 0.07;
                  final payoutDaily = dailyRate - commissionDaily;

                  if (monthlyRate <= 0 && weeklyRate <= 0 && dailyRate <= 0) return div([]);

                  return div(
                    classes: 'mt-6 p-5 rounded-2xl border ${isDark ? "border-zinc-800 bg-zinc-900/50" : "border-zinc-200 bg-zinc-50"} space-y-3.5',
                    [
                      p(classes: 'text-xs font-bold text-indigo-400 uppercase tracking-wider', [Component.text('Listing Payment & Earnings Breakdown')]),
                      div(classes: 'space-y-2.5', [
                        div(classes: 'flex justify-between items-center text-xs text-zinc-400', [
                          span([Component.text('Property Listing Upfront Fee:')]),
                          span(classes: 'font-semibold text-emerald-400', [
                            Component.text('₱ 0.00 (100% Free)')
                          ]),
                        ]),
                        if (monthlyRate > 0)
                          div(classes: 'flex justify-between items-center text-xs text-zinc-400', [
                            span([Component.text('Monthly Rent (Base): ₱${monthlyRate.toStringAsFixed(2)}')]),
                            span(classes: 'font-semibold ${isDark ? "text-zinc-200" : "text-zinc-700"}', [
                              Component.text('Net Payout: ₱${payoutMonthly.toStringAsFixed(2)}')
                            ]),
                          ]),
                        if (weeklyRate > 0)
                          div(classes: 'flex justify-between items-center text-xs text-zinc-400', [
                            span([Component.text('Weekly Rent: ₱${weeklyRate.toStringAsFixed(2)}')]),
                            span(classes: 'font-semibold ${isDark ? "text-zinc-200" : "text-zinc-700"}', [
                              Component.text('Net Payout: ₱${payoutWeekly.toStringAsFixed(2)}')
                            ]),
                          ]),
                        if (dailyRate > 0)
                          div(classes: 'flex justify-between items-center text-xs text-zinc-400', [
                            span([Component.text('Daily Rent: ₱${dailyRate.toStringAsFixed(2)}')]),
                            span(classes: 'font-semibold ${isDark ? "text-zinc-200" : "text-zinc-700"}', [
                              Component.text('Net Payout: ₱${payoutDaily.toStringAsFixed(2)}')
                            ]),
                          ]),
                        if (_depositType != DepositType.none && dVal > 0)
                          div(classes: 'flex justify-between items-center text-xs text-zinc-400', [
                            span([Component.text('Security Deposit (${_depositType == DepositType.fixed ? "Fixed Amount" : "${dVal.toStringAsFixed(0)}% Rate"}):')]),
                            span(classes: 'font-semibold text-purple-400', [
                              Component.text(_depositType == DepositType.fixed ? '₱ ${dVal.toStringAsFixed(2)}' : '${dVal.toStringAsFixed(0)}% of Rent')
                            ]),
                          ]),

                        // Commission summary
                        div(classes: 'flex justify-between items-center text-xs text-zinc-400 pt-1 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"}', [
                          span([Component.text('TRANYX Host Success Commission (7%):')]),
                          span(classes: 'font-semibold text-amber-500', [
                            Component.text('Deducted only from Base Rent upon completion')
                          ]),
                        ]),
                      ]),
                    ],
                  );
                },
              ),

            ],
          ]),

          // Footer
          div(
            classes:
                'p-4 sm:p-6 pb-8 sm:pb-6 border-t ${isDark ? "border-zinc-800" : "border-zinc-100"} flex flex-col gap-4',
            [
              if (_error != null)
                div(
                  classes:
                      'p-4 rounded-xl bg-red-500/10 border border-red-500/20 text-red-500 text-sm font-semibold flex items-center gap-2 animate-fade-in',
                  [
                    lIcon('alert-circle', cls: 'w-5 h-5 flex-shrink-0 text-red-500'),
                    span([Component.text(_error!)]),
                  ],
                ),
              div(classes: 'flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3', [
                if (_multiStep && _step > 1)
                  button(
                    classes:
                        'w-full sm:w-auto px-6 py-3 sm:py-2 rounded-xl font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800" : "border-zinc-300 hover:bg-zinc-50"} transition-colors cursor-pointer',
                    events: {'click': (e) => setState(() => _step--)},
                    [Component.text('Back')],
                  )
                else
                  div(classes: 'hidden sm:block', []),

                if (_multiStep && _step < 3)
                  button(
                    classes:
                        'w-full sm:w-auto px-8 py-3 sm:py-2 rounded-xl font-bold text-white logo-gradient hover:opacity-90 transition-opacity border-0 cursor-pointer',
                    events: {'click': (e) => _handleNext()},
                    [Component.text('Next')],
                  )
                else
                  button(
                    classes:
                        'w-full sm:w-auto px-8 py-3.5 sm:py-2 rounded-xl font-bold text-white bg-green-500 hover:bg-green-600 transition-colors flex items-center justify-center gap-2 border-0 cursor-pointer shadow-md text-base sm:text-sm',
                    events: {'click': (e) => _publish()},
                    [
                      if (_isSubmitting) lIcon('loader', cls: 'w-4 h-4 animate-spin'),
                      Component.text(_isSubmitting ? 'Publishing...' : 'Publish property'),
                    ],
                  ),
              ]),
            ],
          ),
        ],
      ),
    ]);
  }

  Component _inputField(
    String labelText,
    String value,
    void Function(String) onChange,
    bool isDark, {
    String? placeholder,
    InputType type = InputType.text,
  }) {
    return div([
      label(classes: 'block text-sm font-semibold mb-2 ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
        Component.text(labelText),
      ]),
      input(
        classes:
            'w-full p-3 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-white" : "bg-white border-zinc-300"} outline-none focus:border-purple-500 transition-colors mb-4',
        type: type,
        attributes: {'value': value, 'placeholder': ?placeholder},
        events: {
          'input': (e) {
            onChange(getInputValue(e.target));
          },
        },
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
            'id': 'file-input-prop-$index',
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
                  'for': 'file-input-prop-$index',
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
                      _imageUrls[index] = '';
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
              'for': 'file-input-prop-$index',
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

  void _handleExtraFileSelected(web.Event event) async {
    try {
      final files = await readFilesFromEvent(event);
      if (files.isEmpty) return;

      setState(() {
        _isUploadingExtraImage.add(true);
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
          _extraImageUrls.add(url);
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
        if (_isUploadingExtraImage.isNotEmpty) {
          _isUploadingExtraImage.removeLast();
        }
      });
    }
  }

  Component _extraPhotoUploadPlaceholder(bool isDark) {
    final isUploading = _isUploadingExtraImage.isNotEmpty && _isUploadingExtraImage.any((val) => val);
    return label(
      classes:
          'relative aspect-video rounded-2xl border border-dashed flex flex-col items-center justify-center cursor-pointer overflow-hidden transition-colors ${isDark ? "border-zinc-800 hover:bg-zinc-800/50 bg-zinc-900/30" : "border-zinc-200 hover:bg-zinc-50 bg-zinc-50/50"}',
      attributes: {
        'for': 'file-input-prop-extra',
      },
      [
        input(
          type: InputType.file,
          classes: 'hidden',
          attributes: {
            'id': 'file-input-prop-extra',
            'accept': 'image/*',
            'style': 'display: none;',
          },
          events: {
            'change': (e) {
              _handleExtraFileSelected(e);
            },
          },
        ),

        lIcon('plus', cls: 'w-6 h-6 mb-1 ${isDark ? "text-zinc-500" : "text-zinc-400"}'),
        p(classes: 'text-[10px] font-semibold ${isDark ? "text-zinc-500" : "text-zinc-400"}', [
          Component.text('Add Photo'),
        ]),

        if (isUploading)
          div(
            classes:
                'absolute inset-0 bg-black/60 flex flex-col items-center justify-center text-white backdrop-blur-[2px] animate-fade-in',
            [
              lIcon('loader', cls: 'w-5 h-5 animate-spin mb-1 text-purple-400'),
              p(classes: 'text-[9px] font-semibold', [Component.text('Uploading...')]),
            ],
          ),
      ],
    );
  }
}

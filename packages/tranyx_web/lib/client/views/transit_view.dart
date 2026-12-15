import 'dart:async';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:shared/shared.dart';
import '../tranyx_app.dart';
import '../../components/ui_helpers.dart';
import '../../state/app_state.dart';
import '../../services/web_interop.dart';
import '../utils/geo_helper.dart';
import '../utils/guest_rental_browse.dart';
import '../utils/listing_privacy.dart';
import '../../components/map_container.dart';
import '../../services/map_interop.dart';

class TransitViewComponent extends StatefulComponent {
  final TranyxAppState state;
  const TransitViewComponent({required this.state, super.key});

  @override
  State<TransitViewComponent> createState() => _TransitViewComponentState();
}

class _TransitViewComponentState extends State<TransitViewComponent> {
  Timer? _tickTimer;

  // Common filters
  // Search text lives on the app state so the global search can pre-fill it.
  String get _searchQuery => component.state.rentalsSearchQuery;
  set _searchQuery(String v) => component.state.rentalsSearchQuery = v;
  double? _maxPrice;
  String _selectedDurationFilter = 'any'; // 'any', 'daily', 'weekly', 'monthly', 'yearly'
  String _selectedVehicleType = 'any'; // W30 type chip: any/car/motorcycle/truck/van/mpv/electric
  bool _rentalsMapView = false; // W30 grid/map toggle (≥834)

  // Property specific filters
  PropertyCategory? _selectedCategory;
  PropertyType? _selectedType;

  @override
  void initState() {
    super.initState();
    _tickTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _openVehicleBooking(Map<String, dynamic> rental) {
    final s = component.state;
    if (s.isGuestBrowse) {
      s.openGuestGate();
      return;
    }
    s.setState(() {
      s.selectedRentalData = rental;
      s.showBookVehicleModal = true;
    });
  }

  void _openPropertyBooking(Map<String, dynamic> property) {
    final s = component.state;
    if (s.isGuestBrowse) {
      s.openGuestGate();
      return;
    }
    s.setState(() {
      s.selectedPropertyData = property;
      s.showBookPropertyModal = true;
    });
  }

  @override
  Component build(BuildContext context) {
    final s = component.state;
    final isDark = s.isDark;
    final isVehicles = s.activeRentalCategory == RentalCategory.vehicles;
    final isHistory = s.transitMode == TransitMode.history;

    final isHost = s.transitMode == TransitMode.host;
    final titleCls = 'm-0 text-[28px] md:text-[32px] leading-10 font-bold tracking-tight ${isDark ? "text-zinc-50" : "text-[#18181b]"}';
    final subCls = 'm-0 mt-2 text-[15px] leading-[22px] ${isDark ? "text-zinc-400" : "text-[#52525b]"}';

    return div(classes: 'space-y-6 animate-fade-up', [
      // W30–W33 toolbar: Rent | Host | History (left) · Vehicles | Properties (right)
      div(classes: 'flex flex-wrap items-center justify-between gap-3', [
        _pillSeg(
          options: const [('Rent', 'rent'), ('Host', 'host'), ('History', 'history')],
          selected: s.transitMode == TransitMode.rent ? 'rent' : (s.transitMode == TransitMode.host ? 'host' : 'history'),
          isDark: isDark,
          onChange: (v) => s.setState(() {
            if (v == 'rent') {
              s.transitMode = TransitMode.rent;
            } else if (v == 'host') {
              s.transitMode = TransitMode.host;
            } else {
              s.transitMode = TransitMode.history;
            }
          }),
        ),
        if (!isHistory)
          div(classes: 'flex items-center gap-3', [
            if (isHost)
              span(
                classes:
                    'hidden sm:inline-flex items-center h-6 px-2.5 rounded-full text-xs font-semibold '
                    '${isDark ? "bg-violet-500/20 text-violet-300" : "bg-[#f5f3ff] text-[#7c3aed]"}',
                [Component.text('Host mode')],
              ),
            if (!isHost) _pillSeg(
              options: const [('Vehicles', 'vehicles'), ('Properties', 'properties')],
              selected: isVehicles ? 'vehicles' : 'properties',
              isDark: isDark,
              onChange: (v) {
                s.setState(() {
                  s.activeRentalCategory = v == 'vehicles' ? RentalCategory.vehicles : RentalCategory.properties;
                  // Clear filters when switching
                  _searchQuery = '';
                  _maxPrice = null;
                  _selectedCategory = null;
                  _selectedType = null;
                });
              },
            ),
          ]),
      ]),

      // Page heading (Host dashboard / Rental history; Rent mode goes straight to the marketplace)
      if (isHost || isHistory)
        div([
          h1(classes: titleCls, [Component.text(isHistory ? 'Rental history' : 'Host dashboard')]),
          p(classes: subCls, [
            Component.text(
              isHistory
                  ? 'Past vehicle trips and property leases — breakdown, counterparty, rating.'
                  : 'Earn from vehicles and properties. Listings stay bonded via escrow.',
            ),
          ]),
        ])
      else
        h1(classes: 'sr-only', [Component.text(isVehicles ? 'Vehicles marketplace' : 'Properties marketplace')]),

      if (s.transitMode == TransitMode.rent)
        _rentView(isVehicles, isDark)
      else if (s.transitMode == TransitMode.host)
        _hostView(isVehicles, isDark)
      else
        _RentalHistoryView(state: s),
    ]);
  }

  Component _pillSeg({
    required List<(String label, String value)> options,
    required String selected,
    required bool isDark,
    required void Function(String) onChange,
  }) {
    return div(
      classes:
          'inline-flex p-1 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-800" : "bg-white border-[#e4e4e7]"}',
      [
        for (final opt in options)
          button(
            classes:
                'h-9 px-4 text-sm font-semibold rounded-lg border-0 cursor-pointer transition-colors '
                '${selected == opt.$2 ? (isDark ? "bg-zinc-800 text-white shadow-sm" : "bg-[#f4f4f5] text-[#18181b] shadow-sm") : (isDark ? "bg-transparent text-zinc-400 hover:text-zinc-200" : "bg-transparent text-[#52525b] hover:text-[#18181b]")}',
            attributes: {'type': 'button', 'aria-pressed': selected == opt.$2 ? 'true' : 'false'},
            events: {'click': (_) => onChange(opt.$2)},
            [Component.text(opt.$1)],
          ),
      ],
    );
  }

  Component _rentView(bool isVehicles, bool isDark) {
    final s = component.state;
    final currentUid = s.userProfile?.uid;

    if (isVehicles) {
      // 🚗 VEHICLES RENT MODE
      final activeRentals = s.renterActiveBookings.isNotEmpty
          ? s.renterActiveBookings
          : s.realtimeRentals
              .where(
                (r) =>
                    r['renteeId'] == currentUid &&
                    r['status'] != 'Available' &&
                    r['status'] != 'Completed' &&
                    r['status'] != 'Complete',
              )
              .toList();

      final availableRentals = s.realtimeRentals.where((r) {
        final status = (r['status'] ?? '').toString();
        if (status == 'Inactive' || status == 'Unpublished' || status == 'Archived' || status == 'Deleted' || status == 'Not Accepting Bookings') return false;
        if (r['isDeleted'] == true || r['acceptingBookings'] == false) return false;
        if (r['isPublished'] == false) return false;

        final fuel = (r['fuelType'] ?? '').toString().toLowerCase();
        if (_searchQuery.isNotEmpty) {
          final query = _searchQuery.toLowerCase();
          final brand = (r['brand'] ?? '').toString().toLowerCase();
          final model = (r['model'] ?? '').toString().toLowerCase();
          final type = (r['type'] ?? r['vehicleType'] ?? '').toString().toLowerCase();
          final loc = (r['pickupAddress'] ?? r['location'] ?? r['area'] ?? '').toString().toLowerCase();
          if (!brand.contains(query) &&
              !model.contains(query) &&
              !type.contains(query) &&
              !fuel.contains(query) &&
              !loc.contains(query)) {
            return false;
          }
        }

        if (_selectedVehicleType != 'any') {
          final type = (r['type'] ?? r['vehicleType'] ?? '').toString().toLowerCase();
          final category = (r['category'] ?? '').toString().toLowerCase();
          final hay = '$type $category';
          final want = _selectedVehicleType.toLowerCase();
          if (!hay.contains(want) &&
              !(want == 'electric' && fuel == 'electric') &&
              !(want == 'car' && (hay.contains('sedan') || hay.contains('hatch') || hay.contains('suv'))) &&
              !(want == 'motorcycle' && (hay.contains('motor') || hay.contains('scooter') || hay.contains('bike'))) &&
              !(want == 'truck' && (hay.contains('truck') || hay.contains('l300') || hay.contains('pickup'))) &&
              !(want == 'mpv' && (hay.contains('mpv') || hay.contains('innova') || hay.contains('ertiga') || hay.contains('van')))) {
            return false;
          }
        }

        if (_selectedDurationFilter == 'daily') {
          final daily = double.tryParse((r['priceDaily'] ?? r['dailyRate'] ?? '').toString()) ?? 0.0;
          if (daily <= 0) return false;
        } else if (_selectedDurationFilter == 'weekly') {
          final weekly = double.tryParse((r['priceWeekly'] ?? r['weeklyRate'] ?? '').toString()) ?? 0.0;
          if (weekly <= 0) return false;
        } else if (_selectedDurationFilter == 'monthly') {
          final monthly = double.tryParse((r['priceMonthly'] ?? r['monthlyRate'] ?? '').toString()) ?? 0.0;
          if (monthly <= 0) return false;
        }

        final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
        final double? pickupLat = (r['pickupLat'] as num?)?.toDouble();
        final double? pickupLng = (r['pickupLng'] as num?)?.toDouble();
        if (signedIn && pickupLat != null && pickupLng != null && s.geofenceRadius < 999.0) {
          final distKm = calculateDistance(s.userLatitude, s.userLongitude, pickupLat, pickupLng);
          if (distKm > s.geofenceRadius) return false;
        }

        if (_maxPrice != null) {
          final priceVal = r['priceDaily'] ?? r['dailyRate'];
          final priceNum = double.tryParse(priceVal?.toString() ?? '') ?? 0.0;
          if (priceNum > _maxPrice!) return false;
        }
        return true;
      }).toList();

      final signedInBrowse = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
      if (!signedInBrowse) {
        final ordered = orderGuestRentals(
          listings: availableRentals,
          createdAtMs: (rental) => listingCreatedAtMs(rental['createdAt']),
          latitude: (rental) => (rental['pickupLat'] as num?)?.toDouble(),
          longitude: (rental) => (rental['pickupLng'] as num?)?.toDouble(),
          viewerLat: s.userLatitude,
          viewerLng: s.userLongitude,
          viewerLocationKnown: s.hasAcquiredGps,
          distanceKm: calculateDistance,
        );
        availableRentals
          ..clear()
          ..addAll(ordered);
      } else {
        availableRentals.sort((rentalA, rentalB) {
          final aLat = (rentalA['pickupLat'] as num?)?.toDouble();
          final aLng = (rentalA['pickupLng'] as num?)?.toDouble();
          final bLat = (rentalB['pickupLat'] as num?)?.toDouble();
          final bLng = (rentalB['pickupLng'] as num?)?.toDouble();
          final aDist = (aLat != null && aLng != null)
              ? calculateDistance(s.userLatitude, s.userLongitude, aLat, aLng)
              : double.infinity;
          final bDist = (bLat != null && bLng != null)
              ? calculateDistance(s.userLatitude, s.userLongitude, bLat, bLng)
              : double.infinity;
          return aDist.compareTo(bDist);
        });
      }

      // Partition activeRentals into Ongoing/Active vs Upcoming/Booked
      final ongoingRentals = activeRentals.where((r) {
        final st = (r['status'] ?? '').toString().toLowerCase();
        return st == 'ongoing' || st == 'active' || st == 'on the way to rentee' || st == 'returning';
      }).toList();

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final upcomingRentals = activeRentals.where((r) {
        final st = (r['status'] ?? '').toString().toLowerCase();
        final isUpcoming = st == 'booked' || st == 'awaiting signature' || st == 'approved';
        if (!isUpcoming) return false;
        final endMs = getEpochMs(r['endDate']);
        if (endMs > 0 && endMs <= nowMs) {
          // Scheduled rental period already elapsed — exclude from upcoming
          return false;
        }
        return true;
      }).toList();

      return div(classes: 'space-y-6', [
        // 1. Active vehicle rentals currently in motion
        if (ongoingRentals.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-emerald-400 uppercase tracking-wider mb-2 flex items-center gap-2', [
            span(classes: 'w-2 h-2 rounded-full bg-emerald-400 animate-pulse', []),
            Component.text('Active Rentals (In Progress)'),
          ]),
          for (final active in ongoingRentals) _activeVehicleCard(active, isDark),
        ],

        // 2. Upcoming vehicle schedules & reservations
        if (upcomingRentals.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-zinc-400 uppercase tracking-wider mb-2 flex items-center gap-2', [
            lIcon('calendar', cls: 'w-4 h-4 text-purple-400 inline'),
            Component.text('Upcoming Rental Schedules (${upcomingRentals.length})'),
          ]),
          for (final upcoming in upcomingRentals) _activeVehicleCard(upcoming, isDark),
        ],

        // Renter pending requests
        if (s.renterPendingRequests.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-zinc-400 uppercase tracking-wider mb-2', [
            Component.text('Pending Requests (${s.renterPendingRequests.length})'),
          ]),
          for (final req in s.renterPendingRequests) _pendingRequestCard(req, false, isDark),
        ],

        // Search & Filter header
        _buildVehicleFilters(isDark, s, resultCount: availableRentals.length),

        // Available listings grid (W30: 3 / 2 / 1)
        if (availableRentals.isEmpty)
          div(
            classes:
                'p-10 rounded-2xl border border-dashed ${isDark ? "border-zinc-800 text-zinc-500 bg-zinc-900/10" : "border-zinc-200 text-zinc-400 bg-zinc-50/50"} text-center font-medium',
            [Component.text('No matching vehicles available for rent.')],
          )
        else if (_rentalsMapView && viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid))
          _RentalsMap(
            key: ValueKey('rentals-map-${availableRentals.map((r) => r['id']).join(',').hashCode}-${isDark ? 'd' : 'l'}'),
            isDark: isDark,
            userLat: s.userLatitude,
            userLng: s.userLongitude,
            pins: [
              for (final r in availableRentals)
                if (r['pickupLat'] is num && r['pickupLng'] is num)
                  (
                    id: '${r['id']}',
                    lat: (r['pickupLat'] as num).toDouble(),
                    lng: (r['pickupLng'] as num).toDouble(),
                    label:
                        '${(r['brand'] ?? '').toString()} ${(r['model'] ?? r['title'] ?? 'Vehicle').toString()}'.trim(),
                    price: double.tryParse('${r['priceDaily'] ?? r['dailyRate'] ?? ''}'),
                  ),
            ],
            total: availableRentals.length,
          )
        else
          div(classes: 'grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-3 gap-4', [
            for (final v in availableRentals) _vehicleCard(v, isDark, isHostView: false),
          ]),

        // W30 list-a-vehicle promo (live CTA → host modal)
        div(
          classes:
              'mt-2 p-5 md:p-6 rounded-2xl border flex flex-col md:flex-row md:items-center gap-4 '
              '${isDark ? "bg-zinc-900 border-zinc-800" : "bg-[#eef2ff] border-indigo-100"}',
          [
            div(classes: 'flex-1 space-y-1', [
              p(classes: 'm-0 text-sm font-semibold ${isDark ? "text-zinc-100" : "text-[#18181b]"}', [
                Component.text('Turn your vehicle into earnings. List your car, motorcycle, or truck and earn while it’s parked.'),
              ]),
              p(classes: 'm-0 text-xs ${isDark ? "text-zinc-400" : "text-[#52525b]"}', [
                Component.text('Listing Fee: ₱0.00 (100% Free)'),
              ]),
            ]),
            button(
              classes:
                  'shrink-0 h-11 px-5 rounded-xl text-sm font-semibold text-white bg-[#4f46e5] border-0 cursor-pointer hover:opacity-95',
              attributes: {'type': 'button'},
              events: {'click': (_) => s.setState(() => s.showListVehicleModal = true)},
              [Component.text('List a Vehicle')],
            ),
          ],
        ),
      ]);
    } else {
      // 🏢 PROPERTIES RENT MODE
      final activeLeases = s.propertyRenterActiveBookings.isNotEmpty
          ? s.propertyRenterActiveBookings.where((b) {
              final st = (b['status'] ?? '').toString().toLowerCase();
              return st != 'completed' && st != 'complete' && st != 'cancelled';
            }).toList()
          : s.realtimeProperties
              .where((prop) => prop.renteeId == currentUid && prop.status != 'Available' && prop.status.toLowerCase() != 'completed')
              .toList();

      final availableProperties = s.realtimeProperties.where((prop) {
        final status = prop.status;
        if (status == 'Inactive' || status == 'Unpublished' || status == 'Archived' || status == 'Deleted' || status == 'Not Accepting Bookings') return false;
        if (prop.isDeleted || !prop.acceptingBookings) return false;

        if (_searchQuery.isNotEmpty) {
          final query = _searchQuery.toLowerCase();
          if (!prop.title.toLowerCase().contains(query) &&
              !prop.description.toLowerCase().contains(query) &&
              !prop.address.toLowerCase().contains(query)) {
            return false;
          }
        }

        if (_selectedCategory != null && prop.category != _selectedCategory) return false;
        if (_selectedType != null && prop.type != _selectedType) return false;

        final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
        if (signedIn && s.geofenceRadius < 999.0 && (prop.latitude != 0 || prop.longitude != 0)) {
          final distKm = calculateDistance(s.userLatitude, s.userLongitude, prop.latitude, prop.longitude);
          if (distKm > s.geofenceRadius) return false;
        }

        // Apply Rent Option / Duration filter
        if (_selectedDurationFilter == 'daily' && prop.priceDaily <= 0 && prop.priceMonthly <= 0) return false;
        if (_selectedDurationFilter == 'weekly' && prop.priceWeekly <= 0 && prop.priceMonthly <= 0) return false;
        if (_selectedDurationFilter == 'monthly' && prop.priceMonthly <= 0 && prop.priceDaily <= 0) return false;
        if (_selectedDurationFilter == 'yearly' && prop.priceMonthly <= 0) return false;

        // Apply Custom Max Price filter
        if (_maxPrice != null) {
          double? priceToCheck;
          if (_selectedDurationFilter == 'daily') {
            priceToCheck = prop.priceDaily > 0 ? prop.priceDaily : prop.priceMonthly;
          } else if (_selectedDurationFilter == 'weekly') {
            priceToCheck = prop.priceWeekly > 0 ? prop.priceWeekly : prop.priceMonthly;
          } else if (_selectedDurationFilter == 'yearly') {
            priceToCheck = prop.priceMonthly > 0 ? prop.priceMonthly * 12 : null;
          } else if (_selectedDurationFilter == 'monthly') {
            priceToCheck = prop.priceMonthly > 0 ? prop.priceMonthly : prop.priceDaily;
          } else {
            // 'any' filter: check if any of the offered rates is under maxPrice
            bool matchesAny = false;
            if (prop.priceDaily > 0 && prop.priceDaily <= _maxPrice!) matchesAny = true;
            if (prop.priceWeekly > 0 && prop.priceWeekly <= _maxPrice!) matchesAny = true;
            if (prop.priceMonthly > 0 && prop.priceMonthly <= _maxPrice!) matchesAny = true;
            if (!matchesAny) return false;
          }

          if (priceToCheck != null && priceToCheck > _maxPrice!) return false;
        }

        return true;
      }).toList();

      final signedInProperties = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
      if (!signedInProperties) {
        final ordered = orderGuestRentals(
          listings: availableProperties,
          createdAtMs: (prop) => prop.createdAt.millisecondsSinceEpoch,
          latitude: (prop) => prop.latitude,
          longitude: (prop) => prop.longitude,
          viewerLat: s.userLatitude,
          viewerLng: s.userLongitude,
          viewerLocationKnown: s.hasAcquiredGps,
          distanceKm: calculateDistance,
        );
        availableProperties
          ..clear()
          ..addAll(ordered);
      } else {
        availableProperties.sort((propA, propB) {
          final aDist = calculateDistance(s.userLatitude, s.userLongitude, propA.latitude, propA.longitude);
          final bDist = calculateDistance(s.userLatitude, s.userLongitude, propB.latitude, propB.longitude);
          return aDist.compareTo(bDist);
        });
      }

      final ongoingLeases = activeLeases.where((dynamic lease) {
        final st = (lease is PropertyRental ? lease.status : (lease is Map ? lease['status']?.toString() : '') ?? '').toLowerCase();
        return st == 'ongoing' || st == 'active' || st == 'occupied';
      }).toList();

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final upcomingLeases = activeLeases.where((dynamic lease) {
        final st = (lease is PropertyRental ? lease.status : (lease is Map ? lease['status']?.toString() : '') ?? '').toLowerCase();
        final isUpcoming = st == 'booked' || st == 'awaiting signature' || st == 'approved';
        if (!isUpcoming) return false;
        final endVal = lease is PropertyRental ? lease.endDate : (lease is Map ? lease['endDate'] : null);
        final endMs = getEpochMs(endVal);
        if (endMs > 0 && endMs <= nowMs) {
          // Scheduled lease period already elapsed — exclude from upcoming
          return false;
        }
        return true;
      }).toList();

      return div(classes: 'space-y-6', [
        // 1. Active Leases currently occupied
        if (ongoingLeases.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-emerald-400 uppercase tracking-wider mb-2 flex items-center gap-2', [
            span(classes: 'w-2 h-2 rounded-full bg-emerald-400 animate-pulse', []),
            Component.text('Active Leases (Current Residence)'),
          ]),
          for (final active in ongoingLeases) _activePropertyCard(active, isDark),
        ],

        // 2. Upcoming Property Leases
        if (upcomingLeases.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-zinc-400 uppercase tracking-wider mb-2 flex items-center gap-2', [
            lIcon('calendar', cls: 'w-4 h-4 text-purple-400 inline'),
            Component.text('Upcoming Leases & Schedules (${upcomingLeases.length})'),
          ]),
          for (final upcoming in upcomingLeases) _activePropertyCard(upcoming, isDark),
        ],

        // Renter pending property requests
        if (s.propertyRenterPendingRequests.isNotEmpty) ...[
          h3(classes: 'text-sm font-bold text-zinc-400 uppercase tracking-wider mb-2', [
            Component.text('Pending Requests (${s.propertyRenterPendingRequests.length})'),
          ]),
          for (final req in s.propertyRenterPendingRequests) _pendingRequestCard(req, true, isDark),
        ],

        // Filters bar
        _buildPropertyFilters(isDark, s, resultCount: availableProperties.length),

        // Available property listings grid (W31: 3 / 2 / 1)
        if (availableProperties.isEmpty)
          div(
            classes:
                'p-10 rounded-2xl border border-dashed flex flex-col items-center gap-2 text-center '
                '${isDark ? "border-zinc-800 text-zinc-400 bg-zinc-900/10" : "border-zinc-300 text-[#52525b] bg-white/60"}',
            [
              p(classes: 'm-0 text-sm font-semibold ${isDark ? "text-zinc-100" : "text-[#18181b]"}', [
                Component.text('No matching real estate listings found.'),
              ]),
              p(classes: 'm-0 text-xs', [Component.text('Try widening distance or clearing filters.')]),
              button(
                classes:
                    'mt-2 h-10 px-4 rounded-xl text-sm font-semibold border cursor-pointer '
                    '${isDark ? "bg-zinc-900 border-zinc-700 text-zinc-100" : "bg-white border-[#d4d4d8] text-[#18181b]"}',
                attributes: {'type': 'button'},
                events: {
                  'click': (_) => s.setState(() {
                    _searchQuery = '';
                    _maxPrice = null;
                    _selectedCategory = null;
                    _selectedType = null;
                    _selectedDurationFilter = 'any';
                    s.geofenceRadius = 9999.0;
                  }),
                },
                [Component.text('Reset Filters')],
              ),
            ],
          )
        else
          div(classes: 'grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-3 gap-4', [
            for (final prop in availableProperties) _propertyCard(prop, isDark, isHostView: false),
          ]),

        // W31 list-a-property promo (live CTA → host modal)
        div(
          classes:
              'mt-2 p-5 md:p-6 rounded-2xl border flex flex-col md:flex-row md:items-center gap-4 '
              '${isDark ? "bg-zinc-900 border-zinc-800" : "bg-white border-[#e4e4e7] shadow-sm"}',
          [
            div(classes: 'flex-1 space-y-1', [
              p(classes: 'm-0 text-base font-semibold ${isDark ? "text-zinc-100" : "text-[#18181b]"}', [
                Component.text('List your property for rent'),
              ]),
              p(classes: 'm-0 text-xs ${isDark ? "text-zinc-400" : "text-[#52525b]"}', [
                Component.text('Standard or custom lease + PDF. Listing fee shown at post.'),
              ]),
            ]),
            button(
              classes:
                  'shrink-0 h-11 px-5 rounded-xl text-sm font-semibold text-white bg-[#4f46e5] border-0 cursor-pointer hover:opacity-95',
              attributes: {'type': 'button'},
              events: {'click': (_) => s.setState(() => s.showListPropertyModal = true)},
              [Component.text('List property')],
            ),
          ],
        ),
      ]);
    }
  }

  /// W32: Vehicles and Properties host sections stacked on one dashboard (both always reachable).
  Component _hostView(bool isVehicles, bool isDark) =>
      div(classes: 'space-y-10', [_hostSection(true, isDark), _hostSection(false, isDark)]);

  Component _hostSection(bool isVehicles, bool isDark) {
    final s = component.state;
    final currentUid = s.userProfile?.uid;
    final cardCls = isDark ? 'bg-zinc-900 border-zinc-800' : 'bg-white border-zinc-200 shadow-sm';

    if (isVehicles) {
      // 🚗 VEHICLES HOST MODE
      final myRentals = s.realtimeRentals.where((r) {
        if (r['hostId'] != currentUid) return false;
        final status = (r['status'] ?? '').toString();
        if (status == 'Archived' || status == 'Deleted' || r['isDeleted'] == true) return false;
        return true;
      }).toList();

      return div(classes: 'space-y-6', [
        if (myRentals.isEmpty)
          div(classes: 'p-10 rounded-2xl border border-dashed text-center $cardCls', [
            div(classes: 'flex justify-center mb-5', [
              div(classes: 'p-5 rounded-2xl ${isDark ? "bg-zinc-850" : "bg-zinc-100"}', [
                lIcon('car', cls: 'w-10 h-10 ${isDark ? "text-zinc-600" : "text-zinc-450"}'),
              ]),
            ]),
            h2(classes: 'text-xl font-bold mb-2', [Component.text('Turn your vehicle into earnings')]),
            p(classes: 'text-sm ${isDark ? "text-zinc-500" : "text-zinc-500"} max-w-xs mx-auto mb-6', [
              Component.text('List your car, motorcycle, or truck and earn while it\'s idle.'),
            ]),
            button(
              classes:
                  'px-6 py-3 rounded-xl font-semibold text-white logo-gradient hover:opacity-90 transition-opacity inline-flex items-center gap-2 border-0 cursor-pointer',
              events: {'click': (_) => s.setState(() => s.showListVehicleModal = true)},
              [lIcon('plus', cls: 'w-4 h-4'), Component.text(' List a Vehicle')],
            ),
          ])
        else ...[
          div(classes: 'flex items-center justify-between', [
            h2(classes: 'm-0 text-xl font-bold', [Component.text('My Garage'), span(classes: 'ml-2 text-sm font-semibold text-[#4f46e5]', [Component.text('${myRentals.length}')])]),
            button(
              classes:
                  'px-4 py-2 rounded-xl text-sm font-semibold text-white logo-gradient hover:opacity-90 transition-opacity border-0 cursor-pointer',
              events: {'click': (_) => s.setState(() => s.showListVehicleModal = true)},
              [Component.text('+ List Another')],
            ),
          ]),
          div(classes: 'grid grid-cols-1 md:grid-cols-2 gap-4', [
            for (final v in myRentals) _vehicleCard(v, isDark, isHostView: true),
          ]),
        ],
      ]);
    } else {
      // 🏢 PROPERTIES HOST MODE
      final myProperties = s.realtimeProperties.where((prop) {
        if (prop.hostId != currentUid) return false;
        if (prop.status == 'Archived' || prop.status == 'Deleted' || prop.isDeleted) return false;
        return true;
      }).toList();

      return div(classes: 'space-y-6', [
        if (myProperties.isEmpty)
          div(classes: 'p-10 rounded-2xl border border-dashed text-center $cardCls', [
            div(classes: 'flex justify-center mb-5', [
              div(classes: 'p-5 rounded-2xl ${isDark ? "bg-zinc-850" : "bg-zinc-100"}', [
                lIcon('home', cls: 'w-10 h-10 ${isDark ? "text-zinc-600" : "text-zinc-450"}'),
              ]),
            ]),
            h2(classes: 'text-xl font-bold mb-2', [Component.text('List your property for rent')]),
            p(classes: 'text-sm ${isDark ? "text-zinc-500" : "text-zinc-550"} max-w-xs mx-auto mb-6', [
              Component.text('Rent out your apartment, room, bedspace, or commercial lot securely.'),
            ]),
            button(
              classes:
                  'px-6 py-3 rounded-xl font-semibold text-white logo-gradient hover:opacity-90 transition-opacity inline-flex items-center gap-2 border-0 cursor-pointer',
              events: {'click': (_) => s.setState(() => s.showListPropertyModal = true)},
              [lIcon('plus', cls: 'w-4 h-4'), Component.text(' List a Property')],
            ),
          ])
        else ...[
          div(classes: 'flex items-center justify-between', [
            h2(classes: 'm-0 text-xl font-bold', [Component.text('My Properties'), span(classes: 'ml-2 text-sm font-semibold text-[#4f46e5]', [Component.text('${myProperties.length}')])]),
            button(
              classes:
                  'px-4 py-2 rounded-xl text-sm font-semibold text-white logo-gradient hover:opacity-90 transition-opacity border-0 cursor-pointer',
              events: {'click': (_) => s.setState(() => s.showListPropertyModal = true)},
              [Component.text('+ List Another')],
            ),
          ]),
          div(classes: 'grid grid-cols-1 md:grid-cols-2 gap-4', [
            for (final p in myProperties) _propertyCard(p, isDark, isHostView: true),
          ]),
        ],
      ]);
    }
  }

  // ── Filter Builder Helpers ──────────────────────────────────────────────────

  /// W30: small label above a filter control.
  Component _lab(String text, bool isDark, Component child) => div(
        classes: 'flex flex-col gap-1.5 ${text == "Search" ? "flex-1 min-w-[220px]" : ""}',
        [
          span(classes: 'text-xs font-semibold ${isDark ? "text-zinc-400" : "text-[#52525b]"}', [Component.text(text)]),
          child,
        ],
      );

  Component _buildVehicleFilters(bool isDark, TranyxAppState s, {required int resultCount}) {
    final field =
        'text-xs h-10 px-3 rounded-xl border outline-none cursor-pointer '
        '${isDark ? "bg-zinc-900 border-zinc-700 text-zinc-100" : "bg-white border-[#e4e4e7] text-[#18181b]"}';
    final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
    final distLabel = !signedIn
        ? ''
        : (s.geofenceRadius >= 999.0
            ? 'any distance'
            : 'within ${s.geofenceRadius.toStringAsFixed(0)} km');
    return div(classes: 'space-y-3', [
      div(classes: 'flex flex-wrap items-end gap-3', [
        _lab('Search', isDark, div(
          classes:
              'w-full flex items-center gap-2 h-10 px-3 rounded-xl border '
              '${isDark ? "bg-zinc-900 border-zinc-700" : "bg-white border-[#e4e4e7]"}',
          [
            lIcon('search', cls: 'w-4 h-4 ${isDark ? "text-zinc-500" : "text-zinc-400"}'),
            input(
              classes:
                  'bg-transparent border-none outline-none flex-1 text-sm min-w-0 '
                  '${isDark ? "text-zinc-100 placeholder-zinc-500" : "text-[#18181b] placeholder-[#71717a]"}',
              type: InputType.search,
              attributes: {
                'placeholder': 'Search vehicles, location...',
                'value': _searchQuery,
                'id': 'w30-vehicle-search',
                'name': 'w30-vehicle-search',
              },
              events: {
                'input': (e) => setState(() => _searchQuery = getInputValue(e.target)),
              },
            ),
          ],
        )),
        _lab('Type', isDark, select(
          classes: field,
          events: {
            'change': (e) => setState(() => _selectedVehicleType = getInputValue(e.target)),
          },
          [
            option(value: 'any', selected: _selectedVehicleType == 'any', [Component.text('All Types')]),
            option(value: 'car', selected: _selectedVehicleType == 'car', [Component.text('Cars')]),
            option(value: 'motorcycle', selected: _selectedVehicleType == 'motorcycle', [Component.text('Motorcycles')]),
            option(value: 'mpv', selected: _selectedVehicleType == 'mpv', [Component.text('MPV / Van')]),
            option(value: 'truck', selected: _selectedVehicleType == 'truck', [Component.text('Trucks')]),
            option(value: 'electric', selected: _selectedVehicleType == 'electric', [Component.text('Electric')]),
          ],
        )),
        _lab('Distance', isDark, select(
          classes: field,
          events: {
            'change': (e) {
              final val = getInputValue(e.target);
              s.setState(() => s.geofenceRadius = double.parse(val));
            },
          },
          [
            option(value: '5.0', selected: s.geofenceRadius == 5.0, [Component.text('Within 5 km')]),
            option(value: '15.0', selected: s.geofenceRadius == 15.0, [Component.text('Within 15 km')]),
            option(value: '30.0', selected: s.geofenceRadius == 30.0, [Component.text('Within 30 km')]),
            option(value: '50.0', selected: s.geofenceRadius == 50.0, [Component.text('Within 50 km')]),
            option(value: '100.0', selected: s.geofenceRadius == 100.0, [Component.text('Within 100 km')]),
            option(value: '9999.0', selected: s.geofenceRadius >= 999.0, [Component.text('Any Distance')]),
          ],
        )),
        _lab('Max Price', isDark, select(
          classes: field,
          events: {
            'change': (e) {
              final val = getInputValue(e.target);
              setState(() => _maxPrice = val == 'any' ? null : double.tryParse(val));
            },
          },
          [
            option(value: 'any', selected: _maxPrice == null, [Component.text('Any Price')]),
            option(value: '1500', selected: _maxPrice == 1500, [Component.text('Under ₱1,500/day')]),
            option(value: '3000', selected: _maxPrice == 3000, [Component.text('Under ₱3,000/day')]),
            option(value: '5000', selected: _maxPrice == 5000, [Component.text('Under ₱5,000/day')]),
            option(value: '10000', selected: _maxPrice == 10000, [Component.text('Under ₱10,000/day')]),
          ],
        )),
        _lab('Rent option', isDark, select(
          classes: field,
          events: {
            'change': (e) => setState(() => _selectedDurationFilter = getInputValue(e.target)),
          },
          [
            option(value: 'any', selected: _selectedDurationFilter == 'any', [Component.text('Any Rent Option')]),
            option(value: 'daily', selected: _selectedDurationFilter == 'daily', [Component.text('Daily')]),
            option(value: 'weekly', selected: _selectedDurationFilter == 'weekly', [Component.text('Weekly')]),
            option(value: 'monthly', selected: _selectedDurationFilter == 'monthly', [Component.text('Monthly')]),
          ],
        )),
      ]),
      div(classes: 'flex items-center justify-between gap-3', [
        p(classes: 'm-0 text-xs font-medium ${isDark ? "text-zinc-400" : "text-[#71717a]"}', [
          Component.text(
            signedIn
                ? '$resultCount vehicle${resultCount == 1 ? "" : "s"} $distLabel of you'
                : '$resultCount vehicle${resultCount == 1 ? "" : "s"} · $kPublicAddressMask',
          ),
        ]),
        if (signedIn) div(classes: 'hidden md:flex items-center gap-1', [
          button(
            classes:
                'h-9 px-3 rounded-lg text-xs font-semibold border cursor-pointer '
                '${!_rentalsMapView
                    ? (isDark ? "bg-zinc-800 border-zinc-600 text-white" : "bg-[#18181b] border-[#18181b] text-white")
                    : (isDark ? "bg-transparent border-zinc-700 text-zinc-400" : "bg-white border-[#e4e4e7] text-[#52525b]")}',
            attributes: {'type': 'button'},
            events: {'click': (_) => setState(() => _rentalsMapView = false)},
            [Component.text('Grid')],
          ),
          button(
            classes:
                'h-9 px-3 rounded-lg text-xs font-semibold border cursor-pointer '
                '${_rentalsMapView
                    ? (isDark ? "bg-zinc-800 border-zinc-600 text-white" : "bg-[#18181b] border-[#18181b] text-white")
                    : (isDark ? "bg-transparent border-zinc-700 text-zinc-400" : "bg-white border-[#e4e4e7] text-[#52525b]")}',
            attributes: {'type': 'button'},
            events: {'click': (_) => setState(() => _rentalsMapView = true)},
            [Component.text('Map')],
          ),
        ]),
      ]),
    ]);
  }

  Component _buildPropertyFilters(bool isDark, TranyxAppState s, {required int resultCount}) {
    final field =
        'text-xs h-10 px-3 rounded-xl border outline-none cursor-pointer '
        '${isDark ? "bg-zinc-900 border-zinc-700 text-zinc-100" : "bg-white border-[#e4e4e7] text-[#18181b]"}';
    final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
    final distLabel = !signedIn
        ? ''
        : (s.geofenceRadius >= 999.0
            ? 'any distance'
            : 'within ${s.geofenceRadius.toStringAsFixed(0)} km');
    return div(classes: 'space-y-3', [
      div(classes: 'flex flex-wrap items-center gap-3', [
        div(
          classes:
              'flex-1 min-w-[220px] flex items-center gap-2 h-11 px-3 rounded-xl border '
              '${isDark ? "bg-zinc-900 border-zinc-700" : "bg-white border-[#e4e4e7]"}',
          [
            lIcon('search', cls: 'w-4 h-4 ${isDark ? "text-zinc-500" : "text-zinc-400"}'),
            input(
              classes:
                  'bg-transparent border-none outline-none flex-1 text-sm min-w-0 '
                  '${isDark ? "text-zinc-100 placeholder-zinc-500" : "text-[#18181b] placeholder-[#71717a]"}',
              type: InputType.search,
              attributes: {
                'placeholder': 'Search property title, address, description...',
                'value': _searchQuery,
              },
              events: {
                'input': (e) => setState(() => _searchQuery = getInputValue(e.target)),
              },
            ),
          ],
        ),
        // Category filter
        select(
          classes: field,
          events: {
            'change': (e) {
              final val = getInputValue(e.target);
              setState(() {
                _selectedCategory = val == 'any' ? null : PropertyCategory.values.firstWhere((c) => c.name == val);
                // Clear type filter if not compatible with new category
                if (_selectedCategory != null && _selectedType != null && _selectedType!.category != _selectedCategory) {
                  _selectedType = null;
                }
              });
            },
          },
          [
            option(value: 'any', [Component.text('All Categories')]),
            for (final c in PropertyCategory.values)
              option(value: c.name, selected: _selectedCategory == c, [Component.text(c.label)]),
          ],
        ),
        // Type filter
        select(
          classes: field,
          events: {
            'change': (e) {
              final val = getInputValue(e.target);
              setState(() {
                _selectedType = val == 'any' ? null : PropertyType.values.firstWhere((t) => t.name == val);
              });
            },
          },
          [
            option(value: 'any', [Component.text('All Types')]),
            for (final t in PropertyType.values.where((t) => _selectedCategory == null || t.category == _selectedCategory))
              option(value: t.name, selected: _selectedType == t, [Component.text(t.label)]),
          ],
        ),
        // Distance
        select(
          classes: field,
          events: {
            'change': (e) {
              final val = getInputValue(e.target);
              s.setState(() => s.geofenceRadius = double.parse(val));
            },
          },
          [
            option(value: '5.0', selected: s.geofenceRadius == 5.0, [Component.text('Within 5 km')]),
            option(value: '15.0', selected: s.geofenceRadius == 15.0, [Component.text('Within 15 km')]),
            option(value: '30.0', selected: s.geofenceRadius == 30.0, [Component.text('Within 30 km')]),
            option(value: '50.0', selected: s.geofenceRadius == 50.0, [Component.text('Within 50 km')]),
            option(value: '100.0', selected: s.geofenceRadius == 100.0, [Component.text('Within 100 km')]),
            option(value: '9999.0', selected: s.geofenceRadius >= 999.0, [Component.text('Any Distance')]),
          ],
        ),
        // Max price (free-form peso amount, as before)
        input(
          classes:
              'text-xs h-10 px-3 w-32 rounded-xl border outline-none '
              '${isDark ? "bg-zinc-900 border-zinc-700 text-zinc-100 placeholder-zinc-500" : "bg-white border-[#e4e4e7] text-[#18181b] placeholder-[#71717a]"}',
          type: InputType.number,
          attributes: {'placeholder': 'Any Price', 'aria-label': 'Max price', 'value': _maxPrice?.toString() ?? ''},
          events: {
            'input': (e) {
              final val = getInputValue(e.target);
              setState(() => _maxPrice = val.trim().isEmpty ? null : double.tryParse(val));
            },
          },
        ),
        // Rate option filter (monthly, weekly, daily, yearly)
        select(
          classes: field,
          events: {'change': (e) => setState(() => _selectedDurationFilter = getInputValue(e.target))},
          [
            option(value: 'any', selected: _selectedDurationFilter == 'any', [Component.text('Any Rent Option')]),
            option(value: 'daily', selected: _selectedDurationFilter == 'daily', [Component.text('Offers Daily')]),
            option(value: 'weekly', selected: _selectedDurationFilter == 'weekly', [Component.text('Offers Weekly')]),
            option(value: 'monthly', selected: _selectedDurationFilter == 'monthly', [Component.text('Offers Monthly')]),
            option(value: 'yearly', selected: _selectedDurationFilter == 'yearly', [Component.text('Offers Yearly')]),
          ],
        ),
      ]),
      p(classes: 'm-0 text-xs font-medium ${isDark ? "text-zinc-400" : "text-[#71717a]"}', [
        Component.text(signedIn
            ? '$resultCount ${resultCount == 1 ? "property" : "properties"} $distLabel of you'
            : '$resultCount ${resultCount == 1 ? "property" : "properties"} · $kPublicAddressMask'),
      ]),
    ]);
  }

  // ── Card Rendering Components ──────────────────────────────────────────────

  Component _activeVehicleCard(Map<String, dynamic> active, bool isDark) {
    final s = component.state;
    final rentalId = (active['rentalId'] ?? active['id'])?.toString() ?? '';

    // Cross-reference listing from realtimeRentals to safely recover metadata and plate number
    final listing = s.realtimeRentals.firstWhere(
      (element) => element['id'] == rentalId,
      orElse: () => <String, dynamic>{},
    );

    final rawStatus = (active['status'] ?? 'Booked').toString();
    final isSigned = (active['signedAt'] != null && (active['signedAt'] as num) > 0) ||
        (active['signatureName'] != null && active['signatureName'].toString().isNotEmpty && active['signatureName'].toString() != 'null') ||
        (active['signatureHash'] != null && active['signatureHash'].toString().isNotEmpty);

    final isAwaitingSignature = !isSigned && (
      rawStatus.toLowerCase() == 'awaiting signature' ||
      rawStatus.toLowerCase() == 'approved'
    );
    final status = isAwaitingSignature ? 'Awaiting Signature' : (active['status'] as String? ?? 'Booked');
    final isOngoing = status == 'Ongoing' || status == 'Active' || status == 'On the way to Rentee' || status == 'Returning';

    final rawBrand = (active['brand'] ?? listing['brand'] ?? '').toString().trim();
    final rawModel = (active['model'] ?? listing['model'] ?? '').toString().trim();
    final vehicleTitle = '$rawBrand $rawModel'.trim().isNotEmpty ? '$rawBrand $rawModel'.trim() : 'Vehicle Rental';

    final rawPlate = (active['plateNumber'] ?? listing['plateNumber'])?.toString().trim();
    final hasValidPlate = rawPlate != null && rawPlate.isNotEmpty && rawPlate.toLowerCase() != 'null';
    final plateBadge = hasValidPlate ? ' • $rawPlate' : '';

    final chatId = 'rental_${rentalId}_${s.userProfile?.uid}';
    final unreadCount = s.getUnreadChatCount(chatId);

    final endMs = (active['endDate'] as num?)?.toInt() ?? (listing['endDate'] as num?)?.toInt();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isOverdue = isOngoing && endMs != null && nowMs > endMs;

    return div(
      classes:
          'p-5 rounded-2xl border ${isOverdue ? "border-red-500/50 bg-red-500/10" : (isOngoing ? "border-emerald-500/40 bg-emerald-500/10" : (isAwaitingSignature ? "border-amber-500/50 bg-amber-500/10" : "border-purple-500/30 bg-purple-500/10"))} cursor-pointer hover:opacity-95 transition-all mb-4 ${s.rentalsPanelMode && s.showRentalDetailsModal && s.selectedRentalDetailsData?['id'] == active['id'] ? (isDark ? "ring-2 ring-indigo-400" : "ring-2 ring-[#4f46e5]") : ""}',
      attributes: {if (s.rentalsPanelMode && s.showRentalDetailsModal && s.selectedRentalDetailsData?['id'] == active['id']) 'aria-current': 'true'},
      events: {
        'click': (_) => s.setState(() {
          s.selectedRentalData = active;
          s.selectedRentalDetailsData = active;
          s.selectedRentalDetailsIsProperty = false;
          s.showRentalDetailsModal = true;
        }),
      },
      [
        div(classes: 'flex items-center justify-between mb-3', [
          div(classes: 'flex items-center gap-3', [
            div(
              classes: 'p-2 rounded-xl ${isOverdue ? "bg-red-500/20" : (isOngoing ? "bg-emerald-500/20" : (isAwaitingSignature ? "bg-amber-500/20" : "bg-purple-500/20"))}',
              [lIcon(isOverdue ? 'alert-triangle' : (isAwaitingSignature ? 'file-signature' : 'car'), cls: 'w-5 h-5 ${isOverdue ? "text-red-400" : (isOngoing ? "text-emerald-400" : (isAwaitingSignature ? "text-amber-400" : "text-purple-400"))}')],
            ),
            div([
              p(
                classes:
                    'text-xs font-semibold ${isOverdue ? "text-red-400 animate-pulse" : (isOngoing ? "text-emerald-400" : (isAwaitingSignature ? "text-amber-400 animate-pulse" : "text-purple-400"))} uppercase tracking-wider',
                [
                  Component.text(
                    isOverdue
                        ? '🚨 Overdue Return • Return Required'
                        : (isOngoing
                            ? 'Active Vehicle Rental • $status'
                            : (isAwaitingSignature
                                ? 'Upcoming Schedule • Action Required (Review & Sign)'
                                : 'Upcoming Schedule • $status')),
                  ),
                ],
              ),
              p(classes: 'font-bold text-base', [
                Component.text('$vehicleTitle$plateBadge'),
              ]),
            ]),
          ]),
          div(classes: 'flex items-center gap-2', [
            if (isAwaitingSignature) ...[
              button(
                classes:
                    'px-3 py-2 rounded-xl text-xs font-bold text-red-400 bg-red-500/10 hover:bg-red-500/20 border border-red-500/30 transition-all cursor-pointer flex items-center gap-1.5',
                events: {
                  'click': (e) async {
                    e.stopPropagation();
                    final confirmed = confirmDialog(
                      'Are you sure you want to cancel this booking request? Your locked funds will be 100% refunded.',
                    );
                    if (confirmed) {
                      try {
                        final targetReqId = active['id']?.toString() ?? rentalId;
                        await s.firestore.cancelBookingRequest(targetReqId);
                        await s.loadRenterPendingRequests();
                        await s.loadUserProfile();
                        s.showAppToast('Booking Cancelled', 'Your request has been cancelled and full refund credited.');
                      } catch (err) {
                        s.showAppToast('Error', 'Failed to cancel request: $err');
                      }
                    }
                  },
                },
                [lIcon('x', cls: 'w-3.5 h-3.5'), Component.text('Cancel Request')],
              ),
              button(
                classes:
                    'px-4 py-2 rounded-xl text-xs font-bold text-white bg-emerald-600 hover:bg-emerald-500 transition-all shadow-lg shadow-emerald-600/30 border-0 cursor-pointer flex items-center gap-1.5 animate-pulse',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.signingContractId = rentalId;
                      s.signingContractRequestId = active['id']?.toString();
                      s.signingContractTitle = '$vehicleTitle Rental Agreement';
                      s.signingContractTerms = active['contractTerms'] ?? listing['contractTerms'] ?? 'Rental Agreement terms';
                      s.signingContractIsProperty = false;
                      s.showSignContractModal = true;
                    });
                  },
                },
                [lIcon('file-signature', cls: 'w-3.5 h-3.5'), Component.text('Review & Sign')],
              ),
            ],
            if (!isAwaitingSignature && unreadCount > 0)
              span(
                classes:
                    'px-2 py-1 rounded-lg text-xs font-black bg-red-500/10 text-red-500 border border-red-500/30 flex items-center gap-1 animate-pulse',
                [
                  lIcon('message-square', cls: 'w-3 h-3 text-red-500'),
                  Component.text('$unreadCount New'),
                ],
              ),
          ]),
        ]),
        div(classes: 'flex items-center justify-between text-xs ${isOverdue ? "text-red-300" : (isOngoing ? "text-emerald-300/80" : (isAwaitingSignature ? "text-amber-300/90" : "text-purple-300/80"))}', [
          p([
            Component.text(
              isOverdue
                  ? 'Scheduled return has passed. Please return immediately to avoid late penalties.'
                  : (isOngoing
                      ? 'Click card to view tracker and live trip map'
                      : (isAwaitingSignature
                          ? 'Action Required: Host approved your booking! Review and sign the agreement to activate.'
                          : 'Reservation confirmed. Handover will begin at scheduled time.')),
            ),
          ]),
          div(classes: 'flex items-center gap-2', [
            if (active['allowChat'] == true)
              button(
                classes:
                    'px-3 py-1.5 rounded-lg text-xs font-bold text-blue-400 hover:bg-blue-500/15 border border-blue-500/30 cursor-pointer bg-transparent relative',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.openChat(chatId);
                  },
                },
                [
                  lIcon('message-square', cls: 'w-3.5 h-3.5 mr-1 inline'),
                  Component.text('Chat Host'),
                  if (unreadCount > 0)
                    span(
                      classes:
                          'absolute -top-1 -right-1 px-1.5 py-0.5 text-[9px] font-black text-white bg-red-500 rounded-full border border-white animate-pulse',
                      [Component.text('$unreadCount')],
                    ),
                ],
              )
            else
              span(classes: 'text-zinc-550 italic mr-1', [Component.text('Chat disabled')]),
            if (status == 'Returning' || status == 'Arrived at Return Location')
              button(
                classes:
                    'px-3.5 py-2 rounded-xl text-xs font-bold text-white bg-blue-600 hover:bg-blue-500 shadow-md shadow-blue-500/30 transition-all border-0 cursor-pointer flex items-center gap-1.5 animate-pulse',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedRentalData = active;
                      s.showRentalTrackerMap = true;
                    });
                  },
                },
                [
                  lIcon('navigation', cls: 'w-3.5 h-3.5 text-white'),
                  Component.text('Return Navigation'),
                ],
              )
            else if (isOngoing && !isOverdue) ...[
              button(
                classes:
                    'px-3.5 py-2 rounded-xl text-xs font-bold text-white bg-blue-600/80 hover:bg-blue-600 transition-colors border-0 cursor-pointer flex items-center gap-1.5',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedRentalData = active;
                      s.showRentalTrackerMap = true;
                    });
                  },
                },
                [
                  lIcon('navigation', cls: 'w-3.5 h-3.5 text-white'),
                  Component.text('Return Trip'),
                ],
              ),
              button(
                classes:
                    'px-4 py-2 rounded-xl text-xs font-bold bg-purple-500/20 text-purple-300 hover:bg-purple-500/30 transition-colors border-0 cursor-pointer',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedRentalData = active;
                      s.showExtendRentalModal = true;
                    });
                  },
                },
                [Component.text('Extend')],
              ),
            ] else if (isOverdue) ...[
              button(
                classes:
                    'px-3.5 py-2 rounded-xl text-xs font-bold text-white bg-red-600 hover:bg-red-500 shadow-md shadow-red-500/30 transition-all border-0 cursor-pointer flex items-center gap-1.5 animate-pulse',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedRentalData = active;
                      s.showRentalTrackerMap = true;
                    });
                  },
                },
                [
                  lIcon('navigation', cls: 'w-3.5 h-3.5 text-white'),
                  Component.text('Return Vehicle Now'),
                ],
              ),
              span(
                classes:
                    'px-3 py-1.5 rounded-xl text-xs font-bold bg-red-500/20 text-red-300 border border-red-500/30',
                [Component.text('Overdue')],
              ),
            ],
          ]),
        ]),
        if (active['signatureHash'] != null)
          div(classes: 'mt-3 p-2.5 rounded-xl bg-green-500/10 border border-green-500/25 space-y-1', [
            p(classes: 'text-[10px] font-bold text-green-400 uppercase tracking-wider', [
              Component.text('✓ Signed Lease Details (Cryptographic SHA-256)'),
            ]),
            p(classes: 'text-[9px] font-mono text-green-300/80 break-all leading-normal', [
              Component.text(active['signatureHash'] as String),
            ]),
          ]),
      ],
    );
  }

  Component _activePropertyCard(dynamic active, bool isDark) {
    final s = component.state;
    final isModel = active is PropertyRental;
    final propId = isModel ? active.id : (active['propertyId'] ?? active['id'])?.toString() ?? '';
    final reqId = isModel ? active.currentRequestId : active['id']?.toString();
    final title = isModel ? active.title : (active['title']?.toString() ?? 'Property Lease');
    final contractTerms = isModel ? active.contractTerms : (active['contractTerms']?.toString() ?? 'Standard Lease Agreement terms');
    final priceMonthly = isModel ? active.priceMonthly : ((active['priceMonthly'] ?? active['totalCost'] ?? 0.0) as num).toDouble();
    final depositMonths = isModel ? active.depositMonths : ((active['depositMonths'] ?? 0) as num).toInt();
    final allowChat = isModel ? active.allowChat : (active['allowChat'] == true);
    final signatureHash = isModel ? active.signatureHash : active['signatureHash']?.toString();
    final chatId = 'property_${propId}_${s.userProfile?.uid}';
    final unreadCount = s.getUnreadChatCount(chatId);

    final rawStatus = isModel ? active.status : (active['status']?.toString() ?? 'Booked');
    final isSigned = (isModel ? active.signedAt != null : (active['signedAt'] != null && (active['signedAt'] is num ? (active['signedAt'] as num) > 0 : true))) ||
        (signatureHash != null && signatureHash.isNotEmpty && signatureHash != 'null') ||
        (isModel ? (active.renteeSignatureName != null && active.renteeSignatureName!.isNotEmpty) : (active['renteeSignatureName'] != null && active['renteeSignatureName'].toString().isNotEmpty && active['renteeSignatureName'].toString() != 'null'));

    final isAwaitingSignature = !isSigned && (
      rawStatus.toLowerCase() == 'awaiting signature' ||
      rawStatus.toLowerCase() == 'approved'
    );
    final status = isAwaitingSignature ? 'Awaiting Signature' : rawStatus;

    return div(
      classes:
          'p-5 rounded-2xl border ${isAwaitingSignature ? "border-amber-500/50 bg-amber-500/10" : "border-purple-500/30 bg-purple-500/10"} cursor-pointer hover:opacity-95 transition-all mb-4 ${s.rentalsPanelMode && s.showRentalDetailsModal && s.selectedRentalDetailsData?['id'] == active['id'] ? (isDark ? "ring-2 ring-indigo-400" : "ring-2 ring-[#4f46e5]") : ""}',
      attributes: {if (s.rentalsPanelMode && s.showRentalDetailsModal && s.selectedRentalDetailsData?['id'] == active['id']) 'aria-current': 'true'},
      events: {
        'click': (_) {
          s.setState(() {
            s.selectedPropertyData = active;
            s.selectedRentalDetailsData = active;
            s.selectedRentalDetailsIsProperty = true;
            s.showRentalDetailsModal = true;
          });
        },
      },
      [
        div(classes: 'flex items-center justify-between mb-3', [
          div(classes: 'flex items-center gap-3', [
            div(
              classes: 'p-2 rounded-xl ${isAwaitingSignature ? "bg-amber-500/20" : "bg-purple-500/20"}',
              [lIcon(isAwaitingSignature ? 'file-signature' : 'home', cls: 'w-5 h-5 ${isAwaitingSignature ? "text-amber-400" : "text-purple-400"}')],
            ),
            div([
              p(
                classes:
                    'text-xs font-semibold ${isAwaitingSignature ? "text-amber-400 animate-pulse" : "text-purple-400"} uppercase tracking-wider',
                [
                  Component.text(
                    isAwaitingSignature
                        ? 'Upcoming Lease • Action Required (Review & Sign)'
                        : 'Active Lease • $status',
                  ),
                ],
              ),
              p(classes: 'font-bold', [Component.text(title)]),
            ]),
          ]),
          div(classes: 'flex items-center gap-2', [
            if (isAwaitingSignature) ...[
              button(
                classes:
                    'px-3 py-2 rounded-xl text-xs font-bold text-red-400 bg-red-500/10 hover:bg-red-500/20 border border-red-500/30 transition-all cursor-pointer flex items-center gap-1.5',
                events: {
                  'click': (e) async {
                    e.stopPropagation();
                    final confirmed = confirmDialog(
                      'Are you sure you want to cancel this lease request? Your locked funds will be 100% refunded.',
                    );
                    if (confirmed) {
                      try {
                        final targetReqId = (reqId != null && reqId.isNotEmpty) ? reqId : propId;
                        await s.firestore.cancelPropertyBookingRequest(targetReqId);
                        await s.loadRenterPendingRequests();
                        await s.loadUserProfile();
                        s.showAppToast('Lease Request Cancelled', 'Your request has been cancelled and full refund credited.');
                      } catch (err) {
                        s.showAppToast('Error', 'Failed to cancel lease request: $err');
                      }
                    }
                  },
                },
                [lIcon('x', cls: 'w-3.5 h-3.5'), Component.text('Cancel Request')],
              ),
              button(
                classes:
                    'px-4 py-2 rounded-xl text-xs font-bold text-white bg-emerald-600 hover:bg-emerald-500 transition-all shadow-lg shadow-emerald-600/30 border-0 cursor-pointer flex items-center gap-1.5 animate-pulse',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.signingContractId = propId;
                      s.signingContractRequestId = reqId;
                      s.signingContractTitle = '$title Lease Agreement';
                      s.signingContractTerms = contractTerms;
                      s.signingContractIsProperty = true;
                      s.showSignContractModal = true;
                    });
                  },
                },
                [lIcon('file-signature', cls: 'w-3.5 h-3.5'), Component.text('Review & Sign')],
              ),
            ],
            if (!isAwaitingSignature && unreadCount > 0)
              span(
                classes:
                    'px-2 py-1 rounded-lg text-xs font-black bg-red-500/10 text-red-500 border border-red-500/30 flex items-center gap-1 animate-pulse',
                [
                  lIcon('message-square', cls: 'w-3 h-3 text-red-500'),
                  Component.text('$unreadCount New'),
                ],
              ),
          ]),
        ]),
        div(classes: 'flex items-center justify-between text-xs ${isAwaitingSignature ? "text-amber-300/90" : "text-purple-300"}', [
          p([
            Component.text(
              isAwaitingSignature
                  ? 'Action Required: Host approved your request! Review and sign the lease agreement to activate.'
                  : 'Rent: ₱ ${priceMonthly.toStringAsFixed(0)}/mo • Deposit: $depositMonths mo',
            ),
          ]),
          if (allowChat)
            () {
              return button(
                classes:
                    'px-3 py-1.5 rounded-lg text-xs font-bold text-blue-400 hover:bg-blue-500/15 border border-blue-500/30 cursor-pointer bg-transparent relative',
                events: {
                  'click': (_) {
                    s.openChat(chatId);
                  },
                },
                [
                  lIcon('message-square', cls: 'w-3.5 h-3.5 mr-1 inline'),
                  Component.text('Chat Owner'),
                  if (unreadCount > 0)
                    span(
                      classes:
                          'absolute -top-1 -right-1 px-1.5 py-0.5 text-[9px] font-black text-white bg-red-500 rounded-full border border-white animate-pulse',
                      [Component.text('$unreadCount')],
                    ),
                ],
              );
            }()
          else
            span(classes: 'text-zinc-550 italic', [Component.text('Chat disabled by host')]),
        ]),
        if (signatureHash != null && signatureHash.isNotEmpty)
          div(classes: 'mt-3 p-2.5 rounded-xl bg-green-500/10 border border-green-500/25 space-y-1', [
            p(classes: 'text-[10px] font-bold text-green-400 uppercase tracking-wider', [
              Component.text('✓ Signed Lease Details (Cryptographic SHA-256)'),
            ]),
            p(classes: 'text-[9px] font-mono text-green-300/80 break-all leading-normal', [
              Component.text(signatureHash),
            ]),
          ]),
      ],
    );
  }

  int? _toEpochMs(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is DateTime) return val.millisecondsSinceEpoch;
    if (val is num) return val.toInt();
    try {
      return (val as dynamic).millisecondsSinceEpoch as int?;
    } catch (_) {}
    try {
      return (val as dynamic).toMillis() as int?;
    } catch (_) {}
    if (val is String) {
      return DateTime.tryParse(val)?.millisecondsSinceEpoch;
    }
    return null;
  }

  String _formatDate(int? ms) {
    if (ms == null) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day.toString().padLeft(2, '0')}, ${dt.year}';
  }

  Component _pendingRequestCard(Map<String, dynamic> req, bool isProperty, bool isDark) {
    final s = component.state;
    final reqId = req['id']?.toString() ?? '';

    // Resolve entity details from real-time cache with fallback to snapshot
    String title;
    String? photoUrl;
    String address;
    Map<String, dynamic>? listingMap;

    if (isProperty) {
      final propId = (req['propertyId'] ?? req['listingId'])?.toString();
      PropertyRental? prop;
      if (propId != null && propId.isNotEmpty) {
        for (final p in s.realtimeProperties) {
          if (p.id == propId) {
            prop = p;
            break;
          }
        }
      }
      title = prop?.title ?? req['title'] ?? req['propertyTitle'] ?? 'Property Rental';
      if (prop != null && prop.photoUrls.isNotEmpty) {
        photoUrl = prop.photoUrls.first;
      } else if (req['photoUrl'] != null && req['photoUrl'].toString().isNotEmpty) {
        photoUrl = req['photoUrl'].toString();
      } else if (req['photoUrls'] is List && (req['photoUrls'] as List).isNotEmpty) {
        photoUrl = (req['photoUrls'] as List).first.toString();
      }
      address = prop?.address ?? req['address'] ?? req['city'] ?? 'Location on file';
      listingMap = prop?.toMap() ?? {
        'id': propId,
        'title': title,
        'address': address,
        'photoUrls': photoUrl != null ? [photoUrl] : [],
        'priceDaily': req['priceDaily'] ?? req['totalCost'],
        'status': 'Pending Approval',
      };
    } else {
      final rentalId = (req['rentalId'] ?? req['listingId'])?.toString();
      Map<String, dynamic>? rental;
      if (rentalId != null && rentalId.isNotEmpty) {
        for (final r in s.realtimeRentals) {
          if (r['id'] == rentalId) {
            rental = r;
            break;
          }
        }
      }
      final brand = (rental?['brand'] ?? req['brand'] ?? '').toString();
      final model = (rental?['model'] ?? req['model'] ?? req['title'] ?? '').toString();
      title = '$brand $model'.trim();
      if (title.isEmpty) title = 'Vehicle Rental';

      photoUrl = rental?['frontPhotoUrl'] ?? rental?['photoUrl'] ?? req['frontPhotoUrl'] ?? req['photoUrl'];
      address = rental?['pickupAddress'] ?? req['pickupAddress'] ?? 'Pickup location on file';
      listingMap = rental ?? {
        'id': rentalId,
        'brand': brand,
        'model': model.isNotEmpty ? model : title,
        'frontPhotoUrl': photoUrl,
        'pickupAddress': address,
        'priceDaily': req['dailyRate'] ?? req['priceDaily'] ?? req['totalCost'],
        'status': 'Pending Approval',
      };
    }

    final startMs = _toEpochMs(req['startDate']);
    final endMs = _toEpochMs(req['endDate']);
    final hasDates = startMs != null && endMs != null;
    final dateRangeStr = hasDates
        ? '${_formatDate(startMs)} – ${_formatDate(endMs)}'
        : (req['multiplier'] != null && req['durationType'] != null)
            ? '${req['multiplier']} ${req['durationType']}'
            : '';

    final totalCost = req['totalCost'] ?? req['amount'] ?? 0;

    void openDetails() {
      final listing = listingMap ?? <String, dynamic>{};
      if (isProperty) {
        _openPropertyBooking(listing);
      } else {
        _openVehicleBooking(listing);
      }
    }

    return div(
      classes:
          'p-5 rounded-2xl border ${isDark ? "border-zinc-800 bg-zinc-900/60 hover:border-purple-500/40" : "border-zinc-200 bg-white hover:border-purple-300 shadow-sm"} mb-4 transition-all duration-200 flex flex-col md:flex-row md:items-center justify-between gap-4 cursor-pointer',
      events: {
        'click': (_) => openDetails(),
      },
      [
        // Left section: Image / Icon + Details
        div(classes: 'flex items-start md:items-center gap-4 flex-1 min-w-0', [
          if (photoUrl != null && photoUrl.isNotEmpty)
            img(
              src: photoUrl,
              classes: 'w-20 h-20 md:w-24 md:h-20 rounded-xl object-cover border ${isDark ? "border-zinc-800" : "border-zinc-200"} flex-shrink-0',
            )
          else
            div(
              classes: 'w-20 h-20 md:w-24 md:h-20 rounded-xl bg-purple-500/10 border border-purple-500/20 flex items-center justify-center flex-shrink-0',
              [lIcon(isProperty ? 'building' : 'car', cls: 'w-8 h-8 text-purple-400')],
            ),
          div(classes: 'min-w-0 flex-1 space-y-1', [
            div(classes: 'flex items-center gap-2', [
              span(
                classes:
                    'px-2 py-0.5 rounded text-[10px] bg-purple-500/15 text-purple-400 font-bold uppercase tracking-wider flex items-center gap-1',
                [
                  lIcon('clock', cls: 'w-3 h-3 text-purple-400 inline'),
                  Component.text('Awaiting Host Approval'),
                ],
              ),
              span(
                classes:
                    'px-2 py-0.5 rounded text-[10px] bg-yellow-500/15 text-yellow-400 font-bold uppercase tracking-wider',
                [Component.text('Pending')],
              ),
            ]),
            p(classes: 'font-bold text-base md:text-lg truncate', [Component.text(title)]),
            p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-600"} flex items-center gap-1.5 truncate', [
              lIcon('map-pin', cls: 'w-3.5 h-3.5 text-zinc-400 flex-shrink-0'),
              span(classes: 'truncate', [Component.text(address)]),
            ]),
            if (dateRangeStr.isNotEmpty)
              p(classes: 'text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"} flex items-center gap-1.5', [
                lIcon('calendar', cls: 'w-3.5 h-3.5 text-zinc-400 flex-shrink-0'),
                Component.text(dateRangeStr),
              ]),
          ]),
        ]),
        // Right section: Escrow amount & Actions
        div(classes: 'flex flex-row md:flex-col items-center md:items-end justify-between md:justify-center gap-2 flex-shrink-0 pt-2 md:pt-0 border-t md:border-t-0 ${isDark ? "border-zinc-800" : "border-zinc-100"}', [
          div(classes: 'text-left md:text-right', [
            p(classes: 'text-[10px] font-semibold text-zinc-400 uppercase tracking-wider', [
              Component.text('Escrow Locked'),
            ]),
            p(classes: 'font-black text-lg md:text-xl text-purple-400', [Component.text('₱$totalCost')]),
          ]),
          div(classes: 'flex items-center gap-2', [
            button(
              classes:
                  'px-3 py-1.5 text-xs font-bold text-zinc-300 hover:text-white bg-zinc-800/80 hover:bg-zinc-700/80 border border-zinc-700/60 rounded-lg transition-all cursor-pointer',
              events: {
                'click': (e) {
                  e.stopPropagation();
                  openDetails();
                },
              },
              [Component.text('View Details')],
            ),
            button(
              classes:
                  'px-3 py-1.5 text-xs font-bold text-red-400 hover:text-red-300 border border-red-500/25 hover:bg-red-500/10 rounded-lg transition-all cursor-pointer bg-transparent',
              events: {
                'click': (e) async {
                  e.stopPropagation();
                  final confirmed = confirmDialog(
                    'Are you sure you want to cancel this booking request? Your locked funds will be refunded.',
                  );
                  if (confirmed) {
                    try {
                      if (isProperty) {
                        await s.firestore.cancelPropertyBookingRequest(reqId);
                      } else {
                        await s.firestore.cancelBookingRequest(reqId);
                      }
                      await s.loadRenterPendingRequests();
                      await s.loadUserProfile();
                      s.showAppToast('Request Cancelled', 'Your request has been cancelled and funds refunded.');
                    } catch (e) {
                      s.showAppToast('Error', 'Failed to cancel request: $e');
                    }
                  }
                },
              },
              [Component.text('Cancel Request')],
            ),
          ]),
        ]),
      ],
    );
  }

  Component _vehicleCard(Map<String, dynamic> r, bool isDark, {bool isHostView = false}) {
    final s = component.state;
    final model = r['model'] ?? 'Unknown';
    final typeVal = r['type'] ?? r['vehicleType'];
    String type = typeVal?.toString().split('.').last ?? 'Unknown';
    if (type.toLowerCase() == 'null') type = 'Unknown';

    final priceVal = r['priceDaily'] ?? r['dailyRate'];
    final priceStr = (priceVal != null && priceVal.toString().toLowerCase() != 'null') ? priceVal.toString() : '0';

    final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
    final double? pickupLat = (r['pickupLat'] as num?)?.toDouble();
    final double? pickupLng = (r['pickupLng'] as num?)?.toDouble();
    final String locationLabel = signedIn && pickupLat != null && pickupLng != null
        ? '${calculateDistance(s.userLatitude, s.userLongitude, pickupLat, pickupLng).toStringAsFixed(1)} km'
        : kPublicAddressMask;

    final cardCls = isDark
        ? 'bg-zinc-900 border-zinc-800 hover:border-purple-500/40'
        : 'bg-white border-zinc-200 shadow-sm hover:shadow-md';

    final photoUrl =
        r['frontPhotoUrl'] ?? r['frontPhoto'] ?? r['photoUrl'] ?? r['interiorPhotoUrl'] ?? r['backPhotoUrl'];
    final hasPhoto = photoUrl != null && photoUrl.toString().isNotEmpty && photoUrl.toString() != 'null';

    final gpsTrackerId = r['gpsTrackerId'] as String?;
    final hasGps = gpsTrackerId != null && gpsTrackerId.isNotEmpty;
    final fuelType = r['fuelType'] as String? ?? 'Gasoline';
    final transmission = r['transmission'] as String? ?? 'Automatic';

    final renteeId = r['renteeId']?.toString();
    final hostId = r['hostId']?.toString();
    final isMyListing = s.userProfile?.uid != null && hostId == s.userProfile?.uid;
    final hasActiveRenter = renteeId != null && renteeId.isNotEmpty;
    final chatId = hasActiveRenter ? 'rental_${r['id']}_$renteeId' : null;
    final unreadCount = chatId != null ? s.getUnreadChatCount(chatId) : 0;

    return div(
      classes: 'p-5 rounded-2xl border transition-all card-hover cursor-pointer $cardCls '
          '${s.rentalsPanelMode && (s.showBookVehicleModal || s.showManageVehicleModal) && s.selectedRentalData?['id'] == r['id'] ? (isDark ? "ring-2 ring-indigo-400" : "ring-2 ring-[#4f46e5]") : ""}',
      attributes: {if (s.rentalsPanelMode && (s.showBookVehicleModal || s.showManageVehicleModal) && s.selectedRentalData?['id'] == r['id']) 'aria-current': 'true'},
      events: {
        if (!isHostView) 'click': (_) => _openVehicleBooking(r)
        else
          'click': (_) => s.openManageVehicle(r),
      },
      [
        div(classes: 'flex flex-wrap items-start justify-between gap-x-2 gap-y-1.5 mb-4 min-w-0', [
          div(classes: 'min-w-0 max-w-full', [
            p(classes: 'font-bold text-lg', [Component.text(model)]),
            p(classes: 'text-sm ${isDark ? "text-zinc-550" : "text-zinc-500"} capitalize flex flex-wrap items-center gap-1.5 min-w-0', [
              Component.text(type),
              span([], classes: 'inline-block w-1 h-1 rounded-full bg-zinc-500'),
              span(
                classes:
                    'text-[10px] font-bold text-indigo-400 bg-indigo-500/10 px-1.5 py-0.5 rounded-md uppercase tracking-wider',
                [
                  Component.text(fuelType),
                ],
              ),
              span([], classes: 'inline-block w-1 h-1 rounded-full bg-zinc-500'),
              span(
                classes:
                    'text-[10px] font-bold text-purple-400 bg-purple-500/10 px-1.5 py-0.5 rounded-md uppercase tracking-wider',
                [
                  Component.text(transmission),
                ],
              ),
            ]),
          ]),
          div(classes: 'flex flex-wrap items-center justify-end gap-1.5 max-w-full shrink-0 whitespace-nowrap ml-auto', [
            if (isHostView) ...[
              if (hasGps)
                span(
                  classes:
                      'px-2 py-1 rounded-lg text-[10px] font-bold bg-green-500/15 text-green-400 flex items-center gap-1',
                  attributes: {'title': 'GPS Tracker ID: $gpsTrackerId'},
                  [
                    lIcon('activity', cls: 'w-3 h-3 text-green-400 animate-pulse'),
                    Component.text('GPS Active (Online)'),
                  ],
                )
              else
                span(
                  classes:
                      'px-2 py-1 rounded-lg text-[10px] font-bold bg-amber-500/15 text-amber-400 flex items-center gap-1',
                  [
                    lIcon('alert-triangle', cls: 'w-3 h-3 text-amber-400'),
                    Component.text('No GPS Registered'),
                  ],
                ),
              if (unreadCount > 0)
                span(
                  classes:
                      'px-2 py-1 rounded-lg text-xs font-black bg-red-500/10 text-red-500 border border-red-500/30 flex items-center gap-1 animate-pulse',
                  [
                    lIcon('message-square', cls: 'w-3 h-3 text-red-500'),
                    Component.text('$unreadCount New'),
                  ],
                ),
            ] else if (hasGps) ...[
              span(
                classes:
                    'px-2 py-1 rounded-lg text-[10px] font-bold bg-green-500/15 text-green-400 flex items-center gap-0.5',
                attributes: {'title': 'GPS Tracker ID: $gpsTrackerId'},
                [
                  lIcon('map-pin', cls: 'w-2.5 h-2.5'),
                  Component.text('GPS Tracked'),
                ],
              ),
            ],
            if (!isHostView && isMyListing)
              span(
                classes:
                    'px-2 py-1 rounded-lg text-[10px] font-bold bg-purple-500/20 text-purple-300 border border-purple-500/40 flex items-center gap-1',
                [
                  lIcon('user', cls: 'w-2.5 h-2.5'),
                  Component.text('Your Listing'),
                ],
              ),
            Builder(
              builder: (context) {
                final statusStr = r['status']?.toString() ?? 'Available';
                final isNotAccepting = statusStr == 'Not Accepting Bookings' || r['acceptingBookings'] == false;
                if (isNotAccepting) {
                  return span(
                    classes: 'px-2 py-1 rounded-lg text-xs font-bold bg-amber-500/20 text-amber-400',
                    [Component.text('Not Accepting Bookings')],
                  );
                }

                // Check if vehicle is actively rented or ongoing and compute public return time
                final isRented = statusStr == 'Rented' || statusStr == 'Ongoing' || statusStr == 'Active';
                final endMs = (r['endDate'] as num?)?.toInt();
                final nowMs = DateTime.now().millisecondsSinceEpoch;

                if (isRented && endMs != null) {
                  if (endMs > nowMs) {
                    final diffMs = endMs - nowMs;
                    final diffMins = (diffMs / (60 * 1000)).round();

                    if (diffMins <= 60) {
                      return span(
                        classes:
                            'px-2 py-1 rounded-lg text-xs font-bold bg-emerald-500/20 text-emerald-400 flex items-center gap-1 animate-pulse',
                        [
                          lIcon('clock', cls: 'w-3 h-3 text-emerald-400'),
                          Component.text('In Use • Returns in ${diffMins > 0 ? diffMins : 1}m'),
                        ],
                      );
                    } else if (diffMins <= 1440) {
                      final hours = (diffMins / 60).floor();
                      final remainingMins = diffMins % 60;
                      return span(
                        classes:
                            'px-2 py-1 rounded-lg text-xs font-bold bg-amber-500/20 text-amber-400 flex items-center gap-1',
                        [
                          lIcon('clock', cls: 'w-3 h-3 text-amber-400'),
                          Component.text('In Use • Returns in ${hours}h ${remainingMins}m'),
                        ],
                      );
                    } else {
                      final returnDate = DateTime.fromMillisecondsSinceEpoch(endMs);
                      final dateStr = '${returnDate.month}/${returnDate.day}';
                      return span(
                        classes: 'px-2 py-1 rounded-lg text-xs font-bold bg-purple-500/20 text-purple-400',
                        [Component.text('In Use • Available $dateStr')],
                      );
                    }
                  } else {
                    return span(
                      classes:
                          'px-2 py-1 rounded-lg text-xs font-bold bg-amber-500/20 text-amber-400 flex items-center gap-1 animate-pulse',
                      [
                        lIcon('alert-triangle', cls: 'w-3 h-3 text-amber-400'),
                        Component.text('Turnaround Pending'),
                      ],
                    );
                  }
                }

                return span(
                  classes:
                      'px-2 py-1 rounded-lg text-xs font-bold ${statusStr == 'Rented' ? "bg-amber-500/20 text-amber-400" : "bg-purple-500/20 text-purple-400"}',
                  [
                    Component.text(statusStr == 'Rented' ? 'Active • Dates Available' : statusStr),
                  ],
                );
              },
            ),
          ]),
        ]),

        div(
          classes:
              'w-full h-32 rounded-xl mb-4 ${isDark ? "bg-zinc-800" : "bg-zinc-100"} flex items-center justify-center overflow-hidden relative',
          [
            if (hasPhoto)
              img(src: photoUrl.toString(), classes: 'w-full h-full object-cover', attributes: {'alt': model})
            else
              lIcon('car', cls: 'w-10 h-10 ${isDark ? "text-zinc-600" : "text-zinc-300"}'),
          ],
        ),

        div(classes: 'flex items-center justify-between', [
          div([
            p(classes: 'font-bold text-lg text-purple-400', [Component.text('₱ $priceStr/day')]),
            div(classes: 'flex items-center gap-1 text-xs ${isDark ? "text-zinc-500" : "text-zinc-500"}', [
              lIcon('map-pin', cls: 'w-3 h-3'),
              Component.text(' $locationLabel'),
            ]),
          ]),

          if (isHostView)
            Builder(
              builder: (context) {
                final hasRequests = s.hostPendingRequests.any((req) => req['rentalId'] == r['id']);
                final showChat = hasActiveRenter && r['allowChat'] == true;
                final isEditable = (r['status'] == null || r['status'] == 'Available') && !hasActiveRenter && !hasRequests;
                return div(classes: 'flex gap-2 items-center', [
                  button(
                    classes:
                        'p-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800" : "border-zinc-300 hover:bg-zinc-50"} transition-colors bg-transparent cursor-pointer',
                    events: {
                      'click': (e) {
                        e.stopPropagation();
                        s.setState(() {
                          s.selectedRentalData = r;
                          s.showVehicleQaModal = true;
                        });
                      },
                    },
                    [lIcon('message-circle-question', cls: 'w-4 h-4 text-zinc-400')],
                  ),
                  if (isEditable)
                    button(
                      classes:
                          'px-3 py-2 rounded-xl text-xs font-bold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-zinc-300" : "border-zinc-300 hover:bg-zinc-50 text-zinc-700"} transition-colors bg-transparent cursor-pointer flex items-center gap-1',
                      events: {
                        'click': (e) {
                          e.stopPropagation();
                          s.setState(() {
                            s.selectedRentalData = r;
                            s.showEditVehicleModal = true;
                          });
                        },
                      },
                      [
                        lIcon('edit-3', cls: 'w-3.5 h-3.5 text-indigo-400'),
                        Component.text('Edit'),
                      ],
                    ),
                  if (showChat)
                    button(
                      classes:
                          'px-3 py-2 rounded-xl text-xs font-bold text-blue-400 hover:bg-blue-500/15 border border-blue-500/30 cursor-pointer bg-transparent relative flex items-center',
                      events: {
                        'click': (e) {
                          e.stopPropagation();
                          s.openChat(chatId!);
                        },
                      },
                      [
                        lIcon('message-square', cls: 'w-3.5 h-3.5 mr-1 inline'),
                        Component.text('Chat Renter'),
                        if (unreadCount > 0)
                          span(
                            classes:
                                'absolute -top-1 -right-1 px-1.5 py-0.5 text-[9px] font-black text-white bg-red-500 rounded-full border border-white animate-pulse',
                            [Component.text('$unreadCount')],
                          ),
                      ],
                    ),
                  button(
                    classes:
                        'px-4 py-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800" : "border-zinc-300 hover:bg-zinc-50"} transition-colors bg-transparent cursor-pointer relative',
                    events: {
                      'click': (e) {
                        e.stopPropagation();
                        s.openManageVehicle(r);
                      },
                    },
                    [
                      Component.text('Manage'),
                      if (hasRequests)
                        span(
                          classes: 'absolute -top-1 -right-1 flex h-2.5 w-2.5',
                          [
                            span(
                              classes:
                                  'animate-ping absolute inline-flex h-full w-full rounded-full bg-red-400 opacity-75',
                              [],
                            ),
                            span(classes: 'relative inline-flex rounded-full h-2.5 w-2.5 bg-red-500', []),
                          ],
                        ),
                    ],
                  ),
                ]);
              },
            )
          else
            div(classes: 'flex items-center gap-2', [
              button(
                classes:
                    'p-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-purple-400" : "border-zinc-300 hover:bg-zinc-50 text-purple-650"} transition-colors bg-transparent cursor-pointer',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedRentalData = r;
                      s.showVehicleQaModal = true;
                    });
                  },
                },
                [lIcon('message-circle-question', cls: 'w-4 h-4')],
              ),
              button(
                classes:
                    'px-4 py-2.5 rounded-xl text-sm font-semibold text-white logo-gradient hover:opacity-90 transition-opacity border-0 cursor-pointer',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    if (isMyListing) {
                      s.openManageVehicle(r);
                      return;
                    }
                    _openVehicleBooking(r);
                  },
                },
                [Component.text(isMyListing ? 'Manage' : 'Book Now')],
              ),
            ]),
        ]),
      ],
    );
  }

  Component _propertyCard(PropertyRental prop, bool isDark, {bool isHostView = false}) {
    final s = component.state;
    final monthly = prop.priceMonthly;
    final signedIn = viewerIsSignedIn(s.userProfile?.uid ?? SessionStorage.uid);
    final String locationLabel = signedIn && (prop.latitude != 0 || prop.longitude != 0)
        ? '${calculateDistance(s.userLatitude, s.userLongitude, prop.latitude, prop.longitude).toStringAsFixed(1)} km'
        : kPublicAddressMask;

    final cardCls = isDark
        ? 'bg-zinc-900 border-zinc-800 hover:border-purple-500/40'
        : 'bg-white border-zinc-200 shadow-sm hover:shadow-md';

    final hasPhoto = prop.photoUrls.isNotEmpty && prop.photoUrls.first.isNotEmpty;

    final renteeId = prop.renteeId;
    final isMyProperty = s.userProfile?.uid != null && prop.hostId == s.userProfile?.uid;
    final hasActiveRenter = renteeId != null && renteeId.isNotEmpty;
    final chatId = hasActiveRenter ? 'property_${prop.id}_$renteeId' : null;
    final unreadCount = chatId != null ? s.getUnreadChatCount(chatId) : 0;

    return div(
      classes: 'p-5 rounded-2xl border transition-all card-hover cursor-pointer $cardCls '
          '${s.rentalsPanelMode && (s.showBookPropertyModal || s.showManagePropertyModal) && s.selectedPropertyData?['id'] == prop.id ? (isDark ? "ring-2 ring-indigo-400" : "ring-2 ring-[#4f46e5]") : ""}',
      attributes: {if (s.rentalsPanelMode && (s.showBookPropertyModal || s.showManagePropertyModal) && s.selectedPropertyData?['id'] == prop.id) 'aria-current': 'true'},
      events: {
        if (!isHostView) 'click': (_) => _openPropertyBooking(prop.toMap())
        else
          'click': (_) => s.openManageProperty(prop.toMap()),
      },
      [
        div(classes: 'flex flex-wrap items-start justify-between gap-x-2 gap-y-1.5 mb-4 min-w-0', [
          div(classes: 'min-w-0 max-w-full', [
            p(classes: 'font-bold text-lg leading-tight line-clamp-1', [Component.text(prop.title)]),
            p(classes: 'text-sm ${isDark ? "text-zinc-550" : "text-zinc-500"} capitalize', [
              Component.text('${prop.category.label} • ${prop.type.label}'),
            ]),
          ]),
          div(classes: 'flex flex-wrap items-center justify-end gap-1.5 max-w-full shrink-0 whitespace-nowrap ml-auto', [
            if (isHostView && unreadCount > 0)
              span(
                classes:
                    'px-2 py-1 rounded-lg text-xs font-black bg-red-500/10 text-red-500 border border-red-500/30 flex items-center gap-1 animate-pulse',
                [
                  lIcon('message-square', cls: 'w-3 h-3 text-red-500'),
                  Component.text('$unreadCount New'),
                ],
              ),
            if (!isHostView && isMyProperty)
              span(
                classes:
                    'px-2 py-1 rounded-lg text-[10px] font-bold bg-purple-500/20 text-purple-300 border border-purple-500/40 flex items-center gap-1',
                [
                  lIcon('user', cls: 'w-2.5 h-2.5'),
                  Component.text('Your Property'),
                ],
              ),
            Builder(
              builder: (context) {
                final isNotAccepting = prop.status == 'Not Accepting Bookings' || !prop.acceptingBookings;
                return span(
                  classes:
                      'px-2 py-1 rounded-lg text-xs font-bold ${isNotAccepting ? "bg-amber-500/20 text-amber-400" : (prop.status == 'Rented' ? "bg-amber-500/20 text-amber-400" : "bg-purple-500/20 text-purple-400")}',
                  [
                    Component.text(isNotAccepting ? 'Not Accepting Bookings' : (prop.status == 'Rented' ? 'Active • Dates Available' : prop.status)),
                  ],
                );
              },
            ),
          ]),
        ]),

        div(
          classes:
              'w-full h-32 rounded-xl mb-4 ${isDark ? "bg-zinc-850" : "bg-zinc-100"} flex items-center justify-center overflow-hidden relative',
          [
            if (hasPhoto)
              img(src: prop.photoUrls.first, classes: 'w-full h-full object-cover', attributes: {'alt': prop.title})
            else
              lIcon('home', cls: 'w-10 h-10 ${isDark ? "text-zinc-650" : "text-zinc-300"}'),
          ],
        ),

        div(classes: 'flex items-center justify-between', [
          div([
            p(classes: 'font-bold text-lg text-purple-400', [Component.text('₱ ${monthly.toStringAsFixed(0)}/mo')]),
            div(classes: 'flex items-center gap-1 text-xs ${isDark ? "text-zinc-500" : "text-zinc-500"}', [
              lIcon('map-pin', cls: 'w-3 h-3'),
              Component.text(' $locationLabel'),
            ]),
          ]),

          if (isHostView)
            Builder(
              builder: (context) {
                final hasRequests = s.propertyHostPendingRequests.any((req) => req['propertyId'] == prop.id);
                final showChat = hasActiveRenter && prop.allowChat;
                final isEditable = prop.status == 'Available' && !hasActiveRenter && !hasRequests;

                return div(classes: 'flex gap-2 items-center', [
                  button(
                    classes:
                        'p-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800" : "border-zinc-300 hover:bg-zinc-50"} transition-colors bg-transparent cursor-pointer',
                    events: {
                      'click': (e) {
                        e.stopPropagation();
                        s.setState(() {
                          s.selectedPropertyData = prop.toMap();
                          s.showPropertyQaModal = true;
                        });
                      },
                    },
                    [lIcon('message-circle-question', cls: 'w-4 h-4 text-zinc-400')],
                  ),
                  if (isEditable)
                    button(
                      classes:
                          'px-3 py-2 rounded-xl text-xs font-bold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-zinc-300" : "border-zinc-300 hover:bg-zinc-50 text-zinc-700"} transition-colors bg-transparent cursor-pointer flex items-center gap-1',
                      events: {
                        'click': (e) {
                          e.stopPropagation();
                          s.setState(() {
                            s.selectedPropertyData = prop.toMap();
                            s.showEditPropertyModal = true;
                          });
                        },
                      },
                      [
                        lIcon('edit-3', cls: 'w-3.5 h-3.5 text-indigo-400'),
                        Component.text('Edit'),
                      ],
                    ),
                  if (showChat)
                    button(
                      classes:
                          'px-3 py-2 rounded-xl text-xs font-bold text-blue-400 hover:bg-blue-500/15 border border-blue-500/30 cursor-pointer bg-transparent relative flex items-center',
                      events: {
                        'click': (e) {
                          e.stopPropagation();
                          s.openChat(chatId!);
                        },
                      },
                      [
                        lIcon('message-square', cls: 'w-3.5 h-3.5 mr-1 inline'),
                        Component.text('Chat Renter'),
                        if (unreadCount > 0)
                          span(
                            classes:
                                'absolute -top-1 -right-1 px-1.5 py-0.5 text-[9px] font-black text-white bg-red-500 rounded-full border border-white animate-pulse',
                            [Component.text('$unreadCount')],
                          ),
                      ],
                    ),
                  button(
                    classes:
                        'px-4 py-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800" : "border-zinc-300 hover:bg-zinc-50"} transition-colors bg-transparent cursor-pointer relative',
                    events: {
                      'click': (e) {
                        e.stopPropagation();
                        s.openManageProperty(prop.toMap());
                      },
                    },
                    [
                      Component.text('Manage'),
                      if (hasRequests)
                        span(
                          classes: 'absolute -top-1 -right-1 flex h-2.5 w-2.5',
                          [
                            span(
                              classes:
                                  'animate-ping absolute inline-flex h-full w-full rounded-full bg-red-400 opacity-75',
                              [],
                            ),
                            span(classes: 'relative inline-flex rounded-full h-2.5 w-2.5 bg-red-500', []),
                          ],
                        ),
                    ],
                  ),
                ]);
              },
            )
          else
            div(classes: 'flex items-center gap-2', [
              button(
                classes:
                    'p-2.5 rounded-xl text-sm font-semibold border ${isDark ? "border-zinc-700 hover:bg-zinc-800 text-purple-400" : "border-zinc-300 hover:bg-zinc-50 text-purple-600"} transition-colors bg-transparent cursor-pointer',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    s.setState(() {
                      s.selectedPropertyData = prop.toMap();
                      s.showPropertyQaModal = true;
                    });
                  },
                },
                [lIcon('message-circle-question', cls: 'w-4 h-4')],
              ),
              button(
                classes:
                    'px-4 py-2.5 rounded-xl text-sm font-semibold text-white logo-gradient hover:opacity-90 transition-opacity border-0 cursor-pointer',
                events: {
                  'click': (e) {
                    e.stopPropagation();
                    if (isMyProperty) {
                      s.openManageProperty(prop.toMap());
                      return;
                    }
                    _openPropertyBooking(prop.toMap());
                  },
                },
                [Component.text(isMyProperty ? 'Manage' : 'Rent Now')],
              ),
            ]),
        ]),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RENTAL HISTORY VIEW
// ─────────────────────────────────────────────────────────────────────────────

class _RentalHistoryView extends StatefulComponent {
  final TranyxAppState state;
  const _RentalHistoryView({required this.state});

  @override
  State<_RentalHistoryView> createState() => _RentalHistoryViewState();
}

class _RentalHistoryViewState extends State<_RentalHistoryView> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _historyItems = [];
  final Map<String, UserProfile?> _counterpartyCache = {};

  // Filters
  String _roleFilter = 'all'; // 'all', 'renter', 'host'
  String _kindFilter = 'all'; // 'all', 'vehicle', 'property'

  // Rating state
  final Map<String, double> _pendingStars = {}; // rentalId -> star hover/selection
  final Set<String> _submittingRating = {};
  final Set<String> _ratedThisSession = {};

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void didUpdateComponent(_RentalHistoryView oldComponent) {
    super.didUpdateComponent(oldComponent);
    if (oldComponent.state.userProfile?.uid != component.state.userProfile?.uid) {
      _loadHistory();
    }
  }

  Future<void> _loadHistory() async {
    setState(() => _isLoading = true);
    final uid = component.state.userProfile?.uid;
    if (uid == null) {
      setState(() => _isLoading = false);
      return;
    }
    try {
      final items = await component.state.firestore.getMyRentalHistory(uid);
      // Pre-fetch counterparty profiles
      for (final item in items) {
        final counterpartyUid = _counterpartyUid(item, uid);
        if (counterpartyUid != null && !_counterpartyCache.containsKey(counterpartyUid)) {
          _counterpartyCache[counterpartyUid] = await component.state.firestore.getPublicProfile(counterpartyUid);
        }
      }
      setState(() {
        _historyItems = items;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  /// Returns the UID of the counterparty for a given history record and current user.
  String? _counterpartyUid(Map<String, dynamic> item, String myUid) {
    final hostId = item['hostId']?.toString();
    final renteeId = item['renteeId']?.toString();
    if (hostId == myUid) return (renteeId?.isNotEmpty == true) ? renteeId : null;
    return (hostId?.isNotEmpty == true) ? hostId : null;
  }

  String _formatDate(int? ms) {
    if (ms == null) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day.toString().padLeft(2, '0')}, ${dt.year}';
  }

  String _roleLabel(Map<String, dynamic> item, String myUid) {
    return item['hostId']?.toString() == myUid ? 'host' : 'renter';
  }

  /// Build a small pill badge
  Component _pill(String text, String colorCls) {
    return span(
      classes: 'px-2.5 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider $colorCls',
      [Component.text(text)],
    );
  }

  /// Build a star row (read-only)
  Component _starDisplay(double? rating, String label) {
    final isDark = component.state.isDark;
    if (rating == null) {
      return span(classes: 'text-xs italic ${isDark ? "text-zinc-600" : "text-zinc-400"}', [
        Component.text('No $label yet'),
      ]);
    }
    final full = rating.floor();
    final frac = rating - full;
    return div(classes: 'flex items-center gap-1', [
      for (int i = 1; i <= 5; i++)
        span(
          classes: i <= full
              ? 'text-amber-400 text-sm'
              : (i == full + 1 && frac >= 0.5 ? 'text-amber-300 text-sm' : 'text-zinc-600 text-sm'),
          [Component.text('★')],
        ),
      span(classes: 'text-xs font-bold ml-1 ${isDark ? "text-zinc-300" : "text-zinc-600"}', [
        Component.text(rating.toStringAsFixed(1)),
      ]),
      span(classes: 'text-[10px] ml-1 ${isDark ? "text-zinc-500" : "text-zinc-400"}', [
        Component.text('($label)'),
      ]),
    ]);
  }

  /// Build the interactive star-rating + submit section
  Component _buildRatingWidget(Map<String, dynamic> item, String myRole, String counterpartyUid) {
    final s = component.state;
    final isDark = s.isDark;
    final rentalId = item['id']?.toString() ?? '';
    final ratingRole = myRole == 'host' ? 'renter' : 'host'; // who I'm rating
    final ratedFieldKey = '${ratingRole}RatedBy_${s.userProfile?.uid}';
    final alreadyRated = item[ratedFieldKey] == true || _ratedThisSession.contains(rentalId);
    final isSubmitting = _submittingRating.contains(rentalId);
    final selectedStars = _pendingStars[rentalId] ?? 0.0;

    if (alreadyRated) {
      return div(classes: 'flex items-center gap-1.5 text-xs text-emerald-400 font-semibold', [
        lIcon('check-circle', cls: 'w-3.5 h-3.5'),
        Component.text('Rating submitted'),
      ]);
    }

    return div(classes: 'space-y-2', [
      p(classes: 'text-[10px] font-bold uppercase tracking-wider ${isDark ? "text-zinc-500" : "text-zinc-400"}', [
        Component.text(myRole == 'host' ? 'Rate this Renter' : 'Rate this Host'),
      ]),
      div(classes: 'flex items-center gap-1', [
        for (int i = 1; i <= 5; i++)
          button(
            classes:
                'text-xl border-0 bg-transparent cursor-pointer transition-transform hover:scale-125 p-0.5 ${i <= selectedStars ? "text-amber-400" : (isDark ? "text-zinc-700" : "text-zinc-300")}',
            events: {
              'click': (_) => setState(() => _pendingStars[rentalId] = i.toDouble()),
            },
            [Component.text('★')],
          ),
      ]),
      if (selectedStars > 0)
        button(
          classes:
              'px-3 py-1.5 rounded-xl text-xs font-bold text-white logo-gradient border-0 cursor-pointer hover:opacity-90 transition-opacity flex items-center gap-1.5 ${isSubmitting ? "opacity-60 pointer-events-none" : ""}',
          events: {
            'click': (_) async {
              if (isSubmitting || selectedStars <= 0) return;
              setState(() => _submittingRating.add(rentalId));
              try {
                await s.firestore.submitRentalRating(
                  targetUid: counterpartyUid,
                  callerUid: s.userProfile?.uid ?? '',
                  role: ratingRole,
                  stars: selectedStars,
                  rentalId: rentalId,
                );
                setState(() {
                  _ratedThisSession.add(rentalId);
                  _submittingRating.remove(rentalId);
                });
                s.showAppToast('Rating Submitted', 'Thank you for your feedback!');
              } catch (e) {
                setState(() => _submittingRating.remove(rentalId));
                s.showAppToast('Error', 'Could not submit rating: $e');
              }
            },
          },
          [
            if (isSubmitting) lIcon('loader-2', cls: 'w-3 h-3 animate-spin'),
            Component.text(isSubmitting ? 'Submitting...' : 'Submit Rating'),
          ],
        ),
    ]);
  }

  /// Counterparty profile block
  Component _buildCounterpartySection(
    UserProfile? profile,
    String counterpartyRole, // 'renter' or 'host'
    bool isDark,
    Map<String, dynamic> item,
    String myRole,
    String counterpartyUid,
  ) {
    final name = profile?.name ?? 'Unknown User';
    final photo = profile?.photoUrl;
    final hasPhoto = photo != null && photo.isNotEmpty;
    final renterRating = profile?.renterRating;
    final hostRating = profile?.hostRating;
    final serviceRating = profile?.rating;

    return div(
      classes: 'mt-4 pt-4 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} space-y-3',
      [
        p(classes: 'text-[10px] font-bold uppercase tracking-wider ${isDark ? "text-zinc-500" : "text-zinc-400"}', [
          Component.text(counterpartyRole == 'renter' ? '👤 Renter Details' : '🏠 Host / Owner Details'),
        ]),
        div(classes: 'flex items-start gap-3', [
          // Avatar
          div(
            classes:
                'w-10 h-10 rounded-full flex-shrink-0 flex items-center justify-center font-bold text-sm overflow-hidden '
                '${isDark ? "bg-indigo-500/20 text-indigo-300" : "bg-indigo-100 text-indigo-600"}',
            [
              if (hasPhoto)
                img(
                  src: photo,
                  alt: name,
                  classes: 'w-full h-full object-cover',
                )
              else
                Component.text(name.isNotEmpty ? name[0].toUpperCase() : '?'),
            ],
          ),
          // Info
          div(classes: 'flex-1 min-w-0', [
            p(classes: 'font-bold text-sm truncate', [Component.text(name)]),
            if (profile != null) ...[
              div(classes: 'flex flex-wrap gap-2 mt-1', [
                _starDisplay(renterRating, 'As Renter'),
                _starDisplay(hostRating, 'As Host'),
                if (serviceRating != null) _starDisplay(serviceRating, 'Service'),
              ]),
              div(classes: 'flex flex-wrap gap-1.5 mt-2', [
                if (profile.isPremium) _pill('Premium', 'bg-amber-500/20 text-amber-500'),
              ]),
            ],
          ]),
        ]),
        // Rating widget
        _buildRatingWidget(item, myRole, counterpartyUid),
      ],
    );
  }

  Component _buildVehicleHistoryCard(Map<String, dynamic> item, bool isDark, String myUid) {
    final myRole = _roleLabel(item, myUid);
    final counterpartyUid = _counterpartyUid(item, myUid);
    final counterparty = counterpartyUid != null ? _counterpartyCache[counterpartyUid] : null;
    final brand = item['brand']?.toString() ?? '';
    final model = item['model']?.toString() ?? '';
    final year = item['year']?.toString() ?? '';
    final plate = item['plateNumber']?.toString() ?? item['plate']?.toString() ?? '';
    final fuelType = item['fuelType']?.toString() ?? 'Gasoline';
    final transmission = item['transmission']?.toString() ?? 'Automatic';
    final vehicleType =
        item['vehicleType']?.toString().split('.').last ?? item['type']?.toString().split('.').last ?? '';
    final totalCost = (item['totalCost'] as num?)?.toDouble() ?? 0.0;
    final durationType = item['rentalDurationType']?.toString() ?? item['durationType']?.toString() ?? '';
    final multiplier = item['rentalMultiplier'] ?? item['multiplier'] ?? '';
    final startDate = (item['startDate'] as num?)?.toInt();
    final endDate = (item['endDate'] as num?)?.toInt();
    final completedAt = (item['completedAt'] as num?)?.toInt();

    final listingFeePaid = (item['listingFeePaid'] as num?)?.toDouble() ?? 0.0;

    final hireWithDriver = item['hireWithDriver'] as bool? ?? false;
    final driverDailyPrice = (item['driverDailyPrice'] as num?)?.toDouble() ?? 0.0;
    final multInt = multiplier is num ? multiplier.toInt() : (int.tryParse(multiplier.toString()) ?? 0);
    final driverFee = hireWithDriver ? (driverDailyPrice * multInt) : 0.0;
    final baseRentalCost = totalCost - driverFee;

    final cardCls = isDark ? 'bg-zinc-900 border-zinc-800' : 'bg-white border-zinc-200 shadow-sm';

    return div(classes: 'p-5 rounded-[20px] border $cardCls space-y-1', [
      // Header row
      div(classes: 'flex items-start justify-between gap-3', [
        div(classes: 'flex items-center gap-3', [
          div(classes: 'p-2.5 rounded-xl ${isDark ? "bg-zinc-800" : "bg-zinc-100"}', [
            lIcon('car', cls: 'w-5 h-5 text-purple-400'),
          ]),
          div([
            div(classes: 'flex items-center gap-2', [
              span(classes: 'px-2 py-0.5 rounded-full text-[10px] font-semibold ${isDark ? "bg-violet-500/20 text-violet-300" : "bg-[#f5f3ff] text-[#7c3aed]"}', [Component.text('Vehicle')]),
              p(classes: 'm-0 font-bold text-base', [Component.text('$year $brand $model'.trim())]),
            ]),
            if (plate.isNotEmpty)
              p(classes: 'text-xs ${isDark ? "text-zinc-500" : "text-zinc-500"}', [
                Component.text('Plate: $plate'),
              ]),
          ]),
        ]),
        div(classes: 'flex flex-col items-end gap-1.5', [
          _pill(
            myRole == 'host' ? 'As Host' : 'As Renter',
            myRole == 'host' ? 'bg-indigo-500/20 text-indigo-400' : 'bg-purple-500/20 text-purple-400',
          ),
          _pill('Completed', 'bg-emerald-500/20 text-emerald-400'),
        ]),
      ]),

      // Specs row
      div(classes: 'flex flex-wrap gap-2 mt-3', [
        _pill(fuelType, 'bg-amber-500/15 text-amber-400'),
        _pill(transmission, 'bg-blue-500/15 text-blue-400'),
        if (vehicleType.isNotEmpty && vehicleType.toLowerCase() != 'null')
          _pill(vehicleType, 'bg-zinc-500/20 ${isDark ? "text-zinc-400" : "text-zinc-600"}'),
      ]),

      // Rental details
      div(classes: 'mt-3 grid grid-cols-2 gap-x-4 gap-y-1 text-xs', [
        if (startDate != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('From:')]),
            Component.text(_formatDate(startDate)),
          ]),
        if (endDate != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('To:')]),
            Component.text(_formatDate(endDate)),
          ]),
        if (durationType.isNotEmpty && multiplier.toString().isNotEmpty)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Duration:')]),
            Component.text('$multiplier $durationType'),
          ]),
        div([
          span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Total:')]),
          span(classes: 'font-bold text-emerald-400', [Component.text('₱${totalCost.toStringAsFixed(2)}')]),
        ]),
        if (completedAt != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Completed:')]),
            Component.text(_formatDate(completedAt)),
          ]),
      ]),

      // Counterparty
      _buildCounterpartySection(
        counterparty,
        myRole == 'host' ? 'renter' : 'host',
        isDark,
        item,
        myRole,
        counterpartyUid ?? '',
      ),

      // Payment Breakdown
      if (totalCost > 0)
        div(classes: 'mt-3 pt-3 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} flex flex-col gap-1.5', [
          p(classes: 'text-xs font-semibold text-zinc-500 mb-0.5', [Component.text('Payment breakdown')]),
          if (driverFee > 0) ...[
            div(classes: 'flex justify-between items-center text-xs', [
              span(classes: isDark ? "text-zinc-400" : "text-zinc-500", [Component.text('Base Vehicle Rental:')]),
              span(classes: 'font-medium', [Component.text('₱${baseRentalCost.toStringAsFixed(2)}')]),
            ]),
            div(classes: 'flex justify-between items-center text-xs', [
              span(classes: isDark ? "text-zinc-400" : "text-zinc-500", [Component.text('Driver Services Fee:')]),
              span(classes: 'font-medium', [Component.text('₱${driverFee.toStringAsFixed(2)}')]),
            ]),
          ] else ...[
            div(classes: 'flex justify-between items-center text-xs', [
              span(classes: isDark ? "text-zinc-400" : "text-zinc-500", [Component.text(myRole == 'host' ? 'Rental Cost:' : 'Base Cost:')]),
              span(classes: 'font-medium', [Component.text('₱${totalCost.toStringAsFixed(2)}')]),
            ]),
          ],
          if (myRole == 'renter')
            div(classes: 'flex justify-between items-center text-xs', [
              span(classes: 'text-orange-400', [Component.text('Booking Fee (3%):')]),
              span(classes: 'text-orange-400 font-medium', [Component.text('₱${((item['bookingFee'] as num?)?.toDouble() ?? (totalCost * 0.03)).toStringAsFixed(2)}')]),
            ]),
          if (myRole == 'host') ...[
            div(classes: 'flex justify-between items-center text-xs', [
              span(classes: 'text-orange-400', [Component.text('Platform Commission (3%):')]),
              span(classes: 'text-orange-400 font-medium', [Component.text('- ₱${(totalCost * 0.03).toStringAsFixed(2)}')]),
            ]),
            if (listingFeePaid > 0)
              div(classes: 'flex justify-between items-center text-xs', [
                span(classes: 'text-red-400', [Component.text('Listing Fee (Paid upfront):')]),
                span(classes: 'text-red-400 font-medium', [Component.text('- ₱${listingFeePaid.toStringAsFixed(2)}')]),
              ]),
          ],
          div(classes: 'flex justify-between items-center text-xs pt-1 border-t ${isDark ? "border-zinc-800/50" : "border-zinc-100"}', [
            span(classes: 'font-bold ${myRole == 'host' ? "text-green-400" : (isDark ? "text-white" : "text-zinc-900")}', [Component.text(myRole == 'host' ? 'Net Earnings:' : 'Total Paid:')]),
            span(classes: 'font-black ${myRole == 'host' ? "text-green-400" : (isDark ? "text-white" : "text-zinc-900")}', [Component.text('₱${(myRole == 'host' ? (totalCost * 0.97) : (totalCost + ((item['bookingFee'] as num?)?.toDouble() ?? (totalCost * 0.03)))).toStringAsFixed(2)}')]),
          ]),
        ]),
    ]);
  }

  Component _buildPropertyHistoryCard(Map<String, dynamic> item, bool isDark, String myUid) {
    final myRole = _roleLabel(item, myUid);
    final counterpartyUid = _counterpartyUid(item, myUid);
    final counterparty = counterpartyUid != null ? _counterpartyCache[counterpartyUid] : null;
    final title = item['title']?.toString() ?? 'Property Rental';
    final address = item['address']?.toString() ?? '';
    // Parse category/type labels — they may be enum names
    String categoryLabel = item['category']?.toString().split('.').last ?? '';
    String typeLabel = item['type']?.toString().split('.').last ?? '';
    // Attempt to map to friendly label via enums if available
    try {
      if (categoryLabel.isNotEmpty) {
        final cat = PropertyCategory.values.firstWhere(
          (c) => c.name == categoryLabel,
          orElse: () => PropertyCategory.values.first,
        );
        categoryLabel = cat.label;
      }
    } catch (_) {}
    try {
      if (typeLabel.isNotEmpty) {
        final t = PropertyType.values.firstWhere((t) => t.name == typeLabel, orElse: () => PropertyType.values.first);
        typeLabel = t.label;
      }
    } catch (_) {}

    final priceMonthly = (item['priceMonthly'] as num?)?.toDouble() ?? 0.0;
    final depositMonths = item['depositMonths'] ?? '';
    final totalCost = (item['totalCost'] as num?)?.toDouble() ?? 0.0;
    final startDate = (item['startDate'] as num?)?.toInt();
    final endDate = (item['endDate'] as num?)?.toInt();
    final completedAt = (item['completedAt'] as num?)?.toInt();

    final cardCls = isDark ? 'bg-zinc-900 border-zinc-800' : 'bg-white border-zinc-200 shadow-sm';

    return div(classes: 'p-5 rounded-[20px] border $cardCls space-y-1', [
      // Header row
      div(classes: 'flex items-start justify-between gap-3', [
        div(classes: 'flex items-center gap-3', [
          div(classes: 'p-2.5 rounded-xl ${isDark ? "bg-zinc-800" : "bg-zinc-100"}', [
            lIcon('home', cls: 'w-5 h-5 text-teal-400'),
          ]),
          div(classes: 'flex-1 min-w-0', [
            div(classes: 'flex items-center gap-2 min-w-0', [
              span(classes: 'shrink-0 px-2 py-0.5 rounded-full text-[10px] font-semibold ${isDark ? "bg-violet-500/20 text-violet-300" : "bg-[#f5f3ff] text-[#7c3aed]"}', [Component.text('Property')]),
              p(classes: 'm-0 font-bold text-base truncate', [Component.text(title)]),
            ]),
            if (address.isNotEmpty)
              p(classes: 'text-xs ${isDark ? "text-zinc-500" : "text-zinc-500"} truncate', [Component.text(address)]),
          ]),
        ]),
        div(classes: 'flex flex-col items-end gap-1.5 flex-shrink-0', [
          _pill(
            myRole == 'host' ? 'As Host' : 'As Renter',
            myRole == 'host' ? 'bg-indigo-500/20 text-indigo-400' : 'bg-teal-500/20 text-teal-400',
          ),
          _pill('Completed', 'bg-emerald-500/20 text-emerald-400'),
        ]),
      ]),

      // Category / Type chips
      div(classes: 'flex flex-wrap gap-2 mt-3', [
        if (categoryLabel.isNotEmpty) _pill(categoryLabel, 'bg-teal-500/15 text-teal-400'),
        if (typeLabel.isNotEmpty) _pill(typeLabel, 'bg-cyan-500/15 text-cyan-400'),
      ]),

      // Rental details
      div(classes: 'mt-3 grid grid-cols-2 gap-x-4 gap-y-1 text-xs', [
        if (startDate != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('From:')]),
            Component.text(_formatDate(startDate)),
          ]),
        if (endDate != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('To:')]),
            Component.text(_formatDate(endDate)),
          ]),
        if (priceMonthly > 0)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Monthly:')]),
            Component.text('₱${priceMonthly.toStringAsFixed(0)}/mo'),
          ]),
        if (depositMonths.toString().isNotEmpty && depositMonths.toString() != '0')
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Deposit:')]),
            Component.text('$depositMonths month(s)'),
          ]),
        if (totalCost > 0)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Total:')]),
            span(classes: 'font-bold text-emerald-400', [Component.text('₱${totalCost.toStringAsFixed(2)}')]),
          ]),
        if (completedAt != null)
          div([
            span(classes: '${isDark ? "text-zinc-500" : "text-zinc-400"} mr-1', [Component.text('Completed:')]),
            Component.text(_formatDate(completedAt)),
          ]),
      ]),

      // Counterparty
      _buildCounterpartySection(
        counterparty,
        myRole == 'host' ? 'renter' : 'host',
        isDark,
        item,
        myRole,
        counterpartyUid ?? '',
      ),

      // Payment Breakdown
      if (totalCost > 0)
        Builder(
          builder: (context) {
            final baseRent = (item['baseRentAmount'] as num?)?.toDouble() ?? totalCost;
            final deposit = (item['securityDepositAmount'] as num?)?.toDouble() ?? 0.0;
            final custFeeRate = (item['customerPlatformFeeRate'] as num?)?.toDouble() ?? 0.03;
            final hostCommRate = (item['hostCommissionRate'] as num?)?.toDouble() ?? 0.07;
            final custFee = (item['customerPlatformFeeAmount'] as num?)?.toDouble() ?? (item['bookingFee'] as num?)?.toDouble() ?? (baseRent * custFeeRate);
            final hostComm = (item['hostCommissionAmount'] as num?)?.toDouble() ?? (baseRent * hostCommRate);
            final hostNet = (item['hostPayoutAmount'] as num?)?.toDouble() ?? (baseRent - hostComm);
            final totalCustomerPaid = (item['totalCustomerPaid'] as num?)?.toDouble() ?? (baseRent + custFee + deposit);

            return div(classes: 'mt-3 pt-3 border-t ${isDark ? "border-zinc-800" : "border-zinc-200"} flex flex-col gap-1.5', [
              p(classes: 'text-xs font-semibold text-zinc-500 mb-0.5', [Component.text('Payment breakdown')]),
              div(classes: 'flex justify-between items-center text-xs', [
                span(classes: isDark ? "text-zinc-400" : "text-zinc-500", [Component.text('Base Rent:')]),
                span(classes: 'font-medium', [Component.text('₱${baseRent.toStringAsFixed(2)}')]),
              ]),
              if (deposit > 0)
                div(classes: 'flex justify-between items-center text-xs', [
                  span(classes: 'text-purple-400', [Component.text('Security Deposit (Refundable):')]),
                  span(classes: 'text-purple-400 font-medium', [Component.text('₱${deposit.toStringAsFixed(2)}')]),
                ]),
              if (myRole == 'renter')
                div(classes: 'flex justify-between items-center text-xs', [
                  span(classes: 'text-orange-400', [Component.text('Platform Fee (${(custFeeRate * 100).toInt()}%):')]),
                  span(classes: 'text-orange-400 font-medium', [Component.text('₱${custFee.toStringAsFixed(2)}')]),
                ]),
              if (myRole == 'host') ...[
                div(classes: 'flex justify-between items-center text-xs', [
                  span(classes: 'text-orange-400', [Component.text('TRANYX Commission (${(hostCommRate * 100).toInt()}%):')]),
                  span(classes: 'text-orange-400 font-medium', [Component.text('- ₱${hostComm.toStringAsFixed(2)}')]),
                ]),
                div(classes: 'flex justify-between items-center text-xs', [
                  span(classes: 'text-emerald-400', [Component.text('Property Listing Fee:')]),
                  span(classes: 'text-emerald-400 font-medium', [Component.text('₱0.00 (100% Free)')]),
                ]),
              ],
              div(classes: 'flex justify-between items-center text-xs pt-1 border-t ${isDark ? "border-zinc-800/50" : "border-zinc-100"}', [
                span(classes: 'font-bold ${myRole == 'host' ? "text-green-400" : (isDark ? "text-white" : "text-zinc-900")}', [Component.text(myRole == 'host' ? 'Net Earnings:' : 'Total Paid:')]),
                span(classes: 'font-black ${myRole == 'host' ? "text-green-400" : (isDark ? "text-white" : "text-zinc-900")}', [Component.text('₱${(myRole == 'host' ? hostNet : totalCustomerPaid).toStringAsFixed(2)}')]),
              ]),
            ]);
          },
        ),
    ]);
  }

  @override
  Component build(BuildContext context) {
    final s = component.state;
    final isDark = s.isDark;
    final myUid = s.userProfile?.uid ?? '';
    final cardCls = isDark ? 'bg-zinc-900 border-zinc-800' : 'bg-white border-zinc-200 shadow-sm';

    // Apply filters
    final filtered = _historyItems.where((item) {
      if (_roleFilter != 'all') {
        final role = _roleLabel(item, myUid);
        if (role != _roleFilter) return false;
      }
      if (_kindFilter != 'all') {
        final kind = item['rentalKind']?.toString() ?? 'vehicle';
        if (kind != _kindFilter) return false;
      }
      return true;
    }).toList();

    // Filter chip builder
    Component filterChip(String label, String value, String current, void Function(String) onTap) {
      final active = value == current;
      return button(
        classes:
            'px-3.5 py-1.5 rounded-xl text-xs font-bold border transition-all cursor-pointer '
            '${active ? "logo-gradient text-white border-transparent" : (isDark ? "bg-zinc-900 border-zinc-700 text-zinc-400 hover:bg-zinc-800" : "bg-white border-zinc-300 text-zinc-500 hover:bg-zinc-50")}',
        events: {'click': (_) => setState(() => onTap(value))},
        [Component.text(label)],
      );
    }

    return div(classes: 'space-y-6', [
      // Filter bar
      div(classes: 'flex flex-wrap items-center gap-3', [
        div(classes: 'flex items-center gap-2', [
          span(classes: 'text-xs font-bold ${isDark ? "text-zinc-500" : "text-zinc-400"}', [Component.text('Role:')]),
          filterChip('All', 'all', _roleFilter, (v) => _roleFilter = v),
          filterChip('As Renter', 'renter', _roleFilter, (v) => _roleFilter = v),
          filterChip('As Host', 'host', _roleFilter, (v) => _roleFilter = v),
        ]),
        div(classes: 'w-px h-5 ${isDark ? "bg-zinc-700" : "bg-zinc-300"}', []),
        div(classes: 'flex items-center gap-2', [
          span(classes: 'text-xs font-bold ${isDark ? "text-zinc-500" : "text-zinc-400"}', [Component.text('Type:')]),
          filterChip('All', 'all', _kindFilter, (v) => _kindFilter = v),
          filterChip('Vehicles', 'vehicle', _kindFilter, (v) => _kindFilter = v),
          filterChip('Properties', 'property', _kindFilter, (v) => _kindFilter = v),
        ]),
        div(classes: 'ml-auto', [
          button(
            classes:
                'p-2 rounded-xl border ${isDark ? "bg-zinc-900 border-zinc-700 text-zinc-400 hover:bg-zinc-800" : "bg-white border-zinc-300 text-zinc-500 hover:bg-zinc-50"} transition-colors cursor-pointer',
            events: {'click': (_) => _loadHistory()},
            [lIcon('refresh-cw', cls: 'w-3.5 h-3.5')],
          ),
        ]),
      ]),

      // Loading state
      if (_isLoading)
        div(classes: 'space-y-4', [
          for (int i = 0; i < 3; i++)
            div(
              classes: 'h-48 rounded-2xl border $cardCls animate-pulse',
              [],
            ),
        ])
      // Empty state
      else if (filtered.isEmpty)
        div(
          classes: 'py-16 flex flex-col items-center justify-center text-center space-y-4',
          [
            div(
              classes: 'p-5 rounded-2xl ${isDark ? "bg-zinc-800" : "bg-zinc-100"}',
              [lIcon('clock', cls: 'w-10 h-10 ${isDark ? "text-zinc-600" : "text-zinc-400"}')],
            ),
            p(classes: 'font-bold text-lg ${isDark ? "text-zinc-300" : "text-zinc-700"}', [
              Component.text('No rental history yet'),
            ]),
            p(classes: 'text-sm max-w-xs ${isDark ? "text-zinc-500" : "text-zinc-500"}', [
              Component.text('Completed rentals will appear here — both as a renter and as a host.'),
            ]),
          ],
        )
      // History cards
      else
        div(classes: 'space-y-4', [
          for (final item in filtered)
            if ((item['rentalKind']?.toString() ?? 'vehicle') == 'vehicle')
              _buildVehicleHistoryCard(item, isDark, myUid)
            else
              _buildPropertyHistoryCard(item, isDark, myUid),
        ]),
    ]);
  }
}


/// W30 live rentals map: MapLibre (already loaded in index.html) with a marker per listing that has a real pickup location.
class _RentalsMap extends StatefulComponent {
  final bool isDark;
  final double? userLat;
  final double? userLng;
  final List<({String id, double lat, double lng, String label, double? price})> pins;
  final int total;
  const _RentalsMap({required this.isDark, required this.pins, required this.total, this.userLat, this.userLng, super.key});

  @override
  State<_RentalsMap> createState() => _RentalsMapState();
}

class _RentalsMapState extends State<_RentalsMap> {
  late final String _mapId = 'rentals-map-${identityHashCode(this)}';

  static String _esc(String v) =>
      v.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  @override
  void initState() {
    super.initState();
    Future.microtask(_boot);
  }

  Future<void> _boot() async {
    final pins = component.pins;
    var lat = component.userLat ?? 14.5995;
    var lng = component.userLng ?? 120.9842;
    if (pins.isNotEmpty) {
      lat = pins.map((e) => e.lat).reduce((a, b) => a + b) / pins.length;
      lng = pins.map((e) => e.lng).reduce((a, b) => a + b) / pins.length;
    }
    await ensureMapLibreLoaded();
    await initMap(_mapId, lat, lng, pins.length > 1 ? 11 : 13, isDark: component.isDark);
    for (final pin in pins) {
      final price = pin.price != null && pin.price! > 0 ? '<br>₱${pin.price!.toStringAsFixed(0)} / day' : '';
      setMarker(_mapId, pin.id, pin.lat, pin.lng, '<strong>${_esc(pin.label)}</strong>$price');
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    invalidateMapSize(_mapId);
  }

  @override
  void dispose() {
    destroyMap(_mapId);
    super.dispose();
  }

  @override
  Component build(BuildContext context) {
    final pinned = component.pins.length;
    final isDark = component.isDark;
    return div(classes: 'space-y-2', [
      div(
        classes:
            'relative w-full h-[420px] rounded-2xl overflow-hidden border ${isDark ? "border-zinc-800" : "border-zinc-200"}',
        [
          MapContainer(
            key: ValueKey(_mapId),
            id: _mapId,
            classes: 'w-full h-full ${isDark ? "theme-dark" : "theme-light"}',
            styles: Styles(raw: {'position': 'absolute !important', 'inset': '0', 'z-index': '1'}),
          ),
        ],
      ),
      p(classes: 'm-0 text-xs ${isDark ? "text-zinc-400" : "text-zinc-500"}', [
        Component.text(
          pinned == 0
              ? 'No listing in this filter has a pickup location yet. Switch back to Grid to browse.'
              : '$pinned of ${component.total} listing${component.total == 1 ? "" : "s"} pinned by pickup location. Tap a pin for details; switch to Grid to book.',
        ),
      ]),
    ]);
  }
}

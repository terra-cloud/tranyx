class VehiclePricingValidationResult {
  final bool isValid;
  final String? errorMessage;

  const VehiclePricingValidationResult({
    required this.isValid,
    this.errorMessage,
  });
}

class VehiclePricingRules {
  /// Minimum multiplier for weekly rate relative to daily rate.
  /// (e.g. 3.5x represents ~50% maximum discount for a 7-day rental).
  static const double minWeeklyMultiplier = 3.5;

  /// Minimum multiplier for monthly rate relative to daily rate.
  /// (e.g. 12.0x represents ~60% maximum discount for a 30-day rental).
  static const double minMonthlyMultiplier = 12.0;

  /// Minimum multiplier for 12-hour rental package relative to daily rate.
  static const double min12hMultiplier = 0.4;

  static double getMinWeeklyRate(double dailyRate) => dailyRate * minWeeklyMultiplier;
  static double getMinMonthlyRate(double dailyRate) => dailyRate * minMonthlyMultiplier;
  static double getMin12hRate(double dailyRate) => dailyRate * min12hMultiplier;

  /// Validates vehicle rental pricing across daily, 12h, weekly, and monthly rates.
  ///
  /// - Either [dailyRate] or [priceDaily] is required and must be > 0.
  /// - [price12h], [priceWeekly], and [priceMonthly] are optional packages (0.0 or omitted means not offered).
  /// - If offered, they must comply with platform minimum ratios and logical ordering.
  static VehiclePricingValidationResult validate({
    double? dailyRate,
    double? priceDaily,
    double price12h = 0.0,
    double priceWeekly = 0.0,
    double priceMonthly = 0.0,
  }) {
    final effectiveDaily = priceDaily ?? dailyRate ?? 0.0;
    if (effectiveDaily <= 0.0) {
      return const VehiclePricingValidationResult(
        isValid: false,
        errorMessage: 'Daily rental rate must be greater than ₱0.',
      );
    }

    if (price12h > 0.0) {
      final min12h = getMin12hRate(effectiveDaily);
      if (price12h < min12h) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              '12-Hour rate (₱${price12h.toStringAsFixed(0)}) must be at least ₱${min12h.toStringAsFixed(0)} (minimum 40% of daily rate of ₱${effectiveDaily.toStringAsFixed(0)}).',
        );
      }
      if (price12h > effectiveDaily) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              '12-Hour rate (₱${price12h.toStringAsFixed(0)}) cannot exceed the daily rental rate (₱${effectiveDaily.toStringAsFixed(0)}).',
        );
      }
    }

    if (priceWeekly > 0.0) {
      final minWeekly = getMinWeeklyRate(effectiveDaily);
      if (priceWeekly < minWeekly) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              'Weekly rate (₱${priceWeekly.toStringAsFixed(0)}) is below the minimum allowed rate of ₱${minWeekly.toStringAsFixed(0)} (minimum 3.5x daily rate of ₱${effectiveDaily.toStringAsFixed(0)}).',
        );
      }
      if (priceWeekly <= effectiveDaily) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              'Weekly rate (₱${priceWeekly.toStringAsFixed(0)}) must be greater than the single daily rate (₱${effectiveDaily.toStringAsFixed(0)}).',
        );
      }
    }

    if (priceMonthly > 0.0) {
      final minMonthly = getMinMonthlyRate(effectiveDaily);
      if (priceMonthly < minMonthly) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              'Monthly rate (₱${priceMonthly.toStringAsFixed(0)}) is below the minimum allowed rate of ₱${minMonthly.toStringAsFixed(0)} (minimum 12x daily rate of ₱${effectiveDaily.toStringAsFixed(0)}).',
        );
      }
      if (priceWeekly > 0.0 && priceMonthly <= priceWeekly) {
        return VehiclePricingValidationResult(
          isValid: false,
          errorMessage:
              'Monthly rate (₱${priceMonthly.toStringAsFixed(0)}) must be greater than the weekly rate (₱${priceWeekly.toStringAsFixed(0)}).',
        );
      }
    }

    return const VehiclePricingValidationResult(isValid: true);
  }

  /// Largest car wash or delivery fee a host can save. Matches the booking function and the security rules.
  static const double maxAddonFee = 1000000;

  /// Blank or zero is not charged. Anything else must be a finite amount from 0 up to [maxAddonFee].
  static String? addonFeeError(String label, String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final n = double.tryParse(t);
    if (n == null || n.isNaN || n.isInfinite) {
      return '$label must be a number. Leave it blank if you do not charge it.';
    }
    if (n < 0) {
      return '$label cannot be negative. Leave it blank or enter 0 if you do not charge it.';
    }
    if (n > maxAddonFee) {
      return '$label cannot be more than ₱${maxAddonFee.toStringAsFixed(0)}.';
    }
    return null;
  }

  /// Blank, zero, and invalid text become 0. Call [addonFeeError] before saving a form value.
  static double parseAddonFee(String raw) {
    if (addonFeeError('Fee', raw) != null) return 0;
    final n = double.tryParse(raw.trim()) ?? 0;
    return n <= 0 ? 0 : n;
  }

  /// A stored listing or booking fee. Missing, zero, and unusable values are not charged.
  static double readAddonFee(dynamic value) {
    if (value is num) {
      final n = value.toDouble();
      if (n.isFinite && n > 0 && n <= maxAddonFee) return n;
      return 0;
    }
    if (value is String) return parseAddonFee(value);
    return 0;
  }
}

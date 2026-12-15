import { describe, expect, it } from 'vitest';
import { fixedListingFee, vehicleAddonFees, wantsVehicleDelivery } from '../src/pricing';

describe('vehicle addon fees', () => {
  const listing = { priceDaily: 2000, carWashFee: 300, deliveryFee: 200 };

  it('charges car wash on every booking and delivery only when delivery is chosen', () => {
    expect(vehicleAddonFees(listing, false)).toEqual({ carWashFee: 300, deliveryFee: 0, total: 300 });
    expect(vehicleAddonFees(listing, true)).toEqual({ carWashFee: 300, deliveryFee: 200, total: 500 });
  });

  it('treats a missing or zero fee as not charged and rejects an unusable amount', () => {
    expect(fixedListingFee(undefined)).toBe(0);
    expect(fixedListingFee(0)).toBe(0);
    expect(vehicleAddonFees({ priceDaily: 2000 }, true)).toEqual({ carWashFee: 0, deliveryFee: 0, total: 0 });
    expect(vehicleAddonFees({ carWashFee: -1 }, false)).toBeNull();
  });

  it('recognizes the web and mobile delivery choices and ignores a client fee', () => {
    expect(wantsVehicleDelivery({ request: { rentalType: 'deliver', deliveryFee: 1 } })).toBe(true);
    expect(wantsVehicleDelivery({ rentalType: 'delivery' })).toBe(true);
    expect(wantsVehicleDelivery({ request: { rentalType: 'pickup', deliveryFee: 999 } })).toBe(false);
    expect(vehicleAddonFees({ ...listing, deliveryFee: 200 }, wantsVehicleDelivery({ request: { deliveryFee: 999 } }))?.deliveryFee).toBe(0);
  });
});

// Phase 4 money callables against the Firestore emulator (npm run test:emulator).
import { beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import type { MoneyDeps } from '../src/money';
import { subscribeWithBalance } from '../src/subscribe';
import { bookingAction, bookingPartyStatus, bookingRequest, earliestPickupAfterReturn, listingFee, rentalExtension } from '../src/booking';
import { submitRentalRating } from '../src/ratings';
import { jobAction } from '../src/jobs';
import { fixedListingFee, optimizedBase, promoDiscount, propertyFinancials, vehicleAddonFees, wantsVehicleDelivery } from '../src/pricing';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8189';
initializeApp({ projectId: 'demo-tranyx' });
const db = getFirestore();
let clock = Date.UTC(2026, 9, 30, 4, 0, 0);
const deps = (): MoneyDeps => ({ db, now: () => clock });
const HOUR = 3_600_000;
let n = 0;
const key = () => `key_${Date.now()}_${++n}_abcdef`;
const as = (uid: string, token: Record<string, unknown> = {}) => ({ uid, token });

async function clearAll() {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/demo-tranyx/databases/(default)/documents`, { method: 'DELETE' });
}
const bal = async (uid: string) => (await db.doc(`users/${uid}`).get()).get('tyxBalance') as number;
const err = async (p: Promise<unknown>) => p.then(() => null, (e: any) => e);

async function seedUsers() {
  for (const [uid, b] of [['renter', 10000], ['host', 0], ['worker', 0], ['employer', 5000], ['poor', 10], ['other', 100]] as const) {
    await db.doc(`users/${uid}`).set({ tyxBalance: b, reservedBalance: 0 });
  }
}
async function seedVehicle() {
  await db.doc('rentals/v1').set({ hostId: 'host', status: 'Available', acceptingBookings: true, brand: 'Toyota', model: 'Vios', year: '2022', priceDaily: 1000, priceWeekly: 6000, priceMonthly: 20000, price12h: 600 });
}
async function seedProperty() {
  await db.doc('properties/p1').set({ hostId: 'host', status: 'Available', title: 'Loft', priceDaily: 2000, priceWeekly: 12000, securityDepositPolicy: { type: 'fixed', value: 3000 } });
}
const vehicleReq = (k = key(), over: Record<string, unknown> = {}) =>
  bookingRequest(deps(), as('renter'), { idempotencyKey: k, kind: 'vehicle', listingId: 'v1', durationType: 'Daily', multiplier: 3, startDate: clock, endDate: clock + 3 * 24 * HOUR, request: { totalCost: 1, bookingFee: 0, renteeName: 'R', brand: 'FAKE' }, ...over });

beforeAll(async () => { await clearAll(); });
beforeEach(async () => { await clearAll(); await seedUsers(); });

describe('pricing ports', () => {
  it('SmartRateEngine caps days at the weekly rate', () => {
    expect(optimizedBase({ price12h: 0, priceDaily: 1000, priceWeekly: 6000, priceMonthly: 20000 }, 3)).toBe(3000);
    expect(optimizedBase({ price12h: 0, priceDaily: 1000, priceWeekly: 6000, priceMonthly: 20000 }, 6)).toBe(6000);
    expect(optimizedBase({ price12h: 0, priceDaily: 1000, priceWeekly: 6000, priceMonthly: 20000 }, 10)).toBe(9000);
    expect(optimizedBase({ price12h: 600, priceDaily: 1000, priceWeekly: 0, priceMonthly: 0 }, 0, 24)).toBe(1200);
  });
  it('property financials: tiers, fixed deposit, fee, commission', () => {
    const f = propertyFinancials({ priceDaily: 2000, priceWeekly: 12000, securityDepositPolicy: { type: 'fixed', value: 3000 } }, 8, 0.03, 0.07);
    expect(f.baseRent).toBe(14000);
    expect(f.securityDeposit).toBe(3000);
    expect(f.customerPlatformFee).toBe(420);
    expect(f.hostCommission).toBe(980);
  });
  it('car wash applies to every booking and delivery only when delivery is chosen', () => {
    expect(fixedListingFee(undefined)).toBe(0);
    expect(fixedListingFee(0)).toBe(0);
    expect(fixedListingFee('')).toBe(0);
    expect(fixedListingFee(300)).toBe(300);
    expect(fixedListingFee(-1)).toBeNull();
    expect(fixedListingFee(1_000_001)).toBeNull();
    expect(wantsVehicleDelivery({ request: { rentalType: 'deliver' } })).toBe(true);
    expect(wantsVehicleDelivery({ request: { rentalType: 'delivery' } })).toBe(true);
    expect(wantsVehicleDelivery({ request: { rentalType: 'pickup' } })).toBe(false);
    const listing = { carWashFee: 300, deliveryFee: 200 };
    expect(vehicleAddonFees(listing, false)).toEqual({ carWashFee: 300, deliveryFee: 0, total: 300 });
    expect(vehicleAddonFees(listing, true)).toEqual({ carWashFee: 300, deliveryFee: 200, total: 500 });
    expect(vehicleAddonFees({ carWashFee: 0, deliveryFee: 0 }, true)).toEqual({ carWashFee: 0, deliveryFee: 0, total: 0 });
    expect(vehicleAddonFees({ carWashFee: -5 }, false)).toBeNull();
    // A bad delivery amount does not block a pickup booking, because that fee is not charged.
    expect(vehicleAddonFees({ carWashFee: 300, deliveryFee: -5 }, false)).toEqual({ carWashFee: 300, deliveryFee: 0, total: 300 });
    expect(vehicleAddonFees({ deliveryFee: -5 }, true)).toBeNull();
  });
  it('promo can only discount the fee and respects limits', () => {
    const o = { base: 1000, fee: 30, uid: 'u', now: 1, module: 'vehicle_rentals' };
    expect(promoDiscount({ isActive: true, discountType: 'flat', discountValue: 500 }, o)).toBe(30);
    expect(promoDiscount({ isActive: true, discountType: 'percentage', discountValue: 50 }, o)).toBe(15);
    expect(promoDiscount({ isActive: false }, o)).toBeNull();
    expect(promoDiscount({ isActive: true, discountType: 'flat', discountValue: 5, usedBy: ['u'], maxUsesPerUser: 1 }, o)).toBeNull();
    expect(promoDiscount({ isActive: true, discountType: 'flat', discountValue: 5, eligibleModules: ['jobs'] }, o)).toBeNull();
  });
});

describe('subscribeWithBalance', () => {
  it('debits the config price, extends premium, writes ledger once on replay', async () => {
    const k = key();
    const r = await subscribeWithBalance(deps(), as('renter'), { idempotencyKey: k, plan: 'monthly' });
    expect(r.amount).toBe(299);
    expect(await bal('renter')).toBe(10000 - 299);
    const again = await subscribeWithBalance(deps(), as('renter'), { idempotencyKey: k, plan: 'monthly' });
    expect(again.replay).toBe(true);
    expect(await bal('renter')).toBe(10000 - 299);
    const u = (await db.doc('users/renter').get()).data()!;
    expect(u.isPremium).toBe(true);
    expect(u.premiumUntil).toBe(clock + 30 * 24 * HOUR);
  });
  it('rejects insufficient balance, bad plan, unauthenticated; ignores client amount', async () => {
    expect((await err(subscribeWithBalance(deps(), as('poor'), { idempotencyKey: key(), plan: 'yearly' })))?.code).toBe('failed-precondition');
    expect((await err(subscribeWithBalance(deps(), as('renter'), { idempotencyKey: key(), plan: 'weekly' })))?.code).toBe('invalid-argument');
    expect((await err(subscribeWithBalance(deps(), undefined, { idempotencyKey: key(), plan: 'monthly' })))?.code).toBe('unauthenticated');
    await subscribeWithBalance(deps(), as('renter'), { idempotencyKey: key(), plan: 'yearly', price: 1, amount: 1 });
    expect(await bal('renter')).toBe(10000 - 2999);
  });
});

describe('vehicle booking', () => {
  beforeEach(seedVehicle);
  it('recomputes price from the listing, ignoring client totals; creates request + server-owned escrow', async () => {
    const r = await vehicleReq();
    expect(r.base).toBe(3000);
    expect(r.totalPaid).toBe(3090);
    expect(await bal('renter')).toBe(10000 - 3090);
    const esc = (await db.doc(`rental_escrows/${r.requestId}`).get()).data()!;
    expect(esc).toMatchObject({ status: 'Held', amount: 3000, totalPaid: 3090, renteeId: 'renter', hostId: 'host' });
    const req = (await db.doc(`rental_requests/${r.requestId}`).get()).data()!;
    expect(req).toMatchObject({ totalCost: 3000, bookingFee: 90, status: 'Pending', renteeId: 'renter', brand: 'Toyota', durationType: 'Daily', multiplier: 3 });
  });
  it('snapshots host fees, ignores client amounts, and keeps the 3% on the rental base', async () => {
    await db.doc('rentals/v1').update({ carWashFee: 300, deliveryFee: 200 });
    const pickup = await vehicleReq(key(), { request: { rentalType: 'pickup', totalCost: 1, carWashFee: 99999, deliveryFee: 1, renteeName: 'R' } });
    expect(pickup.base).toBe(3000);
    expect(pickup.carWashFee).toBe(300);
    expect(pickup.deliveryFee).toBe(0);
    expect(pickup.bookingFee).toBe(90);
    expect(pickup.totalPaid).toBe(3390);
    const pickupReq = (await db.doc(`rental_requests/${pickup.requestId}`).get()).data()!;
    expect(pickupReq).toMatchObject({ totalCost: 3300, carWashFee: 300, deliveryFee: 0, bookingFee: 90 });
    const pickupEscrow = (await db.doc(`rental_escrows/${pickup.requestId}`).get()).data()!;
    expect(pickupEscrow).toMatchObject({ amount: 3000, totalPaid: 3390, carWashFee: 300, deliveryFee: 0 });

    await db.doc('users/renter').update({ tyxBalance: 20000 });
    const delivered = await vehicleReq(key(), { startDate: clock + 5 * 24 * HOUR, endDate: clock + 8 * 24 * HOUR, request: { rentalType: 'deliver', renteeName: 'R' } });
    expect(delivered.deliveryFee).toBe(200);
    expect(delivered.totalPaid).toBe(3590);
    expect(delivered.bookingFee).toBe(90);
    const mobile = await vehicleReq(key(), { startDate: clock + 10 * 24 * HOUR, endDate: clock + 13 * 24 * HOUR, request: { rentalType: 'delivery', renteeName: 'R' } });
    expect(mobile.deliveryFee).toBe(200);

    await db.doc('rentals/v1').update({ carWashFee: 900, deliveryFee: 50 });
    const frozen = (await db.doc(`rental_requests/${pickup.requestId}`).get()).data()!;
    expect(frozen.carWashFee).toBe(300);
    expect(frozen.deliveryFee).toBe(0);
    expect(frozen.totalCost).toBe(3300);

    await db.doc(`rental_requests/${pickup.requestId}`).update({ status: 'Booked' });
    const done = await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: pickup.requestId, idempotencyKey: key(), action: 'complete' });
    expect(done.commission).toBe(90);
    expect(done.payout).toBe(3210);

    await db.doc('rentals/v1').update({ carWashFee: -1 });
    expect((await err(vehicleReq(key(), { startDate: clock + 15 * 24 * HOUR, endDate: clock + 18 * 24 * HOUR })))?.code).toBe('failed-precondition');
  });
  it('stamps KYC from the user record, ignoring a client unverified snapshot', async () => {
    await db.doc('users/host').set({ idVerified: true, verificationLevel: 2 }, { merge: true });
    await db.doc('kyc_submissions/renter').set({ idVerification: { status: 'approved' } });
    const r = await vehicleReq(key(), { request: { renteeIsVerified: false, renteeVerificationStatus: 'UNVERIFIED', hostIsVerified: false, renteeName: 'R', brand: 'FAKE' } });
    const req = (await db.doc(`rental_requests/${r.requestId}`).get()).data()!;
    expect(req.renteeIsVerified).toBe(true);
    expect(req.renteeVerificationStatus).toBe('VERIFIED');
    expect(req.hostIsVerified).toBe(true);
    expect(req.hostVerificationStatus).toBe('VERIFIED');
    const hostOnly = await bookingPartyStatus(deps(), as('renter'), { kind: 'vehicle', listingId: 'v1' });
    expect(hostOnly.hostVerified).toBe(true);
    expect(hostOnly.renteeVerified).toBeUndefined();
    const parties = await bookingPartyStatus(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: r.requestId });
    expect(parties.renteeVerified).toBe(true);
  });
  it('is idempotent, blocks own listing, insufficient funds, unavailable listing', async () => {
    const k = key();
    await vehicleReq(k);
    const again = await vehicleReq(k);
    expect(again.replay).toBe(true);
    expect(await bal('renter')).toBe(10000 - 3090);
    expect((await err(bookingRequest(deps(), as('host'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', durationType: 'Daily', multiplier: 1 })))?.code).toBe('failed-precondition');
    expect((await err(bookingRequest(deps(), as('poor'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', durationType: 'Daily', multiplier: 1, startDate: clock + 10 * 24 * HOUR, endDate: clock + 11 * 24 * HOUR })))?.code).toBe('failed-precondition');
    await db.doc('rentals/v1').update({ status: 'Archived' });
    expect((await err(vehicleReq()))?.code).toBe('failed-precondition');
  });
  it('promo discounts only the fee (host price untouched)', async () => {
    await db.doc('promos/SAVE').set({ isActive: true, discountType: 'flat', discountValue: 40, eligibleModules: ['all'] });
    const r = await vehicleReq(key(), { promoCode: 'SAVE', discountAmount: 99999 });
    expect(r.discount).toBe(40);
    expect(r.totalPaid).toBe(3050);
    expect((await err(vehicleReq(key(), { promoCode: 'NOPE', startDate: clock + 5 * 24 * HOUR, endDate: clock + 8 * 24 * HOUR })))?.code).toBe('failed-precondition');
  });
  it('reject / cancelRequest / revoke refund once and only by the right party', async () => {
    const r = await vehicleReq();
    const base = { kind: 'vehicle', requestId: r.requestId, listingId: 'v1' };
    expect((await err(bookingAction(deps(), as('other'), { ...base, idempotencyKey: key(), action: 'reject' })))?.code).toBe('permission-denied');
    expect((await err(bookingAction(deps(), as('host'), { ...base, idempotencyKey: key(), action: 'cancelRequest' })))?.code).toBe('permission-denied');
    const rej = await bookingAction(deps(), as('host'), { ...base, idempotencyKey: key(), action: 'reject' });
    expect(rej.refund).toBe(3090);
    expect(await bal('renter')).toBe(10000);
    const second = await bookingAction(deps(), as('host'), { ...base, idempotencyKey: key(), action: 'reject' });
    expect(second.alreadyDone).toBe(true);
    const cancelAfter = await bookingAction(deps(), as('renter'), { ...base, idempotencyKey: key(), action: 'cancelRequest' });
    expect(cancelAfter.alreadyDone).toBe(true);
    expect(await bal('renter')).toBe(10000);
    expect((await db.doc(`rental_requests/${r.requestId}`).get()).get('status')).toBe('Rejected');
  });
  it('renter cancelRequest after approval refunds everything once; host revoke too', async () => {
    const a = await vehicleReq();
    await db.doc(`rental_requests/${a.requestId}`).update({ status: 'Awaiting Signature' });
    const base = { kind: 'vehicle', listingId: 'v1' };
    expect((await bookingAction(deps(), as('host'), { ...base, requestId: a.requestId, idempotencyKey: key(), action: 'revoke' })).refund).toBe(3090);
    expect(await bal('renter')).toBe(10000);
    const b = await vehicleReq(key(), { startDate: clock + 5 * 24 * HOUR, endDate: clock + 8 * 24 * HOUR });
    await db.doc(`rental_requests/${b.requestId}`).update({ status: 'Approved' });
    expect((await bookingAction(deps(), as('renter'), { ...base, requestId: b.requestId, idempotencyKey: key(), action: 'cancelRequest' })).refund).toBe(3090);
    expect(await bal('renter')).toBe(10000);
  });
  it('cancelActive refunds minus the flat fee; complete pays host minus 3% once; no refund after payout', async () => {
    const a = await vehicleReq();
    await db.doc(`rental_requests/${a.requestId}`).update({ status: 'Booked' });
    const base = { kind: 'vehicle', listingId: 'v1' };
    expect((await bookingAction(deps(), as('renter'), { ...base, requestId: a.requestId, idempotencyKey: key(), action: 'cancelActive' })).refund).toBe(3088);
    expect(await bal('renter')).toBe(10000 - 2);

    const b = await vehicleReq(key(), { startDate: clock + 5 * 24 * HOUR, endDate: clock + 8 * 24 * HOUR });
    await db.doc(`rental_requests/${b.requestId}`).update({ status: 'Booked' });
    const done = await bookingAction(deps(), as('host'), { ...base, requestId: b.requestId, idempotencyKey: key(), action: 'complete' });
    expect(done.payout).toBe(2910);
    expect(await bal('host')).toBe(2910);
    expect((await bookingAction(deps(), as('host'), { ...base, requestId: b.requestId, idempotencyKey: key(), action: 'complete' })).alreadyDone).toBe(true);
    expect(await bal('host')).toBe(2910);
    expect((await err(bookingAction(deps(), as('renter'), { ...base, requestId: b.requestId, idempotencyKey: key(), action: 'cancelActive' })))?.code).toBe('failed-precondition');
    expect(await bal('host')).toBe(2910);
  });
  it('an unsigned (Approved / Awaiting Signature) booking cannot be completed and paid out to the host', async () => {
    const a = await vehicleReq();
    const base = { kind: 'vehicle', listingId: 'v1', requestId: a.requestId };
    for (const st of ['Approved', 'Awaiting Signature']) {
      await db.doc(`rental_requests/${a.requestId}`).update({ status: st });
      expect((await err(bookingAction(deps(), as('host'), { ...base, idempotencyKey: key(), action: 'complete' })))?.code).toBe('failed-precondition');
    }
    expect(await bal('host')).toBe(0);
  });
  it('a stranger cannot complete, and a Pending request cannot be completed', async () => {
    const a = await vehicleReq();
    const base = { kind: 'vehicle', listingId: 'v1', requestId: a.requestId };
    expect((await err(bookingAction(deps(), as('other'), { ...base, idempotencyKey: key(), action: 'complete' })))?.code).toBe('permission-denied');
    expect((await err(bookingAction(deps(), as('host'), { ...base, idempotencyKey: key(), action: 'complete' })))?.code).toBe('failed-precondition');
    expect(await bal('host')).toBe(0);
  });
  it('extensions: server fee from listing rate; approve merges, reject refunds once', async () => {
    const a = await vehicleReq();
    await db.doc(`rental_requests/${a.requestId}`).update({ status: 'Booked' });
    await db.doc('rentals/v1').update({ extensionRatePerHour: 100 });
    const ext = await rentalExtension(deps(), as('renter'), { idempotencyKey: key(), action: 'request', rentalId: 'v1', requestId: a.requestId, extendHours: 3, fee: 1 });
    expect(ext.fee).toBe(300);
    expect(await bal('renter')).toBe(10000 - 3090 - 300);
    expect((await err(rentalExtension(deps(), as('other'), { idempotencyKey: key(), action: 'approve', extensionId: ext.extensionId })))?.code).toBe('permission-denied');
    await rentalExtension(deps(), as('host'), { idempotencyKey: key(), action: 'approve', extensionId: ext.extensionId });
    expect((await db.doc(`rental_escrows/${a.requestId}`).get()).get('amount')).toBe(3300);
    expect((await err(rentalExtension(deps(), as('host'), { idempotencyKey: key(), action: 'reject', extensionId: ext.extensionId })))?.code).toBe('failed-precondition');

    const e2 = await rentalExtension(deps(), as('renter'), { idempotencyKey: key(), action: 'autoApprove', rentalId: 'v1', requestId: a.requestId, extendHours: 2 });
    expect(e2.fee).toBe(200);
    expect((await db.doc(`rental_escrows/${a.requestId}`).get()).get('totalPaid')).toBe(3090 + 300 + 200);
    const e3 = await rentalExtension(deps(), as('renter'), { idempotencyKey: key(), action: 'request', rentalId: 'v1', requestId: a.requestId, extendHours: 1 });
    const before = await bal('renter');
    await rentalExtension(deps(), as('host'), { idempotencyKey: key(), action: 'reject', extensionId: e3.extensionId });
    expect(await bal('renter')).toBe(before + 100);
    expect((await err(rentalExtension(deps(), as('host'), { idempotencyKey: key(), action: 'reject', extensionId: e3.extensionId })))?.code).toBe('failed-precondition');
    // payout covers the extended amount: 3000+300+200 = 3500 -> 3395
    const done = await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: a.requestId, idempotencyKey: key(), action: 'complete' });
    expect(done.payout).toBe(3395);
  });
});

const manila = (y: number, m: number, d: number, h: number, min = 0) => Date.UTC(y, m - 1, d, h - 8, min);
const bookVehicleAt = (start: number, end: number, over: Record<string, unknown> = {}) =>
  bookingRequest(deps(), as('renter'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', durationType: 'Daily', multiplier: 1, startDate: start, endDate: end, ...over });

describe('rental intervals', () => {
  const at = (d: number, h: number, min = 0) => manila(2026, 11, d, h, min);
  beforeEach(seedVehicle);

  it('allows two non-overlapping 8h rentals on the same day and rejects an overlap', async () => {
    const a = await bookVehicleAt(at(10, 8), at(10, 16));
    const b = await bookVehicleAt(at(10, 17), at(10, 20));
    expect(b.requestId).not.toBe(a.requestId);
    const blocks = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    expect(blocks).toHaveLength(2);
    expect(blocks[0]).toMatchObject({ state: 'hold', requestId: a.requestId, startAt: at(10, 8), endAt: at(10, 16), expiresAt: clock + 24 * HOUR });
    const before = await bal('renter');
    const denied = await err(bookVehicleAt(at(10, 15), at(10, 20)));
    expect(denied?.code).toBe('failed-precondition');
    expect(String(denied?.message)).toMatch(/overlap/i);
    expect(await bal('renter')).toBe(before);
  });

  it('allows a pickup exactly 1h after a 14:30 return and rejects 15:29', async () => {
    await bookVehicleAt(at(11, 8), at(11, 14, 30));
    const before = await bal('renter');
    const tooSoon = await err(bookVehicleAt(at(11, 15, 29), at(11, 18)));
    expect(tooSoon?.code).toBe('failed-precondition');
    expect(await bal('renter')).toBe(before);
    expect((await bookVehicleAt(at(11, 15, 30), at(11, 20))).ok).toBe(true);
    // Symmetric: return may land exactly 1h before the 08:00 pickup, not one minute later.
    const grazes = await err(bookVehicleAt(at(11, 6), at(11, 7, 1)));
    expect(grazes?.code).toBe('failed-precondition');
    expect((await bookVehicleAt(at(11, 6), at(11, 7))).ok).toBe(true);
  });

  it('rejects a pickup at 22:00 Manila and allows 21:59; a return may be later', async () => {
    expect((await bookVehicleAt(at(12, 21, 59), at(12, 23))).ok).toBe(true);
    const cutoff = await err(bookVehicleAt(at(13, 22), at(13, 23)));
    expect(cutoff?.code).toBe('failed-precondition');
    expect(String(cutoff?.message)).toMatch(/5:00 AM and 10:00 PM/);
    const beforeOpen = await err(bookVehicleAt(at(14, 4, 59), at(14, 10)));
    expect(String(beforeOpen?.message)).toMatch(/5:00 AM and 10:00 PM/);
    expect((await bookVehicleAt(at(14, 5), at(14, 10))).ok).toBe(true);
  });

  it('rolls a return whose +1h lands at or after 22:00 to the next 05:00 opening', async () => {
    const back = manila(2026, 11, 15, 21, 30);
    expect(earliestPickupAfterReturn(back, 60 * 60 * 1000)).toBe(manila(2026, 11, 16, 5));
    expect(earliestPickupAfterReturn(manila(2026, 11, 11, 14, 30), 60 * 60 * 1000)).toBe(manila(2026, 11, 11, 15, 30));
    await bookVehicleAt(at(15, 10), at(15, 21, 30));
    const evening = await err(bookVehicleAt(at(15, 21, 59), at(15, 23)));
    expect(evening?.code).toBe('failed-precondition');
    expect(String(evening?.message)).toMatch(/overlap/i);
    expect((await bookVehicleAt(at(16, 5), at(16, 9))).ok).toBe(true);
  });

  it('ignores an expired hold and still blocks a live one', async () => {
    await db.doc('rentals/v1').update({
      dateBlocks: [{ startAt: at(18, 8), endAt: at(18, 16), state: 'hold', requestId: 'stale', expiresAt: clock - 1 }],
    });
    expect((await bookVehicleAt(at(18, 8), at(18, 12))).ok).toBe(true);
    await db.doc('rentals/v1').update({
      dateBlocks: [{ startAt: at(19, 8), endAt: at(19, 16), state: 'hold', requestId: 'live', expiresAt: clock + 24 * HOUR }],
    });
    const before = await bal('renter');
    const denied = await err(bookVehicleAt(at(19, 9), at(19, 11)));
    expect(denied?.code).toBe('failed-precondition');
    expect(await bal('renter')).toBe(before);
  });

  it('blocks on an existing Approved, Booked, or Rented request before dateBlocks are backfilled', async () => {
    await db.doc('rental_requests/legacy').set({ rentalId: 'v1', status: 'Approved', startDate: at(20, 9), endDate: at(20, 12) });
    expect((await err(bookVehicleAt(at(20, 10), at(20, 11))))?.code).toBe('failed-precondition');
    await db.doc('rental_requests/legacy').update({ status: 'Booked' });
    expect((await err(bookVehicleAt(at(20, 10), at(20, 11))))?.code).toBe('failed-precondition');
    await db.doc('rental_requests/legacy').update({ status: 'Rented' });
    expect((await err(bookVehicleAt(at(20, 10), at(20, 11))))?.code).toBe('failed-precondition');
    await db.doc('rental_requests/legacy').update({ status: 'Cancelled' });
    expect((await bookVehicleAt(at(20, 10), at(20, 11))).ok).toBe(true);
  });

  it('cancel and reject free only that hold, and a second cancel does not refund again', async () => {
    const a = await bookVehicleAt(at(10, 8), at(10, 12));
    const b = await bookVehicleAt(at(10, 14), at(10, 18));
    const base = { kind: 'vehicle' as const, listingId: 'v1', requestId: a.requestId };
    const cancelled = await bookingAction(deps(), as('renter'), { ...base, idempotencyKey: key(), action: 'cancelRequest' });
    expect(cancelled.refund).toBe(a.totalPaid);
    const ids = async () => ((await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>).map((x) => x.requestId);
    expect(await ids()).toEqual([b.requestId]);
    const balAfter = await bal('renter');
    const second = await bookingAction(deps(), as('renter'), { ...base, idempotencyKey: key(), action: 'cancelRequest' });
    expect(second.alreadyDone).toBe(true);
    expect(await bal('renter')).toBe(balAfter);
    expect(await ids()).toEqual([b.requestId]);
    expect((await bookVehicleAt(at(10, 8), at(10, 12))).ok).toBe(true);

    const declined = await bookVehicleAt(at(11, 8), at(11, 12));
    await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: declined.requestId, idempotencyKey: key(), action: 'reject' });
    const left = await ids();
    expect(left).not.toContain(declined.requestId);
    expect(left).toContain(b.requestId);
  });

  it('an early vehicle return trims the block to the actual return and keeps the 1h grace', async () => {
    const saved = clock;
    try {
      const trip = await bookVehicleAt(at(25, 8), at(25, 18));
      await db.doc(`rental_requests/${trip.requestId}`).update({ status: 'Booked' });
      clock = at(25, 12);
      await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: trip.requestId, idempotencyKey: key(), action: 'complete' });
      const blocks = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
      expect(blocks).toHaveLength(1);
      expect(blocks[0]).toMatchObject({ requestId: trip.requestId, endAt: at(25, 12), state: 'booked' });
      expect((await err(bookVehicleAt(at(25, 12, 30), at(25, 16))))?.code).toBe('failed-precondition');
      expect((await bookVehicleAt(at(25, 13), at(25, 16))).ok).toBe(true);
    } finally {
      clock = saved;
    }
  });

  it('host approve books the hold, refunds an overlapping pending request, and leaves a later one', async () => {
    const a = await bookVehicleAt(at(10, 8), at(10, 12));
    const later = await bookVehicleAt(at(10, 14), at(10, 18));
    await db.doc('users/other').update({ tyxBalance: 1000 });
    await db.doc('rental_requests/req_overlap_b').set({ rentalId: 'v1', hostId: 'host', renteeId: 'other', status: 'Pending', startDate: at(10, 9), endDate: at(10, 11) });
    await db.doc('rental_escrows/req_overlap_b').set({ status: 'Held', renteeId: 'other', hostId: 'host', totalPaid: 1030, amount: 1000, bookingFee: 30 });
    const before = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    await db.doc('rentals/v1').update({ dateBlocks: [...before, { startAt: at(10, 9), endAt: at(10, 11), state: 'hold', requestId: 'req_overlap_b', expiresAt: clock + 24 * HOUR }] });
    const approved = await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: a.requestId, idempotencyKey: key(), action: 'approve', allowChat: true });
    expect(approved.rejectedIds).toContain('req_overlap_b');
    expect((await db.doc(`rental_requests/${a.requestId}`).get()).get('status')).toBe('Approved');
    expect((await db.doc('rental_requests/req_overlap_b').get()).get('status')).toBe('Rejected');
    expect((await db.doc(`rental_requests/${later.requestId}`).get()).get('status')).toBe('Pending');
    expect((await db.doc('rental_escrows/req_overlap_b').get()).get('status')).toBe('Refunded');
    expect(await bal('other')).toBe(2030);
    const listing = (await db.doc('rentals/v1').get()).data()!;
    const mine = (listing.dateBlocks as Array<Record<string, unknown>>).find((x) => x.requestId === a.requestId);
    expect(mine).toMatchObject({ state: 'booked', startAt: at(10, 8), endAt: at(10, 12) });
    expect(mine?.expiresAt).toBeUndefined();
    expect((listing.dateBlocks as Array<Record<string, unknown>>).some((x) => x.requestId === 'req_overlap_b')).toBe(false);
    expect((listing.dateBlocks as Array<Record<string, unknown>>).some((x) => x.requestId === later.requestId)).toBe(true);
    expect(listing.startDate).toBe(at(10, 8));
    expect(listing.endDate).toBe(at(10, 12));
    expect(listing.status).toBe('Awaiting Signature');
    expect((await err(bookingAction(deps(), as('renter'), { kind: 'vehicle', listingId: 'v1', requestId: later.requestId, idempotencyKey: key(), action: 'approve' })))?.code).toBe('permission-denied');
    expect((await err(bookingAction(deps(), as('other'), { kind: 'vehicle', listingId: 'v1', requestId: later.requestId, idempotencyKey: key(), action: 'approve' })))?.code).toBe('permission-denied');
    expect((await err(bookingAction(deps(), as('other', { role: 'admin', admin: true }), { kind: 'vehicle', listingId: 'v1', requestId: later.requestId, idempotencyKey: key(), action: 'approve' })))?.code).toBe('permission-denied');
    expect((await db.doc(`rental_requests/${later.requestId}`).get()).get('status')).toBe('Pending');
  });

  it('refuses approval over a booked block or an expired hold, and a cancel with no escrow still drops the hold', async () => {
    const blocked = await bookVehicleAt(at(12, 8), at(12, 12));
    const blocks = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    await db.doc('rentals/v1').update({ dateBlocks: [...blocks, { startAt: at(12, 9), endAt: at(12, 11), state: 'booked', requestId: 'already' }] });
    expect((await err(bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: blocked.requestId, idempotencyKey: key(), action: 'approve' })))?.code).toBe('failed-precondition');

    const expired = await bookVehicleAt(at(13, 8), at(13, 12));
    const live = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    await db.doc('rentals/v1').update({
      dateBlocks: live.map((b) => b.requestId === expired.requestId ? { ...b, expiresAt: clock - 1 } : b),
    });
    expect(String((await err(bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: expired.requestId, idempotencyKey: key(), action: 'approve' })))?.message)).toMatch(/no longer holds/i);

    const bare = await bookVehicleAt(at(14, 8), at(14, 12));
    await db.doc(`rental_escrows/${bare.requestId}`).delete();
    const balBefore = await bal('renter');
    const closed = await bookingAction(deps(), as('renter'), { kind: 'vehicle', listingId: 'v1', requestId: bare.requestId, idempotencyKey: key(), action: 'cancelRequest' });
    expect(closed.refund).toBe(0);
    expect(await bal('renter')).toBe(balBefore);
    expect((await db.doc(`rental_requests/${bare.requestId}`).get()).get('status')).toBe('Cancelled');
    const left = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    expect(left.some((x) => x.requestId === bare.requestId)).toBe(false);
  });

  it('an extension moves the block end and refuses one that reaches the next booking', async () => {
    const first = await bookVehicleAt(at(27, 8), at(27, 12));
    await bookVehicleAt(at(27, 14), at(27, 18));
    await db.doc(`rental_requests/${first.requestId}`).update({ status: 'Booked' });
    const blocked = await err(rentalExtension(deps(), as('renter'), { idempotencyKey: key(), action: 'autoApprove', rentalId: 'v1', requestId: first.requestId, extendHours: 3 }));
    expect(blocked?.code).toBe('failed-precondition');
    expect(await bal('renter')).toBe(10000 - 2 * 1030);
    const ok = await rentalExtension(deps(), as('renter'), { idempotencyKey: key(), action: 'autoApprove', rentalId: 'v1', requestId: first.requestId, extendHours: 1 });
    expect(ok.fee).toBeGreaterThan(0);
    const blocks = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
    expect(blocks.find((b) => b.requestId === first.requestId)?.endAt).toBe(at(27, 13));
    expect((await db.doc(`rental_requests/${first.requestId}`).get()).get('endDate')).toBe(at(27, 13));
    expect((await db.doc('rentals/v1').get()).get('endDate')).toBe(at(27, 13));
  });

  it('a late return extends the block and flags a following booking without cancelling it', async () => {
    const saved = clock;
    try {
      const first = await bookVehicleAt(at(28, 8), at(28, 12));
      const next = await bookVehicleAt(at(28, 14), at(28, 18));
      await db.doc(`rental_requests/${first.requestId}`).update({ status: 'Booked' });
      const blocksNow = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
      await db.doc('rentals/v1').update({
        dateBlocks: blocksNow.map((b) => b.requestId === next.requestId ? { ...b, state: 'booked' } : b),
      });
      clock = at(28, 13, 30);
      const done = await bookingAction(deps(), as('host'), { kind: 'vehicle', listingId: 'v1', requestId: first.requestId, idempotencyKey: key(), action: 'complete' });
      expect(done.scheduleConflict).toBe(true);
      const blocks = (await db.doc('rentals/v1').get()).get('dateBlocks') as Array<Record<string, unknown>>;
      expect(blocks.find((b) => b.requestId === first.requestId)?.endAt).toBe(at(28, 13, 30));
      expect((await db.doc(`rental_requests/${next.requestId}`).get()).get('status')).toBe('Pending');
    } finally {
      clock = saved;
    }
  });

  it('a per-listing turnaroundMs of 0 allows back-to-back vehicle times', async () => {
    await db.doc('rentals/v1').update({ turnaroundMs: 0 });
    await bookVehicleAt(at(21, 8), at(21, 12));
    expect((await bookVehicleAt(at(21, 12), at(21, 16))).ok).toBe(true);
    expect((await err(bookVehicleAt(at(21, 11, 59), at(21, 15))))?.code).toBe('failed-precondition');
  });
});

describe('property booking', () => {
  beforeEach(async () => { await seedProperty(); await db.doc('users/renter').update({ tyxBalance: 30000 }); });
  const pr = (k = key()) => bookingRequest(deps(), as('renter'), { idempotencyKey: k, kind: 'property', listingId: 'p1', durationType: 'Daily', multiplier: 8, startDate: clock, endDate: clock + 8 * 24 * HOUR, request: { title: 'x' }, baseRentAmount: 1, securityDepositAmount: 0 });
  it('server computes rent + 3% fee + deposit; complete pays host minus 7% and refunds deposit', async () => {
    const r = await pr();
    expect(r.base).toBe(14000);
    expect(r.securityDeposit).toBe(3000);
    expect(r.totalPaid).toBe(14000 + 420 + 3000);
    await db.doc(`property_requests/${r.requestId}`).update({ status: 'Booked' });
    const done = await bookingAction(deps(), as('renter'), { kind: 'property', requestId: r.requestId, listingId: 'p1', idempotencyKey: key(), action: 'complete' });
    expect(done.payout).toBe(14000 - 980);
    expect(done.deposit).toBe(3000);
    expect(await bal('host')).toBe(13020);
    expect(await bal('renter')).toBe(30000 - 17420 + 3000);
  });

  const bookPropertyAt = (start: number, end: number) =>
    bookingRequest(deps(), as('renter'), { idempotencyKey: key(), kind: 'property', listingId: 'p1', durationType: 'Daily', multiplier: 1, startDate: start, endDate: end, request: { title: 'x' } });

  it('blocks the checkout day and allows the next Manila day', async () => {
    await bookPropertyAt(manila(2026, 1, 20, 10), manila(2026, 1, 22, 10));
    const sameDay = await err(bookPropertyAt(manila(2026, 1, 22, 15), manila(2026, 1, 23, 10)));
    expect(sameDay?.code).toBe('failed-precondition');
    expect(String(sameDay?.message)).toMatch(/overlap/i);
    expect((await bookPropertyAt(manila(2026, 1, 23, 10), manila(2026, 1, 24, 10))).ok).toBe(true);
  });

  it('maps property days in Asia/Manila, not UTC', async () => {
    // 16:30Z is 00:30 the next calendar day in Manila.
    await bookPropertyAt(Date.parse('2026-01-15T16:30:00.000Z'), Date.parse('2026-01-16T02:00:00.000Z'));
    // Jan 15 Manila only (02:00Z–10:00Z) sits on the UTC day of the check-in instant and must still be free.
    expect((await bookPropertyAt(Date.parse('2026-01-15T02:00:00.000Z'), Date.parse('2026-01-15T10:00:00.000Z'))).ok).toBe(true);
    // 15:00Z is 23:00 Manila on Jan 15; 16:30Z is 00:30 Jan 16, so the checkout day overlaps.
    const cross = await err(bookPropertyAt(Date.parse('2026-01-15T15:00:00.000Z'), Date.parse('2026-01-15T16:30:00.000Z')));
    expect(cross?.code).toBe('failed-precondition');
    expect(String(cross?.message)).toMatch(/overlap/i);
  });
});

describe('listing fee', () => {
  it('is a no-op at rate 0 and charges/refunds once when set', async () => {
    await db.doc('rentals/v1').set({ hostId: 'host', priceDaily: 1000 });
    expect((await listingFee(deps(), as('host'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', op: 'charge' })).amount).toBe(0);
    await db.doc('listing_fees/vehicle_v1').delete();
    await db.doc('settings/platform_fees').set({ listingFeeRate: 0.01 });
    await db.doc('users/host').update({ tyxBalance: 100 });
    expect((await listingFee(deps(), as('host'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', op: 'charge' })).amount).toBe(10);
    expect(await bal('host')).toBe(90);
    expect((await listingFee(deps(), as('host'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', op: 'refund' })).amount).toBe(10);
    expect((await listingFee(deps(), as('host'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', op: 'refund' })).nothingToRefund).toBe(true);
    expect(await bal('host')).toBe(100);
    expect((await err(listingFee(deps(), as('other'), { idempotencyKey: key(), kind: 'vehicle', listingId: 'v1', op: 'charge' })))?.code).toBe('permission-denied');
  });
});

describe('jobs', () => {
  const create = (over: Record<string, unknown> = {}, k = key()) =>
    jobAction(deps(), as('employer'), { idempotencyKey: k, action: 'create', job: { title: 'Fix sink', pricingValue: 1000, status: 'Completed', creatorId: 'worker', totalEscrowed: 1, ...over } });
  const apply = (rate: number, counter: boolean) => db.doc('jobs/job_x/applications/worker').set({ applicantUid: 'worker', applicantName: 'W', proposalRate: rate, isCounterOffer: counter });

  it('create: employer pays price + 10% fees; job + escrow server-built; client status/creator ignored', async () => {
    const r = await create();
    expect(r.total).toBe(1100);
    expect(await bal('employer')).toBe(5000 - 1100);
    const job = (await db.doc(`jobs/${r.jobId}`).get()).data()!;
    expect(job).toMatchObject({ status: 'Open', creatorId: 'employer', pricingValue: 1000, totalEscrowed: 1100 });
    expect((await db.doc(`escrow/${r.jobId}`).get()).data()).toMatchObject({ status: 'held', amount: 1000, employerFees: 100, price: 1000 });
    const k = key();
    await create({}, k);
    const again = await create({}, k);
    expect(again.replay).toBe(true);
    expect(await bal('employer')).toBe(5000 - 2200);
    expect((await err(jobAction(deps(), as('poor'), { idempotencyKey: key(), action: 'create', job: { pricingValue: 1000 } })))?.code).toBe('failed-precondition');
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'create', job: { pricingValue: -5 } })))?.code).toBe('invalid-argument');
  });

  it('accept: counter offer adjusts total cost by the fee-inclusive diff; non-creator blocked', async () => {
    const r = await create({}, 'x'.repeat(8));
    expect(r.jobId).toBe('jbxxxxxxxx');
    await db.doc('jobs/jbxxxxxxxx/applications/worker').set({ applicantUid: 'worker', applicantName: 'W', proposalRate: 1200, isCounterOffer: true });
    expect((await err(jobAction(deps(), as('other'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker' })))?.code).toBe('permission-denied');
    const a = await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker', jobPatch: { acknowledgmentStatus: 'pending', status: 'Completed', pricingValue: 1 } });
    expect(a.adjustment).toBe(220);
    expect(await bal('employer')).toBe(5000 - 1100 - 220);
    expect((await db.doc(`escrow/${r.jobId}`).get()).data()).toMatchObject({ amount: 1200, employerFees: 120, totalEscrowed: 1320, price: 1200 });
    expect((await db.doc(`jobs/${r.jobId}`).get()).data()).toMatchObject({ status: 'Awaiting Acknowledgment', acceptedApplicantId: 'worker', pricingValue: 1200, acknowledgmentStatus: 'pending' });
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker' })))?.code).toBe('failed-precondition');
  });

  it('accept rejects an out-of-range counter offer and an applicant who never applied', async () => {
    const r = await create();
    await db.doc(`jobs/${r.jobId}/applications/worker`).set({ applicantUid: 'worker', proposalRate: 5000, isCounterOffer: true });
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker' })))?.code).toBe('failed-precondition');
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'ghost' })))?.code).toBe('failed-precondition');
    void apply;
  });

  async function hired(extra: Record<string, unknown> = {}) {
    const r = await create(extra);
    await db.doc(`jobs/${r.jobId}/applications/worker`).set({ applicantUid: 'worker', proposalRate: 1000, isCounterOffer: false });
    await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker' });
    await db.doc(`jobs/${r.jobId}`).update({ completionCode: '123456', status: 'In Progress' });
    return r.jobId as string;
  }

  it('complete: worker paid price - 3% once from escrow; code and role enforced', async () => {
    const jobId = await hired();
    expect((await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '000000' })))?.code).toBe('failed-precondition');
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '123456' })))?.code).toBe('permission-denied');
    const done = await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '123456' });
    expect(done.payout).toBe(970);
    expect(await bal('worker')).toBe(970);
    expect((await db.doc(`jobs/${jobId}`).get()).get('status')).toBe('Completed');
    expect((await db.doc(`platform_fees/${jobId}`).get()).get('totalFees')).toBe(30 + 100);
    expect((await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '123456' })))?.code).toBe('failed-precondition');
    expect(await bal('worker')).toBe(970);
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'cancel', jobId })))?.code).toBe('failed-precondition');
  });

  async function hiredNoLegacyCode(extra: Record<string, unknown> = {}) {
    const r = await create(extra);
    await db.doc(`jobs/${r.jobId}/applications/worker`).set({ applicantUid: 'worker', proposalRate: 1000, isCounterOffer: false });
    await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'accept', jobId: r.jobId, applicantUid: 'worker' });
    await db.doc(`jobs/${r.jobId}`).update({ status: 'Done' });
    return r.jobId as string;
  }
  const gen = (uid: string, jobId: string) => jobAction(deps(), as(uid), { idempotencyKey: key(), action: 'generateCode', jobId });

  it('generateCode: the non-verifier gets a server code that never lands on the public job doc; the verifier cannot get it', async () => {
    const jobId = await hiredNoLegacyCode(); // no tracker: employer generates, worker verifies
    expect((await err(gen('worker', jobId)))?.code).toBe('permission-denied');
    expect((await err(gen('other', jobId)))?.code).toBe('permission-denied');
    const g = await gen('employer', jobId);
    expect(g.code).toMatch(/^\d{6}$/);
    expect((await gen('employer', jobId)).code).toBe(g.code); // stable until used / locked
    expect((await db.doc(`jobs/${jobId}`).get()).data()).not.toHaveProperty('completionCode');
    expect((await db.doc(`job_secrets/${jobId}`).get()).get('code')).toBe(g.code);
    expect((await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '000000' })))?.code).toBe('failed-precondition');
    const done = await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: String(g.code) });
    expect(done.payout).toBe(970);
    expect((await db.doc(`job_secrets/${jobId}`).get()).exists).toBe(false);
  });

  it('generateCode with a tracker: the worker generates and the employer verifies', async () => {
    const jobId = await hiredNoLegacyCode({ hasTracker: true });
    expect((await err(gen('employer', jobId)))?.code).toBe('permission-denied');
    const g = await gen('worker', jobId);
    expect((await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: String(g.code) })))?.code).toBe('permission-denied');
    expect((await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: String(g.code) })).payout).toBe(970);
  });

  it('wrong codes lock the gig after 5 tries (even the right code is refused) until a new code is generated', async () => {
    const jobId = await hiredNoLegacyCode();
    const g = await gen('employer', jobId);
    for (let i = 0; i < 5; i++) {
      expect((await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '000000' })))?.code).toBe('failed-precondition');
    }
    const locked = await err(jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: String(g.code) }));
    expect(locked?.code).toBe('failed-precondition');
    expect(await bal('worker')).toBe(0);
    const fresh = await gen('employer', jobId);
    expect((await db.doc(`job_secrets/${jobId}`).get()).get('failedAttempts')).toBe(0);
    expect((await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: String(fresh.code) })).payout).toBe(970);
  });

  it('generateCode needs a hired, funded gig and strips a legacy public code', async () => {
    const open = await create();
    expect((await err(gen('employer', open.jobId as string)))?.code).toBe('failed-precondition');
    const jobId = await hired(); // legacy: code on the job doc
    const g = await gen('employer', jobId);
    expect(g.code).not.toBe('123456');
    expect((await db.doc(`jobs/${jobId}`).get()).data()).not.toHaveProperty('completionCode');
  });

  it('complete with inspection holdback pays 90% now, then worker releases the holdback after 48h', async () => {
    const jobId = await hired({ hasInspectionHoldback: true });
    const done = await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'complete', jobId, verificationCode: '123456' });
    expect(done.payout).toBe(870);
    expect(done.holdback).toBe(100);
    const early = await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'releaseHoldbacks' });
    expect(early.released).toBe(0);
    clock += 49 * HOUR;
    const rel = await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'releaseHoldbacks' });
    expect(rel.total).toBe(100);
    expect(await bal('worker')).toBe(970);
    expect((await jobAction(deps(), as('worker'), { idempotencyKey: key(), action: 'releaseHoldbacks' })).released).toBe(0);
    expect(await bal('worker')).toBe(970);
  });

  it('cancel an open gig: full refund (price + fees) once; committed gig cannot be cancelled', async () => {
    const r = await create();
    const c = await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'cancel', jobId: r.jobId });
    expect(c.refund).toBe(1100);
    expect(await bal('employer')).toBe(5000);
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'cancel', jobId: r.jobId })))?.code).toBe('failed-precondition');
    expect(await bal('employer')).toBe(5000);
    const committed = await hired();
    await db.doc(`jobs/${committed}`).update({ acknowledgmentStatus: 'acknowledged' });
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'cancel', jobId: committed })))?.code).toBe('failed-precondition');
    expect((await err(jobAction(deps(), as('other'), { idempotencyKey: key(), action: 'cancel', jobId: r.jobId })))?.code).toBe('permission-denied');
  });

  it('reclaim needs 48h of server-visible inactivity; delete only an open gig', async () => {
    const jobId = await hired();
    await db.doc(`jobs/${jobId}`).update({ updatedAt: 0 }); // employer backdating updatedAt must not help
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'reclaim', jobId })))?.code).toBe('failed-precondition');
    clock += 49 * HOUR;
    const rc = await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'reclaim', jobId });
    expect(rc.refund).toBe(1100);
    expect((await db.doc(`jobs/${jobId}`).get()).get('status')).toBe('Abandoned');
    expect((await db.doc('users/worker').get()).get('abandonedJobs')).toBe(1);
    const open = await create();
    const del = await jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'delete', jobId: open.jobId });
    expect(del.refund).toBe(1100);
    expect(await bal('employer')).toBe(5000);
    expect((await db.doc(`jobs/${open.jobId}`).get()).exists).toBe(false);
    expect((await db.doc(`escrow/${open.jobId}`).get()).exists).toBe(false);
    expect((await db.doc(`transactions/refund_job_${open.jobId}`).get()).get('amount')).toBe(1100);
    const busy = await hired();
    expect((await err(jobAction(deps(), as('employer'), { idempotencyKey: key(), action: 'delete', jobId: busy })))?.code).toBe('failed-precondition');
  });
});

describe('rental rating', () => {
  it('averages the counterparty on the server and does not double count', async () => {
    await db.doc('users/host').set({ rating: 4, ratingCount: 1, hostRating: 4, hostRatingCount: 1 });
    await db.doc('rental_history/rh_1').set({ hostId: 'host', renteeId: 'renter', status: 'Completed' });
    const first = await submitRentalRating(deps(), as('renter'), { rentalId: 'rh_1', role: 'host', stars: 2, targetUid: 'host' });
    expect(first.alreadyRated).toBe(false);
    expect(first.hostRating).toBe(3);
    expect(first.hostRatingCount).toBe(2);
    expect(first.rating).toBe(3);
    expect(first.ratingCount).toBe(2);
    expect((await db.doc('users/host').get()).get('hostRating')).toBe(3);
    expect((await db.doc('public_profiles/host').get()).get('ratingCount')).toBe(2);
    expect((await db.doc('rental_history/rh_1').get()).get('hostRatedBy_renter')).toBe(true);
    const again = await submitRentalRating(deps(), as('renter'), { rentalId: 'rh_1', role: 'host', stars: 5 });
    expect(again.alreadyRated).toBe(true);
    expect((await db.doc('users/host').get()).get('hostRatingCount')).toBe(2);
    expect((await err(submitRentalRating(deps(), as('host'), { rentalId: 'rh_1', role: 'host', stars: 5 })))?.code).toBe('permission-denied');
    expect((await err(submitRentalRating(deps(), as('other'), { rentalId: 'rh_1', role: 'renter', stars: 5 })))?.code).toBe('permission-denied');
  });
});

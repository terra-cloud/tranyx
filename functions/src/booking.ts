import { HttpsError } from 'firebase-functions/https';
import type { DocumentReference, DocumentSnapshot, Transaction } from 'firebase-admin/firestore';
import {
  ledger, notify, numOf, parseId, parseKey, readOp, requireAuth, round2, str, tokenIsStaff, userDocIsStaff, Wallet, writeOp,
  type CallerAuth, type MoneyDeps,
} from './money';
import { parsePackage, promoDiscount, propertyFinancials, vehicleAddonFees, vehicleBasePrice, wantsVehicleDelivery } from './pricing';
import { areaKeyFromLocation } from './partner';
import { provinceCodeForCity } from './psgc_areas';

/**
 * Phase 4 rentals + properties (vehicle and real estate share this module, `kind` picks the collections).
 *
 *   {kind}_escrows/{requestId}   server-owned (Admin SDK only): Held -> Released | Refunded
 *   bookingRequest   renter pays total (price recomputed from the listing) -> request doc + escrow, one transaction
 *   bookingAction    reject | cancelRequest | revoke (full refund), cancelActive (refund - flat fee), complete (host payout)
 *   rentalExtension  request | autoApprove | approve | reject (vehicle extension hours at the listing's hourly rate)
 *   listingFee       charge / refund the host listing fee (settings/platform_fees.listingFeeRate, 0 today)
 */

export type Kind = 'vehicle' | 'property';
const C = {
  vehicle: { listing: 'rentals', requests: 'rental_requests', escrows: 'rental_escrows', idField: 'rentalId', label: 'Vehicle', module: 'vehicle_rentals' },
  property: { listing: 'properties', requests: 'property_requests', escrows: 'property_escrows', idField: 'propertyId', label: 'Property', module: 'property_rentals' },
} as const;

export const CANCELLATION_FEE = 2.0;
const VEHICLE_BOOKING_FEE_RATE = 0.03;
const VEHICLE_COMMISSION_RATE = 0.03;
const DAY_MS = 86_400_000;
const OPEN_REQUEST = ['Pending'];
const PRE_SIGN = ['Pending', 'Approved', 'Awaiting Signature'];
const CLOSED = ['Rejected', 'Cancelled', 'Completed', 'Refunded'];

// Philippines is UTC+8 year-round (no DST). Wall-clock math stays in this file so a later client can mirror it.
const MANILA_OFFSET_MS = 8 * 60 * 60 * 1000;
/** Pickups are allowed in [open, cutoff) Asia/Manila. */
export const VEHICLE_PICKUP_OPEN_HOUR = 5;
export const VEHICLE_PICKUP_CUTOFF_HOUR = 22;
/** Grace after return, and the same gap required before the next pickup. A listing may set turnaroundMs. */
export const VEHICLE_TURNAROUND_MS = 60 * 60 * 1000;
export const HOLD_TTL_MS = 24 * 60 * 60 * 1000;
const OVERLAP_MSG = 'These times overlap an existing booking. Choose a different pickup or return.';
const PICKUP_WINDOW_MSG = 'Vehicle pickup must start between 5:00 AM and 10:00 PM (Asia/Manila).';
// Confirmed stays that predate dateBlocks. Pending holds live on the listing; expiry sweep is later.
const OCCUPIED_REQUEST = new Set([
  'approved', 'rented', 'booked', 'active', 'ongoing',
  'awaiting signature', 'on the way', 'on the way to rentee', 'returning',
]);

export interface ManilaWall {
  y: number;
  m: number;
  d: number;
  hour: number;
  minute: number;
  second: number;
  millis: number;
}

export function manilaWall(ms: number): ManilaWall {
  const shifted = new Date(ms + MANILA_OFFSET_MS);
  return {
    y: shifted.getUTCFullYear(),
    m: shifted.getUTCMonth() + 1,
    d: shifted.getUTCDate(),
    hour: shifted.getUTCHours(),
    minute: shifted.getUTCMinutes(),
    second: shifted.getUTCSeconds(),
    millis: shifted.getUTCMilliseconds(),
  };
}

export function manilaWallToMs(y: number, m: number, d: number, hour: number, minute = 0, second = 0, millis = 0): number {
  return Date.UTC(y, m - 1, d, hour - 8, minute, second, millis);
}

function manilaMinutes(ms: number): number {
  const w = manilaWall(ms);
  return w.hour * 60 + w.minute + w.second / 60 + w.millis / 60000;
}

export function vehiclePickupAllowed(startMs: number): boolean {
  const minutes = manilaMinutes(startMs);
  return minutes >= VEHICLE_PICKUP_OPEN_HOUR * 60 && minutes < VEHICLE_PICKUP_CUTOFF_HOUR * 60;
}

/** Earliest pickup after [returnAt]. returnAt + buffer, or the next opening when that lands at/after the cutoff. */
export function earliestPickupAfterReturn(returnAt: number, bufferMs: number): number {
  const candidate = returnAt + Math.max(0, bufferMs);
  if (manilaMinutes(candidate) < VEHICLE_PICKUP_CUTOFF_HOUR * 60) return candidate;
  const w = manilaWall(candidate);
  return manilaWallToMs(w.y, w.m, w.d + 1, VEHICLE_PICKUP_OPEN_HOUR);
}

export function intervalsOverlap(a0: number, a1: number, b0: number, b1: number): boolean {
  return a0 < b1 && b0 < a1;
}

/** Property stay: check-in Manila midnight through the midnight after the checkout day (return day included). */
export function propertyStayInterval(startMs: number, endMs: number): { startAt: number; endAt: number } {
  const startWall = manilaWall(startMs);
  const startAt = manilaWallToMs(startWall.y, startWall.m, startWall.d, 0);
  const endWall = manilaWall(endMs);
  const exactMidnight = endWall.hour === 0 && endWall.minute === 0 && endWall.second === 0 && endWall.millis === 0;
  const checkout = manilaWall(exactMidnight ? endMs - 1 : endMs);
  const endAt = manilaWallToMs(checkout.y, checkout.m, checkout.d, 0) + DAY_MS;
  return { startAt, endAt };
}

function instantOf(v: unknown): number {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (v instanceof Date) return v.getTime();
  if (v && typeof v === 'object' && typeof (v as { toMillis?: unknown }).toMillis === 'function') {
    const n = (v as { toMillis: () => number }).toMillis();
    return Number.isFinite(n) ? n : 0;
  }
  return 0;
}

function turnaroundMs(kind: Kind, listing: Doc): number {
  if (kind !== 'vehicle') return 0;
  const custom = listing.turnaroundMs;
  if (typeof custom === 'number' && Number.isFinite(custom) && custom >= 0) return custom;
  return VEHICLE_TURNAROUND_MS;
}

function stayOf(kind: Kind, startMs: number, endMs: number): { startAt: number; endAt: number } | null {
  if (!(startMs > 0) || !(endMs > startMs)) return null;
  return kind === 'property' ? propertyStayInterval(startMs, endMs) : { startAt: startMs, endAt: endMs };
}

/** Stored block is the real rental. The grace period is applied only while checking. */
function occupiedWindow(kind: Kind, startAt: number, endAt: number, bufferMs: number): { start: number; end: number } {
  if (kind !== 'vehicle' || !(bufferMs > 0)) return { start: startAt, end: endAt };
  return { start: startAt - bufferMs, end: earliestPickupAfterReturn(endAt, bufferMs) };
}

type Doc = Record<string, any>;

/** Drop a finished request's block. A vehicle completion keeps the block and anchors endAt to the actual return so the 1h grace still applies. */
function settleDateBlocks(blocks: unknown, requestId: string, action: BookingActionName, kind: Kind, actualReturn: number): Doc[] | null {
  const list = Array.isArray(blocks) ? blocks as Doc[] : [];
  const hit = list.some((b) => b && String(b.requestId ?? '') === requestId);
  if (!hit) return null;
  if (action === 'complete' && kind === 'vehicle') {
    return list.map((b) => {
      if (!b || String(b.requestId ?? '') !== requestId) return b;
      const end = instantOf(b.endAt);
      if (end > 0 && actualReturn >= end) return b;
      return { ...b, endAt: actualReturn, state: 'booked' };
    });
  }
  return list.filter((b) => !b || String(b.requestId ?? '') !== requestId);
}

function isLiveHold(block: Doc, now: number): boolean {
  if (String(block?.state ?? '').toLowerCase() !== 'hold') return false;
  const exp = instantOf(block.expiresAt);
  return !(exp > 0 && exp <= now);
}

/** Booked and host-blocked ranges stop an approval. Another pending hold does not. */
function blocksApproval(block: Doc): boolean {
  const state = String(block?.state ?? '').toLowerCase();
  return state === 'booked' || state === 'blocked' || state === 'approved';
}

function bookedBlock(block: Doc, stay: { startAt: number; endAt: number }): Doc {
  const next: Doc = { ...block, state: 'booked', startAt: stay.startAt, endAt: stay.endAt };
  delete next.expiresAt;
  return next;
}

function blockSpan(listing: Doc, requestId: string): { startAt: number; endAt: number } | null {
  const blocks = Array.isArray(listing.dateBlocks) ? listing.dateBlocks as Doc[] : [];
  const mine = blocks.find((b) => b && String(b.requestId ?? '') === requestId);
  if (!mine) return null;
  const startAt = instantOf(mine.startAt);
  const endAt = instantOf(mine.endAt);
  return endAt > startAt ? { startAt, endAt } : null;
}

/** True when [startAt, endAt) plus the vehicle grace runs into another live block. Returns are not limited by the pickup window. */
function extendedReturnCollides(listing: Doc, requestId: string, startAt: number, endAt: number, now: number): boolean {
  const blocks = Array.isArray(listing.dateBlocks) ? listing.dateBlocks as Doc[] : [];
  const occ = occupiedWindow('vehicle', startAt, endAt, turnaroundMs('vehicle', listing));
  for (const other of blocks) {
    if (!other || String(other.requestId ?? '') === requestId) continue;
    if (String(other.state ?? '').toLowerCase() === 'hold') {
      const exp = instantOf(other.expiresAt);
      if (exp > 0 && exp <= now) continue;
    }
    const oStart = instantOf(other.startAt);
    const oEnd = instantOf(other.endAt);
    if (oEnd > oStart && intervalsOverlap(occ.start, occ.end, oStart, oEnd)) return true;
  }
  return false;
}

function withBlockEnd(blocks: unknown, requestId: string, newEnd: number): Doc[] | null {
  const list = Array.isArray(blocks) ? blocks as Doc[] : [];
  if (!list.some((b) => b && String(b.requestId ?? '') === requestId)) return null;
  return list.map((b) => (!b || String(b.requestId ?? '') !== requestId ? b : { ...b, endAt: newEnd }));
}

/** Early return trims. A late return extends endAt and reports when the grace now overlaps a following block. */
function applyVehicleReturn(raw: unknown, listing: Doc, requestId: string, actualReturn: number): { blocks: Doc[] | null; scheduleConflict: boolean } {
  const list = Array.isArray(raw) ? raw as Doc[] : [];
  const idx = list.findIndex((b) => b && String(b.requestId ?? '') === requestId);
  if (idx < 0) return { blocks: null, scheduleConflict: false };
  const block = list[idx];
  const end = instantOf(block.endAt);
  const start = instantOf(block.startAt);
  if (!(actualReturn > 0) || actualReturn === end) return { blocks: null, scheduleConflict: false };
  const updated = { ...block, endAt: actualReturn, state: 'booked' };
  const blocks = list.map((b, i) => (i === idx ? updated : b));
  const scheduleConflict = actualReturn > end && start > 0 && extendedReturnCollides(listing, requestId, start, actualReturn, actualReturn);
  return { blocks, scheduleConflict };
}

/** Government ID accepted. Matches the profile KYC card: users.idVerified, level 2, or an approved submission. */
export function kycBadge(user: Doc | undefined, kyc: Doc | undefined): { verified: boolean; status: string; tier: string } {
  const idStatus = String(kyc?.idVerification?.status ?? '').toLowerCase();
  const verified = user?.idVerified === true
    || Number(user?.verificationLevel ?? 0) >= 2
    || idStatus === 'approved' || idStatus === 'accepted' || idStatus === 'verified';
  return { verified, status: verified ? 'VERIFIED' : 'UNVERIFIED', tier: verified ? 'Government ID Verified' : 'None' };
}

async function loadKyc(db: MoneyDeps['db'], uid: string) {
  if (!uid) return kycBadge(undefined, undefined);
  const [userSnap, kycSnap] = await Promise.all([db.doc(`users/${uid}`).get(), db.doc(`kyc_submissions/${uid}`).get()]);
  return kycBadge(userSnap.exists ? userSnap.data() as Doc : undefined, kycSnap.exists ? kycSnap.data() as Doc : undefined);
}

function parseKind(v: unknown): Kind {
  if (v !== 'vehicle' && v !== 'property') throw new HttpsError('invalid-argument', "kind must be 'vehicle' or 'property'.");
  return v;
}

function parseBody(data: unknown): Doc {
  return (data && typeof data === 'object' ? data : {}) as Doc;
}

const refs = (deps: MoneyDeps, kind: Kind, requestId: string, listingId?: string) => {
  const c = C[kind];
  return {
    request: deps.db.doc(`${c.requests}/${requestId}`),
    escrow: deps.db.doc(`${c.escrows}/${requestId}`),
    mirror: listingId && listingId !== requestId ? deps.db.doc(`${c.escrows}/${listingId}`) : null,
  };
};

/** Client keys that are never copied from a client-built request document (the server owns them). */
const SERVER_OWNED = new Set([
  'id', 'status', 'renteeId', 'renterId', 'hostId', 'totalCost', 'bookingFee', 'originalCost', 'discountAmount', 'promoCode',
  'createdAt', 'approvedAt', 'rejectedAt', 'cancelledAt', 'completedAt', 'allowChat', 'baseRentAmount', 'securityDepositAmount',
    'customerPlatformFeeAmount', 'customerPlatformFeeRate', 'hostCommissionRate', 'totalCustomerPaid', 'appliedTier', 'unitRate',
  'totalDays', 'depositType', 'depositValue', 'escrowStatus', 'refundAmount',
  'hostIsVerified', 'hostVerificationStatus', 'hostVerificationTier',
  'renteeIsVerified', 'renteeVerificationStatus', 'renteeVerificationTier',
  'carWashFee', 'deliveryFee',
]);

function clientFields(raw: unknown): Doc {
  const out: Doc = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const [k, v] of Object.entries(raw as Doc)) {
    if (SERVER_OWNED.has(k) || k.includes('/') || k.startsWith('__')) continue;
    if (v === null || ['string', 'number', 'boolean'].includes(typeof v) || Array.isArray(v)) {
      out[k] = typeof v === 'string' ? v.slice(0, 2000) : v;
    }
  }
  return out;
}

// ── bookingRequest ─────────────────────────────────────────────────────────────────────────────
export async function bookingRequest(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = parseBody(data);
  const key = parseKey(d.idempotencyKey);
  const kind = parseKind(d.kind);
  const listingId = parseId(d.listingId, 'listingId');
  const c = C[kind];
  const { db } = deps;
  const now = deps.now();
  const requestId = `req_${key}`;
  const promoCode = str(d.promoCode, 40).toUpperCase();
  const startDate = numOf(d.startDate);
  const endDate = numOf(d.endDate);
  const qty = Math.floor(numOf(d.multiplier, 1));
  if (qty < 1 || qty > 366) throw new HttpsError('invalid-argument', 'Invalid duration.');
  const pkg = kind === 'vehicle' ? parsePackage(d.durationType) : null;
  if (kind === 'vehicle' && !pkg) throw new HttpsError('invalid-argument', 'Invalid duration type.');

  return db.runTransaction(async (tx) => {
    const replay = await readOp(tx, db, uid, key);
    if (replay) return { ...replay, replay: true };

    const listingSnap = await tx.get(db.doc(`${c.listing}/${listingId}`));
    const feeSnap = await tx.get(db.doc('settings/platform_fees'));
    const promoSnap = promoCode ? await tx.get(db.doc(`promos/${promoCode}`)) : null;
    const renterUser = await tx.get(db.doc(`users/${uid}`));
    const renterKyc = await tx.get(db.doc(`kyc_submissions/${uid}`));
    const w = new Wallet(tx, db);
    await w.load(uid);
    if (!listingSnap.exists) throw new HttpsError('not-found', 'Listing not found.');
    const l = listingSnap.data() as Doc;
    const hostId = str(l.hostId, 128);
    if (!hostId) throw new HttpsError('failed-precondition', 'Listing has no host.');
    if (hostId === uid) throw new HttpsError('failed-precondition', 'You cannot book your own listing.');
    const hostUser = await tx.get(db.doc(`users/${hostId}`));
    const hostKyc = await tx.get(db.doc(`kyc_submissions/${hostId}`));
    const renterBadge = kycBadge(renterUser.exists ? renterUser.data() as Doc : undefined, renterKyc.exists ? renterKyc.data() as Doc : undefined);
    const hostBadge = kycBadge(hostUser.exists ? hostUser.data() as Doc : undefined, hostKyc.exists ? hostKyc.data() as Doc : undefined);
    const blocked = ['Inactive', 'Unpublished', 'Archived', 'Deleted', 'Not Accepting Bookings'];
    if (blocked.includes(String(l.status)) || l.isDeleted === true || l.acceptingBookings === false) {
      throw new HttpsError('failed-precondition', 'This listing is not accepting new bookings.');
    }
    const stay = stayOf(kind, startDate, endDate);
    if (!stay) throw new HttpsError('invalid-argument', 'Return must be after pickup.');
    if (kind === 'vehicle' && !vehiclePickupAllowed(stay.startAt)) {
      throw new HttpsError('failed-precondition', PICKUP_WINDOW_MSG);
    }
    const bufferMs = turnaroundMs(kind, l);
    const clashes = (startAt: number, endAt: number) => {
      const occ = occupiedWindow(kind, startAt, endAt, bufferMs);
      return intervalsOverlap(stay.startAt, stay.endAt, occ.start, occ.end);
    };
    const blocks = Array.isArray(l.dateBlocks) ? l.dateBlocks as Doc[] : [];
    for (const block of blocks) {
      if (!block || typeof block !== 'object') continue;
      if (String(block.state ?? '').toLowerCase() === 'hold') {
        const exp = instantOf(block.expiresAt);
        if (exp > 0 && exp <= now) continue;
      }
      const s = instantOf(block.startAt);
      const e = instantOf(block.endAt);
      if (s > 0 && e > s && clashes(s, e)) throw new HttpsError('failed-precondition', OVERLAP_MSG);
    }
    const occSnap = await tx.get(db.collection(c.requests).where(c.idField, '==', listingId));
    for (const doc of occSnap.docs) {
      const q = doc.data() as Doc;
      if (!OCCUPIED_REQUEST.has(String(q.status ?? '').toLowerCase().trim())) continue;
      const iv = stayOf(kind, instantOf(q.startDate), instantOf(q.endDate));
      if (iv && clashes(iv.startAt, iv.endAt)) throw new HttpsError('failed-precondition', OVERLAP_MSG);
    }
    const fees = (feeSnap.exists ? feeSnap.data() : {}) as Doc;

    let base: number;
    let fee: number;
    let deposit = 0;
    let custRate = VEHICLE_BOOKING_FEE_RATE;
    let hostRate = VEHICLE_COMMISSION_RATE;
    let extra: Doc = {};
    let carWashFee = 0;
    let deliveryFee = 0;
    if (kind === 'vehicle') {
      const addons = vehicleAddonFees(l, wantsVehicleDelivery(d));
      if (!addons) throw new HttpsError('failed-precondition', 'This listing has an invalid car wash or delivery fee.');
      carWashFee = addons.carWashFee;
      deliveryFee = addons.deliveryFee;
      base = vehicleBasePrice(l, pkg!, qty, d.hireWithDriver === true);
      if (!(base > 0)) throw new HttpsError('failed-precondition', 'This listing has no valid price.');
      // 3% stays on the rental base (rate + driver). Wash and delivery are not in that base.
      fee = round2(base * VEHICLE_BOOKING_FEE_RATE);
    } else {
      custRate = numOf(fees.propertyCustomerFeeRate, 0.03);
      hostRate = numOf(fees.propertyHostCommissionRate, 0.07);
      let days: number;
      if (endDate > startDate) {
        const diff = Math.round((endDate - startDate) / DAY_MS);
        days = diff > 0 ? diff : 1;
      } else {
        const t = String(d.durationType ?? '').toLowerCase();
        days = qty * (t === 'daily' ? 1 : t === 'weekly' ? 7 : 30);
      }
      const f = propertyFinancials(l, days, custRate, hostRate);
      if (!(f.baseRent > 0)) throw new HttpsError('failed-precondition', 'This listing has no valid price.');
      base = f.baseRent;
      fee = f.customerPlatformFee;
      deposit = f.securityDeposit;
      extra = {
        totalDays: days, baseRentAmount: base, securityDepositAmount: deposit, depositType: f.depositType, depositValue: f.depositValue,
        customerPlatformFeeRate: custRate, hostCommissionRate: hostRate, appliedTier: f.appliedTier, unitRate: f.unitRate,
      };
    }

    let discount = 0;
    if (promoCode) {
      const dsc = promoDiscount(promoSnap?.exists ? (promoSnap.data() as Doc) : undefined, { base, fee, uid, now, module: c.module });
      if (dsc == null) throw new HttpsError('failed-precondition', 'This promo code cannot be used.', { code: 'PROMO_INVALID' });
      discount = dsc;
    }
    const finalFee = round2(Math.max(0, fee - discount));
    const addonTotal = round2(carWashFee + deliveryFee);
    const totalPaid = round2(base + addonTotal + finalFee + deposit);

    w.debit(uid, totalPaid);
    const { request, escrow } = refs(deps, kind, requestId, listingId);
    const existing = await tx.get(escrow);
    if (existing.exists) throw new HttpsError('already-exists', 'This request was already submitted.');

    const copied = clientFields(d.request);
    let areaKey = areaKeyFromLocation(l);
    if (!areaKey) {
      const loc = await tx.get(db.doc(`${c.listing}/${listingId}/private/location`));
      if (loc.exists) areaKey = areaKeyFromLocation({ ...l, ...(loc.data() as Doc) });
    }
    const cityPatch: Doc = {
      dateBlocks: [...blocks, { startAt: stay.startAt, endAt: stay.endAt, state: 'hold', requestId, expiresAt: now + HOLD_TTL_MS }],
    };
    if (areaKey && !str(l.areaKey, 80)) {
      const stamped = provinceCodeForCity(areaKey);
      cityPatch.areaKey = areaKey;
      cityPatch.cityCode = areaKey;
      if (stamped) cityPatch.provinceCode = stamped;
    }
    tx.set(listingSnap.ref, cityPatch, { merge: true });
    const cityCode = str(l.cityCode, 12) || areaKey;
    const provinceCode = str(l.provinceCode, 12) || provinceCodeForCity(cityCode);
    const barangayCode = str(l.barangayCode, 12);
    const requestDoc: Doc = {
      ...copied,
      ...extra,
      durationType: str(d.durationType, 40) || str(copied.durationType, 40) || 'daily',
      multiplier: qty,
      renteeName: str(copied.renteeName, 120) || str(copied.renterName, 120) || 'Renter',
      id: requestId,
      [c.idField]: listingId,
      renteeId: uid,
      hostId,
      renteeIsVerified: renterBadge.verified,
      renteeVerificationStatus: renterBadge.status,
      renteeVerificationTier: renterBadge.tier,
      hostIsVerified: hostBadge.verified,
      hostVerificationStatus: hostBadge.status,
      hostVerificationTier: hostBadge.tier,
      status: 'Pending',
      createdAt: now,
      totalCost: kind === 'vehicle' ? round2(base + addonTotal) : totalPaid,
      bookingFee: finalFee,
      originalCost: base,
      ...(kind === 'vehicle' ? { carWashFee, deliveryFee } : {}),
      ...(kind === 'property' ? { customerPlatformFeeAmount: finalFee, totalCustomerPaid: totalPaid } : {}),
      ...(kind === 'vehicle' ? { brand: l.brand ?? '', model: l.model ?? '', year: l.year ?? '' } : { title: l.title ?? '' }),
      startDate, endDate,
      ...(areaKey ? { areaKey } : {}),
      ...(cityCode ? { cityCode } : {}),
      ...(provinceCode ? { provinceCode } : {}),
      ...(barangayCode ? { barangayCode } : {}),
      ...(promoCode ? { promoCode, discountAmount: discount } : {}),
    };
    const escrowDoc: Doc = {
      requestId, [c.idField]: listingId, renteeId: uid, renterId: uid, hostId, status: 'Held', createdAt: now,
      amount: kind === 'vehicle' ? base : totalPaid,
      baseAmount: base, bookingFee: finalFee, securityDepositAmount: deposit, totalPaid,
      ...(kind === 'vehicle' ? { carWashFee, deliveryFee } : {}),
      customerPlatformFeeAmount: finalFee, customerPlatformFeeRate: custRate, hostCommissionRate: hostRate,
      ...(kind === 'property' ? { baseRentAmount: base } : {}),
    };
    tx.create(request, requestDoc);
    tx.create(escrow, escrowDoc);
    ledger(tx, db, `bk_${kind}_${requestId}_hold`, uid, now, {
      type: 'payment', category: 'rental', amount: totalPaid, previousBalance: w.balance(uid) + totalPaid, newBalance: w.balance(uid),
      title: kind === 'vehicle' ? 'Vehicle Booking Request' : 'Property Booking Request',
      desc: `Requested ${kind === 'vehicle' ? `${l.brand ?? ''} ${l.model ?? ''}`.trim() : `property "${l.title ?? ''}"`}${promoCode ? ` (Promo ${promoCode}: -₱${discount.toFixed(2)})` : ''}`,
      status: 'Successful', refId: requestId,
    });
    notify(tx, db, hostId, now, 'Booking Request Received', 'A renter sent a booking request for your listing.', requestId.slice(-6));
    w.flush();
    const result = { ok: true, requestId, totalPaid, base, bookingFee: finalFee, securityDeposit: deposit, discount, carWashFee, deliveryFee, newBalance: w.balance(uid) };
    writeOp(tx, db, uid, key, 'bookingRequest', result, now);
    return result;
  });
}

/** Live KYC badges for a contract. Reads users + kyc_submissions with the Admin SDK. */
export async function bookingPartyStatus(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = parseBody(data);
  const kind = parseKind(d.kind);
  const listingId = parseId(d.listingId, 'listingId');
  const c = C[kind];
  const listing = await deps.db.doc(`${c.listing}/${listingId}`).get();
  if (!listing.exists) throw new HttpsError('not-found', 'Listing not found.');
  const hostId = str(listing.get('hostId'), 128);
  const host = await loadKyc(deps.db, hostId);
  let rentee: ReturnType<typeof kycBadge> | null = null;
  const requestId = d.requestId ? parseId(d.requestId, 'requestId') : '';
  if (requestId) {
    const req = await deps.db.doc(`${c.requests}/${requestId}`).get();
    const renteeId = str(req.get('renteeId') ?? req.get('renterId'), 128);
    if (req.exists && (uid === hostId || uid === renteeId)) rentee = await loadKyc(deps.db, renteeId);
  }
  return {
    hostId,
    hostVerified: host.verified,
    hostStatus: host.status,
    hostTier: host.tier,
    ...(rentee ? { renteeVerified: rentee.verified, renteeStatus: rentee.status, renteeTier: rentee.tier } : {}),
  };
}

async function closeWithoutEscrow(opts: {
  tx: Transaction; db: MoneyDeps['db']; uid: string; kind: Kind;
  action: 'cancelRequest' | 'reject'; requestId: string; listingId?: string; key: string; now: number;
  staffToken: boolean; callerSnap: DocumentSnapshot; reqSnap: DocumentSnapshot;
}) {
  const { tx, db, uid, kind, action, requestId, listingId, key, now, staffToken, callerSnap, reqSnap } = opts;
  const q = reqSnap.data() as Doc;
  const hostId = str(q.hostId, 128);
  const renteeId = str(q.renteeId ?? q.renterId, 128);
  const isStaff = staffToken || userDocIsStaff(callerSnap.data());
  const status = String(q.status ?? '');
  if (action === 'reject') {
    if (!(uid === hostId || isStaff)) throw new HttpsError('permission-denied', 'Only the host can do this.');
    if (status !== 'Pending') throw new HttpsError('failed-precondition', 'The request is not in a state that allows this.');
  } else {
    if (!(uid === renteeId || isStaff)) throw new HttpsError('permission-denied', 'Only the renter can cancel this request.');
    if (!PRE_SIGN.includes(status)) throw new HttpsError('failed-precondition', 'This request can no longer be cancelled here.');
  }
  const resolvedListing = listingId || str(q[C[kind].idField], 128);
  const listingRef = resolvedListing ? db.doc(`${C[kind].listing}/${resolvedListing}`) : null;
  const listingSnap = listingRef ? await tx.get(listingRef) : null;
  const patch = action === 'reject'
    ? { status: 'Rejected', rejectedAt: now }
    : { status: 'Cancelled', cancelledAt: now };
  if (listingRef && listingSnap?.exists) {
    const nextBlocks = settleDateBlocks(listingSnap.get('dateBlocks'), requestId, action, kind, now);
    if (nextBlocks) tx.set(listingRef, { dateBlocks: nextBlocks }, { merge: true });
  }
  tx.update(reqSnap.ref, patch);
  const result = { ok: true, status: patch.status, refund: 0, payout: 0, commission: 0, rate: 0, deposit: 0 };
  writeOp(tx, db, uid, key, `booking:${action}`, result, now);
  return result;
}

async function approveInTransaction(opts: {
  tx: Transaction; db: MoneyDeps['db']; uid: string; d: Doc; kind: Kind;
  requestId: string; listingId?: string; key: string; now: number;
  reqSnap: DocumentSnapshot; escSnap: DocumentSnapshot;
}) {
  const { tx, db, uid, d, kind, requestId, listingId, key, now, reqSnap, escSnap } = opts;
  if (!reqSnap.exists || !escSnap.exists) throw new HttpsError('failed-precondition', 'No funds are held for this booking.');
  const q = reqSnap.data() as Doc;
  const e = escSnap.data() as Doc;
  const renteeId = str(e.renteeId || q.renteeId, 128);
  if (String(q.status ?? '') !== 'Pending') throw new HttpsError('failed-precondition', 'The request is not pending.');
  if (e.status !== 'Held') throw new HttpsError('failed-precondition', 'This booking cannot be approved right now.');
  const c = C[kind];
  const resolvedListing = listingId || str(q[c.idField] || e[c.idField], 128);
  if (!resolvedListing) throw new HttpsError('failed-precondition', 'Listing not found.');
  const listingRef = db.doc(`${c.listing}/${resolvedListing}`);
  const [listingSnap, pendingSnap] = await Promise.all([
    tx.get(listingRef),
    tx.get(db.collection(c.requests).where(c.idField, '==', resolvedListing)),
  ]);
  if (!listingSnap.exists) throw new HttpsError('not-found', 'Listing not found.');
  const listing = listingSnap.data() as Doc;
  if (uid !== str(listing.hostId, 128)) throw new HttpsError('permission-denied', 'Only the listing owner can approve this request.');
  const blocks = Array.isArray(listing.dateBlocks) ? listing.dateBlocks as Doc[] : [];
  const mine = blocks.find((b) => b && String(b.requestId ?? '') === requestId);
  if (!mine || !isLiveHold(mine, now)) throw new HttpsError('failed-precondition', 'This request no longer holds those times.');
  const stay = stayOf(kind, instantOf(q.startDate) || instantOf(mine.startAt), instantOf(q.endDate) || instantOf(mine.endAt));
  if (!stay) throw new HttpsError('failed-precondition', 'This request has no dates.');
  const buffer = turnaroundMs(kind, listing);
  for (const block of blocks) {
    if (!block || String(block.requestId ?? '') === requestId || !blocksApproval(block)) continue;
    const occ = occupiedWindow(kind, instantOf(block.startAt), instantOf(block.endAt), buffer);
    if (intervalsOverlap(stay.startAt, stay.endAt, occ.start, occ.end)) {
      throw new HttpsError('failed-precondition', OVERLAP_MSG);
    }
  }
  const approvedOcc = occupiedWindow(kind, stay.startAt, stay.endAt, buffer);
  const conflicts = pendingSnap.docs.filter((doc) => {
    if (doc.id === requestId) return false;
    const other = doc.data() as Doc;
    if (String(other.status ?? '') !== 'Pending') return false;
    const iv = stayOf(kind, instantOf(other.startDate), instantOf(other.endDate));
    return !!iv && intervalsOverlap(iv.startAt, iv.endAt, approvedOcc.start, approvedOcc.end);
  });
  const conflictEscrows = await Promise.all(conflicts.map((doc) => tx.get(db.doc(`${c.escrows}/${doc.id}`))));
  const w = new Wallet(tx, db);
  for (const esc of conflictEscrows) {
    if (!esc.exists || esc.get('status') !== 'Held') continue;
    const payer = str(esc.get('renteeId'), 128);
    if (payer) await w.load(payer);
  }
  const rejectedIds = new Set(conflicts.map((doc) => doc.id));
  const nextBlocks = blocks.flatMap((block) => {
    if (!block) return [];
    const id = String(block.requestId ?? '');
    if (rejectedIds.has(id)) return [];
    if (id === requestId) return [bookedBlock(block, stay)];
    return [block];
  });
  for (let i = 0; i < conflicts.length; i++) {
    const doc = conflicts[i];
    const esc = conflictEscrows[i];
    if (esc.exists && esc.get('status') === 'Held') {
      const payer = str(esc.get('renteeId'), 128);
      const totalPaid = round2(numOf(esc.get('totalPaid'), numOf(esc.get('amount')) + numOf(esc.get('bookingFee'))));
      if (payer && totalPaid > 0) {
        w.credit(payer, totalPaid);
        ledger(tx, db, `bk_${kind}_${doc.id}_refund`, payer, now, {
          type: 'refund', category: 'refund', amount: totalPaid, title: 'Booking Request Rejected',
          desc: 'Full refund: another request was approved for these times', originRail: 'internal_balance', refId: doc.id,
        });
      }
      tx.set(esc.ref, { status: 'Refunded', refundAmount: totalPaid, refundClaimedAt: now, refundReason: 'Booking Request Rejected', updatedAt: now }, { merge: true });
      notify(tx, db, payer, now, 'Booking Request Rejected', 'Those times were approved for someone else. Your payment was refunded.', doc.id.slice(-6));
    }
    tx.update(doc.ref, { status: 'Rejected', rejectedAt: now });
  }
  const allowChat = d.allowChat === true;
  const listingPatch: Doc = {
    dateBlocks: nextBlocks,
    status: 'Awaiting Signature',
    startDate: instantOf(q.startDate) || stay.startAt,
    endDate: instantOf(q.endDate) || stay.endAt,
    currentRequestId: requestId,
    renteeId,
    renteeName: str(q.renteeName, 120) || 'Renter',
    renteePhotoUrl: str(q.renteePhotoUrl, 500),
    rentalDurationType: str(q.durationType, 40) || 'daily',
    rentalMultiplier: Math.max(1, Math.floor(numOf(q.multiplier, 1))),
    totalCost: numOf(q.totalCost),
    bookingFee: numOf(q.bookingFee),
    allowChat,
    renteeSignatureName: '',
    signedAt: 0,
  };
  if (kind === 'property') {
    listingPatch.baseRentAmount = numOf(q.baseRentAmount);
    listingPatch.securityDepositAmount = numOf(q.securityDepositAmount);
    listingPatch.licenseNumber = str(q.licenseNumber, 80);
  } else {
    listingPatch.hireWithDriver = q.hireWithDriver === true;
    listingPatch.rentalType = str(q.rentalType, 40) || 'pickup';
    listingPatch.deliveryAddress = str(q.deliveryAddress, 300);
    listingPatch.renteeLicenseNumber = str(q.licenseNumber, 80);
  }
  tx.set(listingRef, listingPatch, { merge: true });
  tx.update(reqSnap.ref, { status: 'Approved', approvedAt: now, allowChat });
  notify(tx, db, renteeId, now, 'Booking Request Approved', 'Your request was approved. Please sign the contract.', requestId.slice(-6));
  w.flush();
  const result = { ok: true, status: 'Approved', rejectedIds: [...rejectedIds] };
  writeOp(tx, db, uid, key, 'booking:approve', result, now);
  return result;
}

// ── bookingAction ──────────────────────────────────────────────────────────────────────────────
export type BookingActionName = 'reject' | 'cancelRequest' | 'revoke' | 'cancelActive' | 'complete' | 'approve';
const ACTIONS: BookingActionName[] = ['reject', 'cancelRequest', 'revoke', 'cancelActive', 'complete', 'approve'];

export async function bookingAction(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = parseBody(data);
  const key = parseKey(d.idempotencyKey);
  const kind = parseKind(d.kind);
  const action = d.action as BookingActionName;
  if (!ACTIONS.includes(action)) throw new HttpsError('invalid-argument', 'Unknown action.');
  const requestId = parseId(d.requestId, 'requestId');
  const listingId = d.listingId ? parseId(d.listingId, 'listingId') : undefined;
  const { db } = deps;
  const now = deps.now();
  const staffToken = tokenIsStaff(auth?.token);

  return db.runTransaction(async (tx) => {
    const replay = await readOp(tx, db, uid, key);
    if (replay) return { ...replay, replay: true };

    const r = refs(deps, kind, requestId, listingId);
    const [escSnap, reqSnap, callerSnap] = await Promise.all([tx.get(r.escrow), tx.get(r.request), tx.get(db.doc(`users/${uid}`))]);
    if (action === 'approve') {
      return approveInTransaction({ tx, db, uid, d, kind, requestId, listingId, key, now, reqSnap, escSnap });
    }
    if (!escSnap.exists) {
      if (reqSnap.exists && (action === 'cancelRequest' || action === 'reject')) {
        return closeWithoutEscrow({ tx, db, uid, kind, action, requestId, listingId, key, now, staffToken, callerSnap, reqSnap });
      }
      throw new HttpsError('failed-precondition', 'No funds are held for this booking.');
    }
    const e = escSnap.data() as Doc;
    const q = (reqSnap.exists ? reqSnap.data() : {}) as Doc;
    const renteeId = str(e.renteeId, 128);
    const hostId = str(e.hostId, 128);
    const isStaff = staffToken || userDocIsStaff(callerSnap.data());
    const isRentee = uid === renteeId;
    const isHost = uid === hostId;
    const reqStatus = String(q.status ?? '');

    if (!renteeId || !hostId) throw new HttpsError('failed-precondition', 'This booking has no parties on record.');
    const w = new Wallet(tx, db);
    await w.load(renteeId);
    if (action === 'complete') await w.load(hostId);

    if (e.status === 'Refunded' || e.status === 'Released') {
      // already settled: idempotent no-op for the same direction, error otherwise
      if ((action === 'complete') === (e.status === 'Released')) return { ok: true, alreadyDone: true, status: e.status };
      throw new HttpsError('failed-precondition', 'This booking is already settled.');
    }
    if (e.status !== 'Held') throw new HttpsError('failed-precondition', 'This booking cannot be settled right now.');

    const totalPaid = round2(numOf(e.totalPaid, numOf(e.amount) + numOf(e.bookingFee)));
    const deposit = round2(numOf(e.securityDepositAmount));
    const patchReq: Doc = {};
    let refund = 0;
    let refundTitle = '';
    let refundDesc = '';
    let payout = 0;
    let commission = 0;
    let rate = 0;

    if (action === 'reject' || action === 'revoke') {
      if (!(isHost || isStaff)) throw new HttpsError('permission-denied', 'Only the host can do this.');
      if (action === 'reject' ? !OPEN_REQUEST.includes(reqStatus) : !['Approved', 'Awaiting Signature'].includes(reqStatus)) {
        throw new HttpsError('failed-precondition', 'The request is not in a state that allows this.');
      }
      refund = totalPaid;
      refundTitle = action === 'reject' ? 'Booking Request Rejected' : 'Booking Approval Revoked';
      refundDesc = `Full refund: host ${action === 'reject' ? 'rejected' : 'revoked approval for'} your ${kind === 'vehicle' ? 'vehicle' : 'property'} request`;
      patchReq.status = action === 'reject' ? 'Rejected' : 'Cancelled';
      patchReq[action === 'reject' ? 'rejectedAt' : 'cancelledAt'] = now;
    } else if (action === 'cancelRequest') {
      if (!(isRentee || isStaff)) throw new HttpsError('permission-denied', 'Only the renter can cancel this request.');
      if (!PRE_SIGN.includes(reqStatus)) throw new HttpsError('failed-precondition', 'This request can no longer be cancelled here.');
      refund = totalPaid;
      refundTitle = 'Booking Request Cancelled';
      refundDesc = 'Refund for cancelled booking request';
      patchReq.status = 'Cancelled';
      patchReq.cancelledAt = now;
    } else if (action === 'cancelActive') {
      if (!(isRentee || isHost || isStaff)) throw new HttpsError('permission-denied', 'Not your booking.');
      if (CLOSED.includes(reqStatus) || OPEN_REQUEST.includes(reqStatus)) throw new HttpsError('failed-precondition', 'This booking is not active.');
      refund = round2(Math.max(0, totalPaid - CANCELLATION_FEE));
      refundTitle = kind === 'vehicle' ? 'Rental Cancellation — Refund' : 'Property Lease Cancellation — Refund';
      refundDesc = `Refund for cancelled booking (total paid: ${totalPaid.toFixed(2)} − ${CANCELLATION_FEE.toFixed(2)} TYXBIT cancellation fee)`;
      patchReq.status = 'Cancelled';
      patchReq.cancelledAt = now;
    } else {
      if (!(isHost || isRentee || isStaff)) throw new HttpsError('permission-denied', 'Not your booking.');
      // An unsigned booking (Pending / Approved / Awaiting Signature) cannot be paid out to the host.
      if (CLOSED.includes(reqStatus) || PRE_SIGN.includes(reqStatus)) throw new HttpsError('failed-precondition', 'This booking cannot be completed.');
      if (kind === 'vehicle') {
        rate = VEHICLE_COMMISSION_RATE;
        // Commission stays on the rental base held in `amount`. Snapshotted wash/delivery pass through in full.
        const passThrough = round2(numOf(e.carWashFee) + numOf(e.deliveryFee));
        commission = round2(numOf(e.amount) * rate);
        payout = round2(numOf(e.amount) - commission + passThrough);
      } else {
        rate = numOf(e.hostCommissionRate, 0.07);
        const baseRent = numOf(e.baseRentAmount, numOf(e.baseAmount));
        commission = round2(baseRent * rate);
        payout = round2(baseRent - commission);
      }
      patchReq.status = 'Completed';
      patchReq.completedAt = now;
    }

    const escPatch: Doc = { updatedAt: now };
    const resolvedListing = listingId || str(q[C[kind].idField] ?? e[C[kind].idField], 128);
    const listingRef = resolvedListing ? db.doc(`${C[kind].listing}/${resolvedListing}`) : null;
    const listingSnap = listingRef ? await tx.get(listingRef) : null;
    if (action === 'complete') {
      w.credit(hostId, payout);
      ledger(tx, db, `bk_${kind}_${requestId}_payout`, hostId, now, {
        type: 'payment', amount: payout, baseAmount: kind === 'vehicle' ? numOf(e.amount) : numOf(e.baseRentAmount), commissionFee: commission,
        commissionRate: rate, commissionLabel: `Platform Commission (${(rate * 100).toFixed(0)}%)`,
        title: kind === 'vehicle' ? 'Rental Earnings Payout' : 'Property Rental Payout', desc: 'Rental payout released from escrow', status: 'Completed', timestamp: now, refId: requestId,
      });
      Object.assign(escPatch, { status: 'Released', releasedAt: now, hostCommissionDeducted: commission, hostPayout: payout });
      if (deposit > 0) {
        w.credit(renteeId, deposit);
        ledger(tx, db, `bk_${kind}_${requestId}_deposit`, renteeId, now, {
          type: 'refund', category: 'refund', amount: deposit, title: 'Security Deposit Refund', desc: '100% refund of security deposit for completed lease', originRail: 'internal_balance', refId: requestId,
        });
        Object.assign(escPatch, { securityDepositRefunded: deposit, securityDepositStatus: 'Refunded' });
      } else {
        escPatch.securityDepositStatus = 'None';
      }
      notify(tx, db, hostId, now, 'Rental Completed', `Payout of ${payout.toFixed(2)} TYXBIT credited to your wallet.`, requestId.slice(-6));
    } else {
      if (refund > 0) {
        w.credit(renteeId, refund);
        ledger(tx, db, `bk_${kind}_${requestId}_refund`, renteeId, now, {
          type: 'refund', category: 'refund', amount: refund, title: refundTitle, desc: refundDesc, originRail: 'internal_balance', refId: requestId,
        });
      }
      Object.assign(escPatch, { status: 'Refunded', refundAmount: refund, refundClaimedAt: now, refundReason: refundTitle });
      notify(tx, db, renteeId, now, refundTitle, `₱${refund.toFixed(2)} was refunded to your wallet.`, requestId.slice(-6));
    }

    let scheduleConflict = false;
    if (listingRef && listingSnap?.exists) {
      let nextBlocks: Doc[] | null = null;
      if (action === 'complete' && kind === 'vehicle') {
        const applied = applyVehicleReturn(listingSnap.get('dateBlocks'), listingSnap.data() as Doc, requestId, now);
        nextBlocks = applied.blocks;
        scheduleConflict = applied.scheduleConflict;
        if (scheduleConflict) {
          console.warn(JSON.stringify({ op: 'lateReturnOverlap', requestId, listingId: resolvedListing, returnAt: now }));
        }
      } else {
        nextBlocks = settleDateBlocks(listingSnap.get('dateBlocks'), requestId, action, kind, now);
      }
      if (nextBlocks) tx.set(listingRef, { dateBlocks: nextBlocks }, { merge: true });
    }
    tx.set(r.escrow, escPatch, { merge: true });
    if (r.mirror) tx.set(r.mirror, escPatch, { merge: true });
    if (reqSnap.exists) tx.update(r.request, patchReq);
    w.flush();
    const result = { ok: true, status: escPatch.status, refund, payout, commission, rate, deposit: action === 'complete' ? deposit : 0, ...(scheduleConflict ? { scheduleConflict: true } : {}) };
    writeOp(tx, db, uid, key, `booking:${action}`, result, now);
    return result;
  });
}

// ── rentalExtension (vehicle) ──────────────────────────────────────────────────────────────────
export type ExtensionAction = 'request' | 'autoApprove' | 'approve' | 'reject';

/** extensionRatePerHour | latePenaltyRatePerHour | extensionPenaltyPerHour, else 1.5x the hourly daily rate, else 200. */
export function extensionRatePerHour(l: Doc): number {
  for (const k of ['extensionRatePerHour', 'latePenaltyRatePerHour', 'extensionPenaltyPerHour']) {
    if (numOf(l[k]) > 0) return numOf(l[k]);
  }
  if (numOf(l.priceDaily) > 0) return (numOf(l.priceDaily) / 24) * 1.5;
  if (numOf(l.priceHourly) > 0) return numOf(l.priceHourly);
  return 200;
}

export async function rentalExtension(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = parseBody(data);
  const key = parseKey(d.idempotencyKey);
  const action = d.action as ExtensionAction;
  if (!['request', 'autoApprove', 'approve', 'reject'].includes(action)) throw new HttpsError('invalid-argument', 'Unknown action.');
  const { db } = deps;
  const now = deps.now();
  const hours = Math.floor(numOf(d.extendHours));
  if ((action === 'request' || action === 'autoApprove') && (hours < 1 || hours > 24 * 30)) throw new HttpsError('invalid-argument', 'Invalid extension length.');

  return db.runTransaction(async (tx) => {
    const replay = await readOp(tx, db, uid, key);
    if (replay) return { ...replay, replay: true };
    const w = new Wallet(tx, db);

    if (action === 'request' || action === 'autoApprove') {
      const requestId = parseId(d.requestId, 'requestId');
      const rentalId = parseId(d.rentalId, 'rentalId');
      const reqRef = db.doc(`rental_requests/${requestId}`);
      const [escSnap, rentalSnap, reqSnap] = await Promise.all([
        tx.get(db.doc(`rental_escrows/${requestId}`)), tx.get(db.doc(`rentals/${rentalId}`)), tx.get(reqRef),
      ]);
      await w.load(uid);
      if (!escSnap.exists || !rentalSnap.exists) throw new HttpsError('failed-precondition', 'No active booking found.');
      const e = escSnap.data() as Doc;
      if (e.status !== 'Held' || e.renteeId !== uid) throw new HttpsError('failed-precondition', 'You have no active booking to extend.');
      const rental = rentalSnap.data() as Doc;
      const span = blockSpan(rental, requestId);
      const currentEnd = span?.endAt || instantOf(reqSnap.get('endDate'));
      const newEnd = currentEnd + hours * 3_600_000;
      if (span && extendedReturnCollides(rental, requestId, span.startAt, newEnd, now)) {
        throw new HttpsError('failed-precondition', 'This extension overlaps another booking.');
      }
      const fee = round2(extensionRatePerHour(rental) * hours);
      w.debit(uid, fee);
      const extId = `ext_${key}`;
      ledger(tx, db, `bk_vehicle_${extId}_hold`, uid, now, {
        type: 'payment', category: 'rental', amount: fee, status: 'Successful',
        title: action === 'autoApprove' ? 'Rental Extension (Auto-Approved)' : 'Rental Extension Request', desc: `Extension of ${hours} hour(s) for vehicle rental`, refId: extId,
      });
      if (action === 'autoApprove') {
        const bump = { amount: round2(numOf(e.amount) + fee), totalPaid: round2(numOf(e.totalPaid, numOf(e.amount) + numOf(e.bookingFee)) + fee), updatedAt: now };
        tx.set(db.doc(`rental_escrows/${requestId}`), bump, { merge: true });
        if (rentalId !== requestId) tx.set(db.doc(`rental_escrows/${rentalId}`), bump, { merge: true });
        const moved = currentEnd > 0 ? withBlockEnd(rental.dateBlocks, requestId, newEnd) : null;
        const listingPatch: Doc = {};
        if (moved) listingPatch.dateBlocks = moved;
        if (currentEnd > 0) listingPatch.endDate = newEnd;
        if (Object.keys(listingPatch).length) tx.set(rentalSnap.ref, listingPatch, { merge: true });
        if (reqSnap.exists && currentEnd > 0) tx.update(reqRef, { endDate: newEnd });
      } else {
        tx.create(db.doc(`rental_extensions/${extId}`), {
          id: extId, rentalId, requestId, renteeId: uid, hostId: e.hostId ?? '', extendHours: hours, fee, status: 'Pending', createdAt: now,
        });
        tx.create(db.doc(`rental_extension_escrows/${extId}`), {
          extensionId: extId, rentalId, requestId, renteeId: uid, renterId: uid, hostId: e.hostId ?? '', amount: fee, status: 'Held', createdAt: now,
        });
      }
      w.flush();
      const result = { ok: true, extensionId: extId, fee, extendHours: hours, newBalance: w.balance(uid) };
      writeOp(tx, db, uid, key, `extension:${action}`, result, now);
      return result;
    }

    // approve / reject: host (or staff) decides a pending extension
    const extensionId = parseId(d.extensionId, 'extensionId');
    const extRef: DocumentReference = db.doc(`rental_extensions/${extensionId}`);
    const [extSnap, extEscSnap, callerSnap] = await Promise.all([
      tx.get(extRef), tx.get(db.doc(`rental_extension_escrows/${extensionId}`)), tx.get(db.doc(`users/${uid}`)),
    ]);
    if (!extSnap.exists || !extEscSnap.exists) throw new HttpsError('not-found', 'Extension request not found.');
    const x = extSnap.data() as Doc;
    const xe = extEscSnap.data() as Doc;
    const isStaff = tokenIsStaff(auth?.token) || userDocIsStaff(callerSnap.data());
    if (!(uid === x.hostId || isStaff)) throw new HttpsError('permission-denied', 'Only the host can do this.');
    if (x.status !== 'Pending' || xe.status !== 'Held') throw new HttpsError('failed-precondition', 'Extension already processed.');
    const fee = round2(numOf(xe.amount));
    const requestId = String(x.requestId ?? '');
    const rentalId = String(x.rentalId ?? '');
    if (action === 'approve') {
      const mainSnap = requestId ? await tx.get(db.doc(`rental_escrows/${requestId}`)) : null;
      const rentalSnap = rentalId ? await tx.get(db.doc(`rentals/${rentalId}`)) : null;
      const reqRef = requestId ? db.doc(`rental_requests/${requestId}`) : null;
      const reqSnap = reqRef ? await tx.get(reqRef) : null;
      if (!mainSnap?.exists || mainSnap.get('status') !== 'Held') throw new HttpsError('failed-precondition', 'The booking is no longer active.');
      const rental = (rentalSnap?.exists ? rentalSnap.data() : {}) as Doc;
      const span = blockSpan(rental, requestId);
      const currentEnd = span?.endAt || instantOf(reqSnap?.get('endDate'));
      const extendHours = Math.floor(numOf(x.extendHours));
      const newEnd = currentEnd + extendHours * 3_600_000;
      if (span && extendedReturnCollides(rental, requestId, span.startAt, newEnd, now)) {
        throw new HttpsError('failed-precondition', 'This extension overlaps another booking.');
      }
      const m = mainSnap.data() as Doc;
      const bump = { amount: round2(numOf(m.amount) + fee), totalPaid: round2(numOf(m.totalPaid, numOf(m.amount) + numOf(m.bookingFee)) + fee), updatedAt: now };
      tx.set(db.doc(`rental_escrows/${requestId}`), bump, { merge: true });
      if (rentalId && rentalId !== requestId) tx.set(db.doc(`rental_escrows/${rentalId}`), bump, { merge: true });
      if (rentalSnap?.exists && currentEnd > 0) {
        const moved = withBlockEnd(rental.dateBlocks, requestId, newEnd);
        const listingPatch: Doc = { endDate: newEnd };
        if (moved) listingPatch.dateBlocks = moved;
        tx.set(rentalSnap.ref, listingPatch, { merge: true });
      }
      if (reqSnap?.exists && reqRef && currentEnd > 0) tx.update(reqRef, { endDate: newEnd });
      tx.update(extRef, { status: 'Approved', approvedAt: now });
      tx.update(extEscSnap.ref, { status: 'Merged', mergedAt: now });
      const result = { ok: true, extensionId, fee, status: 'Approved', extendHours: numOf(x.extendHours) };
      writeOp(tx, db, uid, key, 'extension:approve', result, now);
      return result;
    }
    await w.load(String(xe.renteeId));
    w.credit(String(xe.renteeId), fee);
    ledger(tx, db, `bk_vehicle_${extensionId}_refund`, String(xe.renteeId), now, {
      type: 'refund', category: 'refund', amount: fee, title: 'Rental Extension Refund', desc: 'Extension request rejected by host', originRail: 'internal_balance', refId: extensionId,
    });
    tx.update(extRef, { status: 'Rejected', rejectedAt: now });
    tx.update(extEscSnap.ref, { status: 'Refunded', refundAmount: fee, refundClaimedAt: now });
    w.flush();
    const result = { ok: true, extensionId, fee, status: 'Rejected' };
    writeOp(tx, db, uid, key, 'extension:reject', result, now);
    return result;
  });
}

// ── listing fee ────────────────────────────────────────────────────────────────────────────────
/** charge: host pays settings/platform_fees.listingFeeRate x daily price (0 today = no-op). refund: returns what was recorded here. */
export async function listingFee(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = parseBody(data);
  const key = parseKey(d.idempotencyKey);
  const kind = parseKind(d.kind);
  const listingId = parseId(d.listingId, 'listingId');
  const op = d.op === 'refund' ? 'refund' : d.op === 'charge' ? 'charge' : null;
  if (!op) throw new HttpsError('invalid-argument', "op must be 'charge' or 'refund'.");
  const c = C[kind];
  const { db } = deps;
  const now = deps.now();

  return db.runTransaction(async (tx) => {
    const replay = await readOp(tx, db, uid, key);
    if (replay) return { ...replay, replay: true };
    const feeRef = db.doc(`listing_fees/${kind}_${listingId}`);
    const [lSnap, fSnap, recSnap] = await Promise.all([tx.get(db.doc(`${c.listing}/${listingId}`)), tx.get(db.doc('settings/platform_fees')), tx.get(feeRef)]);
    if (!lSnap.exists) throw new HttpsError('not-found', 'Listing not found.');
    const l = lSnap.data() as Doc;
    const callerSnap = await tx.get(db.doc(`users/${uid}`));
    if (l.hostId !== uid && !(tokenIsStaff(auth?.token) || userDocIsStaff(callerSnap.data()))) throw new HttpsError('permission-denied', 'Not your listing.');
    const w = new Wallet(tx, db);
    let amount = 0;
    if (op === 'charge') {
      if (recSnap.exists) {
        const same = { ok: true, amount: 0, alreadyCharged: true };
        writeOp(tx, db, uid, key, 'listingFee:charge', same, now);
        return same;
      }
      const rate = numOf((fSnap.exists ? fSnap.data() : {})?.listingFeeRate, 0);
      const daily = numOf(l.priceDaily ?? l.dailyRate);
      const monthly = numOf(l.priceMonthly ?? l.monthlyRate);
      const basis = kind === 'property' ? (monthly > 0 ? monthly : daily * 30) : daily;
      amount = round2(rate * basis);
      if (amount > 0) {
        await w.load(uid);
        w.debit(uid, amount);
        ledger(tx, db, `bk_${kind}_${listingId}_listing_fee`, uid, now, {
          type: 'listing_fee', amount, listingFeeRate: rate, title: `${c.label} Listing Fee`, desc: `${(rate * 100).toFixed(1)}% posting fee`, status: 'Completed',
        });
      }
      tx.create(feeRef, { uid, kind, listingId, amount, status: 'paid', createdAt: now });
    } else {
      if (!recSnap.exists || recSnap.get('status') !== 'paid') {
        const none = { ok: true, amount: 0, nothingToRefund: true };
        writeOp(tx, db, uid, key, 'listingFee:refund', none, now);
        return none;
      }
      amount = round2(numOf(recSnap.get('amount')));
      const payer = String(recSnap.get('uid'));
      if (amount > 0) {
        await w.load(payer);
        w.credit(payer, amount);
        ledger(tx, db, `bk_${kind}_${listingId}_listing_refund`, payer, now, {
          type: 'refund', category: 'refund', amount, title: `${c.label} Listing Fee Refund`, desc: 'Listing removed before any confirmed booking', originRail: 'internal_balance',
        });
      }
      tx.update(feeRef, { status: 'refunded', refundedAt: now });
    }
    w.flush();
    const result = { ok: true, amount };
    writeOp(tx, db, uid, key, `listingFee:${op}`, result, now);
    return result;
  });
}

export type { Transaction };

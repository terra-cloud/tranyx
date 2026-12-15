import { FieldPath, type Firestore, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import type { StaffAuth } from './staff_access';
import { numOf, round2, str } from './money';
import { areaKeyFromFields, isCanonicalAreaKey, legacyAreaKeyForCity, provinceCodeForCity, spellSlug } from './psgc_areas';

/**
 * City Partner License (TRAD-15).
 *
 * A partner is not staff. Claims are `{ admin: false, role: 'partner', partnerId }` where partnerId
 * is the Auth uid and the `partners/{uid}` id. role=partner is not in isAdminTokenOrEmail.
 *
 * Super admin here is the existing top claim: `admin: true` and role admin / superadmin / super_admin
 * (or `superadmin: true`). That is the account syncStaffAccess provisions as admin. Staff, agent,
 * and partner tokens cannot create, suspend, deactivate, or approve payouts.
 *
 * 2FA: partner callables and rules require the Identity Platform token field
 * `firebase.sign_in_second_factor` of `totp` or `phone`. This repo cannot enroll the factor.
 * Console enrollment is documented in docs/city_partner.md.
 */

const DAY = 86_400_000;
const MANILA = 8 * 3_600_000;
const AREA_RE = /^[a-z0-9](?:[a-z0-9-]{0,78}[a-z0-9])?$/;
const REVIEW = new Set(['approved', 'verified', 'flagged']);
const ACTIVE_LISTING = new Set(['available', 'booked', 'rented', 'active', 'open', 'in progress']);
const OPEN_JOB = new Set(['open', 'in progress', 'awaiting acknowledgment', 'booked', 'active']);
const DONE_JOB = new Set(['completed', 'successful']);
const DEAD_BOOKING = new Set(['cancelled', 'rejected', 'refunded']);

type Doc = Record<string, any>;
type Area = {
  city: string;
  municipality: string;
  province: string;
  region: string;
  areaKey: string;
  cityCode: string;
  provinceCode: string;
  legacyAreaKey: string;
};
type Token = Record<string, unknown> | undefined;

export function slugArea(value: unknown): string {
  return spellSlug(value);
}

/** City or municipality PSGC code, for example Calbayog City is `0806003000`. */
export function areaFromInput(input: unknown): Area {
  const row = (input && typeof input === 'object' ? input : {}) as Doc;
  const municipality = str(row.municipality, 80);
  const city = str(row.city, 80);
  const province = str(row.province, 80);
  const areaKey = areaKeyFromLocation(row);
  if (!areaKey || !AREA_RE.test(areaKey)) {
    throw new HttpsError('invalid-argument', 'Each area needs a city or municipality in one province. A name used in several provinces needs its province.');
  }
  return {
    city: city || municipality,
    municipality,
    province,
    region: str(row.region, 80),
    areaKey,
    cityCode: areaKey,
    provinceCode: provinceCodeForCity(areaKey),
    legacyAreaKey: legacyAreaKeyForCity(areaKey),
  };
}

/** City code plus the older province-place slug, so both listing styles stay inside the license. */
export function licenseKeys(areas: Area[]): string[] {
  return [...new Set(areas.flatMap((area) => [area.areaKey, area.legacyAreaKey].filter((key) => key)))];
}

export function areaKeyFromRecord(data: Doc | undefined): string {
  return areaKeyFromLocation(data);
}

/** Area key read from one address string. Empty when the city is missing or ambiguous. */
export function citySlugFromAddress(value: unknown): string {
  return areaKeyFromLocation({ address: value });
}

/**
 * City or municipality PSGC code. A stored province-place slug converts when it matches one place.
 * An ambiguous name such as San Jose with no province stays empty. Coordinates alone stay empty.
 */
export function areaKeyFromLocation(data: Doc | undefined): string {
  const key = areaKeyFromFields(data as Record<string, unknown> | undefined);
  return key && AREA_RE.test(key) ? key : '';
}

export function canonicalAreaKey(value: unknown): string {
  const key = areaKeyFromLocation({ areaKey: value, city: value });
  return key || (isCanonicalAreaKey(value) ? spellSlug(value) : '');
}

export function periodOf(ms: number): string {
  const d = new Date(ms + MANILA);
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}

export function previousPeriod(ms: number): string {
  const d = new Date(ms + MANILA);
  const month = d.getUTCMonth();
  const year = month === 0 ? d.getUTCFullYear() - 1 : d.getUTCFullYear();
  const prev = month === 0 ? 12 : month;
  return `${year}-${String(prev).padStart(2, '0')}`;
}

export function addMonths(ms: number, months: number): number {
  const d = new Date(ms + MANILA);
  const utc = Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + months, d.getUTCDate(), d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds());
  return utc - MANILA;
}

export function callerIsSuperAdmin(token: Token): boolean {
  if (!token || token.admin !== true) return false;
  if (token.superadmin === true) return true;
  const role = typeof token.role === 'string' ? token.role.trim().toLowerCase() : '';
  return role === 'admin' || role === 'superadmin' || role === 'super_admin';
}

export function partnerMfaFactor(token: Token): string {
  const firebase = token?.firebase;
  if (!firebase || typeof firebase !== 'object') return '';
  const factor = (firebase as Doc).sign_in_second_factor;
  return factor === 'totp' || factor === 'phone' ? factor : '';
}

export function maskPerson(data: Doc, uid: string) {
  const name = str(data.name || data.displayName, 80);
  const bits = name.split(/\s+/).filter(Boolean);
  const displayName = bits.length >= 2 ? `${bits[0]} ${bits[1].slice(0, 1)}.` : (bits[0] || 'Member');
  const review = data.partnerReview && typeof data.partnerReview === 'object' ? data.partnerReview : null;
  return {
    uid,
    displayName,
    areaKey: areaKeyFromRecord(data),
    city: str(data.city || data.registeredCity || data.municipality, 80),
    accountType: str(data.accountType, 40),
    partnerReview: review,
  };
}

function requireSuper(uid: string | undefined, token: Token) {
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in to manage partners.');
  if (!callerIsSuperAdmin(token)) throw new HttpsError('permission-denied', 'Only a super admin can manage partners.');
  return uid;
}

function targetsOf(input: unknown) {
  const row = (input && typeof input === 'object' ? input : {}) as Doc;
  const activeListings = Math.floor(numOf(row.activeListings, 30));
  const activeProviders = Math.floor(numOf(row.activeProviders, 30));
  const byMonth = Math.floor(numOf(row.byMonth, 6));
  if (activeListings < 0 || activeProviders < 0 || byMonth < 1 || byMonth > 120) {
    throw new HttpsError('invalid-argument', 'Exclusivity targets are out of range.');
  }
  return { activeListings, activeProviders, byMonth };
}

function sharesOf(partnerShareBps: unknown) {
  const partner = partnerShareBps == null ? 3000 : Math.floor(numOf(partnerShareBps, NaN));
  if (!Number.isInteger(partner) || partner < 0 || partner > 10000) {
    throw new HttpsError('invalid-argument', 'partnerShareBps must be an integer from 0 to 10000.');
  }
  return { partnerShareBps: partner, tranyxShareBps: 10000 - partner };
}

function areasOf(input: unknown): Area[] {
  if (!Array.isArray(input) || input.length < 1 || input.length > 10) {
    throw new HttpsError('invalid-argument', 'Assign one to ten areas.');
  }
  const areas = input.map(areaFromInput);
  if (new Set(areas.map((a) => a.areaKey)).size !== areas.length) {
    throw new HttpsError('already-exists', 'That area is already on this partner.', { code: 'DUPLICATE_AREA' });
  }
  return areas;
}

function audit(tx: Transaction, db: Firestore, action: string, partnerId: string, now: number, entry: Doc) {
  tx.set(db.doc(`partner_audit_log/pa_${action}_${partnerId}_${now}`), {
    action, partnerId, createdAt: now, ...entry,
  });
}

async function lockAreas(tx: Transaction, db: Firestore, partnerId: string, areas: Area[], previous: string[]) {
  const next = licenseKeys(areas);
  const keys = [...new Set([...previous, ...next])];
  const snaps = await Promise.all(keys.map((key) => tx.get(db.doc(`area_assignments/${key}`))));
  for (const snap of snaps) {
    const key = snap.ref.id;
    const wanted = next.includes(key);
    if (wanted && snap.exists && snap.get('active') === true && snap.get('partnerId') !== partnerId) {
      throw new HttpsError('already-exists', `Another active partner already covers ${key}.`, { code: 'DUPLICATE_AREA' });
    }
  }
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const area = areas.find((a) => a.areaKey === key || a.legacyAreaKey === key);
    if (area) {
      tx.set(snaps[i].ref, { ...area, partnerId, areaKey: key, active: true });
    } else if (snaps[i].exists && snaps[i].get('partnerId') === partnerId) {
      tx.set(snaps[i].ref, { active: false, partnerId, areaKey: key }, { merge: true });
    }
  }
}

export interface PortalAuth {
  getUserByEmail(email: string): Promise<{ uid: string; emailVerified?: boolean }>;
  createUser(props: { email: string; password: string; emailVerified: boolean }): Promise<{ uid: string; emailVerified?: boolean }>;
  updateUser(uid: string, props: { password?: string; emailVerified?: boolean }): Promise<void>;
  generateEmailVerificationLink(email: string): Promise<string>;
}

/** 8–128 chars with a lower-case letter, an upper-case letter, and a digit. The value is never repeated in the error. */
export function assertPartnerPassword(value: unknown): string {
  const password = typeof value === 'string' ? value : '';
  const strong = password.length >= 8 && password.length <= 128
    && /[a-z]/.test(password) && /[A-Z]/.test(password) && /\d/.test(password);
  if (!strong) {
    throw new HttpsError(
      'invalid-argument',
      'Password must be 8 to 128 characters and include a lowercase letter, an uppercase letter, and a digit.',
    );
  }
  return password;
}

const DEFAULT_PORTAL_ORIGIN = 'https://tranyx-admin-portal.web.app';

/** Only the admin portal's own hosting origins. A caller cannot point the setup link at another site. */
export function allowedPortalOrigin(value: unknown): string {
  const raw = str(value, 200);
  if (!raw) return DEFAULT_PORTAL_ORIGIN;
  try {
    const url = new URL(raw);
    const host = url.hostname;
    const preview = host.startsWith('tranyx-admin-portal--') && host.endsWith('.web.app');
    const ok = url.protocol === 'https:' && (
      host === 'tranyx-admin-portal.web.app' ||
      host === 'tranyx-admin-portal.firebaseapp.com' ||
      preview
    );
    return ok ? `${url.protocol}//${url.host}` : DEFAULT_PORTAL_ORIGIN;
  } catch {
    return DEFAULT_PORTAL_ORIGIN;
  }
}

/** Moves the Firebase oob code onto the portal sign-in page. The link is not a password. */
export function portalPasswordSetupLink(rawLink: string, origin: string): string {
  const code = new URL(rawLink).searchParams.get('oobCode');
  if (!code) throw new HttpsError('internal', 'Password setup link was not issued.');
  return `${origin}/?mode=resetPassword&oobCode=${encodeURIComponent(code)}`;
}

/** Creates the admin-portal Auth user if needed and sets users/{uid}.role to partner. Never writes a password. */
export async function upsertPortalPartner(input: {
  portalAuth: PortalAuth;
  portalDb: Firestore;
  email: string;
  partnerId: string;
  areas: unknown;
  areaKeys: string[];
  status: string;
  now: number;
  password?: string;
}): Promise<{ portalUid: string; created: boolean; emailVerified: boolean }> {
  const email = input.email.trim().toLowerCase();
  let created = false;
  let portalUid = '';
  let emailVerified = false;
  try {
    const existingUser = await input.portalAuth.getUserByEmail(email);
    portalUid = existingUser.uid;
    emailVerified = existingUser.emailVerified === true;
    if (input.password) await input.portalAuth.updateUser(portalUid, { password: input.password });
  } catch (error) {
    const code = (error as { code?: string }).code;
    if (code !== 'auth/user-not-found') throw error;
    if (!input.password) {
      throw new HttpsError('invalid-argument', 'A password is required to create the partner sign-in.');
    }
    const createdUser = await input.portalAuth.createUser({ email, password: input.password, emailVerified: false });
    portalUid = createdUser.uid;
    emailVerified = false;
    created = true;
  }
  const ref = input.portalDb.doc(`users/${portalUid}`);
  const existing = await ref.get();
  await ref.set({
    uid: portalUid,
    email,
    role: 'partner',
    partnerId: input.partnerId,
    areas: input.areas,
    areaKeys: input.areaKeys,
    status: input.status,
    emailVerified,
    name: email.split('@')[0] || 'Partner',
    updatedAt: input.now,
    createdAt: existing.exists ? existing.get('createdAt') ?? input.now : input.now,
  }, { merge: true });
  return { portalUid, created, emailVerified };
}

async function partnerByEmailOrId(db: Firestore, body: Doc) {
  const email = str(body.email, 254).toLowerCase();
  const partnerId = str(body.partnerId, 128);
  const snap = partnerId
    ? await db.doc(`partners/${partnerId}`).get()
    : email.includes('@')
      ? (await db.collection('partners').where('email', '==', email).limit(1).get()).docs[0]
      : undefined;
  if (!snap || !snap.exists) throw new HttpsError('not-found', 'Partner not found.');
  const targetEmail = email.includes('@') ? email : str(snap.get('email'), 254).toLowerCase();
  if (!targetEmail.includes('@')) throw new HttpsError('invalid-argument', 'A partner email is required.');
  return { snap, email: targetEmail };
}

async function setPartnerPassword(input: {
  data: unknown;
  db: Firestore;
  portal?: { auth: PortalAuth; db: Firestore };
}, now: number) {
  if (!input.portal) {
    throw new HttpsError('failed-precondition', 'Admin portal provisioning is not configured.', { code: 'PORTAL_ACCOUNT_UNAVAILABLE' });
  }
  const body = (input.data && typeof input.data === 'object' ? input.data : {}) as Doc;
  const password = assertPartnerPassword(body.password);
  const { snap, email } = await partnerByEmailOrId(input.db, body);
  const portalUser = await input.portal.auth.getUserByEmail(email);
  await input.portal.auth.updateUser(portalUser.uid, { password });
  if (input.portal) {
    await input.db.doc(`partners/${snap.id}`).set({ updatedAt: now }, { merge: true });
  }
  return { ok: true, partnerId: snap.id, email };
}

async function resendPartnerVerification(input: {
  data: unknown;
  db: Firestore;
  portal?: { auth: PortalAuth; db: Firestore };
}) {
  if (!input.portal) {
    throw new HttpsError('failed-precondition', 'Admin portal provisioning is not configured.', { code: 'PORTAL_ACCOUNT_UNAVAILABLE' });
  }
  const body = (input.data && typeof input.data === 'object' ? input.data : {}) as Doc;
  const { snap, email } = await partnerByEmailOrId(input.db, body);
  const portalUser = await input.portal.auth.getUserByEmail(email);
  const verificationLink = await input.portal.auth.generateEmailVerificationLink(email);
  return {
    ok: true,
    partnerId: snap.id,
    email,
    emailVerified: portalUser.emailVerified === true,
    verificationLink,
  };
}

const COORD_KEYS = ['latitude', 'longitude', 'lat', 'lng', 'pickupLat', 'pickupLng'];

/** One limited pass over jobs, rentals, and properties. Writes areaKey from the address or private/location. */
const AREA_LISTINGS = ['jobs', 'rentals', 'properties'] as const;
const AREA_COLLECTIONS = [...AREA_LISTINGS, 'rental_requests', 'property_requests', 'users', 'area_revenue'] as const;

function unmappedReason(source: Doc): string {
  const named = ['municipality', 'city', 'registeredCity', 'address', 'pickupAddress', 'location', 'destinationAddress', 'areaKey']
    .some((key) => String(source[key] ?? '').trim());
  if (!named && COORD_KEYS.some((key) => typeof source[key] === 'number')) return 'coordinates-only';
  if (!named) return 'no-address';
  return 'ambiguous';
}

async function restampPartners(db: Firestore, body: Doc, stamped: Doc[], unmapped: Doc[], next: Doc) {
  const limit = 40;
  let query = db.collection('partners').orderBy(FieldPath.documentId()).limit(limit);
  const cursor = str(body.partnersAfter, 200);
  if (cursor) query = query.startAfter(cursor);
  const snap = await query.get();
  if (snap.size === limit) next.partnersAfter = snap.docs[snap.docs.length - 1].id;
  for (const doc of snap.docs) {
    const data = doc.data();
    const areas = Array.isArray(data.areas) ? data.areas as Doc[] : [];
    const previous = Array.isArray(data.areaKeys) ? (data.areaKeys as unknown[]).map((key) => String(key)) : [];
    const nextAreas = areas.map((area) => {
      const row = area && typeof area === 'object' ? area : {};
      const key = areaKeyFromLocation(row);
      if (!key) {
        unmapped.push({ collection: 'partners', id: doc.id, reason: 'ambiguous' });
        return row;
      }
      return {
        ...row,
        areaKey: key,
        cityCode: key,
        provinceCode: provinceCodeForCity(key),
        legacyAreaKey: legacyAreaKeyForCity(key),
      };
    });
    const nextKeys = [...new Set(nextAreas.flatMap((area) => {
      const code = String(area.areaKey ?? '');
      const legacy = legacyAreaKeyForCity(code);
      return [code, legacy].filter((key) => key);
    }))];
    if (nextKeys.join('|') === previous.join('|')) continue;
    const written = await db.runTransaction(async (tx) => {
      const keys = [...new Set([...previous, ...nextKeys])];
      const snaps = await Promise.all(keys.map((key) => tx.get(db.doc(`area_assignments/${key}`))));
      for (let i = 0; i < keys.length; i++) {
        const wanted = nextKeys.includes(keys[i]);
        if (wanted && snaps[i].exists && snaps[i].get('active') === true && snaps[i].get('partnerId') !== doc.id) return false;
      }
      tx.set(doc.ref, { areas: nextAreas, areaKeys: nextKeys, updatedAt: Date.now() }, { merge: true });
      for (let i = 0; i < keys.length; i++) {
        const key = keys[i];
        const wanted = nextKeys.includes(key);
        if (wanted) {
          const area = nextAreas.find((row) => row.areaKey === key) ?? {};
          tx.set(db.doc(`area_assignments/${key}`), { ...area, partnerId: doc.id, areaKey: key, active: true }, { merge: true });
        } else if (snaps[i].exists && snaps[i].get('partnerId') === doc.id) {
          tx.set(snaps[i].ref, { active: false, partnerId: doc.id, areaKey: key }, { merge: true });
        }
      }
      return true;
    });
    if (written) stamped.push({ collection: 'partners', id: doc.id, areaKey: nextKeys.join(',') });
    else unmapped.push({ collection: 'partners', id: doc.id, reason: 'area-taken' });
  }
  return snap.size;
}

async function backfillListingAreas(db: Firestore, body: Doc) {
  const limit = 40;
  const stamped: Doc[] = [];
  const unmapped: Doc[] = [];
  const next: Doc = {};
  let scanned = 0;
  for (const name of AREA_COLLECTIONS) {
    let query = db.collection(name).orderBy(FieldPath.documentId()).limit(limit);
    const cursor = str(body[`${name}After`], 200);
    if (cursor) query = query.startAfter(cursor);
    const snap = await query.get();
    scanned += snap.size;
    if (snap.size === limit) next[`${name}After`] = snap.docs[snap.docs.length - 1].id;
    for (const doc of snap.docs) {
      const data = doc.data();
      const current = str(data.areaKey, 120);
      let source: Doc = data;
      let areaKey = areaKeyFromLocation(source);
      if (!isCanonicalAreaKey(areaKey) && (AREA_LISTINGS as readonly string[]).includes(name)) {
        const loc = await db.doc(`${name}/${doc.id}/private/location`).get();
        if (loc.exists) {
          source = { ...data, ...(loc.data() as Doc) };
          if (current) source.areaKey = current;
          areaKey = areaKeyFromLocation(source);
        }
      }
      if (!areaKey) {
        unmapped.push({ collection: name, id: doc.id, reason: unmappedReason(source) });
        continue;
      }
      const patch: Doc = { areaKey, cityCode: areaKey, updatedAt: Date.now() };
      const provinceCode = provinceCodeForCity(areaKey);
      if (provinceCode) patch.provinceCode = provinceCode;
      if (areaKey === current && str(data.cityCode, 12) === areaKey && (!provinceCode || str(data.provinceCode, 12) === provinceCode)) continue;
      await doc.ref.set(patch, { merge: true });
      stamped.push({ collection: name, id: doc.id, areaKey });
    }
  }
  scanned += await restampPartners(db, body, stamped, unmapped, next);
  return {
    scanned,
    stampedCount: stamped.length,
    unmappedCount: unmapped.length,
    stamped: stamped.slice(0, 40),
    unmapped: unmapped.slice(0, 40),
    next,
  };
}

export async function partnerAdmin(input: {
  callerUid: string | undefined;
  callerToken: Token;
  data: unknown;
  auth: StaffAuth;
  db: Firestore;
  now?: number;
  portal?: { auth: PortalAuth; db: Firestore };
}): Promise<Doc> {
  const actor = requireSuper(input.callerUid, input.callerToken);
  const body = (input.data && typeof input.data === 'object' ? input.data : {}) as Doc;
  const action = str(body.action, 40);
  const now = input.now ?? Date.now();
  const db = input.db;

  if (action === 'overview') return partnerOverview(db, now);
  if (action === 'accounts') return partnerAccounts(db, input.portal?.auth);
  if (action === 'setPartnerPassword') return setPartnerPassword(input, now);
  if (action === 'resendVerification') return resendPartnerVerification(input);
  if (action === 'backfillAreas') return backfillListingAreas(db, body);
  if (action === 'setRevenueConfig') {
    if (typeof body.includeSubscriptions !== 'boolean') {
      throw new HttpsError('invalid-argument', 'includeSubscriptions must be true or false.');
    }
    await db.runTransaction(async (tx) => {
      audit(tx, db, 'setRevenueConfig', 'platform', now, { actorUid: actor, includeSubscriptions: body.includeSubscriptions });
      tx.set(db.doc('partner_config/revenue'), { includeSubscriptions: body.includeSubscriptions, updatedAt: now, updatedBy: actor }, { merge: true });
    });
    return { ok: true, includeSubscriptions: body.includeSubscriptions };
  }
  if (action === 'approvePayout' || action === 'markPayoutPaid') return settlePayout(db, actor, action, str(body.payoutId, 160), now);

  const email = str(body.email, 254).toLowerCase();
  if (action === 'create') {
    if (!email.includes('@')) throw new HttpsError('invalid-argument', 'A partner email is required.');
    const callerEmail = str(input.callerToken?.email, 254).toLowerCase();
    if (callerEmail && callerEmail === email) {
      throw new HttpsError('permission-denied', 'You cannot make your own account a partner.', { code: 'SELF_ROLE' });
    }
    const areas = areasOf(body.areas);
    const termMonths = Math.floor(numOf(body.termMonths, 36));
    if (termMonths < 1 || termMonths > 120) throw new HttpsError('invalid-argument', 'termMonths must be from 1 to 120.');
    const licenseStart = Math.floor(numOf(body.licenseStart, now));
    const shares = sharesOf(body.partnerShareBps);
    const targets = targetsOf(body.targets);
    const licenseFeePaid = round2(numOf(body.licenseFeePaid, 0));
    if (licenseFeePaid < 0) throw new HttpsError('invalid-argument', 'licenseFeePaid cannot be negative.');
    const password = input.portal ? assertPartnerPassword(body.password) : '';
    let created = false;
    let user;
    try {
      user = await input.auth.getUserByEmail(email);
      if (password && input.auth.updateUser) await input.auth.updateUser(user.uid, { password });
    } catch (error) {
      const code = (error as { code?: string }).code;
      if (code !== 'auth/user-not-found') throw error;
      user = await input.auth.createUser(password ? { email, password } : { email });
      created = true;
    }
    const partnerId = user.uid;
    const renewalDate = addMonths(licenseStart, termMonths);
    await db.runTransaction(async (tx) => {
      const existing = await tx.get(db.doc(`partners/${partnerId}`));
      const previous = existing.exists && Array.isArray(existing.get('areaKeys')) ? existing.get('areaKeys') as string[] : [];
      await lockAreas(tx, db, partnerId, areas, previous);
      const profile = {
        uid: partnerId, email, areas, areaKeys: licenseKeys(areas),
        licenseStart, termMonths, renewalDate, licenseFeePaid, status: 'active',
        ...shares, targets, createdAt: existing.exists ? existing.get('createdAt') ?? now : now, updatedAt: now,
      };
      tx.set(db.doc(`partners/${partnerId}`), profile);
      audit(tx, db, 'create', partnerId, now, { actorUid: actor, email, areaKeys: profile.areaKeys, created });
    });
    await input.auth.setCustomUserClaims(partnerId, { admin: false, role: 'partner', partnerId });
    const portal = input.portal
      ? await upsertPortalPartner({
        portalAuth: input.portal.auth,
        portalDb: input.portal.db,
        email,
        partnerId,
        areas,
        areaKeys: licenseKeys(areas),
        status: 'active',
        now,
        password,
      })
      : {};
    return { ok: true, partnerId, email, created, status: 'active', renewalDate, emailVerified: false, ...portal };
  }

  const partnerId = str(body.partnerId, 128);
  if (!partnerId) throw new HttpsError('invalid-argument', 'partnerId is required.');
  if (action === 'suspend' || action === 'deactivate' || action === 'reinstate') {
    const status = action === 'suspend' ? 'suspended' : action === 'reinstate' ? 'active' : 'expired';
    await db.runTransaction(async (tx) => {
      const snap = await tx.get(db.doc(`partners/${partnerId}`));
      if (!snap.exists) throw new HttpsError('not-found', 'Partner not found.');
      const previous = Array.isArray(snap.get('areaKeys')) ? snap.get('areaKeys') as string[] : [];
      if (action === 'reinstate') {
        if (numOf(snap.get('renewalDate')) <= now) {
          throw new HttpsError('failed-precondition', 'Extend the license before reinstating this partner.', { code: 'LICENSE_EXPIRED' });
        }
        const areas = (Array.isArray(snap.get('areas')) ? snap.get('areas') : []) as Area[];
        await lockAreas(tx, db, partnerId, areas, []);
      } else {
        await lockAreas(tx, db, partnerId, [], previous);
      }
      tx.set(snap.ref, { status, updatedAt: now }, { merge: true });
      audit(tx, db, action, partnerId, now, { actorUid: actor, status });
    });
    return { ok: true, partnerId, status };
  }
  if (action === 'update') {
    await db.runTransaction(async (tx) => {
      const snap = await tx.get(db.doc(`partners/${partnerId}`));
      if (!snap.exists) throw new HttpsError('not-found', 'Partner not found.');
      const previous = Array.isArray(snap.get('areaKeys')) ? snap.get('areaKeys') as string[] : [];
      const patch: Doc = { updatedAt: now };
      if (body.areas != null) {
        const areas = areasOf(body.areas);
        if (snap.get('status') === 'active') await lockAreas(tx, db, partnerId, areas, previous);
        else await lockAreas(tx, db, partnerId, [], previous);
        patch.areas = areas;
        patch.areaKeys = licenseKeys(areas);
      }
      if (body.partnerShareBps != null) Object.assign(patch, sharesOf(body.partnerShareBps));
      if (body.targets != null) patch.targets = targetsOf(body.targets);
      if (body.licenseFeePaid != null) {
        const fee = round2(numOf(body.licenseFeePaid, NaN));
        if (fee < 0) throw new HttpsError('invalid-argument', 'licenseFeePaid cannot be negative.');
        patch.licenseFeePaid = fee;
      }
      if (body.termMonths != null || body.licenseStart != null) {
        const termMonths = Math.floor(numOf(body.termMonths, snap.get('termMonths')));
        const licenseStart = Math.floor(numOf(body.licenseStart, snap.get('licenseStart')));
        if (termMonths < 1 || termMonths > 120) throw new HttpsError('invalid-argument', 'termMonths must be from 1 to 120.');
        patch.termMonths = termMonths;
        patch.licenseStart = licenseStart;
        patch.renewalDate = addMonths(licenseStart, termMonths);
      }
      tx.set(snap.ref, patch, { merge: true });
      audit(tx, db, 'update', partnerId, now, { actorUid: actor, fields: Object.keys(patch) });
    });
    return { ok: true, partnerId };
  }
  throw new HttpsError('invalid-argument', 'Unknown partner action.');
}

async function settlePayout(db: Firestore, actor: string, action: 'approvePayout' | 'markPayoutPaid', payoutId: string, now: number) {
  if (!payoutId) throw new HttpsError('invalid-argument', 'payoutId is required.');
  const next = action === 'approvePayout' ? 'approved' : 'paid';
  const from = action === 'approvePayout' ? 'pending' : 'approved';
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(db.doc(`partner_payouts/${payoutId}`));
    if (!snap.exists) throw new HttpsError('not-found', 'Payout not found.');
    if (snap.get('status') !== from) {
      throw new HttpsError('failed-precondition', `Only a ${from} payout can move to ${next}.`, { code: 'PAYOUT_STATUS' });
    }
    const patch = action === 'approvePayout'
      ? { status: 'approved', approvedBy: actor, approvedAt: now, updatedAt: now }
      : { status: 'paid', paidBy: actor, paidAt: now, updatedAt: now };
    tx.set(snap.ref, patch, { merge: true });
    audit(tx, db, action, str(snap.get('partnerId'), 128), now, { actorUid: actor, payoutId, amount: snap.get('amount'), status: next });
  });
  return { ok: true, payoutId, status: next };
}

function partnerMfaState(token: Token) {
  const enrolled = partnerMfaFactor(token) !== '';
  const enforced = process.env.ENFORCE_PARTNER_MFA === 'true';
  if (enforced && !enrolled) {
    throw new HttpsError('failed-precondition', 'Partner sign-in requires a second factor.', { code: 'MFA_REQUIRED' });
  }
  return { mfaEnrolled: enrolled, mfaEnforced: enforced };
}

function requireVerifiedEmail(token: Token) {
  if (token?.email_verified !== true) {
    throw new HttpsError('failed-precondition', 'Verify your email before using the partner desk.', { code: 'EMAIL_NOT_VERIFIED' });
  }
}

async function requirePartner(db: Firestore, uid: string | undefined, token: Token, now: number, allowUnverified = false) {
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in to open the partner desk.');
  if (callerIsSuperAdmin(token)) return { uid, partnerId: '', super: true as const, profile: null as Doc | null, mfaEnrolled: true, mfaEnforced: false };
  if (token?.role !== 'partner') throw new HttpsError('permission-denied', 'Partner access required.');
  if (!allowUnverified) requireVerifiedEmail(token);
  const mfa = partnerMfaState(token);
  const partnerId = str(token?.partnerId, 128);
  if (!partnerId || partnerId !== uid) throw new HttpsError('permission-denied', 'This partner token does not match the signed-in account.');
  const snap = await db.doc(`partners/${partnerId}`).get();
  if (!snap.exists) throw new HttpsError('failed-precondition', 'Partner profile not found.');
  const profile = snap.data() as Doc;
  if (profile.status !== 'active' || numOf(profile.renewalDate) <= now) {
    throw new HttpsError('failed-precondition', 'This partner license is not active.', { code: 'LICENSE_INACTIVE' });
  }
  return { uid, partnerId, super: false as const, profile, ...mfa };
}

function directoryKeys(areaKey: string): string[] {
  const code = canonicalAreaKey(areaKey);
  const legacy = legacyAreaKeyForCity(code);
  return [...new Set([code, legacy].filter((key) => key))];
}

function expandedAreaKeys(keys: string[]): string[] {
  return [...new Set(keys.flatMap((key) => directoryKeys(key)))];
}

async function docsInAreas(db: Firestore, collection: string, keys: string[], limit = 200) {
  if (!keys.length) return [];
  const groups = await Promise.all(keys.map((key) => db.collection(collection).where('areaKey', '==', key).limit(limit).get()));
  const seen = new Set<string>();
  const docs = [];
  for (const group of groups) {
    for (const doc of group.docs) {
      if (seen.has(doc.ref.path)) continue;
      seen.add(doc.ref.path);
      docs.push(doc);
    }
  }
  return docs;
}

function covers(profile: Doc | null, areaKey: string, superAdmin: boolean) {
  if (superAdmin) return true;
  const keys = Array.isArray(profile?.areaKeys) ? profile?.areaKeys as string[] : [];
  const want = canonicalAreaKey(areaKey);
  return keys.some((key) => key === areaKey || (!!want && canonicalAreaKey(key) === want));
}

const partnerMoneyActions = new Set(['dashboard', 'statement', 'statementCsv', 'overview']);

export async function partnerDesk(input: {
  callerUid: string | undefined;
  callerToken: Token;
  data: unknown;
  db: Firestore;
  now?: number;
  auth?: StaffAuth;
  portal?: { auth: PortalAuth; db: Firestore };
}): Promise<Doc> {
  const now = input.now ?? Date.now();
  const body = (input.data && typeof input.data === 'object' ? input.data : {}) as Doc;
  const action = str(body.action, 40);
  const gate = await requirePartner(input.db, input.callerUid, input.callerToken, now, action === 'syncEmailVerified');
  const db = input.db;
  if (action === 'syncEmailVerified') return syncPartnerEmailVerified(input, gate.uid);
  const partnerId = gate.super ? str(body.partnerId, 128) : gate.partnerId;
  if (!gate.super && partnerMoneyActions.has(action)) {
    throw new HttpsError('permission-denied', 'Partners read their share from the revenue action.');
  }
  if (action === 'overview') {
    if (!gate.super) throw new HttpsError('permission-denied', 'Only a super admin can overview partners.');
    return partnerOverview(db, now);
  }
  if (!partnerId) throw new HttpsError('invalid-argument', 'partnerId is required.');
  const profileSnap = gate.profile ? null : await db.doc(`partners/${partnerId}`).get();
  const profile = gate.profile ?? (profileSnap?.data() as Doc | undefined);
  if (!profile) throw new HttpsError('not-found', 'Partner not found.');
  if (action === 'profile') {
    return {
      partnerId,
      email: str(profile.email, 254),
      areas: profile.areas ?? [],
      areaKeys: profile.areaKeys ?? [],
      status: profile.status,
      licenseStart: numOf(profile.licenseStart),
      termMonths: numOf(profile.termMonths, 36),
      renewalDate: numOf(profile.renewalDate),
      licenseFeePaid: numOf(profile.licenseFeePaid),
      mfaEnrolled: gate.mfaEnrolled,
      mfaEnforced: gate.mfaEnforced,
    };
  }
  if (action === 'dashboard') return partnerDashboard(db, partnerId, profile, now);
  if (action === 'statement' || action === 'statementCsv') {
    const period = str(body.period, 7) || periodOf(now);
    if (!/^\d{4}-\d{2}$/.test(period)) throw new HttpsError('invalid-argument', 'period must be YYYY-MM.');
    const statement = await buildStatement(db, partnerId, profile, period, now);
    if (action === 'statement') return statement;
    return { ...statement, csv: statementCsv(statement) };
  }
  if (action === 'revenue') return partnerRevenue(db, partnerId, profile, gate.super);
  if (action === 'directory') return partnerDirectory(db, profile, gate.super, str(body.areaKey, 80), str(body.kind, 20));
  if (action === 'review') return partnerReview(db, gate, profile, body, now);
  throw new HttpsError('invalid-argument', 'Unknown partner desk action.');
}

function maskListing(data: Doc, id: string, kind: string, areaKey: string) {
  return {
    id, kind, areaKey, barangayCode: str(data.barangayCode, 12), status: str(data.status, 40),
    title: str(data.title || `${data.brand ?? ''} ${data.model ?? ''}`.trim(), 120),
    hostId: str(data.hostId || data.creatorId, 128),
    partnerReview: data.partnerReview ?? null,
  };
}

function maskBooking(data: Doc, id: string, kind: string, areaKey: string) {
  return {
    id, kind, areaKey, barangayCode: str(data.barangayCode, 12),
    status: str(data.status, 40), partnerReview: data.partnerReview ?? null,
  };
}

async function maskedPeople(db: Firestore, ids: string[]) {
  const unique = [...new Set(ids.map((id) => id.trim()).filter(Boolean))].slice(0, 200);
  const docs = await Promise.all(unique.map((id) => db.doc(`users/${id}`).get()));
  return docs.filter((doc) => doc.exists).map((doc) => maskPerson(doc.data() as Doc, doc.id));
}

async function syncPartnerEmailVerified(input: {
  callerToken: Token;
  auth?: StaffAuth;
  portal?: { auth: PortalAuth; db: Firestore };
}, uid: string) {
  if (!input.auth?.updateUser) {
    throw new HttpsError('failed-precondition', 'Workspace verification sync is not configured.', { code: 'EMAIL_NOT_VERIFIED' });
  }
  if (!input.portal) {
    throw new HttpsError('failed-precondition', 'Admin portal provisioning is not configured.', { code: 'PORTAL_ACCOUNT_UNAVAILABLE' });
  }
  const email = str(input.callerToken?.email, 254).toLowerCase();
  if (!email.includes('@')) throw new HttpsError('invalid-argument', 'A partner email is required.');
  const portalUser = await input.portal.auth.getUserByEmail(email);
  if (portalUser.emailVerified !== true) {
    throw new HttpsError('failed-precondition', 'Verify your email before using the partner desk.', { code: 'EMAIL_NOT_VERIFIED' });
  }
  if (input.auth.updateUser) await input.auth.updateUser(uid, { emailVerified: true });
  return { ok: true, emailVerified: true };
}

async function partnerRevenue(db: Firestore, partnerId: string, profile: Doc, superAdmin: boolean) {
  const keys = new Set<string>((Array.isArray(profile.areaKeys) ? profile.areaKeys : []) as string[]);
  const snap = await db.collection('area_revenue').where('partnerId', '==', partnerId).limit(1000).get();
  let partnerShare = 0;
  const lines = [];
  for (const doc of snap.docs) {
    const data = doc.data();
    const areaKey = str(data.areaKey, 80);
    if (!superAdmin && !keys.has(areaKey)) continue;
    const share = round2(numOf(data.partnerShare));
    partnerShare = round2(partnerShare + share);
    if (superAdmin) {
      lines.push({
        entryId: doc.id,
        period: data.period ?? '',
        areaKey,
        source: str(data.source, 40),
        sourceId: str(data.sourceId, 128),
        status: str(data.status, 20),
        gross: numOf(data.gross),
        platformRevenue: numOf(data.platformRevenue),
        partnerShare: share,
        tranyxShare: numOf(data.tranyxShare),
      });
    } else {
      lines.push({
        entryId: doc.id,
        period: data.period ?? '',
        areaKey,
        source: str(data.source, 40),
        status: str(data.status, 20),
        partnerShare: share,
      });
    }
  }
  return { partnerId, partnerShare, lines };
}

async function partnerAccounts(db: Firestore, portalAuth?: PortalAuth) {
  const snap = await db.collection('partners').limit(200).get();
  const partners = await Promise.all(snap.docs.map(async (doc) => {
    const data = doc.data();
    const email = str(data.email, 254);
    let emailVerified = false;
    if (portalAuth && email.includes('@')) {
      try {
        emailVerified = (await portalAuth.getUserByEmail(email)).emailVerified === true;
      } catch {
        emailVerified = false;
      }
    }
    return {
      partnerId: doc.id,
      email,
      areas: data.areas ?? [],
      areaKeys: data.areaKeys ?? [],
      licenseStart: numOf(data.licenseStart),
      termMonths: numOf(data.termMonths, 36),
      renewalDate: numOf(data.renewalDate),
      licenseFeePaid: numOf(data.licenseFeePaid),
      status: str(data.status, 20),
      emailVerified,
    };
  }));
  return { partners };
}

async function partnerDirectory(db: Firestore, profile: Doc, superAdmin: boolean, areaKey: string, kind: string) {
  const key = canonicalAreaKey(areaKey);
  const keys = directoryKeys(areaKey);
  if (!covers(profile, key, superAdmin)) throw new HttpsError('permission-denied', 'That area is outside this license.', { code: 'OUTSIDE_AREA' });
  if (kind === 'users') {
    const docs = await docsInAreas(db, 'users', keys);
    return { areaKey: key, kind, records: docs.map((d) => maskPerson(d.data(), d.id)) };
  }
  if (kind === 'hosts') {
    const [rentals, properties, local] = await Promise.all([
      docsInAreas(db, 'rentals', keys),
      docsInAreas(db, 'properties', keys),
      docsInAreas(db, 'users', keys),
    ]);
    const ids = [...rentals, ...properties].map((doc) => str(doc.get('hostId'), 128));
    for (const doc of local) {
      const type = String(doc.get('accountType') ?? '').toLowerCase();
      if (type === 'host' || type === 'hybrid') ids.push(doc.id);
    }
    return { areaKey: key, kind, records: await maskedPeople(db, ids) };
  }
  if (kind === 'renters') {
    const [vehicle, property] = await Promise.all([
      docsInAreas(db, 'rental_requests', keys),
      docsInAreas(db, 'property_requests', keys),
    ]);
    const ids = [...vehicle, ...property].flatMap((doc) => [
      str(doc.get('renteeId'), 128), str(doc.get('renterId'), 128), str(doc.get('userId'), 128),
    ]);
    return { areaKey: key, kind, records: await maskedPeople(db, ids) };
  }
  if (kind === 'providers') {
    const jobs = await docsInAreas(db, 'jobs', keys);
    const ids = jobs
      .filter((doc) => String(doc.get('categoryGroup') ?? '').toLowerCase() === 'services')
      .flatMap((doc) => [str(doc.get('creatorId'), 128), str(doc.get('acceptedApplicantId'), 128)]);
    return { areaKey: key, kind, records: await maskedPeople(db, ids) };
  }
  if (kind === 'bookings') {
    const [vehicle, property] = await Promise.all([
      docsInAreas(db, 'rental_requests', keys),
      docsInAreas(db, 'property_requests', keys),
    ]);
    return {
      areaKey: key, kind,
      records: [
        ...vehicle.map((doc) => maskBooking(doc.data(), doc.id, 'rental', key)),
        ...property.map((doc) => maskBooking(doc.data(), doc.id, 'property', key)),
      ],
    };
  }
  if (kind === 'tickets') {
    const groups = await Promise.all(
      ['supportTickets', 'support_tickets', 'tickets'].map((name) => docsInAreas(db, name, keys)),
    );
    return {
      areaKey: key, kind,
      records: groups.flatMap((docs) => docs.map((doc) => ({
        id: doc.id,
        kind: 'ticket',
        areaKey: key,
        status: str(doc.get('status'), 40),
        subject: str(doc.get('subject') || doc.get('title'), 120),
      }))),
    };
  }
  const listingKind = kind === 'jobs' || kind === 'gigs' || kind === 'services'
    ? 'jobs'
    : kind === 'properties' ? 'properties' : kind === 'rentals' ? 'rentals' : '';
  if (!listingKind) {
    throw new HttpsError('invalid-argument', 'kind must be hosts, renters, rentals, properties, providers, gigs, bookings, or tickets.');
  }
  const listed = await docsInAreas(db, listingKind, keys);
  const docs = listed.filter((doc) => {
    if (kind !== 'gigs' && kind !== 'services') return true;
    const services = String(doc.get('categoryGroup') ?? '').toLowerCase() === 'services';
    return kind === 'services' ? services : !services;
  });
  return {
    areaKey: key, kind,
    records: docs.map((doc) => maskListing(doc.data(), doc.id, listingKind, key)),
  };
}

async function partnerReview(db: Firestore, gate: { uid: string; partnerId: string; super: boolean }, profile: Doc, body: Doc, now: number) {
  const decision = str(body.decision, 20);
  if (!REVIEW.has(decision)) throw new HttpsError('invalid-argument', 'decision must be approved, verified, or flagged.');
  if (decision === 'flagged' && str(body.reason, 500).length < 3) {
    throw new HttpsError('invalid-argument', 'A flag needs a short reason.');
  }
  const kind = str(body.kind, 20);
  const id = str(body.id, 128);
  const collection = kind === 'rental' ? 'rentals' : kind === 'property' ? 'properties' : kind === 'job' ? 'jobs' : kind === 'provider' ? 'users' : '';
  if (!collection || !id) throw new HttpsError('invalid-argument', 'kind and id are required.');
  const ref = db.doc(`${collection}/${id}`);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError('not-found', 'Record not found.');
    const areaKey = areaKeyFromRecord(snap.data());
    if (!covers(profile, areaKey, gate.super)) {
      throw new HttpsError('permission-denied', 'That record is outside this license.', { code: 'OUTSIDE_AREA' });
    }
    const partnerReview = { status: decision, reason: str(body.reason, 500), partnerId: gate.partnerId || gate.uid, at: now };
    tx.set(ref, { partnerReview, updatedAt: now }, { merge: true });
    audit(tx, db, 'review', gate.partnerId || gate.uid, now, { actorUid: gate.uid, kind, id, areaKey, decision });
  });
  return { ok: true, kind, id, decision };
}

const LISTING_COLLECTIONS = ['rentals', 'properties'] as const;

async function countWhere(db: Firestore, collection: string, areaKey: string, accept: (data: Doc) => boolean) {
  const snap = await db.collection(collection).where('areaKey', '==', areaKey).limit(300).get();
  let n = 0;
  const ids = new Set<string>();
  for (const doc of snap.docs) {
    if (!accept(doc.data())) continue;
    n += 1;
    const host = str(doc.get('hostId') || doc.get('creatorId'), 128);
    if (host) ids.add(host);
  }
  return { n, ids };
}

export async function partnerDashboard(db: Firestore, partnerId: string, profile: Doc, now: number) {
  const keys = expandedAreaKeys(((Array.isArray(profile.areaKeys) ? profile.areaKeys : []) as string[]).map((key) => String(key)));
  let activeListings = 0;
  let bookings = 0;
  let completedJobs = 0;
  let newUsers = 0;
  const providers = new Set<string>();
  const monthStart = monthStartMs(now);
  for (const areaKey of keys) {
    for (const collection of LISTING_COLLECTIONS) {
      const row = await countWhere(db, collection, areaKey, (d) => ACTIVE_LISTING.has(String(d.status ?? '').toLowerCase()) && d.isDeleted !== true);
      activeListings += row.n;
      row.ids.forEach((id) => providers.add(id));
    }
    for (const doc of (await db.collection('jobs').where('areaKey', '==', areaKey).limit(300).get()).docs) {
      const status = String(doc.get('status') ?? '').toLowerCase();
      if (OPEN_JOB.has(status)) {
        const host = str(doc.get('creatorId') || doc.get('acceptedApplicantId'), 128);
        if (host) providers.add(host);
      }
      if (DONE_JOB.has(status)) completedJobs += 1;
    }
    for (const collection of ['rental_requests', 'property_requests']) {
      const snap = await db.collection(collection).where('areaKey', '==', areaKey).limit(300).get();
      bookings += snap.docs.filter((d) => !DEAD_BOOKING.has(String(d.get('status') ?? '').toLowerCase())).length;
    }
    const users = await db.collection('users').where('areaKey', '==', areaKey).limit(300).get();
    newUsers += users.docs.filter((d) => numOf(d.get('createdAt')) >= monthStart).length;
  }
  const entries = await revenueForPartner(db, partnerId);
  const period = periodOf(now);
  let grossVolume = 0;
  let earningsToDate = 0;
  let earningsThisMonth = 0;
  for (const entry of entries) {
    grossVolume = round2(grossVolume + numOf(entry.gross));
    earningsToDate = round2(earningsToDate + numOf(entry.partnerShare));
    if (entry.period === period) earningsThisMonth = round2(earningsThisMonth + numOf(entry.partnerShare));
  }
  const targets = targetsOf(profile.targets);
  const monthsElapsed = Math.max(0, Math.floor((now - numOf(profile.licenseStart)) / (30 * DAY)));
  const behindTarget = monthsElapsed >= targets.byMonth && (activeListings < targets.activeListings || providers.size < targets.activeProviders);
  const renewalDate = numOf(profile.renewalDate);
  return {
    partnerId, areas: profile.areas ?? [], areaKeys: keys, status: profile.status, renewalDate,
    licenseExpiring: renewalDate > now && renewalDate - now <= 30 * DAY,
    licenseExpired: renewalDate <= now,
    targets, monthsElapsed, behindTarget,
    activeListings, activeProviders: providers.size, bookings, completedJobs,
    grossVolume, earningsThisMonth, earningsToDate, newUsers,
  };
}

async function revenueForPartner(db: Firestore, partnerId: string) {
  const snap = await db.collection('area_revenue').where('partnerId', '==', partnerId).limit(1000).get();
  return snap.docs.map((d) => d.data());
}

export async function buildStatement(db: Firestore, partnerId: string, profile: Doc, period: string, now: number) {
  const entries = (await revenueForPartner(db, partnerId)).filter((e) => e.period === period);
  const bySource: Doc = {};
  let gross = 0;
  let platform = 0;
  let partnerShare = 0;
  let tranyxShare = 0;
  const lines = entries.map((e) => {
    const source = str(e.source, 40) || 'unknown';
    const row = bySource[source] ?? { gross: 0, platformRevenue: 0, partnerShare: 0, tranyxShare: 0, count: 0 };
    row.gross = round2(row.gross + numOf(e.gross));
    row.platformRevenue = round2(row.platformRevenue + numOf(e.platformRevenue));
    row.partnerShare = round2(row.partnerShare + numOf(e.partnerShare));
    row.tranyxShare = round2(row.tranyxShare + numOf(e.tranyxShare));
    row.count += 1;
    bySource[source] = row;
    gross = round2(gross + numOf(e.gross));
    platform = round2(platform + numOf(e.platformRevenue));
    partnerShare = round2(partnerShare + numOf(e.partnerShare));
    tranyxShare = round2(tranyxShare + numOf(e.tranyxShare));
    return {
      entryId: e.id, source, sourceId: e.sourceId, areaKey: e.areaKey, status: e.status,
      gross: numOf(e.gross), platformRevenue: numOf(e.platformRevenue),
      partnerShare: numOf(e.partnerShare), tranyxShare: numOf(e.tranyxShare),
    };
  });
  const payoutId = `${partnerId}_${period}`;
  const payoutSnap = await db.doc(`partner_payouts/${payoutId}`).get();
  const statement = {
    partnerId, period, partnerShareBps: numOf(profile.partnerShareBps, 3000),
    grossBookings: gross, platformRevenue: platform, partnerShare, tranyxShare, bySource, lines,
    payout: payoutSnap.exists ? { id: payoutId, ...payoutSnap.data() } : null,
    generatedAt: now,
  };
  await db.doc(`partner_statements/${payoutId}`).set(statement, { merge: true });
  return statement;
}

export function statementCsv(statement: Doc): string {
  const header = 'period,source,sourceId,areaKey,status,gross,platformRevenue,partnerShare,tranyxShare';
  const lines = (statement.lines as Doc[]).map((line) =>
    [statement.period, line.source, line.sourceId, line.areaKey, line.status, line.gross, line.platformRevenue, line.partnerShare, line.tranyxShare]
      .map((v) => String(v ?? '').replaceAll('"', '""')).map((v) => `"${v}"`).join(','));
  return [header, ...lines].join('\n');
}

async function partnerOverview(db: Firestore, now: number) {
  const [partners, payouts, config] = await Promise.all([
    db.collection('partners').limit(200).get(),
    db.collection('partner_payouts').where('status', 'in', ['pending', 'approved']).limit(500).get(),
    db.doc('partner_config/revenue').get(),
  ]);
  const unpaid = new Map<string, Doc[]>();
  for (const doc of payouts.docs) {
    const id = str(doc.get('partnerId'), 128);
    unpaid.set(id, [...(unpaid.get(id) ?? []), { id: doc.id, ...doc.data() }]);
  }
  const rows = [];
  for (const doc of partners.docs) {
    const dash = await partnerDashboard(db, doc.id, doc.data(), now);
    rows.push({ ...dash, unpaidPayouts: unpaid.get(doc.id) ?? [], flags: { behindTarget: dash.behindTarget, licenseExpiring: dash.licenseExpiring, licenseExpired: dash.licenseExpired } });
  }
  return { generatedAt: now, includeSubscriptions: config.get('includeSubscriptions') === true, partners: rows };
}

function monthStartMs(now: number) {
  const d = new Date(now + MANILA);
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1) - MANILA;
}

type MoneyRow = { gross: number; platform: number; source: string; sourceId: string; areaKey: string; settled: boolean };

function moneyOfEscrow(kind: 'vehicle_rental' | 'property_rental', data: Doc, id: string): MoneyRow | null {
  const status = String(data.status ?? '');
  const settled = status === 'Released';
  const reversed = status === 'Refunded' || status === 'Cancelled';
  if (!settled && !reversed) return null;
  const gross = round2(numOf(data.totalPaid, numOf(data.amount) + numOf(data.bookingFee)));
  const commission = round2(numOf(data.hostCommissionDeducted, numOf(data.amount) * (kind === 'vehicle_rental' ? 0.03 : numOf(data.hostCommissionRate, 0.07))));
  const fee = round2(numOf(data.bookingFee, numOf(data.customerPlatformFeeAmount)));
  const platform = round2(commission + fee);
  if (gross === 0 && platform === 0) return null;
  return { gross, platform, source: kind, sourceId: id, areaKey: areaKeyFromRecord(data), settled };
}

export async function attributePartnerRevenue(db: Firestore, now = Date.now()): Promise<{ settled: number; reversed: number; expired: number }> {
  const configRef = db.doc('partner_config/revenue');
  const config = await configRef.get();
  let settled = 0;
  let reversed = 0;
  const cursors: Doc = {};
  for (const spec of [
    { collection: 'rental_escrows', source: 'vehicle_rental' as const, cursor: 'rentalCursor' },
    { collection: 'property_escrows', source: 'property_rental' as const, cursor: 'propertyCursor' },
  ]) {
    const page = await readPage(db, spec.collection, str(config.get(spec.cursor), 200));
    cursors[spec.cursor] = page.next;
    for (const doc of page.docs) {
      const row = moneyOfEscrow(spec.source, doc.data(), doc.id);
      if (!row) continue;
      const areaKey = row.areaKey || await fallbackArea(db, doc.data());
      const result = await applyRevenue(db, { ...row, areaKey }, now);
      settled += result.settled;
      reversed += result.reversed;
    }
  }
  const feePage = await readPage(db, 'platform_fees', str(config.get('feeCursor'), 200));
  cursors.feeCursor = feePage.next;
  for (const doc of feePage.docs) {
    const job = await db.doc(`jobs/${doc.id}`).get();
    const jobData = job.exists ? job.data() as Doc : {};
    const status = String(jobData.status ?? '').toLowerCase();
    const done = DONE_JOB.has(status);
    const undone = status === 'cancelled' || status === 'refunded';
    if (!done && !undone) continue;
    const platform = round2(numOf(doc.get('amount')));
    const gross = round2(numOf(jobData.pricingValue, platform));
    const areaKey = areaKeyFromRecord(jobData) || areaKeyFromRecord(doc.data()) || await fallbackArea(db, jobData);
    const source = String(jobData.categoryGroup ?? '').toLowerCase() === 'services' ? 'service_job' : 'gig_job';
    const result = await applyRevenue(db, { gross, platform, source, sourceId: doc.id, areaKey, settled: done && !undone }, now);
    settled += result.settled;
    reversed += result.reversed;
  }
  if (config.get('includeSubscriptions') === true) {
    const subs = await db.collection('transactions').where('category', '==', 'subscription').limit(100).get();
    for (const doc of subs.docs) {
      if (String(doc.get('status') ?? '').toLowerCase() !== 'successful') continue;
      const user = await db.doc(`users/${str(doc.get('uid'), 128)}`).get();
      const areaKey = areaKeyFromRecord(user.data());
      const amount = round2(numOf(doc.get('amount')));
      const result = await applyRevenue(db, {
        gross: amount, platform: amount, source: 'subscription', sourceId: doc.id, areaKey, settled: true,
      }, numOf(doc.get('createdAt'), now));
      settled += result.settled;
    }
  }
  let expired = 0;
  const active = await db.collection('partners').where('status', '==', 'active').limit(200).get();
  for (const doc of active.docs) {
    if (numOf(doc.get('renewalDate')) > now) continue;
    await partnerAdmin({
      callerUid: 'system', callerToken: { admin: true, role: 'admin', email: 'system@tranyx.local' },
      data: { action: 'deactivate', partnerId: doc.id },
      auth: { async getUser() { throw new Error('unused'); }, async getUserByEmail() { throw new Error('unused'); }, async createUser() { throw new Error('unused'); }, async setCustomUserClaims() {} },
      db, now,
    });
    expired += 1;
  }
  const period = previousPeriod(now);
  const partners = await db.collection('partners').limit(200).get();
  for (const doc of partners.docs) {
    await ensurePayout(db, doc.id, doc.data(), period, now);
  }
  await configRef.set({ ...cursors, updatedAt: now, includeSubscriptions: config.get('includeSubscriptions') === true }, { merge: true });
  return { settled, reversed, expired };
}

async function readPage(db: Firestore, collection: string, cursor: string) {
  let q = db.collection(collection).orderBy(FieldPath.documentId()).limit(100);
  if (cursor) q = q.startAfter(cursor);
  let snap = await q.get();
  if (snap.empty && cursor) snap = await db.collection(collection).orderBy(FieldPath.documentId()).limit(100).get();
  const last = snap.docs.at(-1);
  return { docs: snap.docs, next: last ? last.id : '' };
}

async function fallbackArea(db: Firestore, data: Doc) {
  for (const uid of [data.hostId, data.renteeId, data.creatorId, data.uid, data.acceptedApplicantId]) {
    const id = str(uid, 128);
    if (!id) continue;
    const user = await db.doc(`users/${id}`).get();
    const key = areaKeyFromRecord(user.data());
    if (key) return key;
  }
  return '';
}

async function applyRevenue(db: Firestore, row: MoneyRow, now: number): Promise<{ settled: number; reversed: number }> {
  if (!row.areaKey) return { settled: 0, reversed: 0 };
  const base = `${row.source}_${row.sourceId}`;
  const indexRef = db.doc(`area_revenue_index/${base}`);
  const reversalRef = db.doc(`area_revenue_index/${base}__reversal`);
  let settled = 0;
  let reversed = 0;
  await db.runTransaction(async (tx) => {
    const code = canonicalAreaKey(row.areaKey) || row.areaKey;
    const legacy = legacyAreaKeyForCity(code);
    const lockKeys = [...new Set([row.areaKey, code, legacy].filter((key) => key))];
    const [index, reversal, ...locks] = await Promise.all([
      tx.get(indexRef),
      tx.get(reversalRef),
      ...lockKeys.map((key) => tx.get(db.doc(`area_assignments/${key}`))),
    ]);
    const lock = locks.find((snap) => snap.exists && snap.get('active') === true) ?? locks[0];
    let partnerId = '';
    let bps = 0;
    if (lock.exists && lock.get('active') === true) {
      const pid = str(lock.get('partnerId'), 128);
      const partner = pid ? await tx.get(db.doc(`partners/${pid}`)) : null;
      if (partner?.exists && partner.get('status') === 'active') {
        partnerId = pid;
        bps = numOf(partner.get('partnerShareBps'), 3000);
      }
    }
    if (row.settled && !index.exists) {
      const partnerShare = round2(row.platform * bps / 10000);
      const entry = {
        id: base, source: row.source, sourceId: row.sourceId, areaKey: row.areaKey, status: 'settled',
        gross: row.gross, platformRevenue: row.platform, partnerShare, tranyxShare: round2(row.platform - partnerShare),
        partnerId, period: periodOf(now), occurredAt: now,
      };
      tx.set(db.doc(`area_revenue/${base}`), entry);
      tx.set(indexRef, { entryId: base, at: now });
      settled = 1;
    }
    if (!row.settled && index.exists && !reversal.exists) {
      const original = await tx.get(db.doc(`area_revenue/${base}`));
      if (!original.exists) return;
      const revId = `${base}__reversal`;
      tx.set(db.doc(`area_revenue/${revId}`), {
        id: revId, source: row.source, sourceId: row.sourceId, areaKey: original.get('areaKey'), status: 'reversed',
        gross: round2(-numOf(original.get('gross'))), platformRevenue: round2(-numOf(original.get('platformRevenue'))),
        partnerShare: round2(-numOf(original.get('partnerShare'))), tranyxShare: round2(-numOf(original.get('tranyxShare'))),
        partnerId: original.get('partnerId') ?? '', period: periodOf(now), occurredAt: now, reverses: base,
      });
      tx.set(reversalRef, { entryId: revId, at: now });
      reversed = 1;
    }
  });
  return { settled, reversed };
}

async function ensurePayout(db: Firestore, partnerId: string, profile: Doc, period: string, now: number) {
  const entries = (await revenueForPartner(db, partnerId)).filter((e) => e.period === period);
  if (!entries.length) return;
  const amount = round2(entries.reduce((sum, e) => sum + numOf(e.partnerShare), 0));
  const id = `${partnerId}_${period}`;
  const ref = db.doc(`partner_payouts/${id}`);
  const snap = await ref.get();
  if (snap.exists && snap.get('status') !== 'pending') return;
  await ref.set({
    id, partnerId, period, amount: Math.max(0, amount), status: 'pending',
    partnerShareBps: numOf(profile.partnerShareBps, 3000), updatedAt: now,
    createdAt: snap.exists ? snap.get('createdAt') ?? now : now,
  }, { merge: true });
}

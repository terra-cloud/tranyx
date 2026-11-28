import { HttpsError } from 'firebase-functions/https';
import {
  numOf, parseId, requireAuth, round2, str,
  type CallerAuth, type MoneyDeps,
} from './money';

type Doc = Record<string, any>;

function roll(existing: number, count: number, stars: number) {
  const next = (Number.isFinite(count) && count > 0 ? count : 0) + 1;
  const base = Number.isFinite(existing) && existing > 0 ? existing : 0;
  return { rating: round2(((base * (next - 1)) + stars) / next), count: next };
}

/**
 * A completed rental's counterparty rating. The client used to write hostRating / renterRating
 * onto users/{target}, which the users update rule denies. The Admin SDK owns that aggregate.
 */
export async function submitRentalRating(deps: MoneyDeps, auth: CallerAuth | undefined, data: unknown) {
  const uid = requireAuth(auth);
  const d = (data && typeof data === 'object' ? data : {}) as Doc;
  const historyId = parseId(d.rentalId ?? d.historyId, 'rentalId');
  const role = d.role === 'host' || d.role === 'renter' ? d.role : '';
  if (!role) throw new HttpsError('invalid-argument', 'role must be host or renter.');
  const stars = numOf(d.stars, NaN);
  if (!(stars >= 1 && stars <= 5)) throw new HttpsError('invalid-argument', 'stars must be 1–5.');
  const collection = historyId.startsWith('ph_') ? 'property_history' : 'rental_history';
  const { db } = deps;

  return db.runTransaction(async (tx) => {
    const histRef = db.doc(`${collection}/${historyId}`);
    const hist = await tx.get(histRef);
    if (!hist.exists) throw new HttpsError('not-found', 'Completed rental not found.');
    const h = hist.data() as Doc;
    const hostId = str(h.hostId, 128);
    const renteeId = str(h.renteeId ?? h.renterId, 128);
    const targetId = role === 'host' ? hostId : renteeId;
    const callerIsCounterparty = role === 'host' ? uid === renteeId : uid === hostId;
    if (!hostId || !renteeId || !targetId || !callerIsCounterparty || uid === targetId) {
      throw new HttpsError('permission-denied', 'You cannot rate this rental.');
    }
    const marker = `${role}RatedBy_${uid}`;
    if (h[marker] === true) return { ok: true, alreadyRated: true };

    const userRef = db.doc(`users/${targetId}`);
    const pubRef = db.doc(`public_profiles/${targetId}`);
    const userSnap = await tx.get(userRef);
    const user = (userSnap.exists ? userSnap.data() : {}) as Doc;
    const field = role === 'host' ? 'hostRating' : 'renterRating';
    const countField = role === 'host' ? 'hostRatingCount' : 'renterRatingCount';
    const roleAvg = roll(numOf(user[field]), numOf(user[countField]), stars);
    const overall = roll(numOf(user.rating), numOf(user.ratingCount), stars);
    const patch = {
      [field]: roleAvg.rating,
      [countField]: roleAvg.count,
      rating: overall.rating,
      ratingCount: overall.count,
    };
    tx.set(userRef, patch, { merge: true });
    tx.set(pubRef, { uid: targetId, ...patch }, { merge: true });
    tx.set(histRef, { [marker]: true }, { merge: true });
    return { ok: true, alreadyRated: false, ...patch };
  });
}

import type { Firestore } from 'firebase-admin/firestore';
import { FieldValue } from 'firebase-admin/firestore';

/** Vehicle compliance and contract-signature fields that must not stay on public listings. */
export const RENTAL_COMPLIANCE_FIELDS = [
  'plateNumber',
  'ltoCrNumber',
  'ltoOrNumber',
  'insurancePolicyNumber',
  'driverLicenseNumber',
  'gpsTrackerId',
  'signatureHash',
] as const;

export const PROPERTY_COMPLIANCE_FIELDS = ['signatureHash'] as const;

export type ListingComplianceHit = { collection: 'rentals' | 'properties'; id: string; fields: string[] };

export function assertEmulatorApply(apply: boolean) {
  if (apply && !process.env.FIRESTORE_EMULATOR_HOST) {
    throw new Error('REFUSING_LIVE_MIGRATION: set FIRESTORE_EMULATOR_HOST. This tool does not write live projects.');
  }
}

function fieldsFor(collection: 'rentals' | 'properties') {
  return collection === 'rentals' ? RENTAL_COMPLIANCE_FIELDS : PROPERTY_COMPLIANCE_FIELDS;
}

export async function planListingComplianceMigration(db: Firestore): Promise<ListingComplianceHit[]> {
  const hits: ListingComplianceHit[] = [];
  for (const collection of ['rentals', 'properties'] as const) {
    const snap = await db.collection(collection).get();
    const keys = fieldsFor(collection);
    for (const doc of snap.docs) {
      const data = doc.data();
      const fields = keys.filter((field) => data[field] !== undefined);
      if (fields.length) hits.push({ collection, id: doc.id, fields: [...fields] });
    }
  }
  hits.sort((a, b) => `${a.collection}/${a.id}`.localeCompare(`${b.collection}/${b.id}`));
  return hits;
}

export async function applyListingComplianceMigration(db: Firestore, opts: { apply: boolean }) {
  assertEmulatorApply(opts.apply);
  const listings = await planListingComplianceMigration(db);
  const audit = {
    at: Date.now(),
    apply: opts.apply,
    emulator: process.env.FIRESTORE_EMULATOR_HOST ?? null,
    count: listings.length,
    listings,
  };
  if (!opts.apply) return { dryRun: true as const, ...audit };
  for (const hit of listings) {
    const ref = db.doc(`${hit.collection}/${hit.id}`);
    const data = (await ref.get()).data() ?? {};
    const compliance: Record<string, unknown> = {};
    const patch: Record<string, unknown> = {};
    for (const field of hit.fields) {
      compliance[field] = data[field];
      patch[field] = FieldValue.delete();
    }
    await db.doc(`${hit.collection}/${hit.id}/private/compliance`).set(compliance, { merge: true });
    await ref.update(patch);
  }
  await db.collection('purge_audit').doc(`listing_compliance_${audit.at}`).set(audit);
  return { dryRun: false as const, ...audit };
}

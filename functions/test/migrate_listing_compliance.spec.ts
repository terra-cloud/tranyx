import { beforeEach, describe, expect, it } from 'vitest';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { applyListingComplianceMigration, planListingComplianceMigration } from '../src/migrate_listing_compliance';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8189';
initializeApp({ projectId: 'demo-tranyx' });
const db = getFirestore();

async function clearAll() {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/demo-tranyx/databases/(default)/documents`, { method: 'DELETE' });
}

beforeEach(async () => {
  await clearAll();
  await db.doc('rentals/legacy').set({
    brand: 'Toyota',
    plateNumber: 'NAB 1234',
    ltoCrNumber: 'CR-1',
    gpsTrackerId: 'GPS-99',
    signatureHash: '0xabc',
    status: 'Available',
  });
  await db.doc('properties/legacy').set({ title: 'Studio', signatureHash: '0xprop', status: 'Available' });
  await db.doc('rentals/clean').set({ brand: 'Honda', status: 'Available' });
});

describe('listing compliance migration (emulator fixtures only)', () => {
  it('dry-run lists public compliance field names and does not move them', async () => {
    const plan = await planListingComplianceMigration(db);
    expect(plan.map((hit) => `${hit.collection}/${hit.id}`).sort()).toEqual(['properties/legacy', 'rentals/legacy']);
    expect(plan.find((hit) => hit.id === 'legacy' && hit.collection === 'rentals')?.fields).toEqual(
      expect.arrayContaining(['plateNumber', 'ltoCrNumber', 'gpsTrackerId', 'signatureHash']),
    );
    const result = await applyListingComplianceMigration(db, { apply: false });
    expect(result.dryRun).toBe(true);
    expect((await db.doc('rentals/legacy').get()).get('plateNumber')).toBe('NAB 1234');
    expect((await db.doc('rentals/legacy/private/compliance').get()).exists).toBe(false);
  });

  it('apply moves compliance fields to private/compliance and deletes them from the public doc', async () => {
    const result = await applyListingComplianceMigration(db, { apply: true });
    expect(result.dryRun).toBe(false);
    const rental = (await db.doc('rentals/legacy').get()).data()!;
    expect(rental.plateNumber).toBeUndefined();
    expect(rental.ltoCrNumber).toBeUndefined();
    expect(rental.gpsTrackerId).toBeUndefined();
    expect(rental.signatureHash).toBeUndefined();
    expect(rental.brand).toBe('Toyota');
    expect((await db.doc('rentals/legacy/private/compliance').get()).data()).toMatchObject({
      plateNumber: 'NAB 1234',
      gpsTrackerId: 'GPS-99',
      signatureHash: '0xabc',
    });
    const property = (await db.doc('properties/legacy').get()).data()!;
    expect(property.signatureHash).toBeUndefined();
    expect((await db.doc('properties/legacy/private/compliance').get()).get('signatureHash')).toBe('0xprop');
    expect((await db.doc('rentals/clean').get()).get('brand')).toBe('Honda');
  });

  it('apply refuses when FIRESTORE_EMULATOR_HOST is unset', async () => {
    const saved = process.env.FIRESTORE_EMULATOR_HOST;
    delete process.env.FIRESTORE_EMULATOR_HOST;
    try {
      await expect(applyListingComplianceMigration(db, { apply: true })).rejects.toThrow(/REFUSING_LIVE_MIGRATION/);
    } finally {
      process.env.FIRESTORE_EMULATOR_HOST = saved;
    }
    expect((await db.doc('rentals/legacy').get()).get('plateNumber')).toBe('NAB 1234');
  });
});

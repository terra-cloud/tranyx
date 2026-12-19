// Public-release blockers: job_secrets, rental_requests / property_requests guard. Emulator only (demo-tranyx).
import { describe, expect, it } from 'vitest';
import { assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, updateDoc, deleteDoc } from 'firebase/firestore';
import { setupEnv, seed, user, guest, adminClaim, userProfile, job, vehicle } from './helpers.mjs';

setupEnv();
const profiles = { 'users/host': userProfile('host'), 'users/ren': userProfile('ren'), 'users/other': userProfile('other') };
const req = (over = {}) => ({ id: 'r1', status: 'Pending', renteeId: 'ren', renterId: 'ren', hostId: 'host', totalCost: 1000, bookingFee: 30, promoCode: null, createdAt: 1, ...over });
const held = (col) => ({ [`${col}/r1`]: { status: 'Held', renteeId: 'ren', hostId: 'host', amount: 1000 } });

describe('job_secrets + completionCode', () => {
  it('nobody reads or writes job_secrets from a client (employer, worker, other, guest)', async () => {
    await seed({ ...profiles, 'jobs/j1': job('host', { status: 'In Progress', acceptedApplicantId: 'ren' }), 'job_secrets/j1': { code: '123456' } });
    for (const c of [user('host'), user('ren'), user('other'), guest()]) {
      await assertFails(getDoc(doc(c, 'job_secrets/j1')));
      await assertFails(setDoc(doc(c, 'job_secrets/j1'), { code: '000000' }));
    }
    await assertFails(setDoc(doc(user('host'), 'job_secrets/j2'), { code: '111111' }));
  });
  it('neither employer nor worker can write completionCode on the job doc any more', async () => {
    await seed({ ...profiles, 'jobs/j1': job('host', { status: 'Open' }), 'jobs/j2': job('host', { status: 'In Progress', acceptedApplicantId: 'ren' }) });
    await assertFails(updateDoc(doc(user('host'), 'jobs/j1'), { completionCode: '111111' }));
    await assertFails(updateDoc(doc(user('ren'), 'jobs/j2'), { completionCode: '111111' }));
    await assertFails(updateDoc(doc(user('ren'), 'jobs/j2'), { status: 'Done', completionCode: '111111' }));
    await assertSucceeds(updateDoc(doc(user('ren'), 'jobs/j2'), { status: 'Done' }));
  });
});

describe.each([['rental_requests', 'rental_escrows'], ['property_requests', 'property_escrows']])('%s guard', (col, esc) => {
  const seedReq = (over = {}, withEscrow = true) => seed({ ...profiles, [`${col}/r1`]: req(over), ...(withEscrow ? held(esc) : {}) });
  const as = (uid) => doc(user(uid), `${col}/r1`);

  it('clients cannot create or delete requests', async () => {
    await seed(profiles);
    await assertFails(setDoc(doc(user('ren'), `${col}/new`), req({ status: 'Booked' })));
    await seedReq();
    await assertFails(deleteDoc(as('ren')));
    await assertFails(deleteDoc(as('host')));
    await assertSucceeds(setDoc(doc(adminClaim(), `${col}/new`), req()));
  });
  it('a stranger cannot touch the request', async () => {
    await seedReq();
    await assertFails(updateDoc(as('other'), { status: 'Approved' }));
    await assertFails(updateDoc(as('other'), { allowChat: true }));
  });
  it('nobody, including the host and staff, can promote Pending to Approved from the client', async () => {
    await seedReq();
    await assertFails(updateDoc(as('ren'), { status: 'Approved' }));
    await assertFails(updateDoc(as('host'), { status: 'Approved', allowChat: true, approvedAt: 5 }));
    await assertFails(updateDoc(doc(adminClaim(), `${col}/r1`), { status: 'Approved', allowChat: true }));
    await seedReq({ status: 'Approved' });
    await assertFails(updateDoc(as('host'), { status: 'Pending' }));
  });
  it('renter signs (Booked) only after approval, and the host cannot sign for them', async () => {
    await seedReq({ status: 'Pending' });
    await assertFails(updateDoc(as('ren'), { status: 'Booked' }));
    await seedReq({ status: 'Approved' });
    await assertFails(updateDoc(as('host'), { status: 'Booked' }));
    await assertSucceeds(updateDoc(as('ren'), { status: 'Booked', signedAt: 5, contractId: 'c1' }));
  });
  it('with an escrow held, no party can write Cancelled / Rejected / Completed (that would block the refund or payout)', async () => {
    for (const st of ['Cancelled', 'Rejected', 'Completed']) {
      await seedReq({ status: 'Booked' });
      await assertFails(updateDoc(as('ren'), { status: st }));
      await assertFails(updateDoc(as('host'), { status: st }));
    }
  });
  it('echoing a status the callable already set stays allowed (client writes after the callable)', async () => {
    await seedReq({ status: 'Cancelled' });
    await assertSucceeds(updateDoc(as('ren'), { status: 'Cancelled' }));
    await assertSucceeds(updateDoc(as('host'), { cancelledAt: 5 }));
    await assertFails(updateDoc(as('ren'), { status: 'Booked' }));
  });
  it('legacy request with no escrow can still be closed by a party', async () => {
    await seedReq({ status: 'Pending' }, false);
    await assertSucceeds(updateDoc(as('host'), { status: 'Rejected', rejectedAt: 5 }));
    await seedReq({ status: 'Pending' }, false);
    await assertSucceeds(updateDoc(as('ren'), { status: 'Cancelled', cancelledAt: 5 }));
  });
  it('money, identity, and request dates are immutable; echoing the same endDate and a totalCost edit still work', async () => {
    await seedReq({ status: 'Booked', endDate: 10, startDate: 1 });
    await assertFails(updateDoc(as('ren'), { bookingFee: 0 }));
    await assertFails(updateDoc(as('ren'), { hostId: 'ren' }));
    await assertFails(updateDoc(as('host'), { renteeId: 'host' }));
    await assertFails(updateDoc(as('ren'), { promoCode: 'FREE' }));
    await assertFails(updateDoc(as('ren'), { endDate: 20, totalCost: 1100 }));
    await assertFails(updateDoc(as('host'), { startDate: 2 }));
    await assertFails(updateDoc(doc(adminClaim(), `${col}/r1`), { endDate: 20 }));
    await assertSucceeds(updateDoc(as('ren'), { endDate: 10, totalCost: 1100 }));
    await assertSucceeds(updateDoc(as('host'), { status: 'Active' }));
  });
  it('[MUST-ALLOW] staff can still repair any request', async () => {
    await seedReq({ status: 'Booked' });
    await assertSucceeds(updateDoc(doc(adminClaim(), `${col}/r1`), { status: 'Cancelled' }));
  });
});

describe('listing dateBlocks stay server-owned', () => {
  it('a host can edit a listing while dateBlocks is unchanged, and cannot create or change the field', async () => {
    const blocks = [{ startAt: 10, endAt: 20, state: 'hold', requestId: 'req_hold', expiresAt: 30 }];
    const { pickupAddress, pickupLat, pickupLng, plateNumber, ...open } = vehicle('host');
    await seed({ 'users/host': userProfile('host'), 'rentals/r1': { ...open, dateBlocks: blocks } });
    await assertSucceeds(updateDoc(doc(user('host'), 'rentals/r1'), { description: 'Freshly detailed', updatedAt: 2 }));
    const read = (await getDoc(doc(user('host'), 'rentals/r1'))).data();
    await assertSucceeds(setDoc(doc(user('host'), 'rentals/r1'), { ...read, description: 'Detailed again' }, { merge: true }));
    await assertFails(updateDoc(doc(user('host'), 'rentals/r1'), { dateBlocks: [] }));
    await assertSucceeds(setDoc(doc(user('host'), 'rentals/newok'), open));
    await assertFails(setDoc(doc(user('host'), 'rentals/newbad'), { ...open, dateBlocks: blocks }));
  });
});

describe('vehicle evSpecs', () => {
  const good = { batteryKwh: 60.5, rangeKm: 420, connector: 'Type 2 + CCS2', maxAcKw: 11, maxDcKw: 150, motorPowerKw: 150, drivetrain: 'RWD' };
  const openListing = () => {
    const { pickupAddress, pickupLat, pickupLng, plateNumber, ...open } = vehicle('host');
    return open;
  };

  it('a host can store a valid evSpecs map and an electric type must include one', async () => {
    await seed({ 'users/host': userProfile('host') });
    const open = openListing();
    await assertSucceeds(setDoc(doc(user('host'), 'rentals/evok'), { ...open, type: 'electric', fuelType: 'Electric', evSpecs: good }));
    await assertFails(setDoc(doc(user('host'), 'rentals/evmissing'), { ...open, type: 'electric', fuelType: 'Electric' }));
    await assertSucceeds(setDoc(doc(user('host'), 'rentals/gas'), open));
    await assertFails(setDoc(doc(user('host'), 'rentals/gasbad'), { ...open, evSpecs: { ...good, batteryKwh: -1 } }));
  });

  it('a host can replace evSpecs on edit, and dateBlocks stays blocked on that write', async () => {
    await seed({ 'users/host': userProfile('host'), 'rentals/r1': vehicle('host', { type: 'electric', fuelType: 'Electric', evSpecs: good }) });
    await assertSucceeds(updateDoc(doc(user('host'), 'rentals/r1'), { evSpecs: { batteryKwh: 82, rangeKm: 500, connector: 'CCS2' } }));
    await assertFails(updateDoc(doc(user('host'), 'rentals/r1'), { evSpecs: good, dateBlocks: [] }));
    const read = (await getDoc(doc(user('host'), 'rentals/r1'))).data();
    expect(read.dateBlocks).toBeUndefined();
    expect(read.evSpecs.connector).toBe('CCS2');
  });
});

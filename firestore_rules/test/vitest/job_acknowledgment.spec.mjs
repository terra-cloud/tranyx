// Assigned Nyxian acknowledgment: Awaiting Acknowledgment -> In Progress.
// The web client must send only the acknowledgment fields. A full-document overwrite
// that drops stored nulls (createOrUpdate + _toFirestoreFields) is denied.
import { describe, it } from 'vitest';
import { assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, updateDoc } from 'firebase/firestore';
import { setupEnv, seed, user, userProfile } from './helpers.mjs';

setupEnv();
const NOW = 1761123600000;

const hired = (extra = {}) => ({
  id: 'j1', creatorId: 'poster', creatorName: 'Employer', title: 'Fix sink',
  description: 'Leaking kitchen sink', category: 'homeServices', categoryGroup: 'home',
  employmentType: 'Gig', dateRequirement: 'ASAP', jobDate: null, timePreference: 'Morning',
  pricingType: 'Fixed Task', pricingValue: 800, locationType: 'On-site',
  addressPublic: 'Brgy. *****, ****', createdAt: NOW, status: 'Awaiting Acknowledgment',
  applicantCount: 1, recentApplicantPhotos: [], applicantUids: ['worker'],
  hasTracker: false, acceptedApplicantId: 'worker', acceptedApplicantName: 'Juan',
  hiredAt: NOW, acknowledgmentDeadline: NOW + 1800000, acknowledgmentSlaMinutes: 30,
  acknowledgmentCategory: 'homeServices', acknowledgmentStatus: 'pending',
  acknowledgmentReminderSent: false, imageUrls: null, updatedAt: NOW, ...extra,
});

const prep = (extra = {}) => seed({
  'users/poster': userProfile('poster'),
  'users/worker': userProfile('worker'),
  'users/u2': userProfile('u2'),
  'jobs/j1': hired(extra),
});

const ack = { status: 'In Progress', acknowledgmentStatus: 'acknowledged', acknowledgedAt: NOW, updatedAt: NOW };

describe('JOB-ACK: assigned Nyxian starts an awaiting-acknowledgment gig', () => {
  it('JOB-ACK-01 [MUST-ALLOW] assigned worker patches only acknowledgment fields', async () => {
    await prep();
    await assertSucceeds(updateDoc(doc(user('worker'), 'jobs/j1'), ack));
  });

  it('JOB-ACK-02 [HIGH] unassigned user cannot acknowledge the job', async () => {
    await prep();
    await assertFails(updateDoc(doc(user('u2'), 'jobs/j1'), ack));
  });

  it('JOB-ACK-03 [HIGH] employer cannot change listing terms on an awaiting-acknowledgment job', async () => {
    await prep();
    await assertFails(updateDoc(doc(user('poster'), 'jobs/j1'), { ...ack, pricingValue: 1, title: 'Hijacked' }));
  });

  it('JOB-ACK-04 [HIGH] assigned worker cannot reprice the job while acknowledging', async () => {
    await prep();
    await assertFails(updateDoc(doc(user('worker'), 'jobs/j1'), { ...ack, pricingValue: 1 }));
  });

  it('JOB-ACK-05 [HIGH] assigned worker cannot reassign the job while acknowledging', async () => {
    await prep();
    await assertFails(updateDoc(doc(user('worker'), 'jobs/j1'), { ...ack, acceptedApplicantId: 'u2' }));
  });

  it('JOB-ACK-06 [HIGH] assigned worker cannot start a job that is still Open', async () => {
    await prep({ status: 'Open', acceptedApplicantId: 'worker' });
    await assertFails(updateDoc(doc(user('worker'), 'jobs/j1'), ack));
  });

  it('JOB-ACK-07 [HIGH] full overwrite that drops stored nulls is denied', async () => {
    await prep();
    const overwrite = { ...hired(), ...ack };
    delete overwrite.jobDate;
    delete overwrite.imageUrls;
    await assertFails(setDoc(doc(user('worker'), 'jobs/j1'), overwrite));
  });

  it('JOB-ACK-08 [HIGH] acknowledgment cannot publish exact location fields', async () => {
    await prep();
    await assertFails(updateDoc(doc(user('worker'), 'jobs/j1'), {
      ...ack, address: '12 Mabini St', pickupLat: 14.55, pickupLng: 121.02,
    }));
  });
});

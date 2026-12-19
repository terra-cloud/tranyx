// Storage rules: kyc_private is not publicly readable. uploads/{uid} stays public-read.
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { getBytes, ref, uploadBytes } from 'firebase/storage';

const PROJECT_ID = 'demo-tranyx';
const RULES_PATH = fileURLToPath(new URL('../../storage.rules', import.meta.url));

if (!process.env.FIREBASE_STORAGE_EMULATOR_HOST) {
  throw new Error('Run with the Storage emulator (FIREBASE_STORAGE_EMULATOR_HOST).');
}

const env = await initializeTestEnvironment({
  projectId: PROJECT_ID,
  storage: { rules: readFileSync(RULES_PATH, 'utf8'), host: '127.0.0.1', port: 9199 },
});

const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4]);

await env.withSecurityRulesDisabled(async (ctx) => {
  const storage = ctx.storage();
  await uploadBytes(ref(storage, 'kyc_private/owner/id_front.png'), png, { contentType: 'image/png' });
  await uploadBytes(ref(storage, 'uploads/owner/avatar.png'), png, { contentType: 'image/png' });
});

const guest = env.unauthenticatedContext().storage();
const owner = env.authenticatedContext('owner', { email: 'owner@gmail.com', email_verified: true }).storage();
const other = env.authenticatedContext('other', { email: 'other@gmail.com', email_verified: true }).storage();

await assertFails(getBytes(ref(guest, 'kyc_private/owner/id_front.png')));
await assertFails(getBytes(ref(owner, 'kyc_private/owner/id_front.png')));
await assertFails(getBytes(ref(other, 'kyc_private/owner/id_front.png')));
await assertFails(uploadBytes(ref(owner, 'kyc_private/owner/id_front2.png'), png, { contentType: 'image/png' }));

await assertSucceeds(getBytes(ref(guest, 'uploads/owner/avatar.png')));
await assertSucceeds(uploadBytes(ref(owner, 'uploads/owner/more.png'), png, { contentType: 'image/png' }));

await env.cleanup();
console.log('kyc storage rules: public read denied on kyc_private; uploads/{uid} still public-read');

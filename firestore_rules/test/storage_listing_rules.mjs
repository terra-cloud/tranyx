// Storage rules: unauthenticated list is denied; direct get of a public upload still works.
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { getBytes, listAll, ref, uploadBytes } from 'firebase/storage';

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
  await uploadBytes(ref(storage, 'uploads/owner/avatar.png'), png, { contentType: 'image/png' });
});

const guest = env.unauthenticatedContext().storage();
const other = env.authenticatedContext('other', { email: 'other@gmail.com', email_verified: true }).storage();

await assertFails(listAll(ref(guest, 'uploads')));
await assertFails(listAll(ref(guest, 'uploads/owner')));
await assertFails(listAll(ref(other, 'uploads')));
await assertFails(listAll(ref(other, 'uploads/owner')));
await assertSucceeds(getBytes(ref(guest, 'uploads/owner/avatar.png')));

await env.cleanup();
console.log('storage listing rules: unauthenticated list denied on uploads/; public get still allowed');

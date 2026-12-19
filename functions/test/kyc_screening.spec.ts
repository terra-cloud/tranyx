import { beforeEach, describe, expect, it } from 'vitest';
import { getApps, initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { generateGeminiContent, parseStrictJsonObject } from '../src/gemini';
import {
  callerMayReviewKyc,
  isAllowedLegacyKycUrl,
  mediaHashForSection,
  screenSubmission,
  staffKyc,
  type KycStorageBucket,
  type ScreeningDeps,
} from '../src/kyc_screening';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8189';
if (!getApps().length) initializeApp({ projectId: 'demo-tranyx' });
const db = getFirestore();

const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(32, 1)]);
const err = async (p: Promise<unknown>) => p.then(() => null, (e: { code?: string; message?: string }) => e);

async function clearAll() {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/demo-tranyx/databases/(default)/documents`, { method: 'DELETE' });
}

const files = new Map<string, Buffer>();
const signed: string[] = [];
const bucket: KycStorageBucket = {
  name: 'tranyx-app.firebasestorage.app',
  file(path: string) {
    return {
      download: async () => {
        const bytes = files.get(path);
        if (!bytes) throw new Error('missing');
        return [bytes];
      },
      getSignedUrl: async () => {
        const url = `https://storage.googleapis.com/tranyx-app.firebasestorage.app/${path}?X-Goog-Signature=test`;
        signed.push(url);
        return [url];
      },
    };
  },
};

const goodVerdict = {
  extracted: { fullName: 'Ana Cruz', idType: "Driver's License", idNumber: 'N01-23-456789', expiryDate: '2030-01-01' },
  checks: { nameMatch: true, idTypeMatch: true, idNumberMatch: true, legible: true, notExpired: true, faceMatch: true, tampering: false },
  flags: [],
  riskLevel: 'low',
  recommendedAction: 'approve_candidate',
  confidence: 0.91,
  summary: 'ID fields match the submission.',
};

let geminiCalls = 0;
let geminiBodies: unknown[] = [];
let geminiReply: () => Response = () => new Response(JSON.stringify({
  candidates: [{ content: { parts: [{ text: JSON.stringify(goodVerdict) }] } }],
}), { status: 200 });

const deps = (): ScreeningDeps => ({
  db,
  bucket,
  now: () => 1_800_000_000_000,
  fetchFn: (async () => new Response(PNG, { status: 200 })) as typeof fetch,
  allowedBuckets: ['tranyx-app.firebasestorage.app'],
  gemini: {
    apiKey: 'DUMMY_GEMINI_KEY',
    fetchFn: (async (_url: string, init?: RequestInit) => {
      geminiCalls += 1;
      geminiBodies.push(JSON.parse(String(init?.body ?? '{}')));
      return geminiReply();
    }) as typeof fetch,
  },
});

const submission = {
  uid: 'user1',
  fullName: 'Ana Cruz',
  idVerification: {
    status: 'pending',
    idType: "Driver's License",
    idNumber: 'N01-23-456789',
    frontUrl: 'kyc_private/user1/id_front_1.png',
    backUrl: 'kyc_private/user1/id_back_1.png',
    selfieUrl: 'kyc_private/user1/selfie_1.png',
  },
};

beforeEach(async () => {
  await clearAll();
  files.clear();
  signed.length = 0;
  geminiCalls = 0;
  geminiBodies = [];
  geminiReply = () => new Response(JSON.stringify({
    candidates: [{ content: { parts: [{ text: JSON.stringify(goodVerdict) }] } }],
  }), { status: 200 });
  files.set('kyc_private/user1/id_front_1.png', PNG);
  files.set('kyc_private/user1/id_back_1.png', PNG);
  files.set('kyc_private/user1/selfie_1.png', PNG);
  await db.doc('kyc_submissions/user1').set(submission);
});

describe('multimodal Gemini payload and JSON parsing', () => {
  it('sends inlineData images and requests JSON', async () => {
    let body: any;
    const text = await generateGeminiContent({
      apiKey: 'k',
      fetchFn: (async (_url: string, init?: RequestInit) => {
        body = JSON.parse(String(init?.body ?? '{}'));
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }] }), { status: 200 });
      }) as typeof fetch,
    }, {
      prompt: 'screen',
      images: [{ mimeType: 'image/png', data: PNG.toString('base64') }],
      json: true,
      temperature: 0.1,
    });
    expect(text).toBe('{"ok":true}');
    expect(body.contents[0].parts[0]).toEqual({ text: 'screen' });
    expect(body.contents[0].parts[1].inlineData.mimeType).toBe('image/png');
    expect(body.generationConfig.responseMimeType).toBe('application/json');
    expect(JSON.stringify(body)).not.toContain('DUMMY');
  });

  it('parses fenced JSON objects and rejects arrays or junk', () => {
    expect(parseStrictJsonObject('```json\n{"a":1}\n```')).toEqual({ a: 1 });
    expect(() => parseStrictJsonObject('[1]')).toThrow(/gemini-json/);
    expect(() => parseStrictJsonObject('not json')).toThrow(/gemini-json/);
  });
});

describe('legacy URL host checks', () => {
  const buckets = ['tranyx-app.firebasestorage.app'];
  it('allows this project storage hosts and rejects SSRF targets', () => {
    expect(isAllowedLegacyKycUrl('https://firebasestorage.googleapis.com/v0/b/tranyx-app.firebasestorage.app/o/uploads%2Fuser1%2Fid.png?alt=media', buckets)).toBe(true);
    expect(isAllowedLegacyKycUrl('https://storage.googleapis.com/tranyx-app.firebasestorage.app/uploads/user1/id.png', buckets)).toBe(true);
    expect(isAllowedLegacyKycUrl('https://evil.example/steal', buckets)).toBe(false);
    expect(isAllowedLegacyKycUrl('http://firebasestorage.googleapis.com/v0/b/tranyx-app.firebasestorage.app/o/x', buckets)).toBe(false);
    expect(isAllowedLegacyKycUrl('https://127.0.0.1/secret', buckets)).toBe(false);
    expect(isAllowedLegacyKycUrl('https://firebasestorage.googleapis.com/v0/b/other-bucket/o/x', buckets)).toBe(false);
  });
});

describe('idempotency hash', () => {
  it('changes when a media path or submitted field changes', () => {
    const a = mediaHashForSection('idVerification', submission);
    const b = mediaHashForSection('idVerification', { ...submission, fullName: 'Other' });
    const c = mediaHashForSection('idVerification', {
      ...submission,
      idVerification: { ...submission.idVerification, frontUrl: 'kyc_private/user1/id_front_2.png' },
    });
    expect(a).toHaveLength(64);
    expect(a).not.toBe(b);
    expect(a).not.toBe(c);
    expect(mediaHashForSection('idVerification', submission)).toBe(a);
  });
});

describe('screenSubmission writes server-only kyc_screenings', () => {
  it('stores a completed verdict and does not re-bill an unchanged submission', async () => {
    const first = await screenSubmission(deps(), 'user1', submission);
    expect((first.idVerification as any).status).toBe('completed');
    expect((first.idVerification as any).recommendedAction).toBe('approve_candidate');
    expect(geminiCalls).toBe(1);
    const parts = (geminiBodies[0] as any).contents[0].parts;
    expect(parts.some((p: any) => p.inlineData?.mimeType === 'image/png')).toBe(true);

    const stored = (await db.doc('kyc_screenings/user1').get()).data()!;
    expect(stored.idVerification.mediaHash).toBe(mediaHashForSection('idVerification', submission));
    expect(stored.idVerification.model).toBe('gemini-3.6-flash');

    await screenSubmission(deps(), 'user1', submission);
    expect(geminiCalls).toBe(1);
  });

  it('records failed / manual_review when Gemini returns invalid JSON, never a fake high score', async () => {
    geminiReply = () => new Response(JSON.stringify({
      candidates: [{ content: { parts: [{ text: 'not-json' }] } }],
    }), { status: 200 });
    const result = await screenSubmission(deps(), 'user1', submission);
    const verdict = result.idVerification as any;
    expect(verdict.status).toBe('failed');
    expect(verdict.recommendedAction).toBe('manual_review');
    expect(verdict.confidence).toBe(0);
    expect(verdict.error).toBe('gemini-json');
    expect(verdict.recommendedAction).not.toBe('approve_candidate');
  });

  it('records failed when Gemini HTTP fails', async () => {
    geminiReply = () => new Response('nope', { status: 500 });
    const verdict = (await screenSubmission(deps(), 'user1', submission)).idVerification as any;
    expect(verdict.status).toBe('failed');
    expect(verdict.recommendedAction).toBe('manual_review');
    expect(verdict.error).toBe('gemini-http');
  });
});

describe('staffKyc access control and signed URLs', () => {
  const staff = { uid: 'staff1', token: { role: 'staff' } };
  const admin = { uid: 'admin1', token: { admin: true, role: 'admin' } };

  it('allows admin and staff claims and rejects agents, users, and signed-out callers', async () => {
    expect(callerMayReviewKyc({ role: 'staff' })).toBe(true);
    expect(callerMayReviewKyc({ admin: true })).toBe(true);
    expect(callerMayReviewKyc({ role: 'agent' })).toBe(false);
    expect(callerMayReviewKyc({ role: 'partner' })).toBe(false);
    expect((await err(staffKyc(deps(), undefined, undefined, { action: 'getScreening', uid: 'user1' })))?.code).toBe('unauthenticated');
    expect((await err(staffKyc(deps(), 'user1', { role: 'agent' }, { action: 'getScreening', uid: 'user1' })))?.code).toBe('permission-denied');
    expect((await err(staffKyc(deps(), 'user1', {}, { action: 'getDocumentUrls', uid: 'user1' })))?.code).toBe('permission-denied');
  });

  it('lets staff fetch a screening, batch lookup, rescreen, and sign private paths', async () => {
    await screenSubmission(deps(), 'user1', submission);
    const one = await staffKyc(deps(), staff.uid, staff.token, { action: 'getScreening', uid: 'user1' });
    expect((one.screening as any).idVerification.status).toBe('completed');

    const batch = await staffKyc(deps(), admin.uid, admin.token, { action: 'getScreenings', uids: ['user1', 'missing'] });
    expect((batch.screenings as any).user1.idVerification.status).toBe('completed');
    expect((batch.screenings as any).missing).toBeNull();

    const before = geminiCalls;
    await staffKyc(deps(), staff.uid, staff.token, { action: 'rescreen', uid: 'user1', section: 'idVerification' });
    expect(geminiCalls).toBe(before + 1);

    const urls = await staffKyc(deps(), staff.uid, staff.token, { action: 'getDocumentUrls', uid: 'user1' });
    expect((urls.idVerification as any).frontUrl).toContain('X-Goog-Signature=test');
    expect(urls.expiresAt).toBe(1_800_000_000_000 + 5 * 60 * 1000);
    expect(signed.length).toBeGreaterThan(0);
  });

  it('returns a legacy https URL without signing and refuses a private path for another user', async () => {
    await db.doc('kyc_submissions/user1').set({
      ...submission,
      idVerification: {
        ...submission.idVerification,
        frontUrl: 'https://firebasestorage.googleapis.com/v0/b/tranyx-app.firebasestorage.app/o/uploads%2Fuser1%2Fid.png?alt=media&token=abc',
      },
    });
    const urls = await staffKyc(deps(), staff.uid, staff.token, { action: 'getDocumentUrls', uid: 'user1' });
    expect((urls.idVerification as any).frontUrl).toContain('uploads%2Fuser1%2Fid.png');

    await db.doc('kyc_submissions/user1').set({
      ...submission,
      idVerification: { ...submission.idVerification, frontUrl: 'kyc_private/other/id_front_1.png' },
    });
    expect((await err(staffKyc(deps(), staff.uid, staff.token, { action: 'getDocumentUrls', uid: 'user1' })))?.code).toBe('permission-denied');
  });
});

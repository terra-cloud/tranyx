import { createHash } from 'node:crypto';
import { HttpsError } from 'firebase-functions/https';
import type { Firestore } from 'firebase-admin/firestore';
import { GEMINI_MODEL, generateGeminiContent, parseStrictJsonObject, type GeminiDeps, type GeminiInlineImage } from './gemini';
import { sniffImage } from './image_upload';
import { staffRole } from './staff_ops';

/**
 * Automated KYC pre-screening. Results live in Admin-SDK-only `kyc_screenings/{uid}`
 * because `kyc_submissions/{uid}` is owner-writable. A Gemini or parse failure is stored
 * as status failed / manual_review — never a fake high score.
 */

type Doc = Record<string, unknown>;
const asDoc = (v: unknown): Doc => (v && typeof v === 'object' && !Array.isArray(v) ? v as Doc : {});
const str = (v: unknown, max = 400) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const UID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const PRIVATE_PATH_RE = /^kyc_private\/([A-Za-z0-9_-]{1,128})\/([A-Za-z0-9._-]+)$/;
const MAX_IMAGE_BYTES = 7 * 1024 * 1024;
const SIGNED_URL_MS = 5 * 60 * 1000;
const BATCH_CAP = 50;

export const KYC_SECTIONS = ['idVerification', 'backgroundCheck'] as const;
export type KycSection = (typeof KYC_SECTIONS)[number];
export type ScreeningStatus = 'completed' | 'failed';
export type RiskLevel = 'low' | 'medium' | 'high';
export type RecommendedAction = 'approve_candidate' | 'manual_review' | 'reject_candidate';

export interface KycStorageFile {
  download(): Promise<[Buffer] | Buffer[] | Buffer>;
  getSignedUrl(opts: { version: 'v4'; action: 'read'; expires: number }): Promise<[string] | string[]>;
}

export interface KycStorageBucket {
  name: string;
  file(path: string): KycStorageFile;
}

export interface ScreeningDeps {
  db: Firestore;
  bucket: KycStorageBucket;
  gemini: GeminiDeps;
  now: () => number;
  fetchFn?: typeof fetch;
  allowedBuckets?: string[];
}

export interface SectionVerdict {
  status: ScreeningStatus;
  riskLevel: RiskLevel;
  recommendedAction: RecommendedAction;
  confidence: number;
  extracted: { fullName: string; idType: string; idNumber: string; expiryDate: string };
  checks: Record<string, boolean | null>;
  flags: string[];
  summary: string;
  model: string;
  screenedAt: number;
  mediaHash: string;
  error?: string;
}

const FAILED = (mediaHash: string, screenedAt: number, error: string): SectionVerdict => ({
  status: 'failed',
  riskLevel: 'high',
  recommendedAction: 'manual_review',
  confidence: 0,
  extracted: { fullName: '', idType: '', idNumber: '', expiryDate: '' },
  checks: {},
  flags: ['screening_failed'],
  summary: 'Automated screening could not finish. A staff reviewer should inspect the documents.',
  model: GEMINI_MODEL,
  screenedAt,
  mediaHash,
  error,
});

export function callerMayReviewKyc(token: Record<string, unknown> | undefined): boolean {
  const role = staffRole(token, undefined, undefined, true);
  return role === 'admin' || role === 'staff';
}

export function mediaHashForSection(section: KycSection, submission: Doc): string {
  const fullName = str(submission.fullName, 200);
  if (section === 'idVerification') {
    const id = asDoc(submission.idVerification);
    return sha256(JSON.stringify({
      section,
      fullName,
      idType: str(id.idType, 80),
      idNumber: str(id.idNumber, 80),
      front: str(id.frontUrl, 500),
      back: str(id.backUrl, 500),
      selfie: str(id.selfieUrl, 500),
    }));
  }
  const bg = asDoc(submission.backgroundCheck);
  return sha256(JSON.stringify({
    section,
    fullName,
    clearanceType: str(bg.clearanceType, 80),
    clearanceNumber: str(bg.clearanceNumber, 80),
    expiryDate: str(bg.expiryDate, 40),
    document: str(bg.documentUrl, 500),
  }));
}

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

function sectionPresent(section: KycSection, submission: Doc): boolean {
  const block = asDoc(submission[section]);
  if (section === 'idVerification') return !!(str(block.frontUrl, 500) || str(block.selfieUrl, 500) || str(block.idNumber, 80));
  return !!(str(block.documentUrl, 500) || str(block.clearanceNumber, 80));
}

function defaultBuckets(bucketName: string): string[] {
  const names = new Set<string>([
    bucketName,
    'tranyx-app.firebasestorage.app',
    'tranyx-dev.firebasestorage.app',
    'tranyx-uat.firebasestorage.app',
    'tranyx-app.appspot.com',
    'tranyx-dev.appspot.com',
    'tranyx-uat.appspot.com',
  ].filter(Boolean));
  return [...names];
}

/** Host and bucket checks for a legacy public KYC URL. Private IPs, credentials, and foreign hosts fail. */
export function isAllowedLegacyKycUrl(raw: string, buckets: string[]): boolean {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return false;
  }
  if (url.protocol !== 'https:') return false;
  if (url.username || url.password) return false;
  const host = url.hostname.toLowerCase();
  if (host === 'localhost' || host.endsWith('.local') || /^\d+\.\d+\.\d+\.\d+$/.test(host)) return false;
  const allowed = new Set(buckets.map((b) => b.toLowerCase()));
  if (host === 'firebasestorage.googleapis.com') {
    const m = url.pathname.match(/^\/v0\/b\/([^/]+)\/o\//);
    return !!m && allowed.has(decodeURIComponent(m[1]).toLowerCase());
  }
  if (host === 'storage.googleapis.com') {
    const first = url.pathname.split('/').filter(Boolean)[0] ?? '';
    return allowed.has(decodeURIComponent(first).toLowerCase());
  }
  return allowed.has(host);
}

function mimeOf(bytes: Buffer): string | null {
  const kind = sniffImage(bytes);
  return kind ? `image/${kind}` : null;
}

async function downloadPrivate(bucket: KycStorageBucket, path: string): Promise<Buffer> {
  const raw = await bucket.file(path).download();
  const bytes = Array.isArray(raw) ? raw[0] : raw;
  if (!Buffer.isBuffer(bytes) || bytes.length === 0) throw new Error('empty-object');
  if (bytes.length > MAX_IMAGE_BYTES) throw new Error('object-too-large');
  return bytes;
}

async function fetchLegacy(url: string, buckets: string[], fetchFn: typeof fetch): Promise<Buffer> {
  if (!isAllowedLegacyKycUrl(url, buckets)) throw new Error('legacy-url-rejected');
  const res = await fetchFn(url, { method: 'GET', redirect: 'follow' });
  const finalUrl = typeof res.url === 'string' && res.url ? res.url : url;
  if (!isAllowedLegacyKycUrl(finalUrl, buckets)) throw new Error('legacy-redirect-rejected');
  if (!res.ok) throw new Error('legacy-http');
  const buf = Buffer.from(await res.arrayBuffer());
  if (!buf.length) throw new Error('empty-object');
  if (buf.length > MAX_IMAGE_BYTES) throw new Error('object-too-large');
  return buf;
}

export async function loadKycMedia(
  deps: ScreeningDeps, uid: string, ref: string,
): Promise<GeminiInlineImage> {
  const value = str(ref, 800);
  if (!value) throw new Error('missing-media');
  const buckets = deps.allowedBuckets ?? defaultBuckets(deps.bucket.name);
  let bytes: Buffer;
  const privateMatch = value.match(PRIVATE_PATH_RE);
  if (privateMatch) {
    if (privateMatch[1] !== uid) throw new Error('path-owner-mismatch');
    bytes = await downloadPrivate(deps.bucket, value);
  } else if (value.startsWith('https://')) {
    bytes = await fetchLegacy(value, buckets, deps.fetchFn ?? deps.gemini.fetchFn);
    const owner = legacyOwnerUid(value);
    if (owner && owner !== uid) throw new Error('legacy-owner-mismatch');
  } else {
    throw new Error('unsupported-media-ref');
  }
  const mimeType = mimeOf(bytes);
  if (!mimeType) throw new Error('not-an-image');
  return { mimeType, data: bytes.toString('base64') };
}

function legacyOwnerUid(raw: string): string {
  try {
    const url = new URL(raw);
    const decoded = decodeURIComponent(url.pathname);
    const m = decoded.match(/\/uploads\/([A-Za-z0-9_-]{1,128})\//) || decoded.match(/\/o\/uploads\/([A-Za-z0-9_-]{1,128})\//);
    return m ? m[1] : '';
  } catch {
    return '';
  }
}

function asBool(v: unknown): boolean | null {
  if (typeof v === 'boolean') return v;
  if (v === 'true' || v === 'yes') return true;
  if (v === 'false' || v === 'no') return false;
  return null;
}

function asConfidence(v: unknown): number {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v) : NaN;
  if (!Number.isFinite(n)) return 0;
  if (n > 1 && n <= 100) return Math.max(0, Math.min(1, n / 100));
  return Math.max(0, Math.min(1, n));
}

function oneOf<T extends string>(v: unknown, allowed: readonly T[], fallback: T): T {
  return typeof v === 'string' && (allowed as readonly string[]).includes(v) ? v as T : fallback;
}

function namesClose(a: string, b: string): boolean {
  const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  const left = norm(a);
  const right = norm(b);
  if (!left || !right) return false;
  return left === right || left.includes(right) || right.includes(left);
}

function expiredOn(dateStr: string, now: number): boolean | null {
  const m = dateStr.match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (!m) return null;
  const exp = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), 23, 59, 59);
  if (!Number.isFinite(exp)) return null;
  return exp < now;
}

function parseModelVerdict(raw: Doc, section: KycSection, submission: Doc, mediaHash: string, now: number): SectionVerdict {
  const extractedIn = asDoc(raw.extracted);
  const checksIn = asDoc(raw.checks);
  const extracted = {
    fullName: str(extractedIn.fullName ?? extractedIn.name, 200),
    idType: str(extractedIn.idType ?? extractedIn.clearanceType, 80),
    idNumber: str(extractedIn.idNumber ?? extractedIn.clearanceNumber, 80),
    expiryDate: str(extractedIn.expiryDate, 40),
  };
  const flags = Array.isArray(raw.flags) ? raw.flags.map((f) => str(f, 80)).filter(Boolean).slice(0, 20) : [];
  const checks: Record<string, boolean | null> = {
    nameMatch: asBool(checksIn.nameMatch),
    idTypeMatch: asBool(checksIn.idTypeMatch),
    idNumberMatch: asBool(checksIn.idNumberMatch),
    legible: asBool(checksIn.legible),
    notExpired: asBool(checksIn.notExpired),
    faceMatch: section === 'idVerification' ? asBool(checksIn.faceMatch) : null,
    tampering: asBool(checksIn.tampering),
  };

  const submittedName = str(submission.fullName, 200);
  if (extracted.fullName && submittedName) checks.nameMatch = namesClose(extracted.fullName, submittedName);

  if (section === 'idVerification') {
    const id = asDoc(submission.idVerification);
    if (extracted.idType && str(id.idType, 80)) {
      checks.idTypeMatch = namesClose(extracted.idType, str(id.idType, 80));
    }
    if (extracted.idNumber && str(id.idNumber, 80)) {
      checks.idNumberMatch = extracted.idNumber.replace(/\s+/g, '') === str(id.idNumber, 80).replace(/\s+/g, '');
    }
  } else {
    const bg = asDoc(submission.backgroundCheck);
    if (extracted.idType && str(bg.clearanceType, 80)) {
      checks.idTypeMatch = namesClose(extracted.idType, str(bg.clearanceType, 80));
    }
    if (extracted.idNumber && str(bg.clearanceNumber, 80)) {
      checks.idNumberMatch = extracted.idNumber.replace(/\s+/g, '') === str(bg.clearanceNumber, 80).replace(/\s+/g, '');
    }
    const submittedExpiry = str(bg.expiryDate, 40);
    const expiry = extracted.expiryDate || submittedExpiry;
    const isExpired = expiredOn(expiry, now);
    if (isExpired === true) checks.notExpired = false;
    if (isExpired === false && checks.notExpired == null) checks.notExpired = true;
  }

  const idExpiry = expiredOn(extracted.expiryDate, now);
  if (section === 'idVerification' && idExpiry === true) checks.notExpired = false;

  let riskLevel = oneOf(raw.riskLevel, ['low', 'medium', 'high'] as const, 'medium');
  let recommendedAction = oneOf(raw.recommendedAction, ['approve_candidate', 'manual_review', 'reject_candidate'] as const, 'manual_review');
  if (checks.notExpired === false || checks.tampering === true || checks.legible === false) {
    if (recommendedAction === 'approve_candidate') recommendedAction = 'manual_review';
    if (riskLevel === 'low') riskLevel = 'medium';
  }
  if (checks.nameMatch === false || checks.idNumberMatch === false || checks.faceMatch === false) {
    if (recommendedAction === 'approve_candidate') recommendedAction = 'manual_review';
    if (riskLevel === 'low') riskLevel = 'medium';
  }

  return {
    status: 'completed',
    riskLevel,
    recommendedAction,
    confidence: asConfidence(raw.confidence),
    extracted,
    checks,
    flags,
    summary: str(raw.summary, 800) || 'Automated screening finished.',
    model: GEMINI_MODEL,
    screenedAt: now,
    mediaHash,
  };
}

function promptFor(section: KycSection, submission: Doc): { system: string; prompt: string } {
  const system = 'You are a KYC document examiner for Tranyx in the Philippines. Reply with one JSON object only. Do not invent a high confidence score when the image is unreadable. Use null for checks you cannot judge.';
  if (section === 'idVerification') {
    const id = asDoc(submission.idVerification);
    return {
      system,
      prompt: [
        'Screen this government ID submission. Images are attached in order: front, back (if present), selfie holding the ID.',
        `Submitted fullName: ${str(submission.fullName, 200)}`,
        `Submitted idType: ${str(id.idType, 80)}`,
        `Submitted idNumber: ${str(id.idNumber, 80)}`,
        'Return JSON with keys: extracted{fullName,idType,idNumber,expiryDate}, checks{nameMatch,idTypeMatch,idNumberMatch,legible,notExpired,faceMatch,tampering}, flags[], riskLevel (low|medium|high), recommendedAction (approve_candidate|manual_review|reject_candidate), confidence (0-1), summary.',
        'Evaluate blur/glare/legibility, expiration, selfie-to-ID face consistency, field match, and tampering or anomaly signs.',
      ].join('\n'),
    };
  }
  const bg = asDoc(submission.backgroundCheck);
  return {
    system,
    prompt: [
      'Screen this NBI or police clearance document. One image is attached.',
      `Submitted fullName: ${str(submission.fullName, 200)}`,
      `Submitted clearanceType: ${str(bg.clearanceType, 80)}`,
      `Submitted clearanceNumber: ${str(bg.clearanceNumber, 80)}`,
      `Submitted expiryDate: ${str(bg.expiryDate, 40)}`,
      'Return JSON with keys: extracted{fullName,idType,idNumber,expiryDate}, checks{nameMatch,idTypeMatch,idNumberMatch,legible,notExpired,tampering}, flags[], riskLevel (low|medium|high), recommendedAction (approve_candidate|manual_review|reject_candidate), confidence (0-1), summary.',
      'Evaluate blur/glare/legibility, expiration, field match, and tampering or anomaly signs.',
    ].join('\n'),
  };
}

async function imagesForSection(deps: ScreeningDeps, uid: string, section: KycSection, submission: Doc): Promise<GeminiInlineImage[]> {
  if (section === 'idVerification') {
    const id = asDoc(submission.idVerification);
    const refs = [str(id.frontUrl, 800), str(id.backUrl, 800), str(id.selfieUrl, 800)].filter(Boolean);
    if (!str(id.frontUrl, 800) || !str(id.selfieUrl, 800)) throw new Error('missing-media');
    const images: GeminiInlineImage[] = [];
    for (const ref of refs) images.push(await loadKycMedia(deps, uid, ref));
    return images;
  }
  const bg = asDoc(submission.backgroundCheck);
  const docRef = str(bg.documentUrl, 800);
  if (!docRef) throw new Error('missing-media');
  return [await loadKycMedia(deps, uid, docRef)];
}

function publicError(e: unknown): string {
  const msg = e instanceof Error ? e.message : 'screening-failed';
  const known = [
    'missing-media', 'path-owner-mismatch', 'legacy-url-rejected', 'legacy-redirect-rejected',
    'legacy-owner-mismatch', 'unsupported-media-ref', 'not-an-image', 'empty-object',
    'object-too-large', 'legacy-http', 'gemini-http', 'gemini-empty', 'gemini-json',
    'gemini-unconfigured',
  ];
  if (known.includes(msg)) return msg;
  return 'screening-failed';
}

export async function screenSection(
  deps: ScreeningDeps, uid: string, section: KycSection, submission: Doc, opts: { force?: boolean } = {},
): Promise<SectionVerdict> {
  const now = deps.now();
  const mediaHash = mediaHashForSection(section, submission);
  const existing = asDoc((await deps.db.doc(`kyc_screenings/${uid}`).get()).data()?.[section]);
  if (!opts.force && existing.mediaHash === mediaHash && (existing.status === 'completed' || existing.status === 'failed')) {
    return existing as unknown as SectionVerdict;
  }
  if (!deps.gemini.apiKey) {
    const failed = FAILED(mediaHash, now, 'gemini-unconfigured');
    await writeSection(deps, uid, section, failed);
    return failed;
  }
  try {
    const images = await imagesForSection(deps, uid, section, submission);
    const built = promptFor(section, submission);
    const text = await generateGeminiContent(deps.gemini, {
      prompt: built.prompt,
      system: built.system,
      images,
      temperature: 0.1,
      maxOutputTokens: 2048,
      json: true,
    });
    const verdict = parseModelVerdict(parseStrictJsonObject(text), section, submission, mediaHash, now);
    await writeSection(deps, uid, section, verdict);
    return verdict;
  } catch (e) {
    const failed = FAILED(mediaHash, now, publicError(e));
    await writeSection(deps, uid, section, failed);
    return failed;
  }
}

async function writeSection(deps: ScreeningDeps, uid: string, section: KycSection, verdict: SectionVerdict) {
  await deps.db.doc(`kyc_screenings/${uid}`).set({
    uid,
    [section]: verdict,
    updatedAt: deps.now(),
  }, { merge: true });
}

export async function screenSubmission(
  deps: ScreeningDeps, uid: string, submission: Doc | undefined, opts: { force?: boolean; section?: KycSection } = {},
): Promise<Record<string, unknown>> {
  if (!UID_RE.test(uid)) throw new HttpsError('invalid-argument', 'uid is invalid.');
  if (!submission) throw new HttpsError('not-found', 'No KYC submission for this user.');
  const sections = opts.section ? [opts.section] : KYC_SECTIONS.filter((s) => sectionPresent(s, submission));
  const out: Record<string, unknown> = { uid };
  for (const section of sections) {
    out[section] = await screenSection(deps, uid, section, submission, { force: opts.force });
  }
  return out;
}

export async function onKycSubmissionWritten(deps: ScreeningDeps, uid: string, after: Doc | undefined): Promise<void> {
  if (!after || !UID_RE.test(uid)) return;
  try {
    await screenSubmission(deps, uid, after);
  } catch {
    // The user write already succeeded. A screening miss is recorded per section when possible.
  }
}

function requireStaff(callerUid: string | undefined, token: Record<string, unknown> | undefined) {
  if (!callerUid) throw new HttpsError('unauthenticated', 'Sign in to review KYC.');
  if (!callerMayReviewKyc(token)) throw new HttpsError('permission-denied', 'Staff access required.');
}

function parseUid(v: unknown): string {
  const uid = str(v, 128);
  if (!UID_RE.test(uid)) throw new HttpsError('invalid-argument', 'uid is invalid.');
  return uid;
}

async function signedOrLegacy(deps: ScreeningDeps, uid: string, ref: string, expires: number): Promise<string | null> {
  const value = str(ref, 800);
  if (!value) return null;
  const buckets = deps.allowedBuckets ?? defaultBuckets(deps.bucket.name);
  const privateMatch = value.match(PRIVATE_PATH_RE);
  if (privateMatch) {
    if (privateMatch[1] !== uid) throw new HttpsError('permission-denied', 'That document does not belong to this user.');
    const [url] = await deps.bucket.file(value).getSignedUrl({ version: 'v4', action: 'read', expires });
    return url;
  }
  if (value.startsWith('https://') && isAllowedLegacyKycUrl(value, buckets)) return value;
  return null;
}

export async function staffKyc(
  deps: ScreeningDeps,
  callerUid: string | undefined,
  callerToken: Record<string, unknown> | undefined,
  data: unknown,
): Promise<Record<string, unknown>> {
  requireStaff(callerUid, callerToken);
  const d = asDoc(data);
  const action = str(d.action, 40);

  if (action === 'getScreening') {
    const uid = parseUid(d.uid);
    const snap = await deps.db.doc(`kyc_screenings/${uid}`).get();
    return { uid, screening: snap.exists ? snap.data() ?? null : null };
  }

  if (action === 'getScreenings') {
    const raw = Array.isArray(d.uids) ? d.uids : [];
    if (!raw.length) throw new HttpsError('invalid-argument', 'uids must be a non-empty array.');
    if (raw.length > BATCH_CAP) throw new HttpsError('invalid-argument', `uids is limited to ${BATCH_CAP}.`);
    const uids = raw.map(parseUid);
    const screenings: Record<string, unknown> = {};
    await Promise.all(uids.map(async (uid) => {
      const snap = await deps.db.doc(`kyc_screenings/${uid}`).get();
      screenings[uid] = snap.exists ? snap.data() ?? null : null;
    }));
    return { screenings };
  }

  if (action === 'rescreen') {
    const uid = parseUid(d.uid);
    const sectionRaw = str(d.section, 40);
    const section = KYC_SECTIONS.includes(sectionRaw as KycSection) ? sectionRaw as KycSection : undefined;
    if (sectionRaw && !section) throw new HttpsError('invalid-argument', 'section must be idVerification or backgroundCheck.');
    const sub = await deps.db.doc(`kyc_submissions/${uid}`).get();
    if (!sub.exists) throw new HttpsError('not-found', 'No KYC submission for this user.');
    return screenSubmission(deps, uid, sub.data() as Doc, { force: true, section });
  }

  if (action === 'getDocumentUrls') {
    const uid = parseUid(d.uid);
    const sub = await deps.db.doc(`kyc_submissions/${uid}`).get();
    if (!sub.exists) throw new HttpsError('not-found', 'No KYC submission for this user.');
    const dataDoc = sub.data() as Doc;
    const expires = deps.now() + SIGNED_URL_MS;
    const id = asDoc(dataDoc.idVerification);
    const bg = asDoc(dataDoc.backgroundCheck);
    return {
      uid,
      expiresAt: expires,
      idVerification: {
        frontUrl: await signedOrLegacy(deps, uid, str(id.frontUrl, 800), expires),
        backUrl: await signedOrLegacy(deps, uid, str(id.backUrl, 800), expires),
        selfieUrl: await signedOrLegacy(deps, uid, str(id.selfieUrl, 800), expires),
      },
      backgroundCheck: {
        documentUrl: await signedOrLegacy(deps, uid, str(bg.documentUrl, 800), expires),
      },
    };
  }

  throw new HttpsError('invalid-argument', 'Unknown KYC action.');
}

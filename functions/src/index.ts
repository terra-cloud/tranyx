import { initializeApp, cert, getApps } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import { getStorage } from 'firebase-admin/storage';
import { onCall, HttpsError } from 'firebase-functions/https';
import { onDocumentWritten } from 'firebase-functions/v2/firestore';
import { onSchedule } from 'firebase-functions/scheduler';
import * as logger from 'firebase-functions/logger';
import { defineBoolean, defineSecret, defineString } from 'firebase-functions/params';
import { liveRates } from './rates';
import { processCredit, type CreditDeps } from './credit';
import { RpcChainReader } from './solana_chain';
import { Web3SolanaPayer } from './solana';
import { processP2pAction, processWithdrawal, reconcileAll, type Deps } from './withdraw';
import { expireStaleP2p } from './p2p_expire';
import { issueNonce, walletLink, walletSignIn, walletStatus, type WalletAuthDeps } from './wallet_auth';
import { uploadImage } from './image_upload';
import { runGeminiAssist } from './gemini';
import {
  afterJobAction,
  afterWithdrawal,
  evaluateJobAuthenticityAssist,
  runRiskSweep,
  staffRisk as runStaffRisk,
} from './risk';
import { onKycSubmissionWritten, staffKyc as runStaffKyc, type ScreeningDeps } from './kyc_screening';
import { subscribeWithBalance as runSubscribe } from './subscribe';
import { bookingAction as runBookingAction, bookingPartyStatus as runBookingPartyStatus, bookingRequest as runBookingRequest, listingFee as runListingFee, rentalExtension as runRentalExtension } from './booking';
import { submitRentalRating as runSubmitRentalRating } from './ratings';
import { jobAction as runJobAction } from './jobs';
import { staffClaimsOnly, staffOps as runStaffOps } from './staff_ops';
import { syncStaffAccess as runSyncStaffAccess } from './staff_access';
import { attributePartnerRevenue as runAttributePartnerRevenue, partnerAdmin as runPartnerAdmin, partnerDesk as runPartnerDesk } from './partner';
import { awardPoints as runAwardPoints, staffAwardPoints as runStaffAwardPoints } from './points';
import type { MoneyDeps } from './money';

initializeApp();

// Non-secret config: functions/.env.<projectId>. dev = devnet, uat = testnet, prod = mainnet-beta.
// Do not commit an RPC URL that carries an API key.
const SOLANA_RPC_URL = defineString('SOLANA_RPC_URL', { default: 'https://api.devnet.solana.com' });
const SOLANA_USDT_MINT = defineString('SOLANA_USDT_MINT', { default: 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB' });
/** Treasury PUBLIC key (never the secret). Empty = read system_config/treasury. */
const SOLANA_TREASURY_PUBLIC_KEY = defineString('SOLANA_TREASURY_PUBLIC_KEY', { default: '' });
/** Firebase Storage bucket for uploaded images. Default is tranyx-app.firebasestorage.app */
const STORAGE_BUCKET = defineString('STORAGE_BUCKET', { default: 'tranyx-app.firebasestorage.app' });
// App Check is off unless ENFORCE_APP_CHECK=true in functions/.env.<projectId>. Default: false.
// Tokens are project-scoped. tranyx-admin is a separate Firebase project from the workspace
// projects (tranyx-app production web+mobile, tranyx-dev, tranyx-uat). An App Check or Auth
// token registered for the admin project is not proof for a selected workspace target.
// This process does not accept an admin-UI session in place of that target's tokens.
const ENFORCE_APP_CHECK = defineBoolean('ENFORCE_APP_CHECK', { default: false });

/**
 * Treasury key: Secret Manager ONLY. Never in the repo, the client builds, or CI.
 *   firebase functions:secrets:set SOLANA_TREASURY_SECRET_KEY --project <project>
 * Accepts the 64-byte secret key as base58 or as a JSON byte array.
 */
const TREASURY_SECRET = defineSecret('SOLANA_TREASURY_SECRET_KEY');
/** Service account JSON for tranyx-admin-portal. Used only to create the partner Auth user and users doc. */
const ADMIN_PORTAL_SERVICE_ACCOUNT = defineSecret('ADMIN_PORTAL_SERVICE_ACCOUNT');
/** Secret Manager: `firebase functions:secrets:set GEMINI_API_KEY` per project. The web bundle must not contain it. */
const GEMINI_API_KEY = defineSecret('GEMINI_API_KEY');

/** Test hooks: only honoured inside the local Functions emulator, never in a deployed function. */
const isEmulator = () => process.env.FUNCTIONS_EMULATOR === 'true';
const useCreditMocks = () => isEmulator() && process.env.CREDIT_MOCK_SOLANA === '1';
const useWithdrawMocks = () => isEmulator() && process.env.WITHDRAW_MOCK_SOLANA === '1';

function creditDeps(): CreditDeps {
  const mocks = useCreditMocks()
    ? (require('./testing/credit_emulator_mocks') as typeof import('./testing/credit_emulator_mocks'))
    : null;
  return {
    db: getFirestore(),
    chain: mocks ? mocks.mockChain : new RpcChainReader(SOLANA_RPC_URL.value()),
    rates: mocks ? mocks.mockRates : liveRates,
    now: () => Date.now(),
    treasuryPublicKey: mocks ? mocks.MOCK_TREASURY : SOLANA_TREASURY_PUBLIC_KEY.value(),
    usdtMint: SOLANA_USDT_MINT.value(),
  };
}

function withdrawDeps(): Deps {
  const mocks = useWithdrawMocks()
    ? (require('./testing/emulator_mocks') as typeof import('./testing/emulator_mocks'))
    : null;
  return {
    db: getFirestore(),
    rates: mocks ? mocks.mockRates : liveRates,
    payer: () =>
      mocks
        ? mocks.mockPayer
        : new Web3SolanaPayer({
          rpcUrl: SOLANA_RPC_URL.value(),
          secretKey: TREASURY_SECRET.value(),
          usdtMint: SOLANA_USDT_MINT.value(),
        }),
    now: () => Date.now(),
  };
}

/**
 * Credits an on-chain payment (SOL/USDT deposit, SOL subscription) exactly once per signature.
 * Client sends { signature, kind, plan? }; amount, payer, destination and PHP value come from
 * the finalized transaction and server-side rates.
 */
export const creditOnchainPayment = onCall(
  { enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 60, maxInstances: 10, memory: '256MiB' },
  async (req) => {
    try {
      return await processCredit(creditDeps(), req.auth ? { uid: req.auth.uid } : undefined, req.data);
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('creditOnchainPayment failed', {
        detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 300),
      });
      throw new HttpsError('internal', 'The payment could not be processed.');
    }
  },
);

/**
 * Single entry point for withdrawals ('solana' = on-chain payout, 'p2p' = GCash/Maya manual review).
 * Client sends only idempotencyKey, method, amount, coin | p2p{...}. Fee, net, rate, crypto amount,
 * destination wallet and balance are all computed/read server-side.
 */
export const requestWithdrawal = onCall(
  { secrets: [TREASURY_SECRET], enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 120, maxInstances: 10, memory: '256MiB' },
  async (req) => {
    try {
      const result = await processWithdrawal(withdrawDeps(), req.auth ? { uid: req.auth.uid, token: req.auth.token } : undefined, req.data);
      if (req.auth?.uid) await afterWithdrawal({ db: getFirestore(), now: () => Date.now() }, req.auth.uid);
      return result;
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      // Detail stays in Cloud Logging (URLs stripped: RPC urls may carry keys); the caller gets a generic error.
      logger.error('requestWithdrawal failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 300) });
      throw new HttpsError('internal', 'Withdrawal could not be processed.');
    }
  },
);

/**
 * Owner actions on a P2P cashout: { withdrawalId, action: 'cancel' | 'confirm', reason? }.
 * Cancel refunds the held balance in one status-guarded transaction (never twice); confirm records receipt.
 * Not gated by the withdrawal kill switch. The owner can no longer write these docs from the client.
 */
export const updateP2pWithdrawal = onCall(
  { enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 60, maxInstances: 10, memory: '256MiB' },
  async (req) => {
    try {
      return await processP2pAction(withdrawDeps(), req.auth ? { uid: req.auth.uid, token: req.auth.token } : undefined, req.data);
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('updateP2pWithdrawal failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 300) });
      throw new HttpsError('internal', 'The request could not be processed.');
    }
  },
);

/** Settles in-flight transfers from on-chain truth (confirmed -> sent; failed/expired -> refund once). */
export const reconcileWithdrawals = onSchedule(
  { schedule: 'every 5 minutes', timeoutSeconds: 300, maxInstances: 1, secrets: [TREASURY_SECRET, GEMINI_API_KEY] },
  async () => {
    const res = await reconcileAll(withdrawDeps());
    const expired = await expireStaleP2p(withdrawDeps());
    let risk: Record<string, number> = {};
    try {
      risk = await runRiskSweep({
        db: getFirestore(),
        now: () => Date.now(),
        gemini: { apiKey: GEMINI_API_KEY.value(), fetchFn: fetch },
      });
    } catch (e) {
      logger.error('risk sweep failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
    }
    logger.info('reconcileWithdrawals', { ...res, ...expired, risk });
  },
);

// ── Sign-In With Solana (see wallet_auth.ts) ────────────────────────────────────────────────────
/** Hostnames a wallet challenge may be issued for. Set per project in functions/.env.<projectId>. */
const WALLET_AUTH_DOMAINS = defineString('WALLET_AUTH_DOMAINS', { default: 'tranyx.app,dev.tranyx.app,uat.tranyx.app,localhost' });

function walletDeps(): WalletAuthDeps {
  const auth = getAuth();
  return {
    db: getFirestore(),
    auth: { createCustomToken: (uid) => auth.createCustomToken(uid), getUser: (uid) => auth.getUser(uid) },
    now: () => Date.now(),
    allowedDomains: WALLET_AUTH_DOMAINS.value().split(',').map((d) => d.trim()).filter(Boolean),
  };
}

function guard<T>(name: string, run: () => Promise<T>): Promise<T> {
  return run().catch((e) => {
    if (e instanceof HttpsError) throw e;
    logger.error(`${name} failed`, { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 300) });
    throw new HttpsError('internal', 'The wallet request could not be processed.');
  });
}

const walletOpts = { enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 30, maxInstances: 10, memory: '256MiB' as const };

/** Issues a one-time challenge message for a wallet to sign. No sign-in needed (purpose 'signin' or 'link'). */
export const walletAuthNonce = onCall(walletOpts, (req) =>
  guard('walletAuthNonce', () => issueNonce(walletDeps(), req.data, req.rawRequest?.headers?.origin)));

/** Verifies the signed challenge. Existing verified wallet -> Firebase custom token; unknown wallet -> sign-up ticket. */
export const walletAuthSignIn = onCall(walletOpts, (req) =>
  guard('walletAuthSignIn', () => walletSignIn(walletDeps(), req.data)));

/** Links a proven wallet (sign-up ticket or fresh signature) to the signed-in caller. */
export const walletAuthLink = onCall(walletOpts, (req) =>
  guard('walletAuthLink', () => walletLink(walletDeps(), req.auth?.uid, req.data)));

/** Does the caller's profile wallet have a signature proof? { wallet, linked, verified } (the proof doc itself is Admin-only). */
export const walletAuthStatus = onCall(walletOpts, (req) =>
  guard('walletAuthStatus', () => walletStatus(walletDeps(), req.auth?.uid)));

// ── Image upload proxy (see image_upload.ts) ────────────────────────────────────────────────────
/** Signed-in web AI. The key is read from Secret Manager and is not returned to the client. */
export const geminiAssist = onCall(
  { enforceAppCheck: ENFORCE_APP_CHECK, secrets: [GEMINI_API_KEY], timeoutSeconds: 30, maxInstances: 10, memory: '256MiB' },
  async (req) => {
    try {
      const action = req.data && typeof req.data === 'object' ? String((req.data as { action?: unknown }).action ?? '') : '';
      const gemini = { apiKey: GEMINI_API_KEY.value(), fetchFn: fetch };
      if (action === 'evaluateJobAuthenticity') return await evaluateJobAuthenticityAssist(req.auth?.uid, req.data, gemini);
      return await runGeminiAssist(req.auth?.uid, req.data, gemini);
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('geminiAssist failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
      throw new HttpsError('internal', 'The assistant could not answer.');
    }
  },
);

function storageBucket() {
  const bucketName = STORAGE_BUCKET.value() || undefined;
  return bucketName ? getStorage().bucket(bucketName) : getStorage().bucket();
}

function screeningDeps(): ScreeningDeps {
  return {
    db: getFirestore(),
    bucket: storageBucket(),
    gemini: { apiKey: GEMINI_API_KEY.value(), fetchFn: fetch },
    now: () => Date.now(),
    fetchFn: fetch,
  };
}

/** Signed-in users upload a base64 image. Public listings return { url }; KYC returns { path }. */
export const uploadImageProxy = onCall(
  { enforceAppCheck: false, timeoutSeconds: 40, maxInstances: 10, memory: '512MiB' },
  async (req) => {
    try {
      return await uploadImage(
        { db: getFirestore(), bucket: storageBucket(), now: () => Date.now() },
        req.auth?.uid,
        req.data,
      );
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('uploadImageProxy failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
      throw new HttpsError('internal', 'The image could not be uploaded.');
    }
  },
);

/** Pre-screen a KYC submission when the owner writes kyc_submissions/{uid}. Results go to kyc_screenings. */
export const screenKycSubmission = onDocumentWritten(
  { document: 'kyc_submissions/{uid}', secrets: [GEMINI_API_KEY], timeoutSeconds: 120, maxInstances: 5, memory: '512MiB' },
  async (event) => {
    const uid = event.params.uid;
    const after = event.data?.after?.exists ? event.data.after.data() as Record<string, unknown> : undefined;
    try {
      await onKycSubmissionWritten(screeningDeps(), uid, after);
    } catch (e) {
      logger.error('screenKycSubmission failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
    }
  },
);

/**
 * Staff KYC desk: getScreening | getScreenings | rescreen | getDocumentUrls.
 * Reads kyc_screenings and signs private KYC objects. App Check follows ENFORCE_APP_CHECK.
 */
export const staffKyc = onCall(
  { enforceAppCheck: ENFORCE_APP_CHECK, secrets: [GEMINI_API_KEY], timeoutSeconds: 120, maxInstances: 10, memory: '512MiB' },
  async (req) => {
    try {
      return await runStaffKyc(
        screeningDeps(),
        req.auth?.uid,
        req.auth?.token as Record<string, unknown> | undefined,
        req.data,
      );
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('staffKyc failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
      throw new HttpsError('internal', 'The KYC request could not be processed.');
    }
  },
);

// ── Phase 4: balance money callables (subscription, rentals, properties, jobs) ─────────────────
// users/{uid}.tyxBalance and the escrow docs are Admin-SDK only in firestore.rules; clients reach them only here.
const moneyDeps = (): MoneyDeps => ({ db: getFirestore(), now: () => Date.now() });
const moneyOpts = { enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 60, maxInstances: 10, memory: '256MiB' as const };
type MoneyReq = { auth?: { uid: string; token?: unknown } | null; data: unknown };
const caller = (req: MoneyReq) => (req.auth ? { uid: req.auth.uid, token: req.auth.token as Record<string, unknown> } : undefined);

function moneyGuard<T>(name: string, run: () => Promise<T>): Promise<T> {
  return run().catch((e) => {
    if (e instanceof HttpsError) throw e;
    logger.error(`${name} failed`, { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 300) });
    throw new HttpsError('internal', 'The request could not be processed.');
  });
}

/** Hybrid PRO paid from the wallet balance. { idempotencyKey, plan: 'monthly' | 'yearly' }. Price from config/credit. */
export const subscribeWithBalance = onCall(moneyOpts, (req) => moneyGuard('subscribeWithBalance', () => runSubscribe(moneyDeps(), caller(req), req.data)));

/** Vehicle / property booking request: price recomputed from the listing, renter debited, request + escrow created. */
export const bookingRequest = onCall(moneyOpts, (req) => moneyGuard('bookingRequest', () => runBookingRequest(moneyDeps(), caller(req), req.data)));

/** Live KYC badges for the parties on a contract. Does not trust the listing snapshot. */
export const bookingPartyStatus = onCall(moneyOpts, (req) => moneyGuard('bookingPartyStatus', () => runBookingPartyStatus(moneyDeps(), caller(req), req.data)));

/** reject | cancelRequest | revoke | cancelActive | complete on a booking escrow (status-guarded, once). */
export const bookingAction = onCall(moneyOpts, (req) => moneyGuard('bookingAction', () => runBookingAction(moneyDeps(), caller(req), req.data)));

/** Vehicle rental extension: request | autoApprove | approve | reject. Fee = listing hourly rate x hours. */
export const rentalExtension = onCall(moneyOpts, (req) => moneyGuard('rentalExtension', () => runRentalExtension(moneyDeps(), caller(req), req.data)));

/** Host listing fee charge / refund (listingFeeRate is 0 today). */
export const listingFee = onCall(moneyOpts, (req) => moneyGuard('listingFee', () => runListingFee(moneyDeps(), caller(req), req.data)));

/** Completed rental rating. Writes the counterparty average with the Admin SDK. */
export const submitRentalRating = onCall(moneyOpts, (req) => moneyGuard('submitRentalRating', () => runSubmitRentalRating(moneyDeps(), caller(req), req.data)));

/** Gig money: create | accept | complete | cancel | reclaim | delete | releaseHoldbacks. */
export const jobAction = onCall(
  { ...moneyOpts, secrets: [GEMINI_API_KEY] },
  (req) => moneyGuard('jobAction', async () => {
    const result = await runJobAction(moneyDeps(), caller(req), req.data) as Record<string, unknown>;
    const action = req.data && typeof req.data === 'object' ? String((req.data as { action?: unknown }).action ?? '') : '';
    if (req.auth?.uid) {
      await afterJobAction({
        db: getFirestore(),
        now: () => Date.now(),
        gemini: { apiKey: GEMINI_API_KEY.value(), fetchFn: fetch },
      }, action, req.auth.uid, result);
    }
    return result;
  }),
);

/**
 * Staff risk desk: listAlerts | getAlert | resolveAlert.
 * Reads Admin-only risk_alerts. Does not ban users, reject listings, or block withdrawals.
 */
export const staffRisk = onCall(
  { enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 30, maxInstances: 10, memory: '256MiB' },
  async (req) => {
    try {
      return await runStaffRisk(
        { db: getFirestore(), now: () => Date.now() },
        req.auth?.uid,
        req.auth?.token as Record<string, unknown> | undefined,
        req.data,
      );
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('staffRisk failed', { detail: (e instanceof Error ? e.message : String(e)).replace(/https?:\/\/\S+/gi, '[url]').slice(0, 200) });
      throw new HttpsError('internal', 'The risk request could not be processed.');
    }
  },
);

function adminPortalApp() {
  let raw = '';
  try {
    raw = ADMIN_PORTAL_SERVICE_ACCOUNT.value();
  } catch {
    raw = '';
  }
  if (!raw.trim()) {
    throw new HttpsError(
      'failed-precondition',
      'Admin portal provisioning is not configured. Set ADMIN_PORTAL_SERVICE_ACCOUNT for tranyx-admin-portal.',
      { code: 'PORTAL_ACCOUNT_UNAVAILABLE' },
    );
  }
  let creds: { project_id?: string; client_email?: string; private_key?: string };
  try {
    creds = JSON.parse(raw) as { project_id?: string; client_email?: string; private_key?: string };
  } catch {
    throw new HttpsError('failed-precondition', 'Admin portal provisioning is not configured.', { code: 'PORTAL_ACCOUNT_UNAVAILABLE' });
  }
  if (!creds.client_email || !creds.private_key) {
    throw new HttpsError('failed-precondition', 'Admin portal provisioning is not configured.', { code: 'PORTAL_ACCOUNT_UNAVAILABLE' });
  }
  const name = 'tranyx-admin-portal';
  const app = getApps().find((item) => item.name === name) ?? initializeApp({
    credential: cert({
      projectId: creds.project_id || 'tranyx-admin-portal',
      clientEmail: creds.client_email,
      privateKey: creds.private_key,
    }),
    projectId: creds.project_id || 'tranyx-admin-portal',
  }, name);
  const auth = getAuth(app);
  return {
    auth: {
      async getUserByEmail(email: string) {
        const user = await auth.getUserByEmail(email);
        return { uid: user.uid, emailVerified: user.emailVerified };
      },
      async createUser(props: { email: string; password: string; emailVerified: boolean }) {
        const user = await auth.createUser({ email: props.email, password: props.password, emailVerified: false });
        return { uid: user.uid, emailVerified: user.emailVerified };
      },
      async updateUser(uid: string, props: { password?: string }) {
        await auth.updateUser(uid, props.password ? { password: props.password } : {});
      },
      async generateEmailVerificationLink(email: string) {
        return auth.generateEmailVerificationLink(email, { url: 'https://tranyx-admin-portal.web.app/' });
      },
    },
    db: getFirestore(app),
  };
}

/** City partner provisioning, payout approval, and the super-admin overview. Admin claim only. */
export const partnerAdmin = onCall(
  { region: 'us-central1', enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 60, maxInstances: 10, secrets: [ADMIN_PORTAL_SERVICE_ACCOUNT] },
  async (req) => {
    try {
      const action = req.data && typeof req.data === 'object' ? String((req.data as { action?: unknown }).action ?? '') : '';
      const needsPortal = action === 'create' || action === 'setPartnerPassword' || action === 'resendVerification' || action === 'accounts';
      return await runPartnerAdmin({
        callerUid: req.auth?.uid,
        callerToken: req.auth?.token as Record<string, unknown> | undefined,
        data: req.data,
        auth: getAuth(),
        db: getFirestore(),
        portal: needsPortal ? adminPortalApp() : undefined,
      });
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('partnerAdmin failed', { detail: (e instanceof Error ? e.message : String(e)).slice(0, 200) });
      throw new HttpsError('internal', 'The partner request could not be processed.');
    }
  },
);

/** Partner desk reads, masked directory, review, and the partner's own share. Unverified partners are rejected. */
export const partnerDesk = onCall(
  { region: 'us-central1', enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 60, maxInstances: 10, secrets: [ADMIN_PORTAL_SERVICE_ACCOUNT] },
  async (req) => {
    try {
      const action = req.data && typeof req.data === 'object' ? String((req.data as { action?: unknown }).action ?? '') : '';
      return await runPartnerDesk({
        callerUid: req.auth?.uid,
        callerToken: req.auth?.token as Record<string, unknown> | undefined,
        data: req.data,
        db: getFirestore(),
        auth: getAuth(),
        portal: action === 'syncEmailVerified' ? adminPortalApp() : undefined,
      });
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('partnerDesk failed', { detail: (e instanceof Error ? e.message : String(e)).slice(0, 200) });
      throw new HttpsError('internal', 'The partner desk could not be opened.');
    }
  },
);

/** Tags settled rental and gig revenue to an area and writes the monthly payout draft. */
export const attributePartnerRevenue = onSchedule(
  { schedule: 'every 60 minutes', region: 'us-central1', timeoutSeconds: 300, memory: '256MiB' },
  async () => {
    const res = await runAttributePartnerRevenue(getFirestore());
    logger.info('attributePartnerRevenue', res);
  },
);

/** Provision a workspace Auth user and replace their custom claims. Caller authority is the token only. */
export const syncStaffAccess = onCall(
  { region: 'us-central1', enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 30, maxInstances: 10 },
  async (req) => {
    try {
      return await runSyncStaffAccess({
        callerUid: req.auth?.uid,
        callerToken: req.auth?.token as Record<string, unknown> | undefined,
        data: req.data,
        auth: getAuth(),
        db: getFirestore(),
      });
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('syncStaffAccess failed', { detail: (e instanceof Error ? e.message : String(e)).slice(0, 200) });
      throw new HttpsError('internal', 'Staff access could not be synced.');
    }
  },
);

/**
 * Admin grant of quest points. Named amounts come from the server quest table.
 * App Check follows the same enforceAppCheck flag as syncStaffAccess.
 * points_history remains closed to client writes.
 */
export const staffAwardPoints = onCall(
  { region: 'us-central1', enforceAppCheck: ENFORCE_APP_CHECK, timeoutSeconds: 30, maxInstances: 10 },
  async (req) => {
    try {
      return await runStaffAwardPoints({
        callerUid: req.auth?.uid,
        callerToken: req.auth?.token as Record<string, unknown> | undefined,
        data: req.data,
        db: getFirestore(),
      });
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      logger.error('staffAwardPoints failed', { detail: (e instanceof Error ? e.message : String(e)).slice(0, 200) });
      throw new HttpsError('internal', 'Points could not be awarded.');
    }
  },
);

/** Staff / P2P-agent money ops. createManualWithdrawal reuses processWithdrawal (fee, verified wallet, Solana send). */
export const staffOps = onCall(
  { ...moneyOpts, timeoutSeconds: 120, secrets: [TREASURY_SECRET] },
  (req) => moneyGuard('staffOps', () => runStaffOps(moneyDeps(), caller(req), req.data, {
    claimsOnly: staffClaimsOnly(),
    createWithdrawal: (targetUid, data) => processWithdrawal(withdrawDeps(), { uid: targetUid }, data),
  })),
);

/** Quest points for the signed-in user. Amount and eligibility are server-side. */
export const awardPoints = onCall(moneyOpts, (req) => moneyGuard('awardPoints', () => runAwardPoints(moneyDeps(), caller(req), req.data)));

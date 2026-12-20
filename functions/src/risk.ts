import { createHash } from 'node:crypto';
import { HttpsError } from 'firebase-functions/https';
import type { Firestore } from 'firebase-admin/firestore';
import { generateGeminiContent, parseStrictJsonObject, type GeminiDeps } from './gemini';
import { staffRole } from './staff_ops';

/**
 * Phase 2 operational risk. Passive logs become scored alerts for human moderators.
 * Nothing here bans a user, rejects a listing, or blocks a withdrawal.
 * Results live in Admin-SDK-only collections. Clients never read them.
 */

type Doc = Record<string, unknown>;
const asDoc = (v: unknown): Doc => (v && typeof v === 'object' && !Array.isArray(v) ? v as Doc : {});
const str = (v: unknown, max = 400) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const num = (v: unknown, fallback = 0) => {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (v && typeof v === 'object' && typeof (v as { toMillis?: unknown }).toMillis === 'function') {
    const ms = (v as { toMillis: () => number }).toMillis();
    return Number.isFinite(ms) ? ms : fallback;
  }
  return fallback;
};
const ID_RE = /^[A-Za-z0-9_.:-]{1,180}$/;

export const RISK_ALERTS = 'risk_alerts';
export const RISK_STATE = 'risk_state';
export const WITHDRAWAL_ALERTS = 'withdrawal_alerts';

export const HOUR_MS = 3_600_000;
export const DAY_MS = 24 * HOUR_MS;
export const SWEEP_LOOKBACK_MS = 7 * DAY_MS;
export const LISTING_ALERT_SCORE = 70;
export const MEDIUM_SCORE = 40;

export type RiskLevel = 'low' | 'medium' | 'high';
export type ListingKind = 'job' | 'vehicle' | 'property';
export type CheckStatus = 'completed' | 'unavailable';
export type AlertStatus = 'open' | 'resolved';

export interface RiskDeps {
  db: Firestore;
  now: () => number;
  gemini?: GeminiDeps;
}

export interface ListingVerdict {
  status: CheckStatus;
  riskScore: number | null;
  riskLevel: RiskLevel;
  flags: string[];
  summary: string;
  recommendedAction: 'allow' | 'manual_review';
  text: string;
}

export interface ScoredSignal {
  type: string;
  score: number;
  level: RiskLevel;
  subjectType: string;
  subjectId: string;
  uid?: string;
  signals: string[];
  summary: string;
  evidence: Doc;
  windowKey: string;
}

export interface RiskAlert extends ScoredSignal {
  id: string;
  status: AlertStatus;
  createdAt: number;
  updatedAt: number;
  lastSeenAt: number;
  occurrenceCount: number;
}

const OFF_PLATFORM = /\b(telegram|whatsapp|viber|signal)\b|pay\s+(me\s+)?(outside|directly|off[- ]platform)|gcash\s+me|send\s+(the\s+)?payment\s+to/i;
const ADVANCE_FEE = /\b(registration|processing|training|membership|onboarding)\s+fee\b|pay\s+(a\s+)?deposit\s+(first|before)|advance\s+(fee|payment)|send\s+money\s+first/i;
const CRYPTO_LURE = /\b(send|transfer)\s+(usdt|sol|btc|crypto)\b|\bwallet\s+address\b/i;

export function riskLevelFor(score: number): RiskLevel {
  if (score >= 70) return 'high';
  if (score >= MEDIUM_SCORE) return 'medium';
  return 'low';
}

export function alertIdFor(type: string, subjectId: string, windowKey: string): string {
  const raw = `${type}_${subjectId}_${windowKey}`.replace(/[^A-Za-z0-9_.:-]/g, '_').slice(0, 180);
  if (ID_RE.test(raw)) return raw;
  return createHash('sha256').update(`${type}|${subjectId}|${windowKey}`).digest('hex').slice(0, 40);
}

export function listingText(verdict: ListingVerdict): string {
  if (verdict.status === 'unavailable') {
    return 'Automated listing check is unavailable. This listing needs manual review.';
  }
  const score = verdict.riskScore == null ? 'n/a' : `${verdict.riskScore}/100`;
  return `${verdict.summary} Risk score: ${score}. Level: ${verdict.riskLevel}.`;
}

/** Deterministic scam/policy heuristics. Used even when Gemini is down. */
export function heuristicListingRisk(listing: Doc, kind: ListingKind): { score: number; flags: string[] } {
  const title = str(listing.title ?? listing.brand, 200);
  const description = str(listing.description ?? listing.details, 2000);
  const blob = `${title} ${description} ${str(listing.category, 80)}`;
  const flags: string[] = [];
  let score = 0;
  if (OFF_PLATFORM.test(blob)) {
    flags.push('off_platform_contact');
    score += 45;
  }
  if (ADVANCE_FEE.test(blob)) {
    flags.push('advance_fee');
    score += 50;
  }
  if (CRYPTO_LURE.test(blob)) {
    flags.push('crypto_lure');
    score += 40;
  }
  if (kind === 'job') {
    const price = num(listing.pricingValue ?? listing.budget);
    if (price >= 30_000 && description.length < 40) {
      flags.push('thin_high_pay');
      score += 35;
    }
    if (price > 0 && price < 50 && description.length > 80) {
      flags.push('unrealistic_low_pay');
      score += 25;
    }
  } else {
    const daily = num(listing.priceDaily ?? listing.dailyRate);
    if (daily > 0 && daily < 150) {
      flags.push('unrealistic_low_rate');
      score += 30;
    }
    if (daily >= 40_000) {
      flags.push('unrealistic_high_rate');
      score += 25;
    }
  }
  return { score: Math.min(100, score), flags };
}

function unavailableVerdict(heuristic: { score: number; flags: string[] }): ListingVerdict {
  const verdict: ListingVerdict = {
    status: 'unavailable',
    riskScore: heuristic.score > 0 ? heuristic.score : null,
    riskLevel: heuristic.score >= 70 ? 'high' : 'medium',
    flags: [...heuristic.flags, 'check_unavailable'],
    summary: 'Automated listing check could not finish. A moderator should review this listing.',
    recommendedAction: 'manual_review',
    text: '',
  };
  verdict.text = listingText(verdict);
  return verdict;
}

function parseGeminiListing(raw: Doc, heuristic: { score: number; flags: string[] }): ListingVerdict {
  const geminiScore = Math.max(0, Math.min(100, Math.round(num(raw.riskScore, NaN))));
  if (!Number.isFinite(geminiScore) || typeof raw.summary !== 'string') {
    return unavailableVerdict(heuristic);
  }
  const flags = [
    ...heuristic.flags,
    ...(Array.isArray(raw.flags) ? raw.flags.map((f) => str(f, 60)).filter(Boolean) : []),
  ];
  const score = Math.max(heuristic.score, geminiScore);
  const level = riskLevelFor(score);
  const verdict: ListingVerdict = {
    status: 'completed',
    riskScore: score,
    riskLevel: level,
    flags: [...new Set(flags)],
    summary: str(raw.summary, 500) || 'Listing reviewed.',
    recommendedAction: score >= LISTING_ALERT_SCORE || level === 'high' ? 'manual_review' : 'allow',
    text: '',
  };
  verdict.text = listingText(verdict);
  return verdict;
}

export async function evaluateListingRisk(listing: Doc, kind: ListingKind, gemini?: GeminiDeps): Promise<ListingVerdict> {
  const heuristic = heuristicListingRisk(listing, kind);
  if (!gemini?.apiKey) return unavailableVerdict(heuristic);
  const title = str(listing.title ?? `${str(listing.brand, 40)} ${str(listing.model, 40)}`.trim(), 200) || kind;
  const description = str(listing.description ?? listing.details, 2000);
  const price = kind === 'job' ? num(listing.pricingValue ?? listing.budget) : num(listing.priceDaily ?? listing.dailyRate ?? listing.priceMonthly);
  try {
    const text = await generateGeminiContent(gemini, {
      json: true,
      temperature: 0.2,
      maxOutputTokens: 512,
      system: 'You are a Trust & Safety reviewer for Tranyx, a Philippine gig and rental marketplace. Return JSON only with keys riskScore (0-100 integer), riskLevel (low|medium|high), flags (string array), summary (one or two sentences). Flag scams, off-platform payment, advance fees, illegal work, and policy violations. Do not invent a passing score when unsure; use a higher riskScore and say why.',
      prompt: `Kind: ${kind}\nTitle: ${title}\nCategory: ${str(listing.category ?? listing.type, 80)}\nPrice PHP: ${price}\nDescription: ${description || '(none)'}`,
    });
    return parseGeminiListing(parseStrictJsonObject(text), heuristic);
  } catch {
    return unavailableVerdict(heuristic);
  }
}

/** User-facing authenticity check. Never returns a canned passing 9/10. */
export async function evaluateJobAuthenticityAssist(uid: string | undefined, data: unknown, gemini: GeminiDeps): Promise<Record<string, unknown>> {
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in to use the assistant.');
  const job = asDoc(asDoc(data).job);
  const verdict = await evaluateListingRisk(job, 'job', gemini.apiKey ? gemini : undefined);
  return { ...verdict };
}

function listingCollection(kind: ListingKind): string {
  if (kind === 'vehicle') return 'rentals';
  if (kind === 'property') return 'properties';
  return 'jobs';
}

function listingOwner(listing: Doc, kind: ListingKind): string {
  return kind === 'job' ? str(listing.creatorId, 128) : str(listing.hostId, 128);
}

function contentHash(listing: Doc, kind: ListingKind): string {
  return createHash('sha256').update(JSON.stringify({
    kind,
    title: listing.title ?? listing.brand ?? '',
    description: listing.description ?? listing.details ?? '',
    price: listing.pricingValue ?? listing.priceDaily ?? listing.dailyRate ?? listing.priceMonthly ?? 0,
    category: listing.category ?? listing.type ?? '',
  })).digest('hex');
}

export async function screenListing(deps: RiskDeps, kind: ListingKind, listingId: string, listing?: Doc): Promise<ListingVerdict | null> {
  if (!ID_RE.test(listingId)) return null;
  const col = listingCollection(kind);
  const snap = listing ? null : await deps.db.doc(`${col}/${listingId}`).get();
  const data = listing ?? (snap?.exists ? snap.data() as Doc : null);
  if (!data) return null;
  const hash = contentHash(data, kind);
  const stateRef = deps.db.doc(`${RISK_STATE}/listing_${kind}_${listingId}`);
  const prev = await stateRef.get();
  if (prev.exists && prev.get('contentHash') === hash && prev.get('status') === 'completed') {
    return {
      status: 'completed',
      riskScore: num(prev.get('riskScore'), 0),
      riskLevel: (str(prev.get('riskLevel'), 12) as RiskLevel) || 'low',
      flags: Array.isArray(prev.get('flags')) ? prev.get('flags') as string[] : [],
      summary: str(prev.get('summary'), 500),
      recommendedAction: prev.get('recommendedAction') === 'manual_review' ? 'manual_review' : 'allow',
      text: str(prev.get('text'), 600),
    };
  }
  const verdict = await evaluateListingRisk(data, kind, deps.gemini);
  const now = deps.now();
  await stateRef.set({
    kind, listingId, contentHash: hash, screenedAt: now, ...verdict,
  });
  const shouldAlert = verdict.status === 'unavailable' || (verdict.riskScore ?? 0) >= LISTING_ALERT_SCORE || verdict.recommendedAction === 'manual_review';
  if (shouldAlert) {
    const score = verdict.status === 'unavailable' ? Math.max(verdict.riskScore ?? 0, 55) : (verdict.riskScore ?? 55);
    await writeAlert(deps, {
      type: verdict.status === 'unavailable' ? 'listing_check_unavailable' : 'listing_high_risk',
      score,
      level: riskLevelFor(score),
      subjectType: kind,
      subjectId: listingId,
      uid: listingOwner(data, kind) || undefined,
      signals: verdict.flags,
      summary: verdict.summary,
      evidence: { kind, listingId, status: verdict.status, riskScore: verdict.riskScore, flags: verdict.flags },
      windowKey: hash.slice(0, 16),
    });
  }
  return verdict;
}

export async function writeAlert(deps: RiskDeps, signal: ScoredSignal): Promise<{ id: string; created: boolean }> {
  const id = alertIdFor(signal.type, signal.subjectId, signal.windowKey);
  const ref = deps.db.doc(`${RISK_ALERTS}/${id}`);
  const now = deps.now();
  const created = await deps.db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (snap.exists) {
      tx.set(ref, {
        lastSeenAt: now,
        updatedAt: now,
        occurrenceCount: num(snap.get('occurrenceCount'), 1) + 1,
        score: Math.max(num(snap.get('score')), signal.score),
        evidence: signal.evidence,
        summary: signal.summary,
        signals: signal.signals,
      }, { merge: true });
      return false;
    }
    const doc: RiskAlert = {
      ...signal,
      id,
      status: 'open',
      createdAt: now,
      updatedAt: now,
      lastSeenAt: now,
      occurrenceCount: 1,
    };
    tx.set(ref, doc);
    return true;
  });
  if (signal.type.includes('withdraw') || signal.type.startsWith('p2p_')) {
    await deps.db.doc(`${WITHDRAWAL_ALERTS}/${id}`).set({
      type: signal.type,
      score: signal.score,
      level: signal.level,
      uid: signal.uid ?? signal.subjectId,
      summary: signal.summary,
      evidence: signal.evidence,
      createdAt: now,
      resolved: false,
      riskAlertId: id,
    }, { merge: true });
  }
  return { id, created };
}

interface WithdrawalRow {
  id: string;
  uid: string;
  amount: number;
  method: string;
  createdAt: number;
  agentId: string;
  accountNumber: string;
  claimedAt: number;
  status: string;
}

function withdrawalRow(id: string, data: Doc): WithdrawalRow {
  return {
    id,
    uid: str(data.uid ?? data.userId, 128),
    amount: num(data.amount),
    method: str(data.method, 20).toLowerCase() || (str(data.payoutMethod, 20).toLowerCase() === 'solana' ? 'solana' : 'p2p'),
    createdAt: num(data.createdAt),
    agentId: str(data.agentId, 128),
    accountNumber: str(data.accountNumber ?? data.userAccountNumber, 40),
    claimedAt: num(data.claimedAt),
    status: str(data.status, 40),
  };
}

export function scoreRapidWithdrawals(rows: WithdrawalRow[], uid: string, now: number): ScoredSignal | null {
  const mine = rows.filter((r) => r.uid === uid);
  const hour = mine.filter((r) => now - r.createdAt <= HOUR_MS);
  const day = mine.filter((r) => now - r.createdAt <= DAY_MS);
  if (hour.length < 3 && day.length < 5) return null;
  const score = Math.min(95, 45 + hour.length * 12 + Math.max(0, day.length - 4) * 6);
  return {
    type: 'rapid_withdrawals',
    score,
    level: riskLevelFor(score),
    subjectType: 'user',
    subjectId: uid,
    uid,
    signals: [hour.length >= 3 ? 'three_plus_in_one_hour' : 'five_plus_in_one_day'],
    summary: `${uid} made ${hour.length} withdrawal(s) in the last hour and ${day.length} in the last day.`,
    evidence: { hourCount: hour.length, dayCount: day.length, ids: day.map((r) => r.id).slice(0, 20) },
    windowKey: hour.length >= 3 ? `h${Math.floor(now / HOUR_MS)}` : `d${Math.floor(now / DAY_MS)}`,
  };
}

export function scoreStructuredWithdrawals(rows: WithdrawalRow[], uid: string, now: number): ScoredSignal | null {
  const day = rows.filter((r) => r.uid === uid && now - r.createdAt <= DAY_MS);
  if (day.length < 2) return null;
  const amounts = day.map((r) => r.amount);
  const sameAmount = amounts.filter((a) => a === amounts[0]).length >= 2 && amounts[0] > 0;
  const nearCap = amounts.filter((a) => a >= 45_000 && a <= 50_000).length >= 2;
  const split = day.length >= 3 && amounts.every((a) => a > 0 && a < 20_000) && amounts.reduce((s, a) => s + a, 0) >= 40_000;
  const accounts = new Set(day.map((r) => r.accountNumber).filter(Boolean));
  const sameAccount = accounts.size === 1 && day.filter((r) => r.method === 'p2p').length >= 3;
  if (!sameAmount && !nearCap && !split && !sameAccount) return null;
  const signals = [
    sameAmount ? 'repeated_amount' : '',
    nearCap ? 'near_per_request_cap' : '',
    split ? 'split_below_round_threshold' : '',
    sameAccount ? 'same_p2p_account' : '',
  ].filter(Boolean);
  const score = Math.min(92, 50 + signals.length * 10);
  return {
    type: 'structured_withdrawals',
    score,
    level: riskLevelFor(score),
    subjectType: 'user',
    subjectId: uid,
    uid,
    signals,
    summary: `${uid} shows a structured withdrawal pattern (${signals.join(', ')}).`,
    evidence: { amounts, accounts: [...accounts], ids: day.map((r) => r.id).slice(0, 20) },
    windowKey: `d${Math.floor(now / DAY_MS)}`,
  };
}

export function scoreP2pAgentAnomalies(rows: WithdrawalRow[], now: number): ScoredSignal[] {
  const recent = rows.filter((r) => r.method === 'p2p' && r.agentId && now - Math.max(r.claimedAt, r.createdAt) <= DAY_MS);
  const byAgent = new Map<string, WithdrawalRow[]>();
  for (const row of recent) {
    const list = byAgent.get(row.agentId) ?? [];
    list.push(row);
    byAgent.set(row.agentId, list);
  }
  const out: ScoredSignal[] = [];
  for (const [agentId, list] of byAgent) {
    const hour = list.filter((r) => now - Math.max(r.claimedAt, r.createdAt) <= HOUR_MS);
    const users = new Map<string, number>();
    for (const row of list) users.set(row.uid, (users.get(row.uid) ?? 0) + 1);
    const repeatPair = [...users.entries()].find(([, n]) => n >= 3);
    if (hour.length < 6 && !repeatPair) continue;
    const signals = [
      hour.length >= 6 ? 'agent_claim_burst' : '',
      repeatPair ? 'repeat_agent_user_pair' : '',
    ].filter(Boolean);
    const score = Math.min(90, 48 + hour.length * 5 + (repeatPair ? 15 : 0));
    out.push({
      type: 'p2p_agent_anomaly',
      score,
      level: riskLevelFor(score),
      subjectType: 'agent',
      subjectId: agentId,
      uid: repeatPair?.[0],
      signals,
      summary: `P2P agent ${agentId} claimed ${list.length} cashout(s) in 24h` + (repeatPair ? `, including ${repeatPair[1]} for ${repeatPair[0]}` : '') + '.',
      evidence: { hourCount: hour.length, dayCount: list.length, pair: repeatPair ?? null, ids: list.map((r) => r.id).slice(0, 20) },
      windowKey: `d${Math.floor(now / DAY_MS)}`,
    });
  }
  return out;
}

export function scoreCancellationSpike(logs: Doc[], employerId: string, now: number): ScoredSignal | null {
  const mine = logs.filter((l) => str(l.cancelledBy, 128) === employerId && now - num(l.timestamp) <= DAY_MS);
  const cancels = mine.filter((l) => str(l.action, 40) !== 'RECLAIM_INACTIVE_JOB');
  if (cancels.length < 3) return null;
  const score = Math.min(88, 40 + cancels.length * 10);
  return {
    type: 'cancellation_spike',
    score,
    level: riskLevelFor(score),
    subjectType: 'user',
    subjectId: employerId,
    uid: employerId,
    signals: ['repeat_cancellations_24h'],
    summary: `${employerId} cancelled ${cancels.length} gig(s) in 24 hours.`,
    evidence: { count: cancels.length, jobIds: cancels.map((l) => str(l.jobId, 128)).slice(0, 20) },
    windowKey: `d${Math.floor(now / DAY_MS)}`,
  };
}

export function scoreAbandonmentSpike(logs: Doc[], workerOrEmployer: string, abandonedJobs: number, now: number): ScoredSignal | null {
  const reclaims = logs.filter((l) => str(l.action, 40) === 'RECLAIM_INACTIVE_JOB' && now - num(l.timestamp) <= 7 * DAY_MS
    && (str(l.cancelledBy, 128) === workerOrEmployer || str(l.acceptedApplicantId, 128) === workerOrEmployer));
  if (reclaims.length < 2 && abandonedJobs < 3) return null;
  const score = Math.min(90, 42 + reclaims.length * 12 + Math.max(0, abandonedJobs - 2) * 8);
  return {
    type: 'abandonment_spike',
    score,
    level: riskLevelFor(score),
    subjectType: 'user',
    subjectId: workerOrEmployer,
    uid: workerOrEmployer,
    signals: [reclaims.length >= 2 ? 'repeat_reclaims_7d' : 'abandoned_jobs_count'],
    summary: `${workerOrEmployer} has ${abandonedJobs} abandoned gig(s) and ${reclaims.length} reclaim(s) in 7 days.`,
    evidence: { abandonedJobs, reclaimCount: reclaims.length },
    windowKey: `w${Math.floor(now / (7 * DAY_MS))}`,
  };
}

export function scoreReportBurst(reports: Doc[], now: number): ScoredSignal[] {
  const recent = reports.filter((r) => now - num(r.createdAt) <= DAY_MS);
  const byReported = new Map<string, Doc[]>();
  for (const row of recent) {
    const id = str(row.reportedId, 128);
    if (!id) continue;
    const list = byReported.get(id) ?? [];
    list.push(row);
    byReported.set(id, list);
  }
  const out: ScoredSignal[] = [];
  if (recent.length >= 8) {
    const score = Math.min(90, 50 + recent.length * 3);
    out.push({
      type: 'report_burst',
      score,
      level: riskLevelFor(score),
      subjectType: 'platform',
      subjectId: 'reports',
      signals: ['platform_report_burst_24h'],
      summary: `${recent.length} job reports were filed in 24 hours.`,
      evidence: { count: recent.length },
      windowKey: `d${Math.floor(now / DAY_MS)}`,
    });
  }
  for (const [reportedId, list] of byReported) {
    if (list.length < 3) continue;
    const score = Math.min(92, 50 + list.length * 10);
    out.push({
      type: 'report_burst',
      score,
      level: riskLevelFor(score),
      subjectType: 'user',
      subjectId: reportedId,
      uid: reportedId,
      signals: ['repeat_reports_against_user'],
      summary: `${reportedId} received ${list.length} report(s) in 24 hours.`,
      evidence: { count: list.length, jobIds: list.map((r) => str(r.jobId, 128)).slice(0, 20) },
      windowKey: `d${Math.floor(now / DAY_MS)}`,
    });
  }
  return out;
}

export function scoreDisputeBurst(disputes: Doc[], now: number): ScoredSignal[] {
  const recent = disputes.filter((d) => now - num(d.createdAt) <= 7 * DAY_MS);
  const counts = new Map<string, number>();
  for (const row of recent) {
    for (const key of ['openedBy', 'employerId', 'acceptedNyxianId']) {
      const id = str(row[key], 128);
      if (id) counts.set(id, (counts.get(id) ?? 0) + 1);
    }
  }
  const out: ScoredSignal[] = [];
  for (const [uid, count] of counts) {
    if (count < 3) continue;
    const score = Math.min(88, 44 + count * 10);
    out.push({
      type: 'dispute_burst',
      score,
      level: riskLevelFor(score),
      subjectType: 'user',
      subjectId: uid,
      uid,
      signals: ['repeat_disputes_7d'],
      summary: `${uid} is on ${count} dispute(s) opened in 7 days.`,
      evidence: { count },
      windowKey: `w${Math.floor(now / (7 * DAY_MS))}`,
    });
  }
  return out;
}

async function recentDocs(db: Firestore, collection: string, field: string, cutoff: number, limit: number): Promise<Array<{ id: string; data: Doc }>> {
  // Client reports may store createdAt as a Timestamp. A numeric range query would miss those rows.
  const snap = await db.collection(collection).limit(Math.max(limit, 300)).get();
  return snap.docs
    .map((d) => ({ id: d.id, data: d.data() as Doc }))
    .filter((d) => num(d.data[field]) >= cutoff)
    .slice(0, limit);
}

async function emit(deps: RiskDeps, signal: ScoredSignal | null | undefined): Promise<number> {
  if (!signal || signal.score < MEDIUM_SCORE) return 0;
  await writeAlert(deps, signal);
  return 1;
}

export async function inspectWithdrawals(deps: RiskDeps, uid?: string): Promise<number> {
  const now = deps.now();
  const rows = (await recentDocs(deps.db, 'withdrawal_requests', 'createdAt', now - SWEEP_LOOKBACK_MS, 300))
    .map((d) => withdrawalRow(d.id, d.data));
  const uids = uid ? [uid] : [...new Set(rows.map((r) => r.uid).filter(Boolean))];
  let alerts = 0;
  for (const id of uids) {
    alerts += await emit(deps, scoreRapidWithdrawals(rows, id, now));
    alerts += await emit(deps, scoreStructuredWithdrawals(rows, id, now));
  }
  for (const signal of scoreP2pAgentAnomalies(rows, now)) alerts += await emit(deps, signal);
  return alerts;
}

export async function inspectCancellations(deps: RiskDeps, employerId?: string): Promise<number> {
  const now = deps.now();
  const logs = (await recentDocs(deps.db, 'job_cancellation_logs', 'timestamp', now - SWEEP_LOOKBACK_MS, 300)).map((d) => d.data);
  const employers = employerId ? [employerId] : [...new Set(logs.map((l) => str(l.cancelledBy, 128)).filter(Boolean))];
  const workers = employerId
    ? [...new Set(logs.filter((l) => str(l.cancelledBy, 128) === employerId).map((l) => str(l.acceptedApplicantId, 128)).filter(Boolean))]
    : [...new Set(logs.map((l) => str(l.acceptedApplicantId, 128)).filter(Boolean))];
  let alerts = 0;
  for (const id of employers) {
    alerts += await emit(deps, scoreCancellationSpike(logs, id, now));
    const user = await deps.db.doc(`users/${id}`).get();
    alerts += await emit(deps, scoreAbandonmentSpike(logs, id, num(user.get('abandonedJobs')), now));
  }
  for (const workerId of workers) {
    const worker = await deps.db.doc(`users/${workerId}`).get();
    alerts += await emit(deps, scoreAbandonmentSpike(logs, workerId, num(worker.get('abandonedJobs')), now));
  }
  return alerts;
}

export async function inspectReportsAndDisputes(deps: RiskDeps): Promise<number> {
  const now = deps.now();
  const reports = (await recentDocs(deps.db, 'reports', 'createdAt', now - DAY_MS, 300)).map((d) => d.data);
  const disputes = (await recentDocs(deps.db, 'disputes', 'createdAt', now - 7 * DAY_MS, 300)).map((d) => d.data);
  let alerts = 0;
  for (const signal of scoreReportBurst(reports, now)) alerts += await emit(deps, signal);
  for (const signal of scoreDisputeBurst(disputes, now)) alerts += await emit(deps, signal);
  return alerts;
}

export async function screenRecentListings(deps: RiskDeps): Promise<number> {
  const now = deps.now();
  const cutoff = now - 2 * DAY_MS;
  let screened = 0;
  const groups: Array<{ kind: ListingKind; collection: string }> = [
    { kind: 'job', collection: 'jobs' },
    { kind: 'vehicle', collection: 'rentals' },
    { kind: 'property', collection: 'properties' },
  ];
  for (const group of groups) {
    const docs = await recentDocs(deps.db, group.collection, 'createdAt', cutoff, 40);
    for (const doc of docs) {
      await screenListing(deps, group.kind, doc.id, doc.data);
      screened += 1;
    }
  }
  return screened;
}

/** Called from the existing 5-minute withdrawal reconciler. No new trigger. */
export async function runRiskSweep(deps: RiskDeps): Promise<Record<string, number>> {
  const withdrawals = await inspectWithdrawals(deps);
  const cancellations = await inspectCancellations(deps);
  const reports = await inspectReportsAndDisputes(deps);
  const listings = await screenRecentListings(deps);
  return { withdrawals, cancellations, reports, listings };
}

export async function afterWithdrawal(deps: RiskDeps, uid: string): Promise<void> {
  try {
    await inspectWithdrawals(deps, uid);
  } catch {
    // Withdrawal already succeeded. Risk is advisory.
  }
}

export async function afterJobAction(deps: RiskDeps, action: string, uid: string, result: Record<string, unknown>): Promise<void> {
  try {
    if (action === 'create' && typeof result.jobId === 'string') {
      await screenListing(deps, 'job', result.jobId);
    }
    if (action === 'cancel' || action === 'reclaim' || action === 'delete') {
      await inspectCancellations(deps, uid);
    }
  } catch {
    // Gig money movement already succeeded. Risk is advisory.
  }
}

function requireStaff(callerUid: string | undefined, token: Record<string, unknown> | undefined) {
  if (!callerUid) throw new HttpsError('unauthenticated', 'Sign in to review risk alerts.');
  const role = staffRole(token, undefined, undefined, true);
  if (role !== 'admin' && role !== 'staff') throw new HttpsError('permission-denied', 'Staff access required.');
}

function parseAlertId(v: unknown): string {
  const id = str(v, 180);
  if (!ID_RE.test(id)) throw new HttpsError('invalid-argument', 'alertId is invalid.');
  return id;
}

/**
 * Staff / admin risk desk.
 *   listAlerts  { status?: 'open'|'resolved'|'all', type?: string, limit?: number }
 *   getAlert    { alertId }
 *   resolveAlert { alertId, note?: string }
 * Agents and ordinary users are denied. Resolving an alert does not ban or refund anyone.
 */
export async function staffRisk(
  deps: RiskDeps,
  callerUid: string | undefined,
  callerToken: Record<string, unknown> | undefined,
  data: unknown,
): Promise<Record<string, unknown>> {
  requireStaff(callerUid, callerToken);
  const d = asDoc(data);
  const action = str(d.action, 40);

  if (action === 'listAlerts') {
    const status = str(d.status, 20) || 'open';
    if (!['open', 'resolved', 'all'].includes(status)) throw new HttpsError('invalid-argument', 'status must be open, resolved, or all.');
    const type = str(d.type, 40);
    const limit = Math.min(100, Math.max(1, Math.round(num(d.limit, 50))));
    const snap = await deps.db.collection(RISK_ALERTS).limit(200).get();
    const alerts = snap.docs
      .map((doc) => doc.data() as RiskAlert)
      .filter((a) => (status === 'all' || a.status === status) && (!type || a.type === type))
      .sort((a, b) => num(b.updatedAt) - num(a.updatedAt))
      .slice(0, limit);
    return { alerts };
  }

  if (action === 'getAlert') {
    const alertId = parseAlertId(d.alertId);
    const snap = await deps.db.doc(`${RISK_ALERTS}/${alertId}`).get();
    if (!snap.exists) throw new HttpsError('not-found', 'Alert not found.');
    return { alert: snap.data() };
  }

  if (action === 'resolveAlert') {
    const alertId = parseAlertId(d.alertId);
    const ref = deps.db.doc(`${RISK_ALERTS}/${alertId}`);
    const snap = await ref.get();
    if (!snap.exists) throw new HttpsError('not-found', 'Alert not found.');
    const now = deps.now();
    const patch = {
      status: 'resolved' as const,
      resolvedAt: now,
      resolvedBy: callerUid,
      resolveNote: str(d.note, 500),
      updatedAt: now,
    };
    await ref.set(patch, { merge: true });
    const withdrawal = await deps.db.doc(`${WITHDRAWAL_ALERTS}/${alertId}`).get();
    if (withdrawal.exists) await withdrawal.ref.set({ resolved: true, resolvedAt: now }, { merge: true });
    return { ok: true, alertId, status: 'resolved' };
  }

  throw new HttpsError('invalid-argument', 'Unknown risk action.');
}

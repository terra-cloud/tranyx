import { beforeEach, describe, expect, it } from 'vitest';
import { getApps, initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import {
  afterJobAction,
  evaluateJobAuthenticityAssist,
  evaluateListingRisk,
  heuristicListingRisk,
  inspectCancellations,
  inspectReportsAndDisputes,
  inspectWithdrawals,
  scoreCancellationSpike,
  scoreP2pAgentAnomalies,
  scoreRapidWithdrawals,
  scoreReportBurst,
  scoreStructuredWithdrawals,
  screenListing,
  staffRisk,
  writeAlert,
  type RiskDeps,
} from '../src/risk';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8189';
if (!getApps().length) initializeApp({ projectId: 'demo-tranyx' });
const db = getFirestore();
const NOW = 1_800_000_000_000;
const err = async (p: Promise<unknown>) => p.then(() => null, (e: { code?: string; message?: string }) => e);

async function clearAll() {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/demo-tranyx/databases/(default)/documents`, { method: 'DELETE' });
}

let geminiReply: () => Response = () => new Response(JSON.stringify({
  candidates: [{ content: { parts: [{ text: JSON.stringify({
    riskScore: 18, riskLevel: 'low', flags: [], summary: 'Ordinary cleaning gig with a local rate.',
  }) }] } }],
}), { status: 200 });

const gemini = {
  apiKey: 'DUMMY_GEMINI_KEY',
  fetchFn: (async () => geminiReply()) as typeof fetch,
};

const deps = (): RiskDeps => ({ db, now: () => NOW, gemini });

beforeEach(async () => {
  await clearAll();
  geminiReply = () => new Response(JSON.stringify({
    candidates: [{ content: { parts: [{ text: JSON.stringify({
      riskScore: 18, riskLevel: 'low', flags: [], summary: 'Ordinary cleaning gig with a local rate.',
    }) }] } }],
  }), { status: 200 });
});

describe('listing risk scoring and failure fallbacks', () => {
  it('flags off-platform payment language without needing Gemini', () => {
    const hit = heuristicListingRisk({
      title: 'Easy money',
      description: 'Message me on Telegram and pay me directly outside the app.',
      pricingValue: 800,
    }, 'job');
    expect(hit.flags).toContain('off_platform_contact');
    expect(hit.score).toBeGreaterThanOrEqual(40);
  });

  it('returns a structured completed verdict from Gemini JSON', async () => {
    const verdict = await evaluateListingRisk({
      title: 'Fix sink', description: 'Replace the kitchen faucet this afternoon.', pricingValue: 800, category: 'Plumbing',
    }, 'job', gemini);
    expect(verdict.status).toBe('completed');
    expect(verdict.riskScore).toBe(18);
    expect(verdict.text).toContain('Risk score: 18/100');
    expect(verdict.text).not.toContain('9/10');
  });

  it('reports unavailable / manual review when Gemini fails, and never invents 9/10', async () => {
    geminiReply = () => new Response('nope', { status: 500 });
    const verdict = await evaluateListingRisk({
      title: 'Fix sink', description: 'Replace the kitchen faucet this afternoon.', pricingValue: 800,
    }, 'job', gemini);
    expect(verdict.status).toBe('unavailable');
    expect(verdict.recommendedAction).toBe('manual_review');
    expect(verdict.riskScore).toBeNull();
    expect(verdict.text).toMatch(/unavailable/i);
    expect(verdict.text).not.toContain('9/10');
    const assist = await evaluateJobAuthenticityAssist('u1', { job: { title: 'Fix sink', pricingValue: 800 } }, gemini);
    expect(assist.status).toBe('unavailable');
    expect(String(assist.text)).not.toContain('Authenticity Score: 9/10');
  });

  it('keeps heuristic flags when Gemini is down', async () => {
    geminiReply = () => new Response('nope', { status: 500 });
    const verdict = await evaluateListingRisk({
      title: 'Hiring', description: 'Pay a registration fee first, then we start.', pricingValue: 500,
    }, 'job', gemini);
    expect(verdict.status).toBe('unavailable');
    expect(verdict.flags).toContain('advance_fee');
    expect(verdict.riskScore).toBeGreaterThan(0);
  });
});

describe('operational signal scoring', () => {
  const row = (over: Record<string, unknown>) => ({
    id: 'w1', uid: 'u1', amount: 1000, method: 'solana', createdAt: NOW - 1000, agentId: '', accountNumber: '', claimedAt: 0, status: 'Pending',
    ...over,
  });

  it('scores rapid withdrawals', () => {
    const rows = [1, 2, 3].map((n) => row({ id: `w${n}`, createdAt: NOW - n * 60_000 }));
    const signal = scoreRapidWithdrawals(rows as any, 'u1', NOW);
    expect(signal?.type).toBe('rapid_withdrawals');
    expect(signal!.score).toBeGreaterThanOrEqual(40);
  });

  it('scores structured near-cap withdrawals', () => {
    const rows = [
      row({ id: 'a', amount: 49_000 }),
      row({ id: 'b', amount: 48_500, createdAt: NOW - 2000 }),
    ];
    const signal = scoreStructuredWithdrawals(rows as any, 'u1', NOW);
    expect(signal?.signals).toContain('near_per_request_cap');
  });

  it('scores a P2P agent claim burst', () => {
    const rows = Array.from({ length: 6 }, (_, i) => row({
      id: `p${i}`, method: 'p2p', agentId: 'agent1', claimedAt: NOW - i * 1000, uid: `user${i}`,
    }));
    const signals = scoreP2pAgentAnomalies(rows as any, NOW);
    expect(signals[0]?.type).toBe('p2p_agent_anomaly');
    expect(signals[0]?.signals).toContain('agent_claim_burst');
  });

  it('scores cancellation and report bursts', () => {
    const logs = [1, 2, 3].map((n) => ({ cancelledBy: 'emp', action: 'UNILATERAL_CANCEL', jobId: `j${n}`, timestamp: NOW - n * 1000 }));
    expect(scoreCancellationSpike(logs, 'emp', NOW)?.type).toBe('cancellation_spike');
    const reports = [1, 2, 3].map((n) => ({ reportedId: 'bad', jobId: `j${n}`, createdAt: NOW - n * 1000 }));
    expect(scoreReportBurst(reports, NOW).some((s) => s.subjectId === 'bad')).toBe(true);
  });
});

describe('alert writes, suppression, and sweep hooks', () => {
  it('suppresses a duplicate open alert and increments occurrenceCount', async () => {
    const signal = scoreRapidWithdrawals([
      { id: 'w1', uid: 'u1', amount: 1000, method: 'solana', createdAt: NOW - 1000, agentId: '', accountNumber: '', claimedAt: 0, status: 'Pending' },
      { id: 'w2', uid: 'u1', amount: 1000, method: 'solana', createdAt: NOW - 2000, agentId: '', accountNumber: '', claimedAt: 0, status: 'Pending' },
      { id: 'w3', uid: 'u1', amount: 1000, method: 'solana', createdAt: NOW - 3000, agentId: '', accountNumber: '', claimedAt: 0, status: 'Pending' },
    ], 'u1', NOW)!;
    const first = await writeAlert(deps(), signal);
    const second = await writeAlert(deps(), signal);
    expect(first.created).toBe(true);
    expect(second.created).toBe(false);
    expect(second.id).toBe(first.id);
    const snap = await db.doc(`risk_alerts/${first.id}`).get();
    expect(snap.get('occurrenceCount')).toBe(2);
    expect(snap.get('status')).toBe('open');
    const withdrawal = await db.doc(`withdrawal_alerts/${first.id}`).get();
    expect(withdrawal.exists).toBe(true);
  });

  it('writes a high-risk listing alert and does not reject the listing', async () => {
    geminiReply = () => new Response(JSON.stringify({
      candidates: [{ content: { parts: [{ text: JSON.stringify({
        riskScore: 88, riskLevel: 'high', flags: ['advance_fee'], summary: 'Asks for an upfront fee.',
      }) }] } }],
    }), { status: 200 });
    await db.doc('jobs/jb1').set({ creatorId: 'emp', title: 'Easy cash', description: 'Pay a registration fee first.', pricingValue: 900, createdAt: NOW, status: 'Open' });
    const verdict = await screenListing(deps(), 'job', 'jb1');
    expect(verdict?.recommendedAction).toBe('manual_review');
    expect((await db.doc('jobs/jb1').get()).get('status')).toBe('Open');
    const alerts = await db.collection('risk_alerts').get();
    expect(alerts.size).toBe(1);
    expect(alerts.docs[0].get('type')).toBe('listing_high_risk');
  });

  it('records an unavailable listing check instead of a passing score', async () => {
    geminiReply = () => new Response('nope', { status: 503 });
    await db.doc('rentals/v1').set({ hostId: 'host', brand: 'Toyota', model: 'Vios', description: 'Clean daily rental', priceDaily: 1800, createdAt: NOW });
    const verdict = await screenListing(deps(), 'vehicle', 'v1');
    expect(verdict?.status).toBe('unavailable');
    const alerts = await db.collection('risk_alerts').get();
    expect(alerts.docs[0].get('type')).toBe('listing_check_unavailable');
    expect(alerts.docs[0].get('score')).not.toBe(90);
  });

  it('inspects seeded withdrawal, cancellation, and report logs', async () => {
    for (const n of [1, 2, 3]) {
      await db.doc(`withdrawal_requests/w${n}`).set({ uid: 'u1', amount: 2000, method: 'solana', createdAt: NOW - n * 1000 });
      await db.doc(`job_cancellation_logs/c${n}`).set({ cancelledBy: 'emp', action: 'UNILATERAL_CANCEL', jobId: `j${n}`, timestamp: NOW - n * 1000 });
      await db.doc(`reports/j${n}_r${n}`).set({ reportedId: 'bad', reporterId: `r${n}`, jobId: `j${n}`, createdAt: NOW - n * 1000 });
    }
    await db.doc('users/emp').set({ abandonedJobs: 0 });
    expect(await inspectWithdrawals(deps(), 'u1')).toBeGreaterThan(0);
    expect(await inspectCancellations(deps(), 'emp')).toBeGreaterThan(0);
    expect(await inspectReportsAndDisputes(deps())).toBeGreaterThan(0);
  });

  it('afterJobAction screens a created gig and leaves money results unchanged', async () => {
    await db.doc('jobs/jb9').set({ creatorId: 'emp', title: 'Fix sink', description: 'Replace a faucet.', pricingValue: 800, createdAt: NOW, status: 'Open' });
    await afterJobAction(deps(), 'create', 'emp', { ok: true, jobId: 'jb9' });
    expect((await db.doc('risk_state/listing_job_jb9').get()).exists).toBe(true);
    expect((await db.doc('jobs/jb9').get()).get('status')).toBe('Open');
  });
});

describe('staffRisk authorization', () => {
  const staff = { uid: 'staff1', token: { role: 'staff' } };
  const admin = { uid: 'admin1', token: { admin: true } };

  it('rejects signed-out, ordinary, and agent callers', async () => {
    expect((await err(staffRisk(deps(), undefined, undefined, { action: 'listAlerts' })))?.code).toBe('unauthenticated');
    expect((await err(staffRisk(deps(), 'u1', { role: 'user' }, { action: 'listAlerts' })))?.code).toBe('permission-denied');
    expect((await err(staffRisk(deps(), 'agent1', { role: 'agent' }, { action: 'listAlerts' })))?.code).toBe('permission-denied');
    expect((await err(staffRisk(deps(), 'agent1', { p2pAgent: true }, { action: 'getAlert', alertId: 'x' })))?.code).toBe('permission-denied');
  });

  it('lets staff list and resolve an alert without banning anyone', async () => {
    await db.doc('users/u1').set({ banned: false, tyxBalance: 10 });
    const signal = scoreCancellationSpike([
      { cancelledBy: 'u1', action: 'UNILATERAL_CANCEL', jobId: 'j1', timestamp: NOW },
      { cancelledBy: 'u1', action: 'UNILATERAL_CANCEL', jobId: 'j2', timestamp: NOW },
      { cancelledBy: 'u1', action: 'UNILATERAL_CANCEL', jobId: 'j3', timestamp: NOW },
    ], 'u1', NOW)!;
    const written = await writeAlert(deps(), signal);
    const listed = await staffRisk(deps(), staff.uid, staff.token, { action: 'listAlerts' });
    expect((listed.alerts as unknown[]).length).toBe(1);
    const one = await staffRisk(deps(), admin.uid, admin.token, { action: 'getAlert', alertId: written.id });
    expect((one.alert as { id: string }).id).toBe(written.id);
    const resolved = await staffRisk(deps(), staff.uid, staff.token, { action: 'resolveAlert', alertId: written.id, note: 'reviewed' });
    expect(resolved).toMatchObject({ ok: true, status: 'resolved' });
    expect((await db.doc('users/u1').get()).get('banned')).toBe(false);
    expect((await db.doc(`risk_alerts/${written.id}`).get()).get('status')).toBe('resolved');
  });
});

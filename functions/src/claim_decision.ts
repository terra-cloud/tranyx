/**
 * Whether an agent may claim a P2P cashout. The admin queue shows the same rule.
 *
 * A queued status (including PENDING_REVIEW, which older clients saved and the
 * queue labels "WAITING AGENT") is claimable. An agentId left on that status is
 * not a claim: a failed or abandoned attempt must not keep the request locked.
 * The block fires only when the status itself says another agent holds it.
 * Callers apply this inside one Firestore transaction so two agents cannot both win.
 */

export const CLAIMABLE = ['WAITING_FOR_AGENT', 'PENDING_REVIEW', 'REQUESTED', 'OPEN', 'PENDING'] as const;
const ACTIVE_CLAIM = ['AWAITING_AGENT_PAYMENT', 'CLAIMED', 'IN_PROGRESS'] as const;

export type ClaimDecision = 'claim' | 'already-mine' | 'claimed-by-other' | 'not-claimable';

function text(value: unknown): string {
  return typeof value === 'string' ? value.trim() : '';
}

/** First non-empty of status, p2pStatus, state. Spaces and hyphens become underscores. */
export function withdrawalStatus(doc: Record<string, unknown> | undefined): string {
  const raw = text(doc?.status) || text(doc?.p2pStatus) || text(doc?.state);
  const compact = raw.toUpperCase().replace(/[\s-]+/g, '_');
  if (compact === 'PENDINGREVIEW') return 'PENDING_REVIEW';
  if (compact === 'WAITING_AGENT' || compact === 'WAITINGFORAGENT') return 'WAITING_FOR_AGENT';
  if (compact === 'AWAITING_AGENT' || compact === 'AWAITINGAGENTPAYMENT') return 'AWAITING_AGENT_PAYMENT';
  return compact;
}

export function decideWithdrawalClaim(doc: Record<string, unknown> | undefined, callerUid: string): ClaimDecision {
  const status = withdrawalStatus(doc);
  const agentId = text(doc?.agentId) || text(doc?.assignedAgentId);
  const caller = callerUid.trim();
  const heldByOther = agentId.length > 0 && agentId !== caller;
  if ((ACTIVE_CLAIM as readonly string[]).includes(status)) {
    if (heldByOther) return 'claimed-by-other';
    if (agentId.length > 0 && agentId === caller) return 'already-mine';
    return 'claim';
  }
  if ((CLAIMABLE as readonly string[]).includes(status)) return 'claim';
  return 'not-claimable';
}

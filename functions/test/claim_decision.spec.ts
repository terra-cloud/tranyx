import { describe, expect, it } from 'vitest';
import { decideWithdrawalClaim, withdrawalStatus } from '../src/claim_decision';

describe('decideWithdrawalClaim', () => {
  it('treats PENDING_REVIEW as waiting, and a leftover agentId is not another agent', () => {
    const queued = { status: 'PENDING_REVIEW', agentId: 'ghost', agentName: 'Ghost' };
    expect(withdrawalStatus(queued)).toBe('PENDING_REVIEW');
    expect(decideWithdrawalClaim(queued, 'agt')).toBe('claim');
    expect(decideWithdrawalClaim({ status: 'pending review' }, 'agt')).toBe('claim');
    expect(decideWithdrawalClaim({ state: 'WAITING_FOR_AGENT' }, 'agt')).toBe('claim');
  });

  it('blocks only a real hold, and an abandoned claimed status with no agent stays open', () => {
    expect(decideWithdrawalClaim({ status: 'AWAITING_AGENT_PAYMENT', agentId: 'agt2' }, 'agt')).toBe('claimed-by-other');
    expect(decideWithdrawalClaim({ status: 'AWAITING_AGENT_PAYMENT', agentId: 'agt' }, 'agt')).toBe('already-mine');
    expect(decideWithdrawalClaim({ status: 'AWAITING_AGENT_PAYMENT', agentId: '' }, 'agt')).toBe('claim');
    expect(decideWithdrawalClaim({ status: 'APPROVED', agentId: '' }, 'agt')).toBe('not-claimable');
    expect(decideWithdrawalClaim({}, 'agt')).toBe('not-claimable');
  });
});

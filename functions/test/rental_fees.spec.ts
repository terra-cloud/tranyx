import { describe, expect, it } from 'vitest';
import { appliedRentalFees } from '../src/rental_fees';

describe('applied rental fees', () => {
  it('snapshots a ₱10,000 rental at 3% for both the customer fee and the host deduction', () => {
    const fees = appliedRentalFees({
      rentalAmount: 10000,
      customerFeeRate: 0.03,
      customerFeeGross: 300,
      discount: 0,
      securityDeposit: 0,
      hostCommissionRate: 0.03,
    });
    expect(fees).toMatchObject({
      rentalAmount: 10000,
      customerFeeGross: 300,
      customerFeeAmount: 300,
      customerPaid: 10300,
      hostDeduction: 300,
      hostNet: 9700,
    });
  });

  it('lets a promotion reduce only the customer fee', () => {
    const fees = appliedRentalFees({
      rentalAmount: 10000,
      customerFeeRate: 0.03,
      customerFeeGross: 300,
      discount: 40,
      securityDeposit: 0,
      hostCommissionRate: 0.03,
    });
    expect(fees.customerFeeAmount).toBe(260);
    expect(fees.customerPaid).toBe(10260);
    expect(fees.hostDeduction).toBe(300);
    expect(fees.hostNet).toBe(9700);
  });

  it('keeps a property host commission that differs from the customer fee', () => {
    const fees = appliedRentalFees({
      rentalAmount: 10000,
      customerFeeRate: 0.03,
      customerFeeGross: 300,
      discount: 0,
      securityDeposit: 0,
      hostCommissionRate: 0.07,
    });
    expect(fees.customerPaid).toBe(10300);
    expect(fees.hostDeduction).toBe(700);
    expect(fees.hostNet).toBe(9300);
  });

  it('adds a security deposit to what the customer pays and not to the host net', () => {
    const fees = appliedRentalFees({
      rentalAmount: 20000,
      customerFeeRate: 0.03,
      customerFeeGross: 600,
      discount: 0,
      securityDeposit: 3000,
      hostCommissionRate: 0.03,
    });
    expect(fees.customerPaid).toBe(23600);
    expect(fees.hostNet).toBe(19400);
  });
});

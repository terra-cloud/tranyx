/** Centavo rounding. Same rule as money.round2, without pulling in the Firebase SDK. */
export function roundMoney(n: number): number {
  return Math.round((n + Number.EPSILON) * 100) / 100;
}

/** Fee snapshot stored on a booking at creation. Later config changes do not rewrite it. */
export interface AppliedRentalFees {
  rentalAmount: number;
  customerFeeRate: number;
  customerFeeGross: number;
  discountAmount: number;
  customerFeeAmount: number;
  securityDeposit: number;
  customerPaid: number;
  hostCommissionRate: number;
  hostDeduction: number;
  hostNet: number;
}

/**
 * The customer fee is added to the rental. A promotion can reduce that fee only.
 * The host deduction is the commission rate times the rental, and is not reduced by the promotion.
 */
export function appliedRentalFees(input: {
  rentalAmount: number;
  customerFeeRate: number;
  customerFeeGross: number;
  discount: number;
  securityDeposit: number;
  hostCommissionRate: number;
}): AppliedRentalFees {
  const rentalAmount = roundMoney(input.rentalAmount);
  const customerFeeGross = roundMoney(Math.max(0, input.customerFeeGross));
  const discountAmount = roundMoney(Math.min(Math.max(input.discount, 0), customerFeeGross));
  const customerFeeAmount = roundMoney(customerFeeGross - discountAmount);
  const securityDeposit = roundMoney(Math.max(0, input.securityDeposit));
  const customerPaid = roundMoney(rentalAmount + customerFeeAmount + securityDeposit);
  const hostDeduction = roundMoney(rentalAmount * input.hostCommissionRate);
  const hostNet = roundMoney(rentalAmount - hostDeduction);
  return {
    rentalAmount,
    customerFeeRate: input.customerFeeRate,
    customerFeeGross,
    discountAmount,
    customerFeeAmount,
    securityDeposit,
    customerPaid,
    hostCommissionRate: input.hostCommissionRate,
    hostDeduction,
    hostNet,
  };
}

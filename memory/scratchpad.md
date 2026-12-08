# Scratchpad — web redesign Batch A

## Landed on feat/web-redesign-batch-a
- W10/W20/W22 shell + dashboard/jobs (`c06d349`)
- W30 vehicle filters/grid/banner + W40 message chips (this commit)

## Still lighter / reuse existing live UI
- W50 Profile — existing profile_view panes (live)
- W54 Withdraw — existing withdraw_modal from wallet Deposit/Withdraw CTAs
- Responsive 834/390 polish pass still open for W10/W20/W30

## Localhost paths
- http://localhost:8080/ — sign in as Nyxian
- Dashboard (home) · Jobs · Rentals · Messages · Profile
- Wallet Withdraw / Deposit from W10 purple card

## 2026-10-29 status
- Done: parity audit, W54, W11/W14/W15/W16, W21, W58, W00.
- Open: W11/W21/W25 390 pixel verification (needs login), W60/W29/W23/W12 restyle, W15 "Switching…" skeleton, W30 live map, ⌘K/N shortcut hints, W22/W50/W05 390 and W10/W20/W30/W40 834 checks.
- Figma node 16:2115 (W25 390) returns "not found".

## 2026-12-08 TRAD-7
- Vehicle booking fee and host commission are 3% constants in functions/src/booking.ts. Property rates come from settings/platform_fees at booking time (customer default 3%, host default 7%).
- Those rates are now copied onto the request (`customerFeeRate`, `hostCommissionRate`, `hostDeduction`, `hostNet`, `customerPaid`). Status changes do not rewrite them.
- Admin booking details read the request, then the escrow. A missing host rate stays blank. A percent is derived only from stored amounts and labeled.

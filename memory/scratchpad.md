# Scratchpad — web redesign Batch A

## 2026-12-15 PSGC codes
- Listing areaKey is the city PSGC code. provinceCode and barangayCode sit beside it. Barangays load from `/psgc/b/{provinceCode}.json`, keyed by city code. The file is cached when the province is picked.
- MapLibre plus Nominatim. The city bounding box from Nominatim search limits the camera, suggestions, and pins. No polygon, so the box is rectangular.
- Street line and coordinates stay in private/location.

## 2026-12-15 KAN-154 vehicle add-on fees
- carWashFee is charged on every booking when the host set it. deliveryFee is charged only when the renter chooses delivery (`deliver` on web, `delivery` on mobile).
- Blank or zero is not charged. The booking function reads the listing, ignores client amounts, and writes the amounts onto the request and escrow.
- The 3% renter booking fee and the 3% host commission stay on the rental base (rate plus driver). Wash and delivery pass through to the host. The listing fee stays a percent of the daily rate.
- Editing the listing does not change a booking already created.

## 2026-12-14 city partner areas
- Listing areaKey comes from city/municipality or the city named in the address. Lat/lng alone is unmapped.
- Partners sign in on the admin portal with the email and password an admin set. They are not signed up in the Tranyx app.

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

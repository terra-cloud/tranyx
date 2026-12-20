# Tranyx saga_work ledger

| Timestamp (Asia/Manila) | Target | Status | Notes |
| --- | --- | --- | --- |
| 2026-10-23 12:20 | W30 Rentals Vehicles filters + grid; W40 Messages chips | COMMITTED | Type/distance/price/rent-option filters, 3-col grid, Grid/Map, list-vehicle banner; Messages All/Jobs/Rentals chips |
| 2026-10-23 12:05 | W10 Dashboard Nyxian shell + wallet row; W20 chrome; W22 blob hero | COMMITTED | Auth sidebar 248/80, Find gigs, Tyxbit mini; live wallet/current gig/stats; Jobs Browse labels/filters; details brand-blob when no photos |
| 2026-10-23 11:45 | W02–W04 + Forgot auth redesign | COMMITTED | AuthBrandShell + animated brand-blob; full-bleed auth |

| 2026-10-23 11:24 | W05 Guest Browse live data | COMMITTED | `14b1e68` loadGuestPublicListings + realtime rentals/properties |
| 2026-10-23 11:15 | W01 Auth · Sign in | SUPERSEDED | `881fb75` initial |
| 2026-10-23 11:25 | System theme | COMMITTED | `afb6953` |
| 2026-10-23 11:40 | W05 Guest Browse | COMMITTED | `f2bcd7f` |
| 2026-10-23 11:50 | W01 responsive + blobs | COMMITTED | Desktop 680/440 · tablet band 300 + card 480 · mobile stack · animated blobs · reduced-motion |
| 2026-10-29 | W54 withdraw page | COMMITTED | `2edb992` live request list, P2P 0% / Solana 2% per live logic |
| 2026-10-29 | W11 employer/hybrid dashboard + W14 bottom bar + W15 mode switch | COMMITTED | `4746ab0` |
| 2026-10-29 | W21 My Postings master-detail + applicants panel, W16 sidebar mode pill | COMMITTED | `c857be1` (W25 390 node 16:2115 not found in Figma file; full-screen review on mobile follows W21 390 note) |
| 2026-10-29 | W58 Transaction History tabs/period/stat cards/CSV | COMMITTED | `796c791`; helpers + test in lib/client/ledger_summary.dart, test/ledger_summary_test.dart |
| 2026-10-29 | W00 splash | COMMITTED | `e8f1dd4` index.html + Dart splash share .w00-splash |
| 2026-11-20 | Web guest vehicle/property rentals | COMMITTED | Public listeners start before Firebase init and never restart for guests. Init Firebase in the rental listeners and keep listings that have no public coordinates. Rules unchanged. |
| 2026-11-21 | Web App Check site key | COMMITTED | Prod web uses the admin portal reCAPTCHA Enterprise key. Dev and UAT still send no token. |
| 2026-11-21 | Web reCAPTCHA CSP and site key | COMMITTED | Allow reCAPTCHA Enterprise connect hosts the strict CSP blocked, and use the Website/Score key whose domains include tranyx.app. |
| 2026-11-23 | Web sign-up rental note | COMMITTED | Nyxian and Employer cards say either account can rent out and rent vehicles and properties. |
| 2026-11-23 | P2P 24h auto-expire | COMMITTED | reconcileWithdrawals cancels unclaimed P2P deposits and cashouts older than 24h and refunds a held cashout once. |
| 2026-11-27 | Booking approve null duration | COMMITTED | Host approve no longer casts a missing durationType/multiplier to String. bookingRequest stores both. |
| 2026-11-28 | Contract KYC badge | COMMITTED | Custom and standard contract party badges read live users.idVerified / approved kyc_submissions via bookingPartyStatus. bookingRequest stamps the same fields. The old renteeIsVerified:false snapshot is no longer the badge source. No rules change and no migration. |
| 2026-11-28 | Vehicle card badge wrap | COMMITTED | Available and GPS Tracked badges on the vehicle card, and the same status row on the property card, wrap instead of overflowing. |
| 2026-11-28 | Rental rating permission | COMMITTED | Completed-rental ratings no longer write the other user's doc. submitRentalRating updates the average. Job ratings only set employerRated or nyxianRated. |
| 2026-11-28 | Nyx maintenance on failure | COMMITTED | Nyx still answers when Gemini works. A failed, timed-out, or billing-blocked call says Nyx AI is under maintenance, check back soon. |
| 2026-11-23 | TRAD-15 phase 1 partner desk | IN PROGRESS | Area lists (hosts, renters, listings, providers, gigs, bookings, tickets) stay on partnerDesk and stay masked. Callable 2FA is off until ENFORCE_PARTNER_MFA=true. Rules still deny a partner token with no second factor, other areas, users, fees, config, and payouts. |
| 2026-11-23 | TRAD-15 partner portal account | IN PROGRESS | create upserts the admin-portal users doc as role partner and returns a password-setup link. No plaintext password. |
| 2026-11-23 | TRAD-15 partner verify and share | IN PROGRESS | Partners sign in with an initial password, must verify email, and the revenue callable returns only their partnerShare. |
| 2026-12-14 | TRAD-15 partner area on listings | IN PROGRESS | Jobs, vehicle listings, and property listings store areaKey from the address at create. Coordinates-only rows stay unmapped. Partner sign-in stays the admin portal account an admin creates. |
| 2026-12-14 | TRAD-15 province in areaKey | DONE | areaKey was province-place. ñ, Sto./Sta., and City of X fold to the PSGC city. |
| 2026-12-15 | PSGC city codes | IN PROGRESS | areaKey is the city code. Barangays load from one file per province. The map uses Nominatim's bounding box. Street and coordinates stay private. |
| 2026-12-15 | KAN-154 vehicle car wash and delivery fees | COMMITTED | Optional fixed carWashFee and deliveryFee on vehicle listings. Server snapshots them on the booking. 3% booking fee and host commission stay on the rental base. |
| 2026-12-15 14:05 | Rental overlap holds | COMMITTED | bookingRequest writes a 24h hold on listing.dateBlocks and rejects overlaps. Vehicles use pickup/return instants plus a 1h grace and a 05:00–22:00 Manila pickup window. Properties block whole Manila days including the checkout day. Expired holds are ignored. Clients still cannot write dateBlocks. |
| 2026-12-15 14:30 | Release rental date holds | COMMITTED | bookingAction removes that request's dateBlocks entry on cancel, reject, revoke, and property completion. An early vehicle return trims endAt to the actual return and keeps the 1h grace. |
| 2026-12-15 14:45 | Server-side booking approve | COMMITTED | Host approve is a bookingAction and only the listing owner can call it. It books the live hold, refunds overlapping pending requests, and writes the listing dates. Clients cannot move Pending to Approved. A cancel with no escrow still drops the hold. |
| 2026-12-15 15:00 | Extension and late return blocks | COMMITTED | rentalExtension rejects an extended return that overlaps another block and otherwise moves endAt. A late completion extends endAt to the actual return and flags scheduleConflict without cancelling the next booking. Clients cannot edit request dates.
| 2026-12-15 18:10 | Electric vehicle type | COMMITTED | VehicleType.electric plus PH EV brands. Specs live in listing.evSpecs. Battery, range, and connector are required in the form when type is electric or fuelType is Electric. Rules check that map on create. Host edits whitelist the key. dateBlocks stays server-only. | |
| 2026-12-19 | KYC Gemini pre-screen + private storage | IN PROGRESS | screenKycSubmission writes Admin-only kyc_screenings/{uid}. staffKyc fetches verdicts, re-screens, and signs private docs. New web KYC uploads go to kyc_private/{uid}. Legacy uploads/{uid} URLs still screen. Firestore rules unchanged. | |
| 2026-12-19 | Storage bucket listing lockdown | COMMITTED | Public Storage paths keep `allow get: if true` so direct listing/profile URLs still load. `allow list: if false` on `uploads/{uid}` and the catch-all so unauthenticated clients cannot list the bucket. Catch-all must deny list because Storage grants access if any matching rule allows it. Private paths stay `allow read: if false` when present. No deploy. | |
| 2026-12-19 | Listing compliance privacy | COMMITTED | plateNumber, LTO CR/OR, insurance policy, driver license, GPS tracker id, and signatureHash leave public rentals. signatureHash leaves public properties. Values live in private/compliance for the owner or staff. applicantUids stays on public jobs. Backfill is dry-run until Zeus approves. Mobile was not changed. | |
| 2026-12-19 | Web reCAPTCHA Enterprise App Check | COMMITTED | Tranyx Web no longer activates ReCaptchaEnterpriseProvider or sends X-Firebase-AppCheck. Phone Auth SMS still uses RecaptchaVerifier. Mobile Play Integrity / App Attest is unchanged. Cloud Functions keep ENFORCE_APP_CHECK=false. |
| 2026-12-19 | Nyxian job acknowledgment 403 | COMMITTED | Web ACKNOWLEDGE & START JOB now patches only status/acknowledgment fields. The old full-job createOrUpdate dropped stored nulls and Firestore denied the write. Rules unchanged. Mobile already used a tight update. | |
| 2026-12-20 | Phase 2 operational risk engine | IN PROGRESS | Passive withdrawal, cancellation, report, and dispute logs become scored `risk_alerts`. Listing checks no longer invent 9/10. staffRisk is admin/staff only. No new Firestore trigger, no rules change, no auto-ban. Admin panel PR still needed. |
| 2026-12-20 | Delete & Refund 403 + admin job Remove | COMMITTED | Employer Delete & Refund no longer preflights `getDocument` (that read `jobs/{id}/private/location` and could 403). Admin Services Remove calls `staffOps adminDeleteJob`, which refunds held escrow (price + fees) and then deletes the job. Rules unchanged. Production ₱220 was not refunded by hand. Functions tests 73/73. | |

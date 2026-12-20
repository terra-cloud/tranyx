# Scratchpad — web redesign Batch A

## 2026-12-20 Delete & Refund 403 and admin job Remove
- Production job `jb872059a698da40749c80ad0a533af3b4` was read-only inspected. It is Completed. No production write or manual refund was made.
- Live web Delete & Refund already calls `jobAction` delete. The handler first called `getDocument('jobs/$jobId')`. That GET of the public job succeeds, then `getDocument` reads `jobs/{id}/private/location`, which requires a signed-in reader. A 403 there aborted the click before the callable. Job list listeners swallow the same location error, so the posting still looked deletable.
- Fix: `handleDeletePosting` uses `selectedJobData` for the creator/status checks and calls `jobAction` delete. Server still refunds price + employer fees once.
- `jobAction` also treats `escrow.employerId` / `escrow.creatorId` as the employer when `jobs.creatorId` is empty, so a missing creator field is not a permission-denied.
- Admin Portal Listings → Services → Remove (and the details Delete Listing button) used `jobs/{id}.delete()` from the browser. Rules allow staff to delete the job and do not refund `escrow/{id}`.
- New `staffOps` action `adminDeleteJob`: admin/staff only, refunds held `amount + employerFees` once, marks escrow refunded, deletes the job. If the job is already gone and escrow is still held, it still refunds. Agents are denied. Self-payee is denied.
- Firestore rules were not changed. Mobile was not changed. Admin UI lives in `terra-cloud/tranyx_admin_panel`.
- Check: `cd functions && npm test` covering `money.spec.ts` delete refund and `staff_ops.spec.ts` `adminDeleteJob`. Admin: `dart run test/staff_ops_contract_test.dart`.

## 2026-12-20 Phase 2 operational risk engine
- `evaluateJobAuthenticity` now returns a structured listing verdict. Gemini failure is `status: unavailable` and `recommendedAction: manual_review`. The canned `9/10` fallback is gone.
- Job create screens the gig after `jobAction` commits. Vehicle and property listings are still client-created, so the existing 5-minute `reconcileWithdrawals` sweep screens recent rentals and properties. No new Firestore trigger.
- Sweep signals: rapid withdrawals, structured/near-cap/split withdrawals, P2P agent claim bursts and repeat agent-user pairs, cancellation spikes, abandonment/reclaim spikes, report bursts, dispute bursts.
- Alerts go to Admin-only `risk_alerts`. Withdrawal signals also merge into `withdrawal_alerts`. Listing hashes live in `risk_state`. Duplicate type+subject+window updates `occurrenceCount`.
- `staffRisk` actions: `listAlerts`, `getAlert`, `resolveAlert`. Admin or staff claims only. Resolving an alert does not ban, reject, or refund.
- Firestore rules were not edited. Default deny keeps the new collections server-only. Privacy test PRV-09c covers that.
- Admin panel is in `terra-cloud/tranyx_admin_panel` and was not changed. Companion PR should call `staffRisk`.
- Mobile and shared `ai_service.dart` were not changed. Web still displays `text` from `evaluateJobAuthenticity`.
- New files `functions/src/risk.ts` and `functions/test/risk.spec.ts` were required to keep the engine and its tests together.

## 2026-12-19 Nyxian job acknowledgment 403
- ACKNOWLEDGE & START JOB on web called `acknowledgeJob` in `packages/tranyx_web/lib/services/firebase_service.dart`, which spread the fetched job into `createOrUpdate('jobs/$jobId', ...)`.
- `getDocument` merges `jobs/{id}/private/location` onto the job. `_splitListingWrite` strips those keys again, then `createOrUpdate` PATCHes with no updateMask. `_toFirestoreFields` omits nulls, so stored nulls such as `jobDate` and `imageUrls` are deleted.
- Jobs update rules (`firestore_rules/30_workspace_jobs.rules` `isJobParticipantUpdate` worker branch) allow the assigned Nyxian to change only `status`, `receiptUrl`, `nyxianRated`, `acknowledgedAt`, `acknowledgmentStatus`, `updatedAt`. Deleting other keys is PERMISSION_DENIED. Status strings `Awaiting Acknowledgment` → `In Progress` and `acceptedApplicantId` already matched.
- Fix: masked `setDocument` of those four acknowledgment fields. Rules were not loosened. Mobile `job_repository.dart` already uses `jobRef.update` with the same fields, so it did not share this 403.
- Same full-document `createOrUpdate` pattern remains on expire/reminder/reset; those were left alone.

## 2026-12-19 Web reCAPTCHA Enterprise removal
- Zeus asked to take reCAPTCHA Enterprise App Check off Tranyx Web so callable transactions work while prod Cloud Functions already have `ENFORCE_APP_CHECK=false`.
- Removed `firebase-app-check-compat.js`, `window.getAppCheckToken`, `kProdRecaptchaEnterpriseSiteKey`, `getAppCheckTokenJs`, and the `X-Firebase-AppCheck` header on web callables and Nyx Firebase AI Logic.
- Phone Auth SMS still creates `firebase.auth.RecaptchaVerifier` on `#recaptcha-container`. That path is Firebase Auth, not App Check.
- Mobile `packages/tranyx_mobile` Play Integrity / App Attest is untouched. Functions `.env.*` still set `ENFORCE_APP_CHECK=false`. The `defineBoolean` default is false.

## 2026-12-19 KYC pre-screening and private documents
- Gemini REST helper now accepts inline image parts. Screening uses gemini-3.6-flash and GEMINI_API_KEY. Invalid JSON or HTTP failure stores status failed, recommendedAction manual_review, confidence 0.
- Results live in kyc_screenings/{uid} with no client match block. kyc_submissions stays owner-writable.
- staffKyc actions: getScreening {uid}, getScreenings {uids}, rescreen {uid, section?}, getDocumentUrls {uid}. Admin or staff claims only. App Check follows ENFORCE_APP_CHECK.
- New web KYC files are stored at kyc_private/{uid}/... with no download token. storage.rules deny public read. uploads/{uid} stays public for listing and profile images.
- Screening reads private objects with the Admin SDK and legacy Firebase Storage URLs only after host/bucket checks.
- Mobile KYC upload is unchanged in this phase.

## 2026-12-19 Storage listing lockdown
- `allow read` is `get` plus `list`. Public upload URLs only need `get`.
- `uploads/{uid}/{allPaths=**}` is now `allow get: if true; allow list: if false`. The catch-all uses the same split so it cannot re-open listing.
- Direct `get` of `uploads/{uid}/...` stays public. Unauthenticated `list` of `uploads/` and `uploads/{uid}/` is denied.
- `kyc_private/{uid}` stays `allow read: if false`. Catch-alls must not re-open that prefix.
- Check: `npx firebase-tools emulators:exec --only storage --project demo-tranyx "node firestore_rules/test/storage_listing_rules.mjs"`.

## 2026-12-19 listing compliance privacy
- Public `rentals` no longer accept `plateNumber`, `ltoCrNumber`, `ltoOrNumber`, `insurancePolicyNumber`, `driverLicenseNumber`, `gpsTrackerId`, or `signatureHash`. Those values go to `rentals/{id}/private/compliance`.
- Public `properties` no longer accept `signatureHash`. The hash stays on the party-only request and contract docs. Owner/staff read `properties/{id}/private/compliance`.
- `private/location` is unchanged: any signed-in user can still read exact address. `private/compliance` is owner or staff only.
- Web create/edit/GPS/sign paths strip those keys from the public doc. Owner views merge `private/compliance`. Guests and other signed-in users do not.
- `applicantUids` stays on the public job. Web `getAppliedJobs` and jobs_view `hasApplied` query that array. Rules let an applicant update it. Moving it would break those queries and the mobile `arrayContains` applied-jobs query, which this change does not touch. The array holds Firebase uids only. Jobs do not store email or phone on the public doc.
- Mobile still writes the old public fields. After these rules deploy, those mobile creates/edits/signs fail until a later mobile change. That deferral is intentional.
- Backfill: `tool/migrate_listing_compliance.mjs` is dry-run by default. Do not run `--apply` on prod until Zeus approves. Emulator apply was tested. Legacy public docs keep the old fields until that backfill.

## 2026-12-15 Electric vehicles
- VehicleType.electric is the catalog type. fuelType already had Gasoline/Diesel/Electric/Hybrid. Specs show for type electric or fuelType Electric. Hybrid does not require them.
- Brands and models are under VehicleType.electric in VehicleSpecDatabase. BYD, Tesla, MG, Nissan Leaf, Hyundai, Kia, BMW, Mercedes-Benz, Volvo, Porsche, VinFast, GAC Aion, Geely, Chery, Omoda, Jaecoo, Zeekr, Wuling, Ora, Changan, Xpeng.
- evSpecs map: batteryKwh, rangeKm, connector required. maxAcKw, maxDcKw, motorPowerKw, drivetrain optional. Bounds match the create rule (battery 0–500 exclusive of 0, range 0–2000 exclusive of 0, connector 1–40 chars).
- Create rule calls evSpecsOk. Host update only whitelists the key. Calling the check on update pushed the rental update rule over the 1,000-expression cap and turned the dateBlocks denial into that error. dateBlocks is still not client-writable.
- Cloud Functions do not validate vehicle type. No admin-portal code in this repo.

## 2026-12-15 PSGC codes
- Listing areaKey is the city PSGC code. provinceCode and barangayCode sit beside it. Barangays load from `/psgc/b/{provinceCode}.json`, keyed by city code. The file is cached when the province is picked.
- MapLibre plus Nominatim. The city bounding box from Nominatim search limits the camera, suggestions, and pins. No polygon, so the box is rectangular.
- Street line and coordinates stay in private/location.

## 2026-12-15 KAN-154 vehicle add-on fees
- carWashFee is charged on every booking when the host set it. deliveryFee is charged only when the renter chooses delivery (`deliver` on web, `delivery` on mobile).
- Blank or zero is not charged. The booking function reads the listing, ignores client amounts, and writes the amounts onto the request and escrow.
- The 3% renter booking fee and the 3% host commission stay on the rental base (rate plus driver). Wash and delivery pass through to the host. The listing fee stays a percent of the daily rate.
- Editing the listing does not change a booking already created.

## 2026-12-15 rental overlap holds
- Web and mobile already send a clock time (hour menu / time picker) plus epoch startDate/endDate. The server uses those instants. An 8-hour window is accepted by bookingRequest; the UI still sells 12h/daily/weekly/monthly packages, not a free 8-hour range.
- Vehicle hold is the real [startAt, endAt). Grace is 1h (listing.turnaroundMs overrides, no UI). Pickups are [05:00, 22:00) Manila. If return+1h is at/after 22:00, the next pickup is the next 05:00.
- Property hold is check-in midnight through the midnight after the checkout day. No hour buffer.
- dateBlocks is server-only. bookingAction drops the matching requestId on reject, revoke, cancelRequest, and cancelActive, and on property completion. A vehicle completion trims endAt to the actual return when that is earlier, and marks the block booked so the 1h grace still applies.
- Host approve is bookingAction approve and only the listing owner (hostId) can call it. Staff cannot approve a rental. It requires a live hold, refuses booked/blocked overlaps, converts the hold to booked with no expiry, refunds overlapping pending requests, and writes listing startDate/endDate. Clients cannot set Pending to Approved.
- rentalExtension checks the new return, plus the 1h vehicle grace, against other blocks and moves endAt only when it fits. The 05:00-22:00 window does not apply to returns. A late vehicle completion extends endAt to the actual return and sets scheduleConflict when that overlaps a following booking. It does not cancel that booking. Clients cannot change request startDate or endDate.
- Web already shows CloudFunctionException.message on the booking modal. Mobile snackbar shows that message.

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

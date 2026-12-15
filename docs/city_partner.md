# City Partner License (TRAD-15)

Backend contract for the admin panel. The panel calls these Cloud Functions and reads only the collections listed here. It does not write partner, revenue, statement, or payout documents itself.

Self-serve signup, online license-fee payment, and partner-run promotions are out of scope. Partners cannot suspend users.

Phase 1 of the admin desk uses `partnerAdmin` `accounts`, `create`, `update`, `suspend`, `deactivate`, and `reinstate`, plus `partnerDesk` `profile` and `directory`. Directory `kind` is `hosts`, `renters`, `rentals`, `properties`, `providers`, `gigs`, `services`, `bookings`, or `tickets`. Those rows omit phone, email, wallet, plate, and street address. `review` is still only `approved`, `verified`, or `flagged` on a listing or provider, and it writes `partner_audit_log`. Revenue, statements, payouts, and the KPI `dashboard` stay on the server for a later phase and are not part of the phase 1 screen.

`ENFORCE_PARTNER_MFA` defaults off, so a partner can open the desk before Identity Platform MFA is enrolled. Set it to `true` after TOTP or phone enrollment; the callable then returns `failed-precondition` / `MFA_REQUIRED`. Firestore rules still require `firebase.sign_in_second_factor` of `totp` or `phone` before a partner token can read an area document directly.

`create` requires a password only for the admin-portal Auth user (`emailVerified: false`). It upserts `users/{portalUid}` with `role: partner` and never stores or returns the password. `setPartnerPassword` replaces that password. `resendVerification` returns a verification link for the portal's existing mail sender. `partnerDesk` rejects a partner token with `email_verified` not true, except `syncEmailVerified`, which copies a verified portal user onto the workspace user. `revenue` for a partner returns only that partner's `partnerShare` inside their areas. It omits gross, platform revenue, and the Tranyx share. Super admins still receive the full line. Partners cannot read `area_revenue` or `partner_statements` directly.

## Who can call what

Super admin means an ID token with the admin claim `admin: true` and role `admin`, `superadmin`, or `super_admin` (or `superadmin: true`). That is the same top account `syncStaffAccess` provisions as admin. A staff, agent, or partner token is rejected.

A partner token is exactly:

```json
{ "admin": false, "role": "partner", "partnerId": "<auth uid>" }
```

`partnerId` is the Auth uid and the `partners/{partnerId}` document id. `role: partner` is not a staff role and is not accepted by `isClaimStaff` or `isClaimAdmin`.

Both callables are `onCall` in `us-central1` and enforce App Check the same way as `syncStaffAccess`.

### `partnerAdmin`

Super admin only.

| `action` | Body | Result |
| --- | --- | --- |
| `create` | `email`, `areas[]`, optional `licenseStart` (ms), `termMonths` (default 36), `licenseFeePaid` (default 0), `partnerShareBps` (default 3000), `targets` | Creates the Auth user if needed, sets the partner claim, writes `partners/{uid}` |
| `update` | `partnerId`, any of `areas`, `partnerShareBps`, `targets`, `licenseFeePaid`, `licenseStart`, `termMonths` | Recomputes `renewalDate` when the term or start changes. Relocks areas only while the license is active |
| `suspend` | `partnerId` | `status: suspended`, area lock released |
| `deactivate` | `partnerId` | `status: expired`, area lock released |
| `reinstate` | `partnerId` | `status: active` if `renewalDate` is still in the future and the areas are free |
| `approvePayout` | `payoutId` | `pending` → `approved` |
| `markPayoutPaid` | `payoutId` | `approved` → `paid` |
| `setRevenueConfig` | `includeSubscriptions` boolean | `partner_config/revenue.includeSubscriptions`. Default is off |
| `overview` | none | Every partner's KPIs, unpaid payouts, and flags |

`areas[]` items are `{ city, municipality?, province?, region? }`. The exclusive key is the slug of `municipality` or else `city`: lowercased, non-alphanumerics become hyphens. `Calbayog` and `Calbayog` plus a different province are the same area. `Calbayog` and `Calbayog City` are different slugs (`calbayog` and `calbayog-city`); the panel should save the same slug it writes on listings. One to ten areas. A second **active** partner for that slug returns `already-exists` / `DUPLICATE_AREA`. Suspended and expired partners do not hold the lock.

`targets` defaults to `{ activeListings: 30, activeProviders: 30, byMonth: 6 }`.

`partnerShareBps` defaults to 3000. The partner keeps 30% of platform revenue and Tranyx keeps 70%. `tranyxShareBps` is `10000 - partnerShareBps`.

### `partnerDesk`

Firestore rules deny a partner token that has no `firebase.sign_in_second_factor` of `totp` or `phone`. The callable enforces that only when `ENFORCE_PARTNER_MFA=true`. This repo cannot enroll the factor. A super admin may call `profile`, `dashboard`, `statement`, `statementCsv`, and `directory` by passing `partnerId` and does not need that factor. `overview` is super-admin only.

| `action` | Body | Result |
| --- | --- | --- |
| `dashboard` | optional `partnerId` for a super admin | KPIs below |
| `statement` | `period` `YYYY-MM` (default: current Asia/Manila month), optional `partnerId` | Statement JSON. PDF is rendered by the client from this payload |
| `statementCsv` | same | The statement plus a `csv` string |
| `profile` | optional `partnerId` for a super admin | License, areas, and whether MFA is enrolled or enforced. No earnings |
| `accounts` is on `partnerAdmin` | none | Partner rows without KPIs, payouts, or alerts |
| `directory` | `areaKey`, `kind` `hosts` \| `renters` \| `rentals` \| `properties` \| `providers` \| `gigs` \| `services` \| `bookings` \| `tickets` (also `users` and `jobs`) | Masked rows. Another area returns `permission-denied` / `OUTSIDE_AREA` |
| `review` | `kind` `rental` \| `property` \| `job` \| `provider`, `id`, `decision` `approved` \| `verified` \| `flagged`, `reason` required for `flagged` | Writes `partnerReview` on that document and an audit row. `suspended` is rejected |
| `overview` | none | Same payload as `partnerAdmin` overview |

Suspended or expired partners are locked out (`LICENSE_INACTIVE`).

## Firestore

Clients do not write these. Rules allow a super admin (`isClaimAdmin`) to read them. An **active** partner with MFA can read only their own partner, audit, statement, and payout rows, and `area_revenue` rows whose `areaKey` they cover.

| Collection | Id | Purpose |
| --- | --- | --- |
| `partners/{partnerId}` | Auth uid | Profile: `areas`, `areaKeys`, `licenseStart`, `termMonths`, `renewalDate`, `licenseFeePaid`, `status` (`active` \| `suspended` \| `expired`), `partnerShareBps`, `tranyxShareBps`, `targets` |
| `area_assignments/{areaKey}` | city PSGC code, and the older `province-place` slug during the changeover | `{ partnerId, active, city, municipality, province, region, areaKey, cityCode, legacyAreaKey }`. `active: true` is the exclusive lock |
| `partner_audit_log/{id}` | `pa_<action>_<partnerId>_<ms>` | Every admin and review action |
| `area_revenue/{id}` | `<source>_<sourceId>` or that id plus `__reversal` | One settled or reversing line |
| `area_revenue_index/{id}` | same ids | Idempotency. Not readable by clients |
| `partner_statements/{partnerId}_{YYYY-MM}` | | Last statement snapshot written by `partnerDesk` |
| `partner_payouts/{partnerId}_{YYYY-MM}` | | `amount`, `status` `pending` \| `approved` \| `paid` |
| `partner_config/revenue` | | `{ includeSubscriptions: boolean }` |

`area_revenue` fields: `source` (`vehicle_rental`, `property_rental`, `gig_job`, `service_job`, `subscription`), `sourceId`, `areaKey`, `status` (`settled` \| `reversed`), `gross`, `platformRevenue`, `partnerShare`, `tranyxShare`, `partnerId`, `period`, `occurredAt`. A reversal stores the negated amounts in the month it is detected. Subscriptions are skipped unless `includeSubscriptions` is true.

### Area on existing records

`areaKey` is the city or municipality PSGC code, for example Calbayog City `0806003000`. Names are display only. A listing also stores `provinceCode` and, when the form picked one, `barangayCode`. Barangay names load from `/psgc/b/{provinceCode}.json`, keyed by city code, once per province. The eight Special Geographic Area municipalities use `1999900000`. The street line and coordinates stay in `private/location`. The place name still folds ñ to n, reads Sto./Sta. as Santo/Santa, and treats `City of X`, `X City`, and a unique bare city name as the same city. A name that exists in more than one province, with no province on the listing, stays unmapped. Coordinates alone stay unmapped, and barangay stays empty when the old address did not name one. Record areas from City Partners restamps listings, bookings, users, revenue lines, and partner licenses onto the city code and keeps the older `province-place` slug on the license so both styles remain visible. A partner token cannot list a collection unless the query is `where('areaKey', '==', <their key>)`. Rules only check that the key is in the partner's `areaKeys`. Guests and normal users are unchanged. Staff and admin claims are unchanged.

Partner tokens cannot read raw `users` (email, phone, wallet), `settings/platform_fees`, `platform_config`, `config`, `system_config`, KYC, escrow money, exact `private/location`, or another area's listings, jobs, bookings, or tickets. `directory` kind `users` returns `uid`, a shortened `displayName`, `areaKey`, `city`, `accountType`, and `partnerReview` only.

`attributePartnerRevenue` runs every 60 minutes. It scans up to 100 `rental_escrows`, `property_escrows`, and `platform_fees` documents per run (document-id cursor, then wraps). Released escrows and completed jobs (`categoryGroup == services` is a service job, otherwise a gig) become settled lines. `Refunded` / `Cancelled` escrows and cancelled jobs write a reversal. The previous Asia/Manila month gets a `pending` payout if it has lines and the payout is not already approved or paid. A license whose `renewalDate` has passed is deactivated on that run.

## KPIs

`dashboard` and each `overview` row:

- `activeListings` — rentals and properties in the partner's areas whose status is available, booked, rented, active, or open, and not `isDeleted`
- `activeProviders` — distinct `hostId` on those listings, plus `creatorId` or `acceptedApplicantId` on open jobs
- `bookings` — `rental_requests` and `property_requests` in the area that are not cancelled, rejected, or refunded
- `completedJobs` — jobs in the area with status completed or successful
- `grossVolume`, `earningsToDate`, `earningsThisMonth` — sums of `area_revenue.gross` and `partnerShare` for this partner
- `newUsers` — users with that `areaKey` and `createdAt` in the current Asia/Manila month
- `behindTarget` — `monthsElapsed` (30-day months from `licenseStart`) is at least `targets.byMonth` and listings or providers are still under the target
- `licenseExpiring` — `renewalDate` is within 30 days
- `unpaidPayouts` — payouts still `pending` or `approved` (overview only)

## 2FA

Firebase Auth MFA is an Identity Platform feature. The deployed functions only see it after the project has Identity Platform and the user has enrolled TOTP or phone. Until that enrollment exists, partner rules and `partnerDesk` fail closed. Super-admin partner management does not require the partner factor.

## CSV

`statementCsv` returns the statement fields plus:

```text
period,source,sourceId,areaKey,status,gross,platformRevenue,partnerShare,tranyxShare
```

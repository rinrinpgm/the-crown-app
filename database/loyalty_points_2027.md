# CROWN Rating loyalty points (2027)

Approved 2026-12-29. Starts 2027-01-01 05:00 JST; business day 05:00–04:59. No Blackjack/Baccarat, wagering or game-derived points.

## Rules
- 1pt per successful daily gacha (prize/weights unchanged); 1pt per recorded visit day (tournament or ring, deduplicated).
- Redeem 10pt drink ticket, 20pt unlimited drink, 30pt tournament ¥3,000 ticket, 40pt tournament ¥5,000 ticket. No ¥10,000 tier.
- Each credit expires at 05:00 JST on the corresponding day one calendar month after the grant business day, clamped at month-end. Late visits use real grant day; source day deduplicates. Unexpired credits cross year boundaries; earliest expiration first.
- Each exchange generates one existing-system single-use reward valid for one month; existing staff confirmation/use process. No CC/+POINT integration. No new legacy stamp milestone rewards; old rows and issued rewards retained. Invalid unspent visit credits excluded, invalid consumed credits flag the associated reward for review, never auto-revoke.
- Rating: 2027+ gacha bonus becomes zero in both formats, theme qualification, annual/weekly and staff month aggregate functions; original rating formulas, previous seasons, existing themes and weekly campaign unchanged.

## Migration / security
- `crown_loyalty_points_2027` adds two RLS-enabled tables, `crown_point_credits`, `crown_point_redemptions`, with no direct client access, member/source/date uniqueness; atomic idempotent exchange, per-member advisory lock, FIFO credit consumption with row lock, constraint-protected ticket types.
- QR capability is validated by existing active-member token helper; staff RPC validates existing staff identity. Public RPC SECURITY DEFINER intentionally used for current QR access model; internal RPC execute revoked. RLS with no policies is intentional (RPC only).
- Reuse previous deferred result-change triggers through the legacy sync function, retire old milestone issuance; successful draw trigger grants only after effective business date. No background job required: expiry checked at every read/exchange.
- Member and admin use existing rewards APIs for issued tickets; demo uses in-memory fake points and sample tickets only, and existing public schedule query.

## Verification
- Rolled-back SQL simulation before production migration: prelaunch and invalid token, gacha trigger/dedup, play sync/dedup, zero annual/week bonus, expiry/FIFO, insufficient balance, four reward types, idempotent exchange, single-use request dedup, visit correction before/after consumption, access grants and persistence checks. After migration, 15 existing tables' full-content digests and counts unchanged; both new tables empty and member start flag false. No real credits, rewards, or draws created via tests.
- Test files: `tests/loyalty_points_trial.sql` (prelaunch ONLY, rollback) and `tests/loyalty_points_ui.js` (mocked member/demo tests); inline JavaScript syntax verified in all three pages. Production operation after 2027-01-01 and physical smartphone use require subsequent verification.
- Client build: `crown-loyalty-points-20261229`. Existing member update check reloads stale builds.

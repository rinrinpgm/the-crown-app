# RANKING dashboard renewal (2026-12-28 JST)

## Scope

- User approved the QR-token-verified weekly YOUR POSITION approach; frontend and public sample redesign. No changes to table structure, existing RLS, existing RPCs, seasonal/rank themes, gacha, results, ranking formulas, or reward logic.
- Annual leaderboard uses existing RPCs and tie resolution. Week view uses existing live/frozen board, with the same public fields, and an optional zero-based own row index. Only verified active member QR tokens can obtain their row index. Public/invalid calls use the existing anonymous weekly board with no own row guessed from a name.
- The public QR RPC is intentionally SECURITY DEFINER, consistent with the QR-capability authentication model (not Supabase Auth); pinned empty search path, active token check prior to privileged work, explicit execute grants, narrowly filtered return value. Internal weekly calculation/data and direct member/standing tables remain restricted.
- The same board response supplies the weekly public-style rows and own index to avoid inconsistent results when snapshots change between requests. Complete ties retain official place numbers. Where multiple members share one podium place, the first name and count of other tied members appear; all names remain in the full list.
- Annual/weekly and format filters control the podium, personal position and list. Weekly graph is annual history for the selected week's calendar year. Personal graph and detailed analysis are available only with the existing member token. Full-year graph is the default; month selector and normal/bonus modes remain. Ring chart's first monthly point is the actual preceding rating for the selected event sequence, not a fictitious reset. No score calculation changed.
- All-player list and personal-detail sections are collapsed by default. Public demo uses only existing fictional sample member information and sample chart values; public schedule remains the sole real-data feature.
- Build marker updated for the existing cache/refresh logic. CSS is scoped to #ranking, and the demo stays self-contained under its existing CSP.

## Verification

- `node tests/ranking_dashboard_logic.js` from repository root: 18 synthetic assertions for exact identity, competition ties, weekly signs, private/public paths, no participant, upcoming dates, graph format, collapse, year and ring opening values.
- JavaScript syntax checks, unique ranking-section element IDs and collapsed details in both HTML files.
- Production read-only DB checks: valid QR capability returns the upcoming empty board; invalid/null and random UUID return null; result keys limited, public rows match; direct anonymous member/standing access and internal calculation/data access remain blocked.
- Pure SQL fixture with duplicate display name and equal score verified zero-based exact row index, preserved ties and negative score, and no member UUID/ring net/average rank fields in public rows.
- Existing 14 tables checked by full-content digest and row count before/after migration: unchanged. No test rows inserted.
- Because this is a December deployment, actual 2027 live and confirmed weeks must be checked after campaign starts. Security advisor flags the intended QR-authorized public SECURITY DEFINER RPC; its body validates the capability token before accessing the restricted board.
- Local headless Chromium binary was unavailable; published desktop cloud-browser verification confirmed demo layout, yearly/weekly and category switches, month/year controls, all-player disclosure, no demo JS application errors, and the public production ranking and upcoming week with no private graph. Smartphone physical-device and real authenticated member UI remain unverified. A final chart-padding adjustment separates the ring plot from axis labels.

## Migration

`crown_ranking_dashboard_2027` (`database/ranking_dashboard_2027.sql`) applied to production. If reverting the UI, the read-only RPC can remain and does not affect older clients. Removal requires separate authorization.

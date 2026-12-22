# Visit stamps (2027)
Approved 2026-12-23. Starts on business date 2027-01-01 (Asia/Tokyo, 05:00).
- Source: distinct tournament event dates and ring play dates, excluding future dates and 2026; daily gacha is not a visit.
- One stamp per business day. A card expires at the start of the same calendar day two months after the first visit (last valid business day is the preceding day); a card ends upon 20 stamps. The next card starts on the next distinct visit. Cards carry over annual rating seasons.
- Milestones: 3, 5, 10, 15, 20. UI provides progress and card archive; member and staff can refresh after result entry. Reward issuance and redemption are intentionally disabled pending compliance/operational verification. Existing coupons and daily gacha are unchanged.
- Source result changes reconcile valid derived visits and cards without deleting source records. Deferred triggers run after rating insert/correction transactions, and member/staff reads also reconcile. Once issuance is enabled, add immutable issuance ledger and manual review for corrections affecting issued rewards.
- New tables crown_stamp_cards, crown_stamp_visit_days: RLS enabled, no direct anon/authenticated access. Member access uses existing QR capability; staff access checks auth.uid and active staff.
- Tests: rollback fixture covers mixed sources, zero net ring play, 2026/future exclusion, duplicate date, 20+1 rollover, result deletion and correction, empty new card, disabled issuance, permission checks. Read-only recursive plan tests include exact expiry boundary, leap-year month, and year crossover.
- Apply SQL using the approved Supabase migration process (database/visit_stamps_2027.sql). This is a repository reference SQL file, not a CLI-generated migration path.

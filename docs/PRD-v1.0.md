# Zytuna Knowledge Club — Super Admin & Finance Upgrade (PRD v1.0)

**Date:** 16 December 2026  
**Owner:** Zytuna Knowledge Club  
**Repository:** `https://github.com/Anas-Shareef/Zytuna-Knowledge-Club` (`main`)  
**Live:** `https://zytuna-knowledge-club-7fbx.vercel.app`

## 1. Mission and Baseline
Upgrade the existing application in place; do not rebuild it or introduce a second financial engine. Deliver simple daily administration, consistent responsive side panels, row and bulk actions where safe, dynamic Finance categories, and a comprehensible zero-commission chit lifecycle with scheduled, shareable draws. Maintain member and admin portals, existing authentication, financial balances and historical records.

## 2. Product Decisions and Boundaries
- **Mandatory:** All applicable forms use right-side panels; bulk edit and delete-equivalent actions on all eligible records; zero commission/dividend in new chit groups; random and manual receiver selection; redraw/respin and shareable dated draw workspace; GitHub commit/PR and Vercel release after gates; versioned Supabase SQL files in `docs/db/supabase-sql/`.
- **Defaults applied (restrictive until owner overrides):**
  - Hybrid selection (`hybrid`) supported for new chit groups alongside `spin` and `manual`.
  - One member = one slot = one payout (`total_cycles = member_slots`).
  - One authorized redraw default (`max_redraws = 1`, configurable 0–5).
  - Require paid-up through current cycle (`require_paid_up = true`).
  - Shareable draw link (`/chit-draw/$token`) is a revocable read-only capability with SHA-256 hashed token at rest and sanitized projection (no phone, email, bank, dues, or private notes).
  - Atomic batches for homogeneous bulk edits, max 100 selected IDs per request; bulk financial posting/approval OFF by default; historical financial records never hard-deleted.
  - Date/time displayed in `Asia/Kolkata`, persisted in `timestamptz` UTC; rupees displayed, integer paise persisted.

## 3. Out of Scope
Auctions, commissions, and dividends for new schemes; arbitrary ledger routing editor; mass permanent deletion; direct ledger mutations; secret exposure; unapproved financial rule changes; production data cleanup or destructive migrations. Preserve historical auction/commission/dividend records without rewriting them.

-- Migration 020: Post-Encounter Probe "I said it in other words" flags.
--
-- Formative only: the scoring engine, the automatic score, the pass mark and the
-- probe's own hits / points are not read or changed by this column.
--
--   session_probe_answers.review_flags : JSONB array, one entry per key point the
--       student marked as missed unfairly: {key, text, flagged_at}. text = the answer
--       as it was scored. One entry per key point (the API does not add a second).
--       Read later by scripts/list_probe_flags.py to review new synonyms by hand.
--
-- Idempotent (IF NOT EXISTS only); deletes and changes no existing data (old rows get
-- an empty array). Needs 019.
-- Run:  psql -d "<db>" -f sql/020_probe_review_flags.sql
-- Must run before this branch's API code is deployed (the report reads the column).

BEGIN;

ALTER TABLE public.session_probe_answers
    ADD COLUMN IF NOT EXISTS review_flags JSONB NOT NULL DEFAULT '[]'::jsonb;

COMMENT ON COLUMN public.session_probe_answers.review_flags IS
    'Post-Encounter Probe: key points the student flagged "said in other words" [{key, text, flagged_at}] (for synonym review; no score effect).';

COMMIT;

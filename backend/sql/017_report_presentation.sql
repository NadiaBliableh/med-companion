-- Migration 017: data for a readable final report (presentation only; scoring unchanged).
--   rubric_items.item_sources     : the item's sources copied verbatim from the case file
--                                   ([{title, section, quote, url}]). The report shows the
--                                   first quote as "why it matters" for a missed item;
--                                   no source = nothing shown (no invented text).
--   clinical_cases.prep_lesson_id : the OSCE Prep lesson that covers this case
--                                   (mobile/assets/osce_prep/lessons/<id>.json), or NULL.
-- Idempotent. seeds/seed_case.py fills both columns.
BEGIN;

ALTER TABLE public.rubric_items
    ADD COLUMN IF NOT EXISTS item_sources JSONB;

ALTER TABLE public.clinical_cases
    ADD COLUMN IF NOT EXISTS prep_lesson_id VARCHAR(100);

COMMENT ON COLUMN public.rubric_items.item_sources IS
    'Verbatim sources of this rubric item from the case file ([{title, section, quote, url}]). Report presentation only.';
COMMENT ON COLUMN public.clinical_cases.prep_lesson_id IS
    'OSCE Prep lesson id covering this case (e.g. im.cvs.chest-pain), shown as a link in the final report.';

COMMIT;

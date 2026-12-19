-- Migration 016: neutral case titles before submit + stable case key.
-- clinical_cases.title keeps the full title ("Chest pain – Anterior STEMI") for staff and
-- for the final report. Students see display_title (presenting complaint only) in every
-- list before submit. case_key is the seed file name (stable across servers), so the app
-- can find a case without matching on its title.
-- Idempotent. Seeds (seeds/seed_case.py) set both columns; the backfill below only covers
-- rows seeded before this migration, so the library never falls back to the full title.
BEGIN;

ALTER TABLE public.clinical_cases
    ADD COLUMN IF NOT EXISTS display_title VARCHAR(200),
    ADD COLUMN IF NOT EXISTS case_key VARCHAR(100);

CREATE UNIQUE INDEX IF NOT EXISTS clinical_cases_case_key_uq
    ON public.clinical_cases (case_key) WHERE case_key IS NOT NULL;

-- One-off backfill for rows seeded before 016 (titles are "<complaint> – <diagnosis>").
-- The next seed run overwrites it with the value from the case file.
UPDATE public.clinical_cases
SET display_title = TRIM(split_part(title, ' – ', 1))
WHERE display_title IS NULL AND position(' – ' IN title) > 0;

COMMENT ON COLUMN public.clinical_cases.display_title IS
    'Presenting complaint only (no diagnosis). Shown to students before submit; title is revealed in the final report.';
COMMENT ON COLUMN public.clinical_cases.case_key IS
    'Stable key = seed file name without .json (e.g. um_jamil_af). Set by seeds/seed_case.py.';

COMMIT;

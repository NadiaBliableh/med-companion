-- Forward-only integration migration 014.
-- Retain rubric rows referenced by historical evaluations while excluding retired
-- timing criteria from new scoring. Idempotent for databases that applied the
-- source branch's migration 013 before this integration was assembled.
BEGIN;

ALTER TABLE public.rubric_items
    ADD COLUMN IF NOT EXISTS retired_at TIMESTAMPTZ;

COMMENT ON COLUMN public.rubric_items.retired_at IS
    'Set by seeds/seed_case.py when an item is no longer in the case file but old evaluations reference it; NULL = active.';

COMMIT;

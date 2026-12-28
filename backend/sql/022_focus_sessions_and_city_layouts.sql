-- Migration 022: focus sessions from the app, and the "city journey" layouts.
--
--   focus_sessions (table of migration 002, extended; old rows are not changed):
--     client_id : UUID made by the app per session. UNIQUE per student, so a retried
--                 POST (offline queue) never makes a second row. NULL on old rows
--                 (NULLs are distinct, so the unique index ignores them).
--     kind      : 'in_app' or 'outside' (studying from a book, a lecture...).
--                 NULL on old rows. An 'outside' session counts for study time and
--                 for the city, but not for the streak (app/students/service.py).
--     activity  : what was studied ('plan', 'lesson', 'cards', 'quiz', 'body',
--                 'outside'). NULL on old rows.
--   The app saves a session once, when it is over: phase 'study', status 'completed',
--   planned_seconds = planned length plus added minutes,
--   accumulated_active_seconds = minutes studied (never above planned_seconds).
--
--   city_layouts : what a student placed in one city, one row per student + city.
--     layout = [{"item", "x", "z", "r"}], checked by the API against
--     mobile/web/city_journey/data.json before it is stored. Visual only: nothing
--     else reads this table.
--
-- Safe to run twice (IF NOT EXISTS everywhere); deletes and rewrites nothing.
-- Needs 002. Must run BEFORE this branch's API code is deployed: the profile
-- overview (streak) reads focus_sessions.kind.
-- Run:  psql -v ON_ERROR_STOP=1 -d "<db>" -f sql/022_focus_sessions_and_city_layouts.sql
BEGIN;

ALTER TABLE public.focus_sessions ADD COLUMN IF NOT EXISTS client_id UUID;
ALTER TABLE public.focus_sessions ADD COLUMN IF NOT EXISTS kind VARCHAR(10);
ALTER TABLE public.focus_sessions ADD COLUMN IF NOT EXISTS activity VARCHAR(20);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.focus_sessions'::regclass
          AND conname = 'focus_sessions_kind_check'
    ) THEN
        ALTER TABLE public.focus_sessions
            ADD CONSTRAINT focus_sessions_kind_check
            CHECK (kind IS NULL OR kind IN ('in_app', 'outside'));
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.focus_sessions'::regclass
          AND conname = 'focus_sessions_activity_check'
    ) THEN
        ALTER TABLE public.focus_sessions
            ADD CONSTRAINT focus_sessions_activity_check
            CHECK (activity IS NULL OR activity IN
                   ('plan', 'lesson', 'cards', 'quiz', 'body', 'outside'));
    END IF;
END
$$;

CREATE UNIQUE INDEX IF NOT EXISTS focus_sessions_student_client_key
    ON public.focus_sessions (student_id, client_id);

COMMENT ON COLUMN public.focus_sessions.client_id IS
    'UUID from the app; UNIQUE per student so a retried POST is a no-op. NULL on rows older than migration 022.';
COMMENT ON COLUMN public.focus_sessions.kind IS
    'in_app | outside. outside does not count for the streak. NULL (old rows) counts as before.';

CREATE TABLE IF NOT EXISTS public.city_layouts (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id BIGINT NOT NULL
        REFERENCES public.student_profiles (user_id) ON DELETE RESTRICT,
    city_id TEXT NOT NULL
        CHECK (char_length(city_id) BETWEEN 1 AND 40),
    layout JSONB NOT NULL DEFAULT '[]'::jsonb
        CHECK (jsonb_typeof(layout) = 'array'),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT city_layouts_student_city_key UNIQUE (student_id, city_id)
);

COMMENT ON TABLE public.city_layouts IS
    'City journey (study-hours reward): items placed by a student in one city. Visual only.';

COMMIT;

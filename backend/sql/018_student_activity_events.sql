-- Migration 018: study activity events (for the streak and weekly activity).
--   student_activity_events : one row per finished learning activity that has no
--                             server-side record of its own (ECG exercise answered,
--                             ABG case finished, OSCE Prep lesson or activity finished).
--                             Sent by the app with POST /students/me/activity.
--   client_event_id         : UUID made by the app per event. UNIQUE per student, so a
--                             retried POST (offline queue) never makes a second row.
--   occurred_at             : when the activity happened; the server clamps it to
--                             [now - 2 days, now].
-- OSCE station sessions are NOT stored here: a completed osce_sessions row counts
-- by itself (see app/students/service.py).
-- Idempotent (IF NOT EXISTS). Adds a table only; no existing data is changed.
-- Run:  psql -d "<db>" -f sql/018_student_activity_events.sql
BEGIN;

CREATE TABLE IF NOT EXISTS public.student_activity_events (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id BIGINT NOT NULL
        REFERENCES public.student_profiles (user_id) ON DELETE RESTRICT,
    kind TEXT NOT NULL
        CHECK (kind IN ('osce_session', 'ecg_exercise', 'abg_case',
                        'osce_prep_lesson', 'osce_prep_activity', 'lesson')),
    ref TEXT NOT NULL
        CHECK (char_length(ref) BETWEEN 1 AND 120),
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    client_event_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT student_activity_events_client_event_key
        UNIQUE (student_id, client_event_id)
);

CREATE INDEX IF NOT EXISTS student_activity_events_student_occurred_idx
    ON public.student_activity_events (student_id, occurred_at);

COMMENT ON TABLE public.student_activity_events IS
    'Finished learning activities reported by the app (ECG, ABG, OSCE Prep). Any row makes its Asia/Hebron local day a study day for the streak.';
COMMENT ON COLUMN public.student_activity_events.client_event_id IS
    'UUID from the app; UNIQUE per student so a retried POST is a no-op.';

COMMIT;

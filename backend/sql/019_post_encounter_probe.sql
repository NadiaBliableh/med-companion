-- Migration 019: Post-Encounter Probe (examiner's oral questions after submit).
--
-- Formative only: nothing here is read by the scoring engine, the automatic score
-- or the pass mark (session_evaluations / evaluation_items are untouched).
--
--   case_versions.probe_settings : {examiner_avatar, seconds_per_question} from the
--                                  case file's "post_encounter" block, or NULL.
--   case_probe_questions         : the questions of one case version. key_points uses
--                                  the same rule shapes as a submission rubric rule
--                                  (synonyms | any + and_any | groups + min_groups).
--                                  retired_at: removed from the case file but already
--                                  answered in an old session (same idea as 014).
--   session_probe_answers        : one answer per (session, student, question). Each
--                                  participant of a shared session answers alone.
--                                  hits = snapshot [{key, label, hit}] taken when the
--                                  answer was scored, so later edits of the case file
--                                  do not change an old report. transcript_raw = what
--                                  Whisper returned before the student edited it
--                                  (NULL for a typed answer). No audio is stored.
--
-- Idempotent (IF NOT EXISTS only); deletes and changes no existing data.
-- Run:  psql -d "<db>" -f sql/019_post_encounter_probe.sql
-- Must run before this branch's API code is deployed (seed_case.py and the report
-- read these objects).

BEGIN;

ALTER TABLE public.case_versions
    ADD COLUMN IF NOT EXISTS probe_settings JSONB;

CREATE TABLE IF NOT EXISTS public.case_probe_questions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    case_version_id BIGINT NOT NULL
        REFERENCES public.case_versions (id) ON DELETE CASCADE,
    question_key VARCHAR(100) NOT NULL,
    domain VARCHAR(20) NOT NULL
        CHECK (domain IN ('diagnosis', 'investigations', 'management', 'safety')),
    display_order INTEGER NOT NULL DEFAULT 0,
    prompt_ar TEXT NOT NULL,
    prompt_en TEXT,
    key_points JSONB NOT NULL,
    model_answer TEXT NOT NULL,
    sources JSONB,
    needs_review BOOLEAN NOT NULL DEFAULT TRUE,
    retired_at TIMESTAMPTZ,
    UNIQUE (case_version_id, question_key)
);

CREATE TABLE IF NOT EXISTS public.session_probe_answers (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id BIGINT NOT NULL
        REFERENCES public.osce_sessions (id) ON DELETE CASCADE,
    student_id BIGINT NOT NULL
        REFERENCES public.student_profiles (user_id) ON DELETE CASCADE,
    question_id BIGINT NOT NULL
        REFERENCES public.case_probe_questions (id) ON DELETE RESTRICT,
    input_method VARCHAR(10) NOT NULL
        CHECK (input_method IN ('speech', 'text')),
    transcript_raw TEXT,
    answer_text TEXT NOT NULL,
    answer_seconds SMALLINT CHECK (answer_seconds IS NULL OR answer_seconds >= 0),
    timed_out BOOLEAN NOT NULL DEFAULT FALSE,
    hits JSONB NOT NULL,
    points_hit SMALLINT NOT NULL CHECK (points_hit >= 0),
    points_total SMALLINT NOT NULL CHECK (points_total >= points_hit),
    client_answer_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (session_id, student_id, question_id)
);

COMMENT ON TABLE public.case_probe_questions IS
    'Post-Encounter Probe: examiner questions of a case version (formative, not in the score).';
COMMENT ON TABLE public.session_probe_answers IS
    'Post-Encounter Probe: one scored answer per session, student and question (formative).';
COMMENT ON COLUMN public.case_versions.probe_settings IS
    'Post-Encounter Probe settings from the case file: {examiner_avatar, seconds_per_question}.';

COMMIT;

-- Migration 021: AI suggestions for examiner items and post-encounter answers.
--
-- Formative only: nothing here is read by the scoring engine, the automatic score,
-- the pass mark or the probe's keyword hits. session_evaluations, evaluation_items
-- and session_probe_answers are not changed.
--
--   osce_ai_reviews         : one model call. scope 'rubric' = the session's examiner
--                             (llm) items, once per session; scope 'probe' = one
--                             student's post-encounter answers, once per session and
--                             student. The two unique indexes are the "one call only"
--                             guard: the row is inserted (status 'pending') before the
--                             call. status 'failed' + error_code = no suggestion; the
--                             report then says "not available".
--   osce_ai_review_items    : one row per rubric item or key point of a review.
--                             model_verdict = what the model said (NULL = missing from
--                             its answer); final_verdict = after the code checked the
--                             quotes; suggestion = the fixed rule's output
--                             (met | not_met | needs_examiner); reason_code says why.
--                             quotes = the student's own words, checked against the
--                             session: [{text, message_id, student_id, t_seconds}].
--   osce_examiner_overrides : a human examiner's decision (users.role 'reviewer') on a
--                             rubric item or a key point. Append-only: the newest row
--                             of a target is the decision. Never changes the score.
--
-- Idempotent (IF NOT EXISTS only); deletes and changes no existing data. Needs 019.
-- Run:  psql -d "<db>" -f sql/021_osce_ai_reviews.sql
-- Must run before this branch's API code is deployed with AI_GRADER_ENABLED=true
-- (with the flag off, which is the default, these tables are not read).

BEGIN;

CREATE TABLE IF NOT EXISTS public.osce_ai_reviews (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id BIGINT NOT NULL
        REFERENCES public.osce_sessions (id) ON DELETE CASCADE,
    scope VARCHAR(10) NOT NULL CHECK (scope IN ('rubric', 'probe')),
    student_id BIGINT
        REFERENCES public.student_profiles (user_id) ON DELETE CASCADE,
    status VARCHAR(10) NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'ready', 'failed')),
    error_code VARCHAR(40),
    model_name VARCHAR(150) NOT NULL CHECK (LENGTH(TRIM(model_name)) > 0),
    prompt_version VARCHAR(40) NOT NULL,
    rule_version VARCHAR(40) NOT NULL,
    skipped_messages SMALLINT NOT NULL DEFAULT 0 CHECK (skipped_messages >= 0),
    input_truncated BOOLEAN NOT NULL DEFAULT FALSE,
    input_tokens INTEGER CHECK (input_tokens IS NULL OR input_tokens >= 0),
    output_tokens INTEGER CHECK (output_tokens IS NULL OR output_tokens >= 0),
    latency_ms INTEGER CHECK (latency_ms IS NULL OR latency_ms >= 0),
    raw_output JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    finished_at TIMESTAMPTZ,
    CHECK ((scope = 'rubric' AND student_id IS NULL)
        OR (scope = 'probe' AND student_id IS NOT NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS osce_ai_reviews_rubric_once
    ON public.osce_ai_reviews (session_id) WHERE scope = 'rubric';
CREATE UNIQUE INDEX IF NOT EXISTS osce_ai_reviews_probe_once
    ON public.osce_ai_reviews (session_id, student_id) WHERE scope = 'probe';

CREATE TABLE IF NOT EXISTS public.osce_ai_review_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    review_id BIGINT NOT NULL
        REFERENCES public.osce_ai_reviews (id) ON DELETE CASCADE,
    target_type VARCHAR(12) NOT NULL CHECK (target_type IN ('rubric_item', 'key_point')),
    rubric_item_id BIGINT
        REFERENCES public.rubric_items (id) ON DELETE RESTRICT,
    probe_answer_id BIGINT
        REFERENCES public.session_probe_answers (id) ON DELETE CASCADE,
    key_point VARCHAR(100),
    model_verdict VARCHAR(10)
        CHECK (model_verdict IS NULL OR model_verdict IN ('met', 'not_met', 'unclear')),
    final_verdict VARCHAR(10) NOT NULL
        CHECK (final_verdict IN ('met', 'not_met', 'unclear')),
    reason_code VARCHAR(30) NOT NULL CHECK (LENGTH(TRIM(reason_code)) > 0),
    suggestion VARCHAR(16) NOT NULL
        CHECK (suggestion IN ('met', 'not_met', 'needs_examiner')),
    quotes JSONB NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(quotes) = 'array'),
    CHECK ((target_type = 'rubric_item' AND rubric_item_id IS NOT NULL
            AND probe_answer_id IS NULL AND key_point IS NULL)
        OR (target_type = 'key_point' AND rubric_item_id IS NULL
            AND probe_answer_id IS NOT NULL AND key_point IS NOT NULL)),
    UNIQUE (review_id, rubric_item_id),
    UNIQUE (review_id, probe_answer_id, key_point)
);

CREATE TABLE IF NOT EXISTS public.osce_examiner_overrides (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id BIGINT NOT NULL
        REFERENCES public.osce_sessions (id) ON DELETE CASCADE,
    target_type VARCHAR(12) NOT NULL CHECK (target_type IN ('rubric_item', 'key_point')),
    rubric_item_id BIGINT
        REFERENCES public.rubric_items (id) ON DELETE RESTRICT,
    probe_answer_id BIGINT
        REFERENCES public.session_probe_answers (id) ON DELETE CASCADE,
    key_point VARCHAR(100),
    decision VARCHAR(10) NOT NULL CHECK (decision IN ('met', 'not_met')),
    note TEXT CHECK (note IS NULL OR LENGTH(note) <= 500),
    examiner_user_id BIGINT NOT NULL
        REFERENCES public.users (id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK ((target_type = 'rubric_item' AND rubric_item_id IS NOT NULL
            AND probe_answer_id IS NULL AND key_point IS NULL)
        OR (target_type = 'key_point' AND rubric_item_id IS NULL
            AND probe_answer_id IS NOT NULL AND key_point IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS osce_examiner_overrides_session
    ON public.osce_examiner_overrides (session_id, id);

COMMENT ON TABLE public.osce_ai_reviews IS
    'AI suggestions: one model call per session (rubric) or per session and student (probe). Formative, not in the score.';
COMMENT ON TABLE public.osce_ai_review_items IS
    'AI suggestions: verdict, checked quotes and rule output per rubric item or key point. Formative, not in the score.';
COMMENT ON TABLE public.osce_examiner_overrides IS
    'Human examiner decisions on examiner items and key points (append-only; newest wins). Never changes the automatic score.';

COMMIT;

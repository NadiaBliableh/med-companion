-- Med Companion — migration 014: AI tutor (adapted from Nadia's 005_ai_tutor_conversations).
--
-- 1) lessons.lesson_key: a stable key per lesson (e.g. 'cv_cardiac_cycle').
--    The tutor and the app find a lesson by this key, never by its DB id or its
--    English title (ids differ between databases). NULL = lesson not used by the tutor.
--    Backfilled here for the five cardiovascular lessons of
--    "Cardiovascular System" / "Heart Structure & Blood Flow" (matched once, by title).
-- 2) ai_tutor_conversations / ai_tutor_messages: a student's tutor history.
--    Deleting a student profile or a conversation deletes its tutor history
--    (CASCADE), so the history never blocks deleting an account.
--    ai_tutor_messages.lesson_key = the lesson whose sections grounded the answer.
--
-- Rate limiting reuses public.login_attempts (009); no new table.
-- Additive and re-runnable (IF NOT EXISTS / guarded UPDATE). Changes no existing data
-- except filling lesson_key where it is still NULL.
-- Run: psql -d "<db>" -f sql/014_ai_tutor.sql   (or scripts/migrate.sh on the server)

BEGIN;

-- ------------------------------------------------------------------ lessons.lesson_key
ALTER TABLE public.lessons
    ADD COLUMN IF NOT EXISTS lesson_key VARCHAR(60);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'lessons_lesson_key_format_chk'
    ) THEN
        ALTER TABLE public.lessons
            ADD CONSTRAINT lessons_lesson_key_format_chk
            CHECK (lesson_key IS NULL OR lesson_key ~ '^[a-z][a-z0-9_]{1,59}$');
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS lessons_lesson_key_idx
    ON public.lessons (lesson_key)
    WHERE lesson_key IS NOT NULL;

UPDATE public.lessons AS l
SET lesson_key = v.lesson_key
FROM (VALUES
        ('Heart Chambers',               'cv_heart_chambers'),
        ('Heart Valves & Great Vessels', 'cv_valves_great_vessels'),
        ('Blood Flow Through the Heart', 'cv_blood_flow'),
        ('Cardiac Cycle',                'cv_cardiac_cycle'),
        ('Cardiac Conduction System',    'cv_conduction_system')
     ) AS v(title_en, lesson_key),
     public.topics AS t,
     public.subjects AS s
WHERE l.topic_id = t.id
  AND t.subject_id = s.id
  AND s.name_en = 'Cardiovascular System'
  AND t.name_en = 'Heart Structure & Blood Flow'
  AND l.title_en = v.title_en
  AND l.lesson_key IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.lessons o WHERE o.lesson_key = v.lesson_key);

-- ------------------------------------------------------------------ tutor history
CREATE TABLE IF NOT EXISTS public.ai_tutor_conversations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id BIGINT NOT NULL
        REFERENCES public.student_profiles (user_id) ON DELETE CASCADE,
    title VARCHAR(120) NOT NULL CHECK (LENGTH(TRIM(title)) > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ai_tutor_conversations_student_updated_idx
    ON public.ai_tutor_conversations (student_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS public.ai_tutor_messages (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    conversation_id BIGINT NOT NULL
        REFERENCES public.ai_tutor_conversations (id) ON DELETE CASCADE,
    role VARCHAR(10) NOT NULL CHECK (role IN ('user', 'assistant')),
    content TEXT NOT NULL CHECK (LENGTH(content) BETWEEN 1 AND 12000),
    lesson_key VARCHAR(60),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ai_tutor_messages_conversation_id_idx
    ON public.ai_tutor_messages (conversation_id, id);

COMMIT;

-- Forward-only AI Tutor schema upgrade. Migration 013 already created the
-- conversation tables in this integration. This migration also supports a
-- database where those tables were not created, and upgrades existing RESTRICT
-- foreign keys without deleting conversation rows.
BEGIN;

ALTER TABLE public.lessons
    ADD COLUMN IF NOT EXISTS lesson_key VARCHAR(60);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'lessons_lesson_key_format_chk'
          AND conrelid = 'public.lessons'::regclass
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
  AND NOT EXISTS (
      SELECT 1 FROM public.lessons o WHERE o.lesson_key = v.lesson_key
  );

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

ALTER TABLE public.ai_tutor_messages
    ADD COLUMN IF NOT EXISTS lesson_key VARCHAR(60);

-- Upgrade the existing 013 RESTRICT constraints deliberately. The foreign keys
-- ensure there are no orphan rows before replacement; all conversation data stays.
ALTER TABLE public.ai_tutor_conversations
    DROP CONSTRAINT IF EXISTS ai_tutor_conversations_student_id_fkey;
ALTER TABLE public.ai_tutor_conversations
    ADD CONSTRAINT ai_tutor_conversations_student_id_fkey
    FOREIGN KEY (student_id) REFERENCES public.student_profiles (user_id)
    ON DELETE CASCADE;

ALTER TABLE public.ai_tutor_messages
    DROP CONSTRAINT IF EXISTS ai_tutor_messages_conversation_id_fkey;
ALTER TABLE public.ai_tutor_messages
    ADD CONSTRAINT ai_tutor_messages_conversation_id_fkey
    FOREIGN KEY (conversation_id) REFERENCES public.ai_tutor_conversations (id)
    ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS ai_tutor_messages_conversation_id_idx
    ON public.ai_tutor_messages (conversation_id, id);

COMMIT;

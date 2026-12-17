-- Additive persistence for authenticated tutor conversations.
-- Existing accounts and learning data are untouched.
BEGIN;

CREATE TABLE IF NOT EXISTS public.ai_tutor_conversations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id BIGINT NOT NULL REFERENCES public.student_profiles(user_id) ON DELETE RESTRICT,
    title VARCHAR(120) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ai_tutor_conversations_student_updated_idx
    ON public.ai_tutor_conversations(student_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS public.ai_tutor_messages (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    conversation_id BIGINT NOT NULL REFERENCES public.ai_tutor_conversations(id) ON DELETE RESTRICT,
    role VARCHAR(10) NOT NULL CHECK (role IN ('user', 'assistant')),
    content TEXT NOT NULL CHECK (length(content) BETWEEN 1 AND 12000),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ai_tutor_messages_conversation_id_idx
    ON public.ai_tutor_messages(conversation_id, id);

COMMIT;

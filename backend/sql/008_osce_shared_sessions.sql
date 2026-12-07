-- Med Companion — migration 008
-- الجلسة المشتركة في محطة OSCE: أكثر من طالب (2–4) على نفس جلسة المريض.
--
-- لماذا كل تغيير:
--   - osce_sessions.join_code: كود قصير (أحرف وأرقام) يعطيه صاحب الجلسة لزملائه
--     ليدخلوا عليها. فريد بين الجلسات التي لها كود؛ NULL للجلسات القديمة.
--   - osce_session_participants: من يحقّ له الدخول على الجلسة. صاحب الجلسة يبقى
--     في osce_sessions.student_id (role='host' هنا)، والمنضمّون role='member'.
--     التقييم جماعي: كل الأسئلة والأفعال تُسجَّل على نفس الجلسة.
--   - session_messages/session_actions.actor_student_id: من الطالب الذي سأل أو
--     نفّذ الفعل (لعرض مساهمة كل طالب لاحقًا). NULL للصفوف القديمة ولرسائل المريض.
--
-- آمن وقابل لإعادة التشغيل: ADD COLUMN/CREATE ... IF NOT EXISTS. لا يحذف ولا
-- يعدّل أي بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/008_osce_shared_sessions.sql

BEGIN;

-- 1) كود الانضمام ------------------------------------------------------------
ALTER TABLE public.osce_sessions
    ADD COLUMN IF NOT EXISTS join_code VARCHAR(8)
        CHECK (join_code IS NULL OR join_code ~ '^[A-Z0-9]{6,8}$');

CREATE UNIQUE INDEX IF NOT EXISTS osce_sessions_join_code_key
    ON public.osce_sessions (join_code) WHERE join_code IS NOT NULL;

-- 2) المشاركون ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.osce_session_participants (
    session_id BIGINT NOT NULL,
    student_id BIGINT NOT NULL,
    role VARCHAR(10) NOT NULL DEFAULT 'member'
        CHECK (role IN ('host','member')),
    joined_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (session_id, student_id),
    FOREIGN KEY (session_id)
        REFERENCES public.osce_sessions (id) ON DELETE RESTRICT,
    FOREIGN KEY (student_id)
        REFERENCES public.student_profiles (user_id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS osce_session_participants_student_id_idx
    ON public.osce_session_participants (student_id);

-- 3) من نفّذ كل رسالة/فعل -----------------------------------------------------
ALTER TABLE public.session_messages
    ADD COLUMN IF NOT EXISTS actor_student_id BIGINT
        REFERENCES public.student_profiles (user_id) ON DELETE RESTRICT;

ALTER TABLE public.session_actions
    ADD COLUMN IF NOT EXISTS actor_student_id BIGINT
        REFERENCES public.student_profiles (user_id) ON DELETE RESTRICT;

COMMIT;

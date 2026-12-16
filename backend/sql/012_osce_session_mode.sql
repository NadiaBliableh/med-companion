-- Med Companion — migration 012
-- وضع المحطة: تدريب (practice) أو اختبار (exam).
--
-- لماذا كل تغيير:
--   - osce_sessions.mode: الوضع الذي اختاره صاحب الجلسة عند فتح الحالة. يسري على كل
--     المشاركين في الجلسة المشتركة. الافتراضي 'practice' (والجلسات القديمة تصير
--     practice). التقييم لا يتغيّر بالوضع.
--       practice: نقاط الإرشاد وأسماء المواقع ظاهرة، بلا حدّ زمني (عدّاد تصاعدي فقط).
--       exam:     بلا إرشاد، عدّاد تنازلي (exam_minutes)، ثم نموذج التسليم.
--   - case_versions.exam_minutes: مدة وضع الاختبار لهذه الحالة بالدقائق. NULL ⇒
--     الافتراضي في الـAPI (8 دقائق). منفصل عن time_limit_minutes (الحدّ الذي يُغلق
--     عنده الخادم الجلسة تلقائيًا).
--
-- آمن وقابل لإعادة التشغيل: ADD COLUMN IF NOT EXISTS فقط. لا يحذف ولا يعدّل أي
-- بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/012_osce_session_mode.sql
-- يجب تشغيله قبل نشر كود هذا الفرع (الـAPI يقرأ العمودين).

BEGIN;

ALTER TABLE public.osce_sessions
    ADD COLUMN IF NOT EXISTS mode VARCHAR(10) NOT NULL DEFAULT 'practice'
        CONSTRAINT osce_sessions_mode_check CHECK (mode IN ('practice', 'exam'));

ALTER TABLE public.case_versions
    ADD COLUMN IF NOT EXISTS exam_minutes SMALLINT
        CONSTRAINT case_versions_exam_minutes_check
        CHECK (exam_minutes IS NULL OR exam_minutes BETWEEN 1 AND 120);

COMMIT;

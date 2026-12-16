-- Med Companion — migration 013
-- بنود تقييم حُذفت من ملف الحالة لكن لها سجلّ تقييم قديم (evaluation_items تشير
-- إليها بـ ON DELETE RESTRICT)، فلا يمكن حذفها. بدل ذلك يضع seed_case.py وقتًا في
-- retired_at، فيتجاهلها التقييم المباشر والنهائي (service._load_rubric) وتبقى تقارير
-- الجلسات القديمة سليمة.
--
-- السبب المباشر (2026-12-16): إزالة كل بنود التوقيت (timing) من الحالات الاثنتي عشرة؛
-- بدون هذا العمود كانت البنود القديمة تبقى بالقاعدة بعد إعادة الزرع وتُحسب على الطالب.
--
-- آمن وقابل لإعادة التشغيل: ADD COLUMN IF NOT EXISTS فقط.
-- التشغيل:  psql -d "<db>" -f sql/013_rubric_items_retired.sql

BEGIN;

ALTER TABLE public.rubric_items
    ADD COLUMN IF NOT EXISTS retired_at TIMESTAMPTZ;

COMMENT ON COLUMN public.rubric_items.retired_at IS
    'Set by seeds/seed_case.py when the item is no longer in the case file but old evaluations reference it; NULL = active.';

COMMIT;

-- Med Companion — migration 006
-- مواءمة المخطط مع أول حالة OSCE حقيقية (أبو أحمد / STEMI). تغييران فقط:
--
--   1) rubric_items.scoring_guidance يصبح اختياريًا (قابل للـNULL):
--      في النظام الجديد المبني على القواعد (evidence_type/evidence_rule) صارت
--      منطق التقييم محمولة في evidence_rule، فأغلب المعايير لا تحتاج نصّ
--      توجيه يدوي. يبقى قيد "ليس فارغًا إن وُجد" (LENGTH(TRIM()) > 0) ساريًا
--      على القيم غير NULL.
--
--   2) case_versions.pass_mark (علامة النجاح للمحطة، SMALLINT، اختياري):
--      خاصية على مستوى نسخة الحالة لم تكن موجودة. أضفناها عمودًا أوّليًا بدل
--      حشرها في JSONB. إن فضّلتِ حسابها من مجموع الدرجات بدل تخزينها، نزيل
--      العمود لاحقًا.
--
--   3) osce_sessions.management_plan (نصّ خطة العلاج الذي يسلّمه الطالب، اختياري):
--      قواعد التقييم من نوع submission تقرأ حقول تسليم الطالب من osce_sessions
--      (proposed_diagnosis / differential_diagnosis / diagnostic_reasoning
--      موجودة). لم يكن هناك عمود للخطة، فأضفناه ليقرأه معيار الوقاية الثانوية.
--
-- آمن وقابل لإعادة التشغيل. لا يحذف ولا يعدّل أي بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/006_osce_case_fit.sql  (قاعدة الاختبار أثناء التطوير)

BEGIN;

-- 1) scoring_guidance اختياري (DROP NOT NULL بلا أثر إن كان كذلك أصلًا)
ALTER TABLE public.rubric_items ALTER COLUMN scoring_guidance DROP NOT NULL;

-- 2) علامة النجاح للمحطة
ALTER TABLE public.case_versions
    ADD COLUMN IF NOT EXISTS pass_mark SMALLINT CHECK (pass_mark >= 0);

-- 3) حقل خطة العلاج في تسليم الطالب
ALTER TABLE public.osce_sessions
    ADD COLUMN IF NOT EXISTS management_plan TEXT;

COMMIT;

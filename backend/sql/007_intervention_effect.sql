-- Med Companion — migration 007
-- يضيف أثر التدخّل على حالة المريض الظاهرة (العرض/avatar_settings).
-- مثال: GTN -> {"pain_level": 4}، مورفين -> {"pain_level": 2}.
-- العمود يحمل تعديلات تُدمج فوق avatar_settings الأساسي للحالة عند تنفيذ التدخّل.
--
-- آمن وقابل لإعادة التشغيل: ADD COLUMN IF NOT EXISTS، وبقيمة افتراضية فارغة
-- (لا أثر) للتدخّلات التي لا تغيّر العرض. لا يحذف ولا يعدّل بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/007_intervention_effect.sql
-- (على قاعدة الاختبار فقط أثناء التطوير.)

BEGIN;

ALTER TABLE public.case_interventions
    ADD COLUMN IF NOT EXISTS effect JSONB NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(effect) = 'object');

COMMIT;

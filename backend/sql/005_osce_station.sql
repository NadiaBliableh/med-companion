-- Med Companion — migration 005
-- محطة OSCE (المريض الافتراضي التفاعلي): يضيف التدخّلات العلاجية، ويربطها
-- بأفعال الجلسة، ويوسّع نظام التقييم (قواعد الأدلّة)، ويضيف حقول دعم للمطابقة
-- والتأخير الزمني للنتائج. لا واجهات ولا منطق هنا — تغييرات مخطط فقط.
--
-- لماذا كل تغيير:
--   - case_interventions: الإجراءات العلاجية المتاحة في الحالة (دواء/أكسجين/
--     تصعيد/إجراء)، كل واحد له نصّ استجابة يُعرض للطالب عند تنفيذه.
--   - session_actions.case_intervention_id: يربط فعل الجلسة بالتدخّل المُنفَّذ
--     (قابل للـNULL؛ FK مركّب عبر case_version_id ليضمن أن التدخّل من نفس نسخة
--     الحالة — بنفس نمط finding_id الموجود).
--   - action_type: قيمتان جديدتان 'intervention_given' و'escalation'.
--   - rubric_items.evidence_type/evidence_rule: نوع الدليل الذي يُثبت تحقّق
--     المعيار (سؤال/فعل/توقيت/ترتيب/غياب/تسليم/llm) وقاعدته المنظّمة (JSONB).
--   - session_messages.matched_fact_keys: مفاتيح الحقائق (case_facts) التي
--     طابقها سؤال الطالب — لتقييم مبني على القواعد لاحقًا.
--   - case_findings.result_delay_seconds: تأخير ظهور نتيجة الفحص (محاكاة زمن
--     المختبر/التصوير)؛ 0 = فورية.
--
-- آمن وقابل لإعادة التشغيل: CREATE/ADD ... IF [NOT] EXISTS، وإعادة بناء القيود
-- عبر DROP ... IF EXISTS ثم ADD باسم صريح. لا يحذف ولا يعدّل أي بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/005_osce_station.sql
-- (على قاعدة الاختبار فقط أثناء التطوير — لا تُشغَّل على قاعدة التطوير هنا.)

BEGIN;

-- 1) جدول التدخّلات العلاجية ---------------------------------------------------
CREATE TABLE IF NOT EXISTS public.case_interventions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    case_version_id BIGINT NOT NULL,
    intervention_key VARCHAR(100) NOT NULL
        CHECK (LENGTH(TRIM(intervention_key)) > 0),
    category VARCHAR(20) NOT NULL
        CHECK (category IN ('medication','oxygen','escalation','procedure')),
    label VARCHAR(200) NOT NULL CHECK (LENGTH(TRIM(label)) > 0),
    response_text TEXT NOT NULL CHECK (LENGTH(TRIM(response_text)) > 0),
    display_order INTEGER NOT NULL DEFAULT 0 CHECK (display_order >= 0),
    FOREIGN KEY (case_version_id)
        REFERENCES public.case_versions (id) ON DELETE RESTRICT,
    UNIQUE (case_version_id, intervention_key),
    -- يلزم لدعم الـFK المركّب من session_actions (بنفس نمط case_findings)
    UNIQUE (case_version_id, id)
);

CREATE INDEX IF NOT EXISTS case_interventions_case_version_id_idx
    ON public.case_interventions (case_version_id);

-- 2) ربط فعل الجلسة بالتدخّل (عمود + FK مركّب قابل للـNULL) --------------------
ALTER TABLE public.session_actions
    ADD COLUMN IF NOT EXISTS case_intervention_id BIGINT;

ALTER TABLE public.session_actions
    DROP CONSTRAINT IF EXISTS session_actions_case_intervention_fk;
ALTER TABLE public.session_actions
    ADD CONSTRAINT session_actions_case_intervention_fk
    FOREIGN KEY (case_version_id, case_intervention_id)
    REFERENCES public.case_interventions (case_version_id, id) ON DELETE RESTRICT;
-- ملاحظة: الـFK المركّب بوضع MATCH SIMPLE لا يُفحَص إذا كان case_intervention_id
-- فارغًا (NULL)، فتبقى الأفعال غير المرتبطة بتدخّل سليمة.

CREATE INDEX IF NOT EXISTS session_actions_case_intervention_id_idx
    ON public.session_actions (case_version_id, case_intervention_id);

-- 3) توسيع قيم action_type ----------------------------------------------------
ALTER TABLE public.session_actions
    DROP CONSTRAINT IF EXISTS session_actions_action_type_check;
ALTER TABLE public.session_actions
    ADD CONSTRAINT session_actions_action_type_check
    CHECK (action_type IN (
        'finding_requested','finding_viewed','note_added',
        'intervention_given','escalation'
    ));

-- إعادة بناء قيد الاقتران بين action_type والأعمدة المرجعية ليشمل القيم الجديدة.
-- بدون هذا التعديل سيرفض القيد الأصلي أي صف بقيمة action_type جديدة.
--   finding_requested/finding_viewed → finding_id مطلوب، لا تدخّل
--   intervention_given / escalation  → تدخّل مطلوب، لا finding
--   note_added                       → لا finding ولا تدخّل
-- ملاحظة: كون التدخّل المرتبط بـescalation من فئة 'escalation' تحديدًا يفرضه
-- trigger أدناه (لأن قيد CHECK لا يستطيع الاستعلام من جدول آخر).
ALTER TABLE public.session_actions
    DROP CONSTRAINT IF EXISTS session_actions_check;
ALTER TABLE public.session_actions
    ADD CONSTRAINT session_actions_check CHECK (
        (action_type IN ('finding_requested','finding_viewed')
            AND finding_id IS NOT NULL AND case_intervention_id IS NULL)
        OR (action_type IN ('intervention_given','escalation')
            AND finding_id IS NULL AND case_intervention_id IS NOT NULL)
        OR (action_type = 'note_added'
            AND finding_id IS NULL AND case_intervention_id IS NULL)
    );

-- 3b) فرض أن فعل 'escalation' يشير إلى تدخّل فئته 'escalation' --------------
-- لماذا trigger وليس CHECK: قيد CHECK في Postgres لا يمكنه الاستعلام من جدول
-- آخر (case_interventions). نستخدم trigger على مستوى القاعدة (وليس تحقّقًا في
-- التطبيق) لأن هذا ثابت سلامة بيانات يجب أن يصمد أمام أي مسار كتابة.
CREATE OR REPLACE FUNCTION public.session_actions_escalation_category_check()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    cat text;
BEGIN
    IF NEW.action_type = 'escalation' AND NEW.case_intervention_id IS NOT NULL THEN
        SELECT category INTO cat
        FROM public.case_interventions
        WHERE case_version_id = NEW.case_version_id
          AND id = NEW.case_intervention_id;
        IF cat IS DISTINCT FROM 'escalation' THEN
            RAISE EXCEPTION
                'escalation action must reference an intervention with category=escalation (got %)',
                cat
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS session_actions_escalation_category_trg
    ON public.session_actions;
CREATE TRIGGER session_actions_escalation_category_trg
    BEFORE INSERT OR UPDATE ON public.session_actions
    FOR EACH ROW
    EXECUTE FUNCTION public.session_actions_escalation_category_check();

-- 4) قواعد الأدلّة في معايير التقييم ------------------------------------------
-- evidence_type قابل للـNULL وبلا قيمة افتراضية: NULL = "لم يُضبَط بعد"، ويجب
-- على المقيّم مستقبلًا أن يرفض تقييم معيار نوعه NULL. يبقى CHECK على القيم
-- المسموحة (NULL يمرّ عبر IN فلا يُرفَض).
ALTER TABLE public.rubric_items
    ADD COLUMN IF NOT EXISTS evidence_type VARCHAR(20)
        CHECK (evidence_type IN (
            'question','action','timing','order','absence','submission','llm'
        ));
-- تقارب: لو طُبِّقت نسخة سابقة من 005 جعلت العمود NOT NULL DEFAULT 'llm'،
-- أعِدْه إلى القابلية للـNULL وبلا افتراضي (كلاهما بلا أثر إن كان كذلك أصلًا).
ALTER TABLE public.rubric_items ALTER COLUMN evidence_type DROP DEFAULT;
ALTER TABLE public.rubric_items ALTER COLUMN evidence_type DROP NOT NULL;

ALTER TABLE public.rubric_items
    ADD COLUMN IF NOT EXISTS evidence_rule JSONB NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(evidence_rule) = 'object');

-- 5) مفاتيح الحقائق المطابَقة لرسالة الطالب -----------------------------------
ALTER TABLE public.session_messages
    ADD COLUMN IF NOT EXISTS matched_fact_keys TEXT[] NOT NULL DEFAULT '{}';

-- 6) تأخير ظهور نتيجة الفحص ---------------------------------------------------
ALTER TABLE public.case_findings
    ADD COLUMN IF NOT EXISTS result_delay_seconds INTEGER NOT NULL DEFAULT 0
        CHECK (result_delay_seconds >= 0);

COMMIT;

-- Med Companion — migration 011
-- ربط النظارة أو المحطة بكود (OAuth 2.0 Device Authorization Grant، RFC 8628):
-- الجهاز يعرض كودًا قصيرًا، والطالب يكتبه في التطبيق ويوافق، فيدخل الجهاز دون
-- كتابة كلمة السر عليه.
--
-- جدول واحد جديد: device_authorizations (طلب ربط واحد لكل صف).
--   - device_code_hash: SHA-256 للكود السرّي الطويل الذي يبقى في الجهاز. الكود نفسه
--                       لا يُخزَّن (مثل توكن الجلسة).
--   - user_code:        الكود القصير الذي يكتبه الطالب (8 أحرف بلا شرطة). فريد.
--   - status:           pending → approved → used، أو pending → denied.
--   - user_id:          من وافق (أو رفض). NULL ما دام الطلب pending.
--   - device_id/label:  الجهاز الذي طلب الكود (لعرضه على الطالب قبل الموافقة،
--                       ولتسجيله في الجلسة — انظر migration 010).
--   - poll_interval / last_polled_at: لردّ slow_down إن سأل الجهاز أسرع من المسموح.
--   - expires_at:       10 دقائق من الطلب.
--
-- لا يُخزَّن عنوان الـIP في هذا الجدول. الصفوف المنتهية يحذفها الـAPI أولًا بأول.
--
-- آمن وقابل لإعادة التشغيل: CREATE ... IF NOT EXISTS فقط. لا يعدّل أي جدول قائم.
-- التشغيل:  psql -d "<db>" -f sql/011_device_authorizations.sql

BEGIN;

CREATE TABLE IF NOT EXISTS public.device_authorizations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_code_hash VARCHAR(64) NOT NULL UNIQUE
        CHECK (device_code_hash ~ '^[0-9a-f]{64}$'),
    user_code VARCHAR(8) NOT NULL UNIQUE
        CHECK (user_code ~ '^[BCDFGHJKLMNPQRSTVWXZ]{8}$'),
    status VARCHAR(10) NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'denied', 'used')),
    user_id BIGINT,
    device_id VARCHAR(64)
        CHECK (device_id IS NULL OR device_id ~ '^[A-Za-z0-9-]{8,64}$'),
    device_label VARCHAR(80),
    poll_interval SMALLINT NOT NULL DEFAULT 5 CHECK (poll_interval BETWEEN 1 AND 600),
    last_polled_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    decided_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ NOT NULL,

    CONSTRAINT device_authorizations_user_fk
        FOREIGN KEY (user_id) REFERENCES public.users (id) ON DELETE CASCADE,
    CONSTRAINT device_authorizations_expiry_valid
        CHECK (expires_at > created_at),
    -- طلب pending بلا مستخدم؛ وما عداه له مستخدم قرّر.
    CONSTRAINT device_authorizations_decision_valid
        CHECK ((status = 'pending') = (user_id IS NULL))
);

CREATE INDEX IF NOT EXISTS device_authorizations_expires_at_idx
    ON public.device_authorizations (expires_at);

COMMIT;

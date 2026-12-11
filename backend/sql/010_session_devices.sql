-- Med Companion — migration 010
-- الأجهزة المتصلة: لكل جلسة دخول معرّف الجهاز واسمه وآخر استخدام.
--
-- لماذا كل عمود (كلها على auth_sessions):
--   - device_id:    معرّف عشوائي يولّده العميل مرة واحدة ويحفظه (التطبيق في التخزين
--                   الآمن، صفحة المحطة في localStorage). ليس سرًّا ولا يكفي للدخول؛
--                   يُستعمل فقط لمعرفة «هل هذا جهاز دخل منه الحساب من قبل؟».
--                   NULL للجلسات القديمة وللعملاء الذين لا يرسلونه.
--   - device_label: اسم للعرض ("Android app"، "Chrome on Windows"، "Quest Browser").
--   - last_seen_at: آخر طلب بهذه الجلسة (يُحدَّث مرة كل 5 دقائق على الأكثر).
--
-- لا يُخزَّن عنوان الـIP في هذا الجدول.
--
-- آمن وقابل لإعادة التشغيل: إضافات فقط (ADD COLUMN / CREATE INDEX IF NOT EXISTS).
-- لا يحذف ولا يعدّل أي بيانات قائمة.
-- التشغيل:  psql -d "<db>" -f sql/010_session_devices.sql

BEGIN;

ALTER TABLE public.auth_sessions
    ADD COLUMN IF NOT EXISTS device_id VARCHAR(64),
    ADD COLUMN IF NOT EXISTS device_label VARCHAR(80),
    ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'auth_sessions_device_id_valid') THEN
        ALTER TABLE public.auth_sessions ADD CONSTRAINT auth_sessions_device_id_valid
            CHECK (device_id IS NULL OR device_id ~ '^[A-Za-z0-9-]{8,64}$');
    END IF;
END $$;

-- «هل دخل هذا الحساب من هذا الجهاز من قبل؟» وقائمة جلسات الحساب.
CREATE INDEX IF NOT EXISTS auth_sessions_user_device_idx
    ON public.auth_sessions (user_id, device_id);

COMMIT;

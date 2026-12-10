-- 009: real sign-up / sign-in.
--
-- What it adds
--   users                  phone (E.164, unique when present), phone_verified,
--                          email_verified, terms/research consent.
--   student_profiles       student_number; study_year becomes text with fixed
--                          values (year_1 .. year_6, intern).
--   auth_sessions          client ('app' | 'station') - decides the token lifetime.
--   pending_registrations  sign-up data waiting for the e-mail code; the real
--                          account is created only after the code is confirmed.
--   auth_codes             one-time codes for existing accounts
--                          (password reset, e-mail change, phone verification).
--   login_attempts         rate limiting: failed sign-ins (account + IP) and
--                          sign-up requests (per IP).
--
-- Existing accounts
--   * keep working: every new column is nullable or has a default;
--   * are marked email_verified = TRUE (they were created before codes existed);
--   * have no phone and no consent yet - the app asks for them at next sign-in;
--   * study_year 1..6 is converted to year_1..year_6 (NULL stays NULL).
--
-- Re-runnable: every statement is guarded.

BEGIN;

-- ---------------------------------------------------------------- users
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'users'
          AND column_name = 'email_verified'
    ) THEN
        ALTER TABLE public.users
            ADD COLUMN email_verified BOOLEAN NOT NULL DEFAULT FALSE;
        -- Only at the moment the column is created: accounts that already exist.
        UPDATE public.users SET email_verified = TRUE;
    END IF;
END $$;

ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS phone VARCHAR(16),
    ADD COLUMN IF NOT EXISTS phone_verified BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS terms_version VARCHAR(20),
    ADD COLUMN IF NOT EXISTS terms_accepted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS research_consent BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS research_consent_at TIMESTAMPTZ;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_phone_e164') THEN
        ALTER TABLE public.users ADD CONSTRAINT users_phone_e164
            CHECK (phone IS NULL OR phone ~ '^\+[1-9][0-9]{7,14}$');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_terms_together') THEN
        ALTER TABLE public.users ADD CONSTRAINT users_terms_together
            CHECK ((terms_version IS NULL) = (terms_accepted_at IS NULL));
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS users_phone_unique
    ON public.users (phone) WHERE phone IS NOT NULL;

-- ---------------------------------------------------------------- student_profiles
ALTER TABLE public.student_profiles
    ADD COLUMN IF NOT EXISTS student_number VARCHAR(30);

DO $$
DECLARE
    c RECORD;
BEGIN
    IF (SELECT data_type FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'student_profiles'
          AND column_name = 'study_year') = 'smallint' THEN
        -- the old CHECK (study_year BETWEEN 1 AND 6), whatever it was named
        FOR c IN
            SELECT con.conname
            FROM pg_constraint AS con
            JOIN pg_attribute AS att
              ON att.attrelid = con.conrelid AND att.attnum = ANY (con.conkey)
            WHERE con.conrelid = 'public.student_profiles'::regclass
              AND con.contype = 'c' AND att.attname = 'study_year'
        LOOP
            EXECUTE format('ALTER TABLE public.student_profiles DROP CONSTRAINT %I', c.conname);
        END LOOP;

        ALTER TABLE public.student_profiles
            ALTER COLUMN study_year TYPE VARCHAR(10)
            USING ('year_' || study_year::text);

        ALTER TABLE public.student_profiles
            ADD CONSTRAINT student_profiles_study_year_check
            CHECK (study_year IN ('year_1', 'year_2', 'year_3', 'year_4',
                                  'year_5', 'year_6', 'intern'));
    END IF;
END $$;

-- ---------------------------------------------------------------- auth_sessions
ALTER TABLE public.auth_sessions
    ADD COLUMN IF NOT EXISTS client VARCHAR(10) NOT NULL DEFAULT 'app';

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'auth_sessions_client_valid') THEN
        ALTER TABLE public.auth_sessions ADD CONSTRAINT auth_sessions_client_valid
            CHECK (client IN ('app', 'station'));
    END IF;
END $$;

-- ---------------------------------------------------------------- pending_registrations
-- One row per e-mail that has asked to sign up and not confirmed yet.
-- Signing up again with the same e-mail replaces the row. Rows older than
-- 24 hours are deleted by the API whenever a new sign-up arrives.
CREATE TABLE IF NOT EXISTS public.pending_registrations (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    full_name VARCHAR(150) NOT NULL CHECK (LENGTH(TRIM(full_name)) > 0),
    email VARCHAR(254) NOT NULL CHECK (email = LOWER(TRIM(email)) AND LENGTH(email) > 0),
    phone VARCHAR(16) NOT NULL CHECK (phone ~ '^\+[1-9][0-9]{7,14}$'),
    password_hash TEXT NOT NULL CHECK (LENGTH(TRIM(password_hash)) > 0),

    university VARCHAR(200),
    study_year VARCHAR(10) NOT NULL
        CHECK (study_year IN ('year_1', 'year_2', 'year_3', 'year_4',
                              'year_5', 'year_6', 'intern')),
    preferred_language VARCHAR(5) NOT NULL DEFAULT 'ar'
        CHECK (preferred_language IN ('ar', 'en')),

    terms_version VARCHAR(20) NOT NULL,
    terms_accepted_at TIMESTAMPTZ NOT NULL,
    research_consent BOOLEAN NOT NULL DEFAULT FALSE,

    -- e-mail code: only its hash is stored
    code_hash TEXT NOT NULL,
    code_expires_at TIMESTAMPTZ NOT NULL,
    attempts SMALLINT NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    last_sent_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    sends_in_window SMALLINT NOT NULL DEFAULT 1 CHECK (sends_in_window >= 0),
    send_window_start TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS pending_registrations_email_unique
    ON public.pending_registrations (email);
CREATE INDEX IF NOT EXISTS pending_registrations_created_at_idx
    ON public.pending_registrations (created_at);

-- ---------------------------------------------------------------- auth_codes
-- One live code per (account, purpose); asking again replaces it.
-- target = the NEW e-mail (email_change) or the phone being verified.
CREATE TABLE IF NOT EXISTS public.auth_codes (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES public.users (id) ON DELETE CASCADE,
    purpose VARCHAR(20) NOT NULL
        CHECK (purpose IN ('password_reset', 'email_change', 'phone_verify')),
    target VARCHAR(254),

    code_hash TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    attempts SMALLINT NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    consumed_at TIMESTAMPTZ,
    last_sent_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    sends_in_window SMALLINT NOT NULL DEFAULT 1 CHECK (sends_in_window >= 0),
    send_window_start TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT auth_codes_one_per_purpose UNIQUE (user_id, purpose)
);

-- ---------------------------------------------------------------- login_attempts
-- Failed sign-ins: identifier_hash = SHA-256 of the normalised e-mail or phone
-- that was typed - enough to count attempts, without keeping a list of what
-- people typed. Sign-up requests are counted here too, per IP, under one fixed
-- identifier_hash (SHA-256 of "signup-request"). Old rows are deleted by the
-- API as it goes.
CREATE TABLE IF NOT EXISTS public.login_attempts (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    identifier_hash VARCHAR(64) NOT NULL CHECK (identifier_hash ~ '^[0-9a-f]{64}$'),
    ip VARCHAR(45) NOT NULL,
    attempted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS login_attempts_lookup_idx
    ON public.login_attempts (identifier_hash, ip, attempted_at);
CREATE INDEX IF NOT EXISTS login_attempts_attempted_at_idx
    ON public.login_attempts (attempted_at);

COMMIT;

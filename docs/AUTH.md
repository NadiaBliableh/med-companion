# Accounts and sign-in

How sign-up, sign-in, password reset and account changes work in Med Companion:
the routes, the limits, the `.env` variables, and why each decision was made.

Code: `backend/app/auth/`. Schema: `backend/sql/009_accounts_registration.sql`
`backend/sql/010_session_devices.sql` and
`backend/sql/011_device_authorizations.sql`.
Interactive route list with request and response bodies: `/docs` on the API.

---

## 1. Summary

- An account is created only **after** the e-mail address is confirmed with a
  6-digit code. Until then the request waits in `pending_registrations`.
- Sign-in takes **one field**: e-mail or mobile number, plus the password.
- Passwords: at least 15 characters, no complexity rules, common and breached
  passwords are refused.
- Every answer that could reveal whether an account exists is the same for
  "exists" and "does not exist", in text and in response time.
- Session tokens are random, stored only as a hash, and live 30 days for the
  app and 12 hours for the station page.
- Each session remembers which device it belongs to. A sign-in from a device
  the account has not used before sends a security e-mail, and the student can
  see and sign out their devices.
- A headset or station can sign in without typing a password on it: it shows
  a short code, and the student approves it from the app (RFC 8628).
- Text messages are switched off. Phone numbers are stored but not verified.
- The app can be locked with a fingerprint or Face ID. This is local to the
  device; the server is not involved (section 8).

---

## 2. Routes

All routes are under `/auth`. Bodies are JSON. Routes marked 🔒 need
`Authorization: Bearer <token>`.

### Sign-in and session

| Method | Path | What it does |
|---|---|---|
| POST | `/auth/login` | Body `{identifier, password, client}`. `identifier` is an e-mail or a mobile number (`email` is still accepted for old clients). `client` is `app` (default) or `station`. Returns `{access_token, token_type, expires_at, user}`. |
| GET | `/auth/me` 🔒 | The signed-in user: `{id, full_name, email, role}`. |
| POST | `/auth/logout` 🔒 | Ends the current session. `204`. |

### Sign-up

| Method | Path | What it does |
|---|---|---|
| POST | `/auth/signup` | Body `{full_name, email, phone, password, study_year, university?, preferred_language, accept_terms, research_consent}`. Stores a pending request and e-mails a code. `202`. |
| POST | `/auth/signup/verify` | Body `{email, code}`. Creates the account and signs in. `201` with the same body as `/auth/login`. |
| POST | `/auth/signup/resend` | Body `{email}`. Sends a new code. |

`study_year` is one of `year_1` … `year_6`, `intern`. `university` is optional
(default "An-Najah National University"). `accept_terms` must be `true`; the
terms version and the time of acceptance are stored with the account.

### Forgot password

| Method | Path | What it does |
|---|---|---|
| POST | `/auth/password/forgot` | Body `{email}`. Always answers `{"status": "code_sent_if_registered", …}`. A code is e-mailed only if the account exists. |
| POST | `/auth/password/reset` | Body `{email, code, new_password}`. Changes the password, ends **all** sessions of the account, clears its sign-in lockout, and e-mails a security notice. |

### Account (signed in)

| Method | Path | What it does |
|---|---|---|
| GET | `/auth/account` 🔒 | `{email, email_verified, phone, phone_verified}`. |
| POST | `/auth/account/password` 🔒 | Body `{current_password, new_password}`. Ends every **other** session, keeps this one, e-mails a notice. |
| POST | `/auth/account/email` 🔒 | Body `{current_password, new_email}`. E-mails a code to the **new** address. Nothing changes yet. |
| POST | `/auth/account/email/resend` 🔒 | Sends the code again. |
| POST | `/auth/account/email/verify` 🔒 | Body `{code}`. Switches the e-mail, ends every other session, and e-mails a notice to the **old** address. |
| POST | `/auth/account/phone` 🔒 | Body `{current_password, phone}`. Saves the number as not verified. |
| POST | `/auth/account/phone/verify/send` 🔒 | Would text a code. Answers `503 sms_unavailable` while `SMS_PROVIDER=none`. |
| POST | `/auth/account/phone/verify` 🔒 | Body `{code}`. Same `503` while text messages are off. |

Name, study year and university are edited through `/students/me`, not here.

### Connected devices (signed in)

| Method | Path | What it does |
|---|---|---|
| GET | `/auth/sessions` 🔒 | Active sessions of the account: `{sessions: [{id, device_label, client, created_at, last_seen_at, current}]}`. The current one is first and has `current: true`. |
| DELETE | `/auth/sessions/{id}` 🔒 | Signs out one device. `204`. Only sessions of the same account: anything else is `404 session_not_found`. |
| POST | `/auth/sessions/revoke-others` 🔒 | Signs out every device except this one. Returns `{revoked: <count>}`. |

### Linking a headset or station with a code

OAuth 2.0 Device Authorization Grant (RFC 8628). The device never sees the
password.

| Method | Path | Who | What it does |
|---|---|---|---|
| POST | `/auth/device/code` | device, not signed in | Returns `{device_code, user_code, expires_in: 600, interval: 5}`. `device_code` is long and secret and stays on the device. `user_code` looks like `BCDF-GHJK` and is shown to the student. |
| POST | `/auth/device/token` | device, not signed in | Body `{device_code}`. Asked every `interval` seconds. Before approval: `400` with `{"error": ...}` (see below). After approval: `200` with the same body as `/auth/login`, a station session (12 hours), **once**. |
| POST | `/auth/device/lookup` 🔒 | app | Body `{user_code}`. Returns `{user_code, device_label, requested_at, expires_in}` so the student can check it is their device. Changes nothing. |
| POST | `/auth/device/approve` 🔒 | app | Body `{user_code}`. The device signs in on its next poll. |
| POST | `/auth/device/deny` 🔒 | app | Body `{user_code}`. The device gets `access_denied`. |

`user_code` is 8 letters from `BCDFGHJKLMNPQRSTVWXZ`. When typed, upper and
lower case are the same, and dashes and spaces are ignored.

Errors of `/auth/device/token` use the RFC 8628 shape, not `detail`:

| `error` | Meaning |
|---|---|
| `authorization_pending` | Not approved yet. Ask again after `interval` seconds. |
| `slow_down` | Asked too soon. The interval for this request grows by 5 seconds; the new value is in `interval`. |
| `access_denied` | The student denied it (or the account was deactivated). |
| `expired_token` | More than 10 minutes passed. Request a new code. |
| `invalid_grant` | Unknown device code, or the token was already handed out. |

### Device headers

Sent with `/auth/login`, `/auth/signup` and `/auth/signup/verify`:

| Header | Meaning |
|---|---|
| `X-Device-Id` | A random UUID the client creates once and keeps. The app stores it in secure storage (`flutter_secure_storage`), the station page in `localStorage`. It is not a secret and cannot be used to sign in. Accepted format: 8 to 64 letters, digits or `-`; anything else is ignored. |
| `X-Device-Name` | Name shown in the device list, e.g. `Android app`, `iPhone app`. Optional. Without it the server derives a name from `User-Agent`, e.g. `Chrome on Windows`, `Quest Browser`. |

### Language of messages

Error messages and e-mails follow the `Accept-Language` request header:
Arabic when it starts with `ar`, English otherwise. The app sends its current
language. The station page always sends `ar`.

### Errors

An error answer is `{"detail": "<message for the user>"}` plus two headers:

- `X-Error-Code`: a fixed code the client can switch on, listed below.
- `Retry-After`: seconds to wait, on every `429`.

Both headers are exposed through CORS, so a web client on another origin can
read them.

| Status | Codes |
|---|---|
| 400 | `code_invalid`, `code_expired`, `current_password_wrong`, `pairing_code_invalid` |
| 401 | `invalid_credentials` (also: missing or expired token) |
| 404 | `session_not_found` |
| 409 | `signup_failed`, `email_change_failed`, `phone_change_failed`, `phone_already_verified` |
| 422 | `email_invalid`, `email_domain_not_allowed`, `phone_invalid`, `password_too_short`, `password_too_long`, `password_common`, `password_personal`, `password_same`, `email_same`, `phone_missing`, `terms_required` |
| 429 | `login_rate_limited`, `signup_rate_limited`, `reset_rate_limited`, `resend_too_soon`, `resend_limit`, `pairing_rate_limited`, `device_code_rate_limited` |
| 503 | `email_not_configured`, `email_unavailable`, `sms_unavailable`, `sms_failed` |

A breached password is refused with the same code as a common one
(`password_common`).

---

## 3. Limits

| What | Limit | Configurable |
|---|---|---|
| Password length | 15 to 128 characters | no |
| Code (all purposes) | 6 digits, valid 10 minutes, 5 wrong tries, single use | no |
| New code | after 60 seconds, at most 5 per hour | no |
| Pending sign-up | removed after 24 hours | no |
| Wrong sign-ins, one account from one IP | 5 in 15 minutes, then `429` | no |
| Wrong sign-ins, one IP over any accounts | 30 in 15 minutes | `LOGIN_MAX_FAILED_PER_IP` |
| Sign-up requests from one IP | 30 per hour | `SIGNUP_MAX_PER_HOUR_PER_IP` |
| Forgot-password requests from one IP | 30 per hour | `FORGOT_MAX_PER_HOUR_PER_IP` |
| Session, app | 30 days | no |
| Session, station page | 12 hours | no |
| "Last used" of a session | written at most once every 5 minutes | no |
| Pairing code | 8 letters, valid 10 minutes, token handed out once | no |
| Device polling | every 5 seconds; faster gets `slow_down` (+5 seconds) | no |
| Wrong pairing codes, one account from one IP | 5 in 15 minutes, then `429` | no |
| Pairing-code requests from one IP | 30 per hour | `DEVICE_CODE_MAX_PER_HOUR_PER_IP` |
| Breach lookup | 2 second timeout, then skipped | `PASSWORD_PWNED_CHECK` |
| Sending an e-mail | 10 second timeout | no |

Notes on the sign-in counter:

- The e-mail and the mobile number of one account share **one** counter, so
  switching between them does not give extra tries.
- "Current password" checks inside the account screens use the same counter.
- A correct sign-in clears the counter for that account and IP. A password
  reset clears it for the account.
- Counters live in the table `login_attempts`. Old rows are deleted on each
  new attempt; there is no scheduled job.
- The per-IP limits default to 30 because a whole campus can share one public
  address. Setting a variable to `0` turns that limit off.

---

## 4. `.env` variables

All are read by `backend/app/config.py`. See `.env.example` for the layout.

| Variable | Default | Meaning |
|---|---|---|
| `EMAIL_BACKEND` | `smtp` | `smtp` sends real e-mail. `console` prints the message **with the code** in the terminal: for your own computer only, never on the server. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD` | port `587` | SMTP account. With Gmail, `SMTP_PASSWORD` is an App Password. If these are missing while `EMAIL_BACKEND=smtp`, sign-up answers `503 email_not_configured`; it never falls back to printing. |
| `EMAIL_FROM` | — | Sender shown to the student, e.g. `Med Companion <address@gmail.com>`. |
| `ALLOWED_EMAIL_DOMAINS` | empty | Comma-separated domains allowed to sign up. Empty allows any e-mail. |
| `SIGNUP_MAX_PER_HOUR_PER_IP` | `30` | See limits. `0` = no limit. |
| `LOGIN_MAX_FAILED_PER_IP` | `30` | See limits. `0` = no limit. |
| `FORGOT_MAX_PER_HOUR_PER_IP` | `30` | See limits. `0` = no limit. |
| `DEVICE_CODE_MAX_PER_HOUR_PER_IP` | `30` | See limits. `0` = no limit. |
| `PASSWORD_PWNED_CHECK` | `true` | Check new passwords against Have I Been Pwned. `false` for a server without outbound internet. |
| `TERMS_VERSION` | `2026-12` | Version of the terms stored with each new account. Change it when the terms change. |
| `SMS_PROVIDER` | `none` | Only `none` exists for now. |
| `CORS_ORIGINS` | local dev origins | Other browser origins allowed to call the API. Not needed for the station page (same origin). |
| `CORS_ORIGIN_REGEX` | `http://(localhost\|127\.0\.0\.1)(:\d+)?` | Origins allowed by pattern (whole origin must match): local development on any port, e.g. `flutter run -d chrome`. Empty = off. |

After changing `.env` on the server: `docker compose up -d` (a plain restart
does not re-read the file).

---

## 5. Decisions and the standards behind them

References: **NIST SP 800-63B-4** (Digital Identity Guidelines: Authentication
and Authenticator Management) and the **OWASP Cheat Sheet Series**
(Authentication, Password Storage, Forgot Password, Session Management,
HTML5 Security).

### Passwords

| Decision | Why |
|---|---|
| Minimum 15 characters, maximum 128 | NIST 800-63B-4: a password used as the only factor must be at least 15 characters, and verifiers should accept at least 64. |
| No rules such as "one capital, one symbol" | NIST: composition rules must not be imposed. They push people toward predictable patterns. |
| No forced periodic change | NIST: change only on evidence of compromise. |
| Refuse common passwords, keyboard and number sequences, repeated units, and passwords built from the user's own name, e-mail or phone | NIST: compare new passwords against a blocklist of common, expected and context-specific values. List: `backend/app/auth/common_passwords.txt`. |
| Refuse passwords found in known breaches | NIST blocklist requirement. Lookup uses the Have I Been Pwned range API with k-anonymity: only the first 5 characters of the SHA-1 leave the server. If the service does not answer in 2 seconds the check is skipped, so sign-up never depends on a third party. |
| Paste and password managers work (`AutofillGroup` in the app, `autocomplete` on the station form) | NIST: verifiers should allow paste and password managers. |
| Stored with Argon2id (`pwdlib` recommended settings) | OWASP Password Storage: Argon2id is the first choice. |

### Codes sent by e-mail

| Decision | Why |
|---|---|
| 6 digits, valid 10 minutes, single use | We follow the numbers NIST 800-63B-4 gives for out-of-band codes: at least 6 digits, valid at most 10 minutes, accepted once. |
| 5 wrong tries, then the code is dead | With 6 digits, 5 tries leave a 1 in 200,000 chance of guessing. |
| Stored hashed (Argon2id), never in clear | A database leak does not expose live codes. |
| Resend after 60 seconds, 5 per hour | Stops the API being used to flood someone's inbox. |
| Codes are never written to logs | `EMAIL_BACKEND=console` is the only way to see one, and it is for a developer's own machine. |

### No account enumeration

| Decision | Why |
|---|---|
| One sign-in error for every cause: "The details are not correct." | OWASP Authentication: answer generically whether the user, the password or the account state is wrong. An unverified or unknown account gets the same answer. |
| Sign-in takes the same time for an unknown account | A fixed dummy hash is verified when the account does not exist, so response time does not reveal it. Covered by a test. |
| Forgot password always answers "code sent if registered" | OWASP Forgot Password: return a consistent message. The e-mail is sent after the response, so timing is equal too. Its rate limits apply silently for the same reason. |
| Duplicate e-mail or phone at sign-up: one generic "could not create the account" | Does not confirm which of the two is taken. |

### Rate limiting

| Decision | Why |
|---|---|
| 5 wrong sign-ins per account and IP in 15 minutes | NIST requires limiting failed attempts on an account (at most 100 in a row); this is far stricter. Keying on account **and** IP means an attacker cannot lock a student out from another network. |
| A second limit per IP across all accounts | Stops trying one password against many accounts (password spraying), which a per-account counter does not see. |
| Counters in PostgreSQL, not in memory | They survive a restart of the API. |
| `429` with `Retry-After` | The client can tell the student how long to wait. |

The API runs behind Caddy with `uvicorn --proxy-headers`, so the IP used for
limits is the student's address, not the proxy's. The API port is not
published outside Docker; keep it that way, because the forwarded address is
trusted from any proxy.

### Sessions

| Decision | Why |
|---|---|
| Token: 32 random bytes (`secrets.token_urlsafe`), only its SHA-256 is stored | OWASP Session Management asks for at least 64 bits of entropy; this is 256. A database leak does not give usable tokens. |
| App 30 days, station 12 hours | The station runs on shared lab computers and headsets; a session there should not outlive the day. |
| Station keeps the token in `sessionStorage`, never `localStorage` or a cookie (only the non-secret device id is in `localStorage`) | OWASP HTML5 Security: prefer `sessionStorage` when persistence beyond the tab is not needed. It survives a reload and disappears when the tab is closed. |
| App passes its token to the station in the URL **fragment** (`#token=`), and the page removes it with `history.replaceState` | OWASP Session Management: do not put session identifiers in URLs, because they end up in server logs and history. A fragment is never sent to the server, and removing it keeps it out of browser history. |
| Any `401` during a station ends it: token cleared, back to the sign-in form | A revoked or expired session cannot keep a station open. |
| Password reset ends all sessions; password or e-mail change ends all others | OWASP Forgot Password and NIST: after a credential change, earlier sessions must not stay valid. |
| A security e-mail after password and e-mail changes; for an e-mail change it goes to the old address | The owner finds out if someone else made the change. |
| Changing e-mail or phone needs the current password | A borrowed, unlocked session is not enough to take over the account. |

### Devices

| Decision | Why |
|---|---|
| An e-mail when the account signs in from a device it has not used before, with the device name, the time, and what to do | OWASP Authentication: tell the user about sign-ins from new devices so a stolen password is noticed. |
| No e-mail for the first device after sign-up, or for the first sign-in of an account older than this feature | There is nothing to compare with yet, and an alert on every first sign-in would teach students to ignore it. |
| A sign-in that sends no device id counts as a new device | Otherwise an attacker could avoid the alert by leaving the header out. |
| The device id is a random value, not a fingerprint of the hardware | Nothing about the device is collected. Reinstalling the app or clearing the browser simply makes a new device. |
| The IP address is not stored with the session | Not needed for the list or the alert, and it is personal data. |
| "Last used" is updated at most every 5 minutes | One small write per session per 5 minutes instead of one per request. |
| The list never returns tokens, token hashes or device ids | It is only for display and for choosing what to sign out. |
| A student can sign out one device or all others | OWASP Session Management: let users see and end their active sessions. |

### Linking a device with a code

| Decision | Why |
|---|---|
| A headset signs in with a code approved in the app, not with the password | Typing a 15-character password with VR controllers is slow and is watched by everyone in the lab. RFC 8628 is the standard flow for devices with poor input. |
| `user_code`: 8 letters from `BCDFGHJKLMNPQRSTVWXZ`, shown as `XXXX-XXXX` | RFC 8628 §6.1: no vowels, so no accidental words; no digits, so `0`/`O` and `1`/`I` cannot be confused. 20^8 is about 2.6 × 10^10 codes. |
| `device_code` is 32 random bytes and only its SHA-256 is stored | It is a bearer secret for 10 minutes, so it is treated like a session token. |
| Entering a code is limited to 5 wrong tries per account and IP in 15 minutes | RFC 8628 §5.1: a short code must be protected against guessing. With this limit a guess succeeds with a chance of about 1 in 5 billion per window. |
| One message for a wrong, expired or used code | Does not reveal which codes exist. |
| The student sees the device name and the time before approving, and can deny | RFC 8628 §5.4 (remote phishing): the user must be able to recognise the request as their own. |
| The token is handed out once; then the request is `used` | A copied `device_code` cannot create a second session. |
| Requesting codes is limited per IP | The route needs no sign-in; the limit stops someone filling the table. |
| No "new device" e-mail for a linked device | The student approved it personally from a device that is already signed in. The device still appears in "connected devices". |
| The linked device gets a station session (12 hours) | Same reason as any station sign-in: shared hardware. |

### Sign-up

| Decision | Why |
|---|---|
| Account row is created only after the e-mail code | No half-accounts, and nobody can reserve someone else's address. |
| Pending requests are cleaned on each new sign-up (24 hours) | No scheduler to run or forget. |
| Mobile number required and unique, stored in E.164 (`phonenumbers`, default region PS, `+970` and `+972` accepted) | One canonical form, so `0599…` and `+970599…` are the same account. |
| Phone stored as not verified; verification routes exist but answer `503` | Text messages cost money and need a provider. The routes are ready for when one is added. |
| Accounts that existed before this work are marked e-mail-verified | They can keep signing in. Phone and consents are asked for in the app only. |

---

## 6. Database

Migration `009_accounts_registration.sql` (applied by `bash scripts/migrate.sh`):

| Table | Purpose |
|---|---|
| `users` (new columns) | `email_verified`, `phone`, `phone_verified`, `terms_version`, `terms_accepted_at`, `research_consent`, `research_consent_at` |
| `auth_sessions` (new column) | `client`: `app` or `station` |
| `pending_registrations` | Sign-ups waiting for the e-mail code |
| `auth_codes` | One live code per user and purpose: `password_reset`, `email_change`, `phone_verify` |
| `login_attempts` | Rate-limit counters. Identifiers are stored as SHA-256, never in clear |

Migration `011_device_authorizations.sql` adds one table,
`device_authorizations`: one row per pairing request, with the hash of the
device code, the user code, the status (`pending`, `approved`, `denied`,
`used`), who decided, the device, and the expiry. Expired rows are deleted when
new codes are requested.

Migration `010_session_devices.sql` adds to `auth_sessions`: `device_id`,
`device_label`, `last_seen_at`. Additions only; sessions created before it keep
working and show as "Unknown device" until the next sign-in.

---

## 7. Tests

Plain scripts, run from `backend/`. They write only to the database
`med_companion_test`.

```bash
python tests/test_auth_signup.py
python tests/test_auth_login.py
python tests/test_auth_reset.py
python tests/test_auth_account.py
python tests/test_auth_devices.py
python tests/test_auth_pairing.py
python tests/test_auth_validation.py
python tests/test_auth_pwned.py
python tests/test_notifications.py
```

App: `flutter test` in `mobile/`. The app lock is covered by
`mobile/test/app_lock_test.dart`, with a fake `local_auth` platform.

---

## 8. App lock with fingerprint / Face ID

Code: `mobile/lib/services/app_lock.dart` (state and the biometric check) and
`mobile/lib/auth/app_lock_screen.dart` (lock screen, start screen, background
watcher). Package: `local_auth`.

A **local** lock. The server does not know about it: no route, no column, no
request. The operating system does the biometric check and answers only
"yes" or "no"; the app never sees a fingerprint or a face, and nothing
biometric is stored or sent.

### How it works

- The student turns it on in **Account & security**. The row is shown only on
  a device with biometric hardware (`canCheckBiometrics` and
  `isDeviceSupported`). Turning it on needs one successful biometric check.
- While it is on, the app keeps the session token in `flutter_secure_storage`
  (Android Keystore / iOS Keychain). Without the lock the token is held in
  memory only, as before.
- On start, if the lock is on and a token is saved, the app shows the lock
  screen before anything else. The token is read into memory only after a
  successful check, so no request can be made while locked.
- When the app comes back after more than 2 minutes in the background, the
  lock screen covers whatever was open until the check succeeds.
- A failed or cancelled check stays on the lock screen, with a retry.
- "Log in with password" on the lock screen deletes the saved token and opens
  the normal sign-in screen. The lock stays on and protects the next session.
- If the device no longer has a fingerprint or a face enrolled, the lock is
  switched off without a message and the app opens the normal sign-in screen.
  The saved token is left in place and is removed at the next sign-in.
- Sign-out, an expired session and a password reset delete the saved token.
- The system prompt is biometric only (no device PIN). The fallback is the
  account password.

Stored on the device, in secure storage: `mc_app_lock_enabled` (the switch)
and `mc_app_lock_token` (the session token). Both are per device.

### Platform setup

| Platform | What |
|---|---|
| Android | `USE_BIOMETRIC` permission. `MainActivity` extends `FlutterFragmentActivity`, which the system biometric prompt needs. `LaunchTheme` and `NormalTheme` (light and night `styles.xml`) descend from `Theme.AppCompat`: below Android 9 the fingerprint dialog is drawn by `androidx.biometric` and crashes under any other theme. Checked by `mobile/test/release_config_test.dart`. |
| iOS | `NSFaceIDUsageDescription` in `Info.plist`. |

### What it protects against

| Decision | Why |
|---|---|
| It protects against a person who picks up the phone while it is unlocked, or who knows the phone's PIN but is not enrolled | They cannot open the app or reach the token without the owner's fingerprint or face, or the account password. |
| It does not protect against a compromised device (root, malware, a forensic copy) | The check is a yes/no answer from the system that gates the app's own screen. The token is protected by the platform's secure storage, not by a key bound to the biometric. |
| The token is saved only while the lock is on | A token that survives a restart with nothing in front of it would be a weaker default than today's. |
| The session on the server is unchanged: 30 days, listed under connected devices, revocable from another device | The lock is an extra door on this device, not a new credential. |
| A newly added fingerprint is not detected | `local_auth` only reports whether any biometric is enrolled. Detecting a change of enrolment needs a Keystore / Keychain key that the system invalidates, which is not built. Adding a fingerprint already needs the phone's PIN. |
| The app preview in the recent-apps list is not hidden | Not built. The lock covers the app once it is opened again. |

---

## 9. Not built yet

- Verifying the phone number by text message (needs an SMS provider).
- Keeping the app signed in across restarts without the app lock (the app
  then holds its token in memory).
- "Continue with Google".

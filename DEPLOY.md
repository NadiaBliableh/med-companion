# Deploying Med Companion

One server, one public address. Caddy terminates HTTPS and forwards everything
to the API container, which serves both the REST API and the patient station
page. PostgreSQL runs beside it and is never exposed to the internet.

```
Quest / browser ──HTTPS──▶ caddy (80/443) ──▶ api:8001 ──▶ db:5432
                                               │
                                               └─ /station/…  (static page, avatars, room)
```

The station opens at `https://<your-domain>/station/`.

---

## 0. What you need before you start

- An **Ubuntu 24.04** VM with a public IP. 2 vCPU / 2 GB RAM / 20 GB disk is enough.
- A **domain name whose A record points at the VM's IP**. This is not optional:
  WebXR and the microphone only work on a trusted HTTPS certificate, and Caddy
  can only obtain one for a real hostname. A bare IP address will not work on
  the headset.
- Firewall / security group: allow inbound **22** (SSH), **80** and **443**.
  Do **not** open 5432.

---

## 1. Install Docker (once)

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker "$USER"
```

Log out and back in so the `docker` group applies, then check:

```bash
docker compose version
```

---

## 2. Get the code

```bash
git clone <repository-url> med-companion
cd med-companion
```

---

## 3. Create `.env`

```bash
cp .env.example .env
nano .env
chmod 600 .env
```

Fill in:

| Variable | Value |
|---|---|
| `SITE_ADDRESS` | your domain, e.g. `station.example.org` (no `https://`) |
| `DB_NAME` | e.g. `med_companion` |
| `DB_USER` | e.g. `med_companion` |
| `DB_PASSWORD` | a long random password (`openssl rand -base64 32`) |
| `GROQ_API_KEY` | the team's Groq key |
| `CLOUDFLARE_TURN_KEY_ID` | Cloudflare Realtime TURN key id (voice call between students) |
| `CLOUDFLARE_TURN_API_TOKEN` | the API token of that TURN key |
| `EMAIL_BACKEND` | `smtp` (never `console` on the server: it prints the codes) |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD` | the mail account that sends the 6-digit codes. Gmail: `smtp.gmail.com`, `587`, the address, and an **App Password** |
| `EMAIL_FROM` | sender shown to students, e.g. `Med Companion <address@gmail.com>` |
| `ALLOWED_EMAIL_DOMAINS` | leave empty to allow any e-mail, or list domains separated by commas |
| `SMS_PROVIDER` | `none` |
| `CORS_ORIGINS` | leave empty unless another website calls this API |

Optional, with safe defaults (see `.env.example` and `docs/AUTH.md`):
`SIGNUP_MAX_PER_HOUR_PER_IP`, `LOGIN_MAX_FAILED_PER_IP`,
`FORGOT_MAX_PER_HOUR_PER_IP` (each `30`; `0` turns the limit off),
`PASSWORD_PWNED_CHECK` (`true`), `TERMS_VERSION`.

> **`LOGIN_MAX_FAILED_PER_IP` on the production server.** A campus network reaches
> the server from one address. With the default `30`, 30 wrong sign-ins by any
> students within 15 minutes block **every** sign-in from campus for the rest of
> those 15 minutes (429), also for a student whose password is right. Set a higher
> value in the production `.env`; suggested: `LOGIN_MAX_FAILED_PER_IP=300`. The
> per-account limit (5 wrong sign-ins in 15 minutes for one account from one
> address) is fixed and still protects each account.

`.env` is git-ignored. Never commit it and never paste it into a chat.

> `DB_PASSWORD` is read by PostgreSQL only the **first** time the database
> volume is created. Changing it in `.env` later does not change the password
> inside an existing database.

---

## 4. Start

```bash
docker compose up -d --build
docker compose ps
```

Wait until `db` and `api` show `healthy`. The first start also obtains the
HTTPS certificate; watch it with `docker compose logs -f caddy`.

---

## 5. Create the schema and load the cases

```bash
bash scripts/migrate.sh
bash scripts/seed.sh            # all OSCE cases in backend/seeds/
bash scripts/seed.sh --learn    # optional: also the Learn content used by the mobile app
```

Both scripts are safe to run again: migrations are recorded in
`public.schema_migrations` and applied once; seeding updates existing rows.

---

## 6. Check

```bash
curl -s https://<your-domain>/health          # {"status":"ok"}
```

Then open `https://<your-domain>/station/` in a browser, sign up or log in,
start the case and send one message. You should get the patient's reply as
text and hear it.

On a Meta Quest: open the same URL in the Quest Browser, allow the microphone
**before** pressing *Enter VR*. For the headset-only layout use
`https://<your-domain>/station/index.html?vr=1`.

---

## 7. Updating

```bash
cd med-companion
git pull
# backup first (the command from section 8)
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' \
  > "backup_$(date +%F_%H%M).dump"
bash scripts/migrate.sh
docker compose up -d --build
bash scripts/seed.sh
```

Keep this order: backup, migrations, new code, seed. Migrations run first because
the new API code fails with 503 on tables and columns that are not there yet, and
migrations 012 to 022 only add things, so the old code keeps working for the minute
in between. `migrate.sh` runs inside the `db` container, which is already running
during an update; it does not need the new `api` image.

The station page, avatars and case JSON files are baked into the `api` image,
so **every** change to them needs the `--build`. The database volume is kept.

---

## 8. Backup and restore

Backup (run on the VM; writes a compressed dump next to you):

```bash
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' \
  > "backup_$(date +%F_%H%M).dump"
```

Restore into the running database (this **replaces** its contents):

```bash
docker compose exec -T db sh -c \
  'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' < backup_YYYY-MM-DD_HHMM.dump
```

Copy backups off the VM (`scp user@server:med-companion/backup_*.dump .`).
A dump left only on the server is not a backup.

---

## 9. Teammates: reaching the shared database

The database listens on the VM's loopback only, so it is reached through an
SSH tunnel. Each teammate needs an SSH account (key) on the VM.

On the teammate's computer:

```bash
ssh -N -L 5433:127.0.0.1:5432 <user>@<server-ip-or-domain>
```

Leave it running. The shared database is now at **`127.0.0.1:5433`** on that
computer — connect with pgAdmin/psql using `DB_NAME`, `DB_USER`, `DB_PASSWORD`
from the server's `.env` (share the password through a password manager, not
chat). Port 5433 is used so it does not clash with a local PostgreSQL on 5432.

To run a local backend against the shared database, set in the local
`backend/.env`: `DB_HOST=127.0.0.1`, `DB_PORT=5433` and the same name, user and
password.

> Everyone connected this way is working on the **live** data. Run the test
> suite only against `med_companion_test` on your own machine, never through
> the tunnel.

---

## 10. Useful commands

```bash
docker compose logs -f api            # API logs
docker compose logs -f caddy          # HTTPS / proxy logs
docker compose up -d                  # apply a changed .env (restart alone does not re-read it)
docker compose exec db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'   # SQL shell
docker compose down                   # stop everything (data volumes are kept)
```

`docker compose down -v` also **deletes the database**. Do not use `-v` on the server.

---

## Testing on your own computer first

```bash
cp .env.example .env        # SITE_ADDRESS=localhost, any DB_NAME/DB_USER/DB_PASSWORD, your GROQ_API_KEY
# if PostgreSQL already uses port 5432 on this machine, also set DB_HOST_PORT=5433
docker compose up -d --build
bash scripts/migrate.sh && bash scripts/seed.sh
```

This is a first install: `up` comes before `migrate` because the `db` container must
be running. To update this local copy later (a database that already exists), use the
order of section 7: `migrate.sh`, then `up -d --build`, then `seed.sh`.

Open `https://localhost/station/`. The browser will warn about the certificate
once: with `localhost`, Caddy signs it with its own local authority.

Without Docker, the backend alone already serves the page on the same origin:
start uvicorn as usual and open `http://127.0.0.1:8001/station/`.

---

## Notes

- The backend reads `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`.
  There is no `DATABASE_URL`, and no ElevenLabs key: patient speech uses Groq.
- `backend/sql/000_…` creates the whole schema on an empty database and already
  includes `auth_sessions`, so `migrate.sh` records `001_…` as applied instead
  of running it.
- Migration filenames are applied lexicographically by `scripts/migrate.sh`.
  The integration history keeps `013_ai_tutor_conversations.sql` unchanged;
  `014_rubric_items_retired.sql` adds retired-rubric support, and
  `015_ai_tutor_advanced.sql` adds lesson keys and upgrades the existing tutor
  foreign keys while preserving conversation rows. Run `bash scripts/migrate.sh`
    to apply them in that order. Keep already-applied filenames unchanged.
  Migration 015 replaces the two standard 013 foreign keys with cascading
  deletes. Existing messages survive the migration. Deleting a student profile
  later deletes its conversations and deleting a conversation deletes its messages.
  After migration, re-seed the OSCE cases to retire superseded criteria.
  For local development or test setup, run the Learn seed before
  `python scripts/update_cardiovascular_curriculum.py` from the backend directory
  against the same database. The base seed assigns keys on fresh installations
  where the migration had no lessons to backfill. The update publishes lessons 02–05.
- WebSocket upgrades pass through Caddy unchanged; nothing extra to configure.
  Shared sessions use them at `/osce/sessions/<id>/ws`.
- **The API must run as one uvicorn worker** (`--workers 1` in
  `backend/Dockerfile`). Shared sessions keep three things in the memory of
  that single process: the WebSocket room of each session (who is connected),
  the talk-turn lock, and the cache of generated patient audio. With two or
  more workers, or two `api` containers behind Caddy, students of the same
  session can land on different processes: they would not see each other, and
  the patient's voice would be generated once per process. Do not add
  `--workers N`, gunicorn, or `docker compose up --scale api=2`. If one worker
  ever becomes too small, the rooms and the cache have to move to a shared
  store (Redis) first.
- Because that state is in memory, **restarting the `api` container drops every
  live connection**. The station page reconnects by itself within seconds and
  reloads the session from the database, so nothing saved is lost — but avoid
  `docker compose up -d --build` while students are in a station.
- **Voice call between students (TURN).** Two students on different networks
  usually cannot reach each other directly, so the call is relayed through
  Cloudflare Realtime TURN. The API trades `CLOUDFLARE_TURN_KEY_ID` /
  `CLOUDFLARE_TURN_API_TOKEN` for credentials that last two hours
  (`GET /osce/sessions/<id>/ice`, participants only); the two keys never reach
  the browser and are never logged. Nothing to open on the firewall: the
  browsers connect out to Cloudflare, not to this server. If the two variables
  are missing or wrong the station still works, the call falls back to direct
  connections only, and the page shows "⚠ بدون TURN". After changing them:
  `docker compose up -d` (a restart alone does not re-read `.env`). To confirm
  a call is relayed, open the station with `?relay=1` and look for candidate
  type `relay` in `chrome://webrtc-internals`.
- **Accounts (sign-up, sign-in, password reset).** Described in
  `docs/AUTH.md`. Migration `009_accounts_registration.sql` adds the tables
  and columns; the new API code fails without it, so run
  `bash scripts/migrate.sh` right after the update. Sign-up and "forgot
  password" need the `SMTP_*` values: without them they answer `503` with a
  clear message instead of pretending to send. To check, sign up with a real
  address and wait for the code. The API must stay reachable only through
  Caddy (`expose`, not `ports`, in `docker-compose.yml`): the sign-in limits
  use the client address that Caddy forwards.
- Migration `014_rubric_items_retired.sql` adds `rubric_items.retired_at`.
  Run `bash scripts/migrate.sh` **before** `bash scripts/seed.sh` after the
  2026-12-16 cases update (no time-based scoring): the seed retires the old
  timing items that old evaluations still reference, and the API ignores them.
- Migration `018_student_activity_events.sql` adds the table behind
  `POST /students/me/activity` (study streak counts ECG, ABG and OSCE Prep
  activity; submitted OSCE station sessions count without it). The new API code
  fails on the profile screen without it, so run `bash scripts/migrate.sh` right
  after the update. Optional `.env` value: `ACTIVITY_MAX_PER_HOUR` (default
  `120` new events per student per hour, `0` = no limit). Details in
  `backend/docs/student-activity-api.md`.
- Migration `008_osce_shared_sessions.sql` adds the join code and the
  participants table. `bash scripts/migrate.sh` applies it like any other; the
  new API code fails on a database that does not have it, so run the migration
  right after every update (section 7 already does).

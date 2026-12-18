# Med Companion AI tutor

A study helper for students, inside Learn (button on the Learn tab and on lesson
screens). Based on Nadia's tutor, adapted for RC2. Educational use only: it never
scores students and never feeds the assessment.

## Provider and key

| `.env` variable | Default | Meaning |
|---|---|---|
| `TUTOR_PROVIDER` | `openai` | `openai` or `groq` |
| `OPENAI_API_KEY` | (none) | key used when the provider is `openai` |
| `GROQ_API_KEY` | (none) | key used when the provider is `groq` (same key as the patient) |
| `TUTOR_OPENAI_MODEL` | `gpt-4o-mini` | model for `openai` |
| `TUTOR_GROQ_MODEL` | `openai/gpt-oss-20b` | model for `groq` |
| `TUTOR_MAX_PER_HOUR` | `30` | questions per student per hour, `0` = no limit |
| `TUTOR_TIMEOUT_SECONDS` | `45` | provider timeout |

Keys live only in the backend `.env`. They never reach Flutter, the browser, logs,
tests or this repository. Both providers are called through the chat completions
API (`app/ai_tutor/provider.py`); provider error bodies are never shown or logged.
Without a key, `POST /ai-tutor/chat` answers 503 (`tutor_not_configured`).

## Grounding

* Lessons are found by their stable `lessons.lesson_key` (migration 015), never by
  DB id or English title. Keys: `cv_heart_chambers`, `cv_valves_great_vessels`,
  `cv_blood_flow`, `cv_cardiac_cycle`, `cv_conduction_system`.
* Inside a lesson the app sends `context.lesson_key`: only that lesson is used.
  Elsewhere the closest lesson to the question is chosen (word match with Arabic →
  English terms); no match means no lesson.
* Only the most relevant sections are sent (up to 4 sections, 6000 characters).
* The model must answer from those sections only, and say when they do not cover
  the question.
* The response names the lesson used (`lesson`), the section titles (`sections`)
  and that lesson's sources (`sources`). Assistant messages store `lesson_key`.

## Safety

* Personal medical advice (own or a relative's symptoms, tests, diagnosis, medicines,
  doses) is refused politely before any provider call (`app/ai_tutor/safety.py`);
  urgent messages (severe chest pain now, trouble breathing, self-harm) also get an
  emergency note. The same rule is in the prompt as a second line of defence.
* Quiz mode asks practice questions only: no marks, scores or grades.
* Questions are sent to the external provider (OpenAI or Groq); the app says so under
  the chat. No profile data is sent. OpenAI requests use `store: false`.

## Rate limit

`TUTOR_MAX_PER_HOUR` questions per student in a sliding hour, in the same style as
the account limits: rows in `login_attempts` (`identifier_hash` = SHA-256 of
`ai-tutor:<student id>`, `ip` = the fixed marker `ai-tutor`, so these rows never
count as failed sign-ins for an IP). Over the limit: 429, `X-Error-Code:
tutor_rate_limited`, `Retry-After` in seconds. Refused questions count too.

## Storage

`ai_tutor_conversations` and `ai_tutor_messages` (migration `sql/015_ai_tutor_advanced.sql`).
Every query is scoped to the student from the bearer session. Deleting a student
profile deletes their tutor history.

## Endpoints (student bearer token)

- `POST /ai-tutor/chat`: `message` (1–2000 chars), optional `conversation_id`,
  `mode` (`explain`, `ask`, `quiz`, `study_guide`, `compare`) and `context`
  (`lesson_key`, `tab`, `activity`, `selected_structure`, `simulation_phase`).
  Returns `answer`, `conversation_id`, `refused`, `lesson`, `sections`, `sources`.
- `GET /ai-tutor/conversations`: the student's last 50 conversations.
- `GET /ai-tutor/conversations/{id}`: one conversation owned by the student.

Errors: 404 `conversation_not_found` / `lesson_not_found`, 429 `tutor_rate_limited`,
502 `tutor_unavailable`, 503 `tutor_not_configured`, in the `Accept-Language` language.

## Try it locally

Migrations run in filename order: `013_ai_tutor_conversations.sql` creates the
existing conversation tables, `014_rubric_items_retired.sql` is the OSCE rubric
upgrade, and `015_ai_tutor_advanced.sql` adds lesson keys and upgrades the tutor
foreign keys without dropping conversation history. Use `bash scripts/migrate.sh`
in the deployment environment; it records each filename and skips applied files.

1. Apply pending migrations through `bash scripts/migrate.sh` (after a `pg_dump` backup of the dev database).
2. Publish lessons 02–05: `python scripts/update_cardiovascular_curriculum.py`.
3. In `backend/.env`: `TUTOR_PROVIDER=openai` + `OPENAI_API_KEY=...`, or
   `TUTOR_PROVIDER=groq` (uses the existing `GROQ_API_KEY`).
4. Restart the API, open the app, Learn tab → the ✨ button.

Tests: `python tests/test_ai_tutor.py` (test database, no real provider call).

# Med Companion AI tutor

The authenticated tutor uses the official OpenAI Python SDK and Responses API
from the FastAPI backend.
The API key is read only from `OPENAI_API_KEY`; the model is selected with
`OPENAI_MODEL` (defaults to `gpt-4o-mini`). Put these values in the ignored
backend `.env` file or the backend process environment. Never add a key to
Flutter, browser assets, source control, or logs.

The tutor retrieves published lessons 1–5 from PostgreSQL, including their
lesson blocks and linked references. Lesson titles come from the database;
client-supplied title text is ignored. Client navigation metadata is bounded
and used only to identify the learner's current tab/structure/phase. The model
is instructed to avoid claims outside retrieved curriculum and never invent
references. No student profile data is sent to OpenAI. Requests use
`store: false` and a 45-second backend timeout.

Authenticated student conversations and messages are stored in
`ai_tutor_conversations` and `ai_tutor_messages`. Each query is scoped to the
student ID from the bearer session. Migration `sql/005_ai_tutor_conversations.sql`
is additive and safe to run repeatedly; it does not alter or remove existing
student or lesson data.

## Endpoints

- `POST /ai-tutor/chat`: `message`, optional `conversation_id`, `mode`
  (`explain`, `ask`, `quiz`, `study_guide`, `compare`) and navigation `context`.
- `GET /ai-tutor/conversations`: list the signed-in student's conversations.
- `GET /ai-tutor/conversations/{id}`: read a conversation owned by the student.

All endpoints require a student bearer token. Requests are validated; missing
configuration returns 503 and upstream/network errors return a generic 502
without exposing provider response bodies or secrets.

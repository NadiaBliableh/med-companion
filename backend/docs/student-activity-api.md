# Study activity and the streak

Migration: `sql/018_student_activity_events.sql`. Code: `app/students/` (router, schemas, service),
`mobile/lib/services/activity_reporter.dart`.

## What counts as a study day

A study day is an `Asia/Hebron` local date on which the student did **any** of:

| Source | Day taken from | Needs a client call |
|---|---|---|
| In-app focus session, `phase='study'`, `completed`, ≥ 300 s (`kind='outside'` does not count; rows with no `kind` count) | `started_at` | no (existing) |
| Lesson completed (`lesson_progress`) | `completed_at` | no (existing) |
| OSCE station session `status='completed'`, as owner or participant | `ended_at` (submit time)¹ | no |
| Row in `student_activity_events` (ECG, ABG, OSCE Prep) | `occurred_at` | yes, `POST /students/me/activity` |

¹ An exam session whose time ran out is closed lazily, on the next request, so `ended_at` can be days
late. If `ended_at` is more than one day after `started_at`, the start day counts instead.

`current_streak_days`: consecutive study days ending today. Today not studied yet does not break the
streak (it counts from yesterday). `weekly_activity[].studied` uses the same definition;
`weekly_activity[].study_seconds` is still focus time only.

## POST /students/me/activity

Auth: `Authorization: Bearer <token>`, student role only. The student comes from the token only.

```json
{
  "kind": "ecg_exercise",
  "ref": "ptbxl-00003",
  "client_event_id": "7f1c2e9a-3b4d-4c5e-8f60-123456789abc",
  "occurred_at": "2026-12-20T10:00:00Z"
}
```

| Field | Rule |
|---|---|
| `kind` | `ecg_exercise`, `abg_case`, `osce_prep_lesson`, `osce_prep_activity`, `lesson`. `osce_session` is refused (the server counts station sessions itself). |
| `ref` | stable content id, 1–120 chars of `A-Z a-z 0-9 . _ : -` (e.g. `im.cvs.chest-pain:viva`) |
| `client_event_id` | UUID made by the app, required. Unique per student. |
| `occurred_at` | optional, must have a timezone. Clamped to `[now − 2 days, now]`; missing = now. |
| any other field | `422` (`extra="forbid"`; `student_id` is never accepted) |

Responses:

- `201 {"status": "recorded", "occurred_at": …}` new event.
- `200 {"status": "duplicate", "occurred_at": …}` same `client_event_id` already stored: nothing changes.
  A duplicate is answered even while the student is rate limited.
- `401` no or bad token, `403` not a student, `422` invalid body.
- `429` `X-Error-Code: activity_rate_limited` with `Retry-After`: more than `ACTIVITY_MAX_PER_HOUR`
  (default 120, `0` = no limit) new events by this student in a sliding hour. Counted from the table
  itself under a per-student advisory lock, same style as the AI tutor limit.

## The app

- ECG answer checked, ABG case finished, OSCE Prep lesson reaches its result screen, OSCE Prep
  activity finished (viva round, spot checked, order solved) → `ActivityReporter.record(kind, ref)`.
  Fire and forget; never awaited by the UI.
- Same `kind`+`ref` is sent once per local day per app run (fewer calls).
- Failure (no connection, `401`, `408`, `429`, `5xx`) → event kept in a small queue in
  `flutter_secure_storage` (`mc_activity_queue_v1`, max 50, oldest dropped). Other `4xx` are dropped.
- The queue is sent again after login (MainShell start) and before the profile loads (max 3 s wait).
  Queued events older than 47 h are dropped, so they never land on a wrong day after server clamping.
- On logout the queue gets one last try, then is cleared, so another account on the same device never
  sends it.

# Focus sessions and city journey API

Needs migration 022. All endpoints: student session only, `Cache-Control: no-store`,
error code in `X-Error-Code`, message in the request language.

## POST /students/me/focus-sessions
Sent once, when a session is over.

`{client_id, kind, planned_seconds?, active_seconds, started_at, ended_at}`

- `planned_seconds`: the optional goal, 300 to 10800. The session may go past it. Stored as 10800 when there is no goal
  (the column is `NOT NULL`).
- `active_seconds`: 60 to 10800. Three hours is the longest single session; the app stops there and saves all of it.
- `kind` is always stored as `in_app` and `activity` as `NULL`. The older values (`outside`, `plan`, ...) are still
  accepted, so a session waiting in an older app's queue is not lost.
- 201 recorded; 200 same `client_id` again, nothing changes.
- Answer: `{status, active_seconds, total_study_seconds, new_items[], new_cities[]}`, names in `name_ar` / `name_en`.

| Code | Status | Meaning |
|---|---|---|
| `focus_time_order` | 422 | the end is not after the start |
| `focus_too_long` | 422 | more study time than real time between start and end |
| `focus_future` | 422 | ends more than 2 minutes ahead of the server (the app retries later) |
| `focus_too_old` | 422 | started more than 30 days ago |
| `focus_overlap` | 409 | overlaps a saved session |

Every session counts the same: streak (300 s or more), study time and city hours. Rows saved earlier as `outside` count too.

## GET /students/me/journey
`{total_study_seconds, hours, current_city, open_cities[], open_city_names[], next_city, next_item, cities}`

`total_study_seconds` is the same query as the profile's study time. `hours` is rounded
down. `cities` holds every city's saved layout and can be sent to the page as `state.set`.

## POST /students/me/journey/cities/{city_id}
`{items: [{item, x, z, r}]}` replaces that city's layout. Every rule is read from
`mobile/web/city_journey/data.json` (`JOURNEY_DIR` in Docker).

Codes: `journey_unknown_city` (404); the rest are 422: `journey_locked_city`,
`journey_unknown_item`, `journey_locked_item`, `journey_wrong_city`, `journey_too_many_items`,
`journey_out_of_grid`, `journey_items_overlap`, `journey_on_road`.

## The page and the app
`/journey/` serves `mobile/web/city_journey` as public static files, like `/heart/` and `/body/`.
The app side is `mobile/lib/city`: it sends `state.set`, saves each `layout.changed` with the POST
above, and keeps the state, unsent layouts and the profile picture on the device, per account.
The city is a visual reward only: nothing else in the app reads it.

## The timer in the app
`mobile/lib/focus`. `FocusBarHost` (in `MaterialApp.builder`) is a row above the navigator, so the timer is on every screen
and covers none. `FocusBarZone` marks the screens that need another shape: `slim` (Anatomy tab), `quiet` (OSCE station, city:
slim, and the end screen waits until they close), `hidden` (app lock). Time comes from saved moments, not from ticks, so it
keeps counting in the background, with the screen off and after a restart. Only the student pauses it.

## Every place that reads `focus_sessions`
`backend/app/students/service.py`: the streak (any kind, 300 s or more), the study
total (shared by the profile and the city), the weekly bars. Also `app/students/focus.py`
(duplicate and overlap checks).

"""Recorded patient voice: MP3 files made ahead of time, one per stored text.

Nothing is generated while the app runs and no voice service is called here. The
files live in a private folder of the backend package (app/osce/recorded_voice/)
and are served only through a message of a session (see service.patient_voice),
never from a static path: a file holds the answer to a question, so a student
must not be able to fetch the answers to questions they did not ask.

    cases.json                  {"<case_key>": "<voice folder>", ...}
    <voice folder>/manifest.json
        {"voice": ..., "lines": [{"file": "01_x.mp3", "key": ..., "text": ...}]}
    <voice folder>/*.mp3

A line is found by its TEXT, which must be exactly the stored text (a fact's
patient_answer or a fixed reply). So:
  - another case with its own voice = a new folder + one line in cases.json;
  - one voice shared between cases   = two case keys pointing at the same folder
    (every text the cases have in common is recorded once).
No code change and no migration in either case.

A reply is played from these files only when EVERY part of it has a file. If any
part has none, the whole reply uses the generated voice: two voices are never
mixed in one reply.
"""

import json
import os
import re
import threading

from app.osce import patient_reply

VOICE_DIR = os.environ.get("RECORDED_VOICE_DIR") or os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "recorded_voice")
GAP_MS = 300                       # pause between two files of one reply
MEDIA_TYPE = "audio/mpeg"
OPENING_KEY = "presenting_complaint"
_NAME_RE = re.compile(r"^[a-z0-9_]{1,80}$")
_FILE_RE = re.compile(r"^[A-Za-z0-9_\-]{1,120}\.mp3$")

_lock = threading.Lock()
_cache = {}                        # path -> (mtime, parsed)


def _read_json(path):
    """Parsed JSON file, cached until the file changes. None if unreadable."""
    try:
        mtime = os.stat(path).st_mtime
    except OSError:
        return None
    with _lock:
        hit = _cache.get(path)
        if hit and hit[0] == mtime:
            return hit[1]
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        data = None
    with _lock:
        _cache[path] = (mtime, data)
    return data


def voice_for_case(case_key):
    """Name of the voice folder of a case, or None when it has no recorded voice."""
    cases = _read_json(os.path.join(VOICE_DIR, "cases.json"))
    voice = cases.get(case_key) if isinstance(cases, dict) and case_key else None
    return voice if isinstance(voice, str) and _NAME_RE.match(voice) else None


def lines(voice):
    """The manifest lines of a voice whose file is really there:
    [{"file", "key", "text"}, ...]. Empty when the voice is unknown."""
    if not voice or not _NAME_RE.match(voice):
        return []
    folder = os.path.join(VOICE_DIR, voice)
    manifest = _read_json(os.path.join(folder, "manifest.json"))
    out = []
    for line in (manifest or {}).get("lines") or []:
        if not isinstance(line, dict):
            continue
        file, text = line.get("file"), line.get("text")
        if (isinstance(file, str) and _FILE_RE.match(file)
                and isinstance(text, str) and text
                and os.path.isfile(os.path.join(folder, file))):
            out.append({"file": file, "key": line.get("key"), "text": text})
    return out


def _split(text, by_text, left):
    """`text` as stored texts joined by the reply joiner, or None."""
    if text in by_text:
        return [text]
    if left <= 1:
        return None
    for head in by_text:
        if text.startswith(head + patient_reply.JOINER):
            rest = _split(text[len(head) + len(patient_reply.JOINER):], by_text, left - 1)
            if rest is not None:
                return [head] + rest
    return None


def plan(case_key, text, opening=False, max_parts=patient_reply.MAX_PARTS):
    """The files that say `text`, in order: [{"file", "text"}, ...], or None when
    the case has no recorded voice or any part of the text has no file.

    opening=True (the patient's first line): if its text is not recorded, the
    recorded presenting_complaint line is used instead."""
    voice = voice_for_case(case_key)
    rows = lines(voice)
    if not rows:
        return None
    by_text = {r["text"]: r["file"] for r in rows}
    parts = _split(text or "", by_text, max_parts)
    if parts is None and opening:
        first = next((r for r in rows if r["key"] == OPENING_KEY), None)
        if first is not None:
            return [{"file": first["file"], "text": first["text"], "voice": voice}]
    if parts is None:
        return None
    return [{"file": by_text[p], "text": p, "voice": voice} for p in parts]


def read(part):
    """The bytes of one part of a plan."""
    with open(os.path.join(VOICE_DIR, part["voice"], part["file"]), "rb") as fh:
        return fh.read()

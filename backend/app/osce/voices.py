"""صوت المريض حسب أفاتار الحالة.

الحالة تسمّي أفاتارها في avatar_settings.avatar (اسم الملف بدون الامتداد، مثل
"female_old")، وسجلّ الأفاتارات avatars.json في مجلد المحطة يعطي لكل أفاتار
voice_id. إذا لم يوجد السجلّ أو الأفاتار أو الصوت، يُستعمل GROQ_PATIENT_VOICE.
"""
import json
import logging
import threading
from pathlib import Path

from app.config import BASE_DIR, settings

log = logging.getLogger(__name__)

_lock = threading.Lock()
_cache = {"path": None, "mtime": None, "voices": {}}


def registry_path():
    base = (Path(settings.station_dir) if settings.station_dir
            else BASE_DIR.parent / "mobile" / "web" / "patient_station")
    return base / "avatars.json"


def _load(path):
    """{file stem -> voice_id} من avatars.json؛ قاموس فارغ إذا تعذّرت القراءة."""
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        log.warning("avatars registry unreadable: %s", type(exc).__name__)
        return {}
    voices = {}
    for av in data.get("avatars") or []:
        if not isinstance(av, dict):
            continue
        file, voice = av.get("file"), av.get("voice_id")
        if isinstance(file, str) and isinstance(voice, str) and voice.strip():
            voices[Path(file).stem] = voice.strip()
    return voices


def _voices():
    path = registry_path()
    try:
        mtime = path.stat().st_mtime
    except OSError:
        mtime = None
    with _lock:
        if _cache["path"] != path or _cache["mtime"] != mtime:
            _cache.update(path=path, mtime=mtime,
                          voices=_load(path) if mtime is not None else {})
        return _cache["voices"]


def voice_for(avatar_settings):
    """صوت الحالة من أفاتارها، وإلا الصوت الاحتياطي من الإعدادات."""
    avatar = (avatar_settings or {}).get("avatar")
    if isinstance(avatar, str) and avatar:
        voice = _voices().get(Path(avatar).stem)
        if voice:
            return voice
    return settings.groq_patient_voice

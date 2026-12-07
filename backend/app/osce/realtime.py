"""القناة اللحظية للجلسة المشتركة (WebSocket).

غرفة لكل جلسة OSCE، في ذاكرة العملية (عامل uvicorn واحد — انظر Dockerfile).
ما يمرّ عبرها:
  - الحضور: من دخل/خرج (peer_joined / peer_left).
  - أحداث الخادم بعد نجاح طلبات REST: message / action / result_viewed / ended.
    هذه لا يقبلها الخادم من العميل أبدًا، فلا يستطيع عميل تزويرها.
  - تمرير بين المشاركين فقط (لا يُحفَظ): pose (رأس/يدان) و rtc (إشارات WebRTC).
  - دور الكلام مع المريض (floor): مشارك واحد يكلّم المريض في كل لحظة.

المصادقة: أول رسالة {"type":"auth","token":"..."} خلال مهلة قصيرة. التوكن لا يوضع
في الرابط (الروابط تُسجَّل في سجلات الخادم والوكيل) ولا يُسجَّل هنا.
"""

import asyncio
import json
import logging
import time

from fastapi import APIRouter, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.concurrency import run_in_threadpool
from fastapi.security import HTTPAuthorizationCredentials

from app.database import get_connection
from app.dependencies import get_current_session
from app.osce import service

router = APIRouter(prefix="/osce")
log = logging.getLogger("uvicorn.error").getChild("osce.ws")

AUTH_TIMEOUT_SECONDS = 10
MAX_FRAME_CHARS = 16 * 1024      # إشارات SDP أكبر ما يمرّ؛ الباقي بضع مئات
MAX_FRAMES_PER_SECOND = 60       # pose ~15–20/ث + هامش
FLOOR_TTL_SECONDS = 45           # يُحرَّر الدور تلقائيًا لو علق عميل

# أكواد إغلاق خاصة بالتطبيق (4000–4999)
CLOSE_UNAUTHORIZED = 4401
CLOSE_NOT_FOUND = 4404
CLOSE_REPLACED = 4409
CLOSE_TRY_AGAIN = 1013           # عطل مؤقّت في الخادم (مثلًا القاعدة): العميل يعيد المحاولة


class _Peer:
    __slots__ = ("ws", "student_id", "name", "window", "count")

    def __init__(self, ws, student_id, name):
        self.ws, self.student_id, self.name = ws, student_id, name
        self.window, self.count = 0, 0

    def public(self):
        return {"student_id": self.student_id, "full_name": self.name}


class _Room:
    def __init__(self):
        self.peers = {}          # student_id -> _Peer
        self.floor_holder = None
        self.floor_expires = 0.0


class Hub:
    def __init__(self):
        self.rooms = {}          # session_id -> _Room
        self.loop = None

    # ---- إرسال ----
    async def _send(self, peer, event):
        try:
            await peer.ws.send_text(json.dumps(event, ensure_ascii=False))
        except Exception:  # noqa: BLE001 — اتصال مقطوع؛ حلقة الاستقبال تنظّفه
            pass

    async def broadcast(self, session_id, event, exclude=None):
        room = self.rooms.get(session_id)
        if room is None:
            return
        for peer in list(room.peers.values()):
            if peer.student_id != exclude:
                await self._send(peer, event)

    def publish(self, session_id, event, exclude=None):
        """من مسارات REST (خيط threadpool أو حلقة الأحداث): بثّ بلا انتظار.
        لا أحد متصل ⇒ لا شيء. لا يرمي أبدًا — البثّ لا يُفشل طلب REST."""
        loop = self.loop
        if loop is None or session_id not in self.rooms:
            return
        try:
            asyncio.run_coroutine_threadsafe(
                self.broadcast(session_id, event, exclude), loop)
        except Exception:  # noqa: BLE001
            pass

    # ---- الحضور ----
    async def join(self, session_id, peer):
        self.loop = asyncio.get_running_loop()
        room = self.rooms.setdefault(session_id, _Room())
        old = room.peers.get(peer.student_id)
        room.peers[peer.student_id] = peer
        if old is not None:  # نفس الطالب من تبويب/جهاز آخر: الأحدث يغلب
            try:
                await old.ws.close(code=CLOSE_REPLACED)
            except Exception:  # noqa: BLE001
                pass
        await self._send(peer, {
            "type": "hello", "you": peer.student_id,
            "peers": [p.public() for p in room.peers.values()
                      if p.student_id != peer.student_id],
            "floor": self._floor(room),
        })
        if old is None:
            await self.broadcast(session_id, {"type": "peer_joined",
                                              "peer": peer.public()},
                                 exclude=peer.student_id)

    async def leave(self, session_id, peer):
        room = self.rooms.get(session_id)
        if room is None or room.peers.get(peer.student_id) is not peer:
            return  # استُبدل باتصال أحدث: لا نعلن خروجه
        del room.peers[peer.student_id]
        if room.floor_holder == peer.student_id:
            room.floor_holder = None
            await self.broadcast(session_id, {"type": "floor", "holder": None})
        if room.peers:
            await self.broadcast(session_id, {"type": "peer_left",
                                              "student_id": peer.student_id})
        else:
            del self.rooms[session_id]

    # ---- دور الكلام ----
    @staticmethod
    def _floor(room):
        if room.floor_holder is not None and time.monotonic() > room.floor_expires:
            room.floor_holder = None
        return room.floor_holder

    async def handle(self, session_id, peer, msg):
        room = self.rooms.get(session_id)
        if room is None:
            return
        kind = msg.get("type")
        me = peer.student_id

        if kind == "pose":
            await self.broadcast(
                session_id, {"type": "pose", "from": me, "p": msg.get("p")},
                exclude=me)
        elif kind == "rtc":
            target = room.peers.get(msg.get("to"))
            if target is not None and target.student_id != me:
                await self._send(target, {"type": "rtc", "from": me,
                                          "data": msg.get("data")})
        elif kind == "floor_request":
            holder = self._floor(room)
            if holder in (None, me):
                room.floor_holder = me
                room.floor_expires = time.monotonic() + FLOOR_TTL_SECONDS
                await self.broadcast(session_id, {"type": "floor", "holder": me})
            else:
                await self._send(peer, {"type": "floor", "holder": holder})
        elif kind == "floor_release":
            if self._floor(room) == me:
                room.floor_holder = None
                await self.broadcast(session_id, {"type": "floor", "holder": None})
        elif kind == "state":
            # حالة خفيفة يعلنها المشارك عن نفسه (كتم المايك، "بنفس الغرفة"...)
            await self.broadcast(
                session_id, {"type": "state", "from": me, "s": msg.get("s")},
                exclude=me)
        elif kind == "ping":
            await self._send(peer, {"type": "pong"})
        # أي نوع آخر (ومنه أحداث الخادم message/action/ended) يُتجاهَل.


hub = Hub()


def _authenticate(token, session_id):
    """يتحقّق من التوكن (بنفس منطق REST) ومن أنّ الطالب مشارك في الجلسة.
    يُرجع (student_id, full_name) أو يرمي HTTPException."""
    user = get_current_session(
        HTTPAuthorizationCredentials(scheme="Bearer", credentials=token))
    if user["role"] != "student":
        raise HTTPException(status_code=403, detail="Students only.")
    with get_connection() as conn:
        service._owned_session(conn, session_id, user["id"])
    return user["id"], user["full_name"]


@router.websocket("/sessions/{session_id}/ws")
async def session_socket(ws: WebSocket, session_id: int):
    await ws.accept()
    try:
        raw = await asyncio.wait_for(ws.receive_text(), AUTH_TIMEOUT_SECONDS)
        first = json.loads(raw) if len(raw) <= 1024 else {}
        token = first.get("token") if first.get("type") == "auth" else None
        if not isinstance(token, str):
            raise HTTPException(status_code=401)
        student_id, name = await run_in_threadpool(
            _authenticate, token, session_id)
    except HTTPException as exc:
        await ws.close(code=CLOSE_NOT_FOUND if exc.status_code == 404
                       else CLOSE_UNAUTHORIZED)
        return
    except (asyncio.TimeoutError, ValueError, AttributeError):
        await ws.close(code=CLOSE_UNAUTHORIZED)
        return
    except WebSocketDisconnect:
        return
    except Exception as exc:  # noqa: BLE001
        # مثلًا تعذّر الاتصال بالقاعدة لحظة التحقّق. بدون هذا يبقى الاتصال مفتوحًا
        # بلا hello (معالج أخطاء HTTP لا يصلح لـWebSocket) والعميل ينتظر للأبد.
        log.warning("ws auth failed (%s) - asking client to retry",
                    type(exc).__name__)
        try:
            await ws.close(code=CLOSE_TRY_AGAIN)
        except Exception:  # noqa: BLE001
            pass
        return

    peer = _Peer(ws, student_id, name)
    await hub.join(session_id, peer)
    try:
        while True:
            raw = await ws.receive_text()
            now = int(time.monotonic())
            if now != peer.window:
                peer.window, peer.count = now, 0
            peer.count += 1
            if peer.count > MAX_FRAMES_PER_SECOND or len(raw) > MAX_FRAME_CHARS:
                continue  # إسقاط صامت: عميل مزعج لا يُغرق الآخرين
            try:
                msg = json.loads(raw)
            except ValueError:
                continue
            if isinstance(msg, dict):
                await hub.handle(session_id, peer, msg)
    except (WebSocketDisconnect, RuntimeError):
        pass
    finally:
        await hub.leave(session_id, peer)

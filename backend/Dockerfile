# Med Companion API + patient station (one origin, one port).
#
# Build context is the REPOSITORY ROOT (see docker-compose.yml), not backend/:
# the image also carries mobile/web/patient_station, which FastAPI serves at
# /station. The root .dockerignore whitelists exactly what is copied below, so
# no .env file can ever end up in an image layer.
FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONUTF8=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Dependencies first: this layer is rebuilt only when requirements.txt changes.
COPY backend/requirements.txt ./requirements.txt
RUN pip install -r requirements.txt

# Non-root runtime user.
RUN useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin app

COPY --chown=app:app backend/app ./app
COPY --chown=app:app backend/seeds ./seeds
COPY --chown=app:app backend/scripts ./scripts
COPY --chown=app:app mobile/web/patient_station ./station
# 3D heart explorer (public static pages), served at /heart for the app WebView.
COPY --chown=app:app mobile/web/heart_explorer ./heart
# 3D body explorer (public static pages), served at /body for the Anatomy tab.
COPY --chown=app:app mobile/web/body_explorer ./body
# City journey page (public static pages), served at /journey for "My city". The API
# reads data.json from the same folder to check saved city layouts.
COPY --chown=app:app mobile/web/city_journey ./journey
# Break-it lab lessons (public static pages), served at /lab for the app WebView.
COPY --chown=app:app mobile/web/break_it_lab ./lab
# Heart sounds lab (public static pages), served at /lab-sounds. It reads its 3D
# models from /heart and /body above.
COPY --chown=app:app mobile/web/heart_sounds_lab ./lab-sounds

ENV STATION_DIR=/app/station \
    HEART_DIR=/app/heart \
    BODY_DIR=/app/body \
    JOURNEY_DIR=/app/journey \
    LAB_DIR=/app/lab \
    LAB_SOUNDS_DIR=/app/lab-sounds

USER app
EXPOSE 8001

HEALTHCHECK --interval=15s --timeout=4s --start-period=20s --retries=5 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8001/health', timeout=3).status == 200 else 1)"

# --proxy-headers: Caddy terminates TLS; trust its X-Forwarded-* so the app
# sees the real scheme/client. The api port is never published to the host,
# so only containers on the compose network can reach it.
#
# --workers 1 is REQUIRED, not a default left by accident: shared OSCE sessions
# keep their WebSocket rooms, the talk-turn lock and the patient-voice cache in
# this process's memory. With 2+ workers two students of the same session can
# land on different processes and never see each other. See DEPLOY.md, Notes.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8001", "--workers", "1", "--proxy-headers", "--forwarded-allow-ips", "*"]

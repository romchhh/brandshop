#!/bin/sh
# Лише HTTP (gunicorn). Celery — окремий контейнер, щоб sync/OOM не клав API.
set -e
until cd /app
do
    echo "Wait for server volume..."
done

echo "Applying database migrations..."
until python manage.py migrate --noinput
do
    echo "Waiting for PostgreSQL..."
    sleep 2
done
echo "Database migrations OK."

python manage.py collectstatic --noinput 2>/dev/null || true

# Зняти застарілий RUNNING після kill/рестарту під час імпорту
python manage.py shell -c "
from datetime import timedelta
from django.utils import timezone
from shop.models import CatalogSyncState
from shop.sync_schedule import get_sync_state, mark_sync_finished
st = get_sync_state()
if st.status == CatalogSyncState.STATUS_RUNNING:
    age = (timezone.now() - st.started_at) if st.started_at else timedelta(hours=99)
    if age >= timedelta(minutes=30):
        mark_sync_finished(ok=False, rows_ok=st.rows_ok or 0, message='Перервано (рестарт сервера / застарілий RUNNING)')
        print('Cleared stale CatalogSyncState RUNNING')
" || true

# 2 sync-воркери: один завислий запит не блокує healthz/admin
GUNICORN_TIMEOUT="${GUNICORN_TIMEOUT:-35}"
GUNICORN_WORKERS="${GUNICORN_WORKERS:-2}"
GUNICORN_MAX_REQUESTS="${GUNICORN_MAX_REQUESTS:-60}"
HEALTH_FAIL_LIMIT="${HEALTH_FAIL_LIMIT:-2}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-10}"

mkdir -p /dev/shm/gunicorn 2>/dev/null || true
WORKER_TMP_DIR="/dev/shm/gunicorn"
if [ ! -d "$WORKER_TMP_DIR" ]; then
    WORKER_TMP_DIR="/tmp"
fi

start_gunicorn() {
    # окрема process group — можна вбити master+workers одним сигналом
    setsid gunicorn server.wsgi:application \
        --bind 0.0.0.0:8000 \
        --worker-class sync \
        --workers "$GUNICORN_WORKERS" \
        --timeout "$GUNICORN_TIMEOUT" \
        --graceful-timeout 15 \
        --keep-alive 2 \
        --max-requests "$GUNICORN_MAX_REQUESTS" \
        --max-requests-jitter 20 \
        --worker-tmp-dir "$WORKER_TMP_DIR" \
        --access-logfile - \
        --error-logfile - \
        --log-level warning &
    echo $!
}

kill_gunicorn() {
    pid="$1"
    if [ -z "$pid" ]; then
        return 0
    fi
    # спочатку process group (setsid), потім сам pid
    kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    i=0
    while [ "$i" -lt 6 ] && kill -0 "$pid" 2>/dev/null; do
        sleep 1
        i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
        echo "Gunicorn pid=$pid still alive — SIGKILL"
        kill -KILL -"$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
        sleep 1
    fi
    wait "$pid" 2>/dev/null || true
}

check_http() {
    python - <<'PY'
import urllib.request
try:
    with urllib.request.urlopen("http://127.0.0.1:8000/healthz/", timeout=3) as r:
        raise SystemExit(0 if r.status == 200 else 1)
except Exception:
    raise SystemExit(1)
PY
}

GUNICORN_PID=$(start_gunicorn)
HEALTH_FAILS=0

echo "Gunicorn pid=$GUNICORN_PID (sync workers=$GUNICORN_WORKERS timeout=${GUNICORN_TIMEOUT}s)"

sleep 6

while true; do
    if ! kill -0 "$GUNICORN_PID" 2>/dev/null; then
        echo "Gunicorn exited — restarting…"
        GUNICORN_PID=$(start_gunicorn)
        HEALTH_FAILS=0
        sleep 4
        continue
    fi

    if check_http; then
        HEALTH_FAILS=0
    else
        HEALTH_FAILS=$((HEALTH_FAILS + 1))
        echo "healthz fail $HEALTH_FAILS/$HEALTH_FAIL_LIMIT (gunicorn pid=$GUNICORN_PID)"
        if [ "$HEALTH_FAILS" -ge "$HEALTH_FAIL_LIMIT" ]; then
            echo "Gunicorn unhealthy — hard restart HTTP workers…"
            kill_gunicorn "$GUNICORN_PID"
            GUNICORN_PID=$(start_gunicorn)
            HEALTH_FAILS=0
            sleep 4
        fi
    fi

    sleep "$HEALTH_INTERVAL"
done

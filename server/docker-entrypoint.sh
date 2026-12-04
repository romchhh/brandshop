#!/bin/sh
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

python -c "import os; os.environ.setdefault('DJANGO_SETTINGS_MODULE','server.settings'); import django; django.setup(); from shop.beat_setup import ensure_catalog_sync_periodic_tasks; ensure_catalog_sync_periodic_tasks()" || true

# Статика для адмінки (Whitenoise) — тихо, якщо вже зібрано
python manage.py collectstatic --noinput 2>/dev/null || true

# HTTP: короткий timeout (довгий sync лише в Celery). 1 worker + кілька threads на малий VPS.
GUNICORN_TIMEOUT="${GUNICORN_TIMEOUT:-90}"
GUNICORN_WORKERS="${GUNICORN_WORKERS:-1}"
GUNICORN_THREADS="${GUNICORN_THREADS:-3}"
GUNICORN_MAX_REQUESTS="${GUNICORN_MAX_REQUESTS:-200}"
CELERY_CONCURRENCY="${CELERY_CONCURRENCY:-1}"
HEALTH_FAIL_LIMIT="${HEALTH_FAIL_LIMIT:-3}"

mkdir -p /dev/shm/gunicorn 2>/dev/null || true
WORKER_TMP_DIR="/dev/shm/gunicorn"
if [ ! -d "$WORKER_TMP_DIR" ]; then
    WORKER_TMP_DIR="/tmp"
fi

start_celery() {
    celery -A server worker \
        --beat \
        --scheduler django_celery_beat.schedulers:DatabaseScheduler \
        --loglevel="${CELERY_LOGLEVEL:-warning}" \
        --queues=default \
        --concurrency="$CELERY_CONCURRENCY" \
        --prefetch-multiplier=1 \
        --max-tasks-per-child=4 \
        --without-gossip --without-mingle --without-heartbeat &
    echo $!
}

start_gunicorn() {
    gunicorn server.wsgi:application \
        --bind 0.0.0.0:8000 \
        --workers "$GUNICORN_WORKERS" \
        --threads "$GUNICORN_THREADS" \
        --timeout "$GUNICORN_TIMEOUT" \
        --graceful-timeout 30 \
        --keep-alive 5 \
        --max-requests "$GUNICORN_MAX_REQUESTS" \
        --max-requests-jitter 40 \
        --worker-tmp-dir "$WORKER_TMP_DIR" \
        --access-logfile - \
        --error-logfile - \
        --log-level warning &
    echo $!
}

check_http() {
    python - <<'PY'
import urllib.request
try:
    with urllib.request.urlopen("http://127.0.0.1:8000/healthz/", timeout=4) as r:
        raise SystemExit(0 if r.status == 200 else 1)
except Exception:
    raise SystemExit(1)
PY
}

GUNICORN_PID=$(start_gunicorn)
CELERY_PID=$(start_celery)
HEALTH_FAILS=0

echo "Gunicorn pid=$GUNICORN_PID (workers=$GUNICORN_WORKERS threads=$GUNICORN_THREADS timeout=${GUNICORN_TIMEOUT}s), Celery worker+beat=$CELERY_PID"

# Дати gunicorn піднятися перед першою перевіркою
sleep 8

while true; do
    if ! kill -0 "$GUNICORN_PID" 2>/dev/null; then
        echo "Gunicorn exited — restarting…"
        GUNICORN_PID=$(start_gunicorn)
        HEALTH_FAILS=0
        sleep 5
        continue
    fi

    if ! kill -0 "$CELERY_PID" 2>/dev/null; then
        echo "Celery worker+beat exited — restarting…"
        CELERY_PID=$(start_celery)
    fi

    if check_http; then
        HEALTH_FAILS=0
    else
        HEALTH_FAILS=$((HEALTH_FAILS + 1))
        echo "healthz fail $HEALTH_FAILS/$HEALTH_FAIL_LIMIT (gunicorn pid=$GUNICORN_PID)"
        if [ "$HEALTH_FAILS" -ge "$HEALTH_FAIL_LIMIT" ]; then
            echo "Gunicorn unhealthy — restarting HTTP workers (Celery лишаємо)…"
            kill "$GUNICORN_PID" 2>/dev/null || true
            wait "$GUNICORN_PID" 2>/dev/null || true
            GUNICORN_PID=$(start_gunicorn)
            HEALTH_FAILS=0
            sleep 5
        fi
    fi

    sleep 20
done

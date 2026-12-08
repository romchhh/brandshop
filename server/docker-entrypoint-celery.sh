#!/bin/sh
# Окремий процес: worker + beat. Sync каталогу не чіпає gunicorn.
set -e
until cd /app
do
    echo "Wait for celery volume..."
done

until python - <<'PY'
import os, django
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "server.settings")
django.setup()
from django.db import connection
connection.ensure_connection()
print("db ok")
PY
do
    echo "Celery waiting for PostgreSQL..."
    sleep 3
done

CELERY_CONCURRENCY="${CELERY_CONCURRENCY:-1}"

exec celery -A server worker \
    --beat \
    --scheduler django_celery_beat.schedulers:DatabaseScheduler \
    --loglevel="${CELERY_LOGLEVEL:-warning}" \
    --queues=default \
    --concurrency="$CELERY_CONCURRENCY" \
    --prefetch-multiplier=1 \
    --max-tasks-per-child=3 \
    --without-gossip --without-mingle --without-heartbeat

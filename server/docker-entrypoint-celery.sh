#!/bin/sh
# Окремий процес: worker + beat. Sync каталогу не чіпає gunicorn.
# pool=solo — один процес (без fork-копій), менше RAM на 2GB VPS.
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

exec celery -A server worker \
    --beat \
    --pool=solo \
    --scheduler django_celery_beat.schedulers:DatabaseScheduler \
    --loglevel="${CELERY_LOGLEVEL:-warning}" \
    --queues=default \
    --prefetch-multiplier=1 \
    --without-gossip --without-mingle --without-heartbeat

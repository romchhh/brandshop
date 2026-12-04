"""Легкі health-перевірки для Docker / nginx (не тягнуть каталог і імпорт)."""

from django.db import connection
from django.http import HttpResponse, JsonResponse
from django.views import View


class HealthzView(View):
    """Liveness: процес gunicorn відповідає (без БД)."""

    def get(self, request, *args, **kwargs):
        return HttpResponse("ok", content_type="text/plain; charset=utf-8")


class ReadyzView(View):
    """Readiness: є звʼязок з Postgres."""

    def get(self, request, *args, **kwargs):
        try:
            connection.ensure_connection()
            with connection.cursor() as cur:
                cur.execute("SELECT 1")
                cur.fetchone()
        except Exception as exc:
            return JsonResponse({"ok": False, "error": str(exc)[:200]}, status=503)
        return JsonResponse({"ok": True})

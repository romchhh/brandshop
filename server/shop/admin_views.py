import logging

from django.contrib import messages
from django.contrib.admin.views.decorators import staff_member_required
from django.http import JsonResponse
from django.shortcuts import redirect
from django.views.decorators.http import require_GET, require_POST

from shop.models import CatalogSyncState
from shop.sync_schedule import get_sync_state
from shop.tasks import enqueue_catalog_sync

logger = logging.getLogger(__name__)


def _can_sync_products(user):
    return user.is_active and user.is_staff and user.has_perm("shop.change_product")


@staff_member_required
@require_POST
def update_products_from_sheets(request):
    """
    POST: ставить імпорт у Celery (окремий процес), gunicorn лишається вільним для /admin і API.
    """
    if not _can_sync_products(request.user):
        messages.error(request, "Немає права оновлювати товари.")
        return redirect("admin:shop_product_changelist")

    state = get_sync_state()
    if state.status == "running":
        messages.warning(request, "Оновлення вже виконується. Зачекайте й оновіть сторінку.")
        return redirect("admin:shop_product_changelist")

    try:
        queued = enqueue_catalog_sync(trigger="manual")
    except Exception:
        logger.exception("не вдалося поставити sync у Celery")
        messages.error(
            request,
            "Не вдалося поставити оновлення в чергу. Перевірте Celery/Redis і логи server.",
        )
        return redirect("admin:shop_product_changelist")

    if not queued:
        messages.warning(request, "Оновлення вже виконується. Зачекайте й оновіть сторінку.")
    else:
        messages.success(
            request,
            "Оновлення поставлено в чергу (Celery). Прогрес видно на цій сторінці.",
        )
    return redirect("admin:shop_product_changelist")


@staff_member_required
@require_GET
def catalog_sync_status(request):
    """JSON для смуги прогресу на списку товарів."""
    if not _can_sync_products(request.user):
        return JsonResponse({"detail": "forbidden"}, status=403)
    state = get_sync_state()
    total = state.progress_total or 1000
    done = state.progress_done or 0
    return JsonResponse(
        {
            "running": state.status == CatalogSyncState.STATUS_RUNNING,
            "status": state.status,
            "done": done,
            "total": total,
            "percent": int(done * 100 / total) if total else 0,
            "message": (state.message or "")[:240],
            "rows": state.rows_ok or 0,
        }
    )

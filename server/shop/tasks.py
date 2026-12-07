import logging

from celery import shared_task

from shop.catalog_import import run_product_sync

_runlog = logging.getLogger(__name__)


@shared_task(
    queue="default",
    time_limit=7200,
    soft_time_limit=7000,
    ignore_result=True,
    acks_late=True,
)
def sync_products_from_sheets(trigger: str = "schedule"):
    """Повний імпорт каталогу — лише Celery, не gunicorn."""
    _runlog.info("Celery: sync started trigger=%s", trigger)
    try:
        run_product_sync(
            log=lambda m: _runlog.info(m.rstrip("\n")),
            trigger=trigger or "schedule",
        )
    except Exception:
        _runlog.exception("Celery: sync failed")
        raise
    _runlog.info("Celery: sync finished OK")


def enqueue_catalog_sync(*, trigger: str = "manual") -> bool:
    """Ставить імпорт у чергу. False якщо вже running."""
    from shop.sync_schedule import get_sync_state

    if get_sync_state().status == "running":
        return False
    sync_products_from_sheets.apply_async(kwargs={"trigger": trigger})
    return True

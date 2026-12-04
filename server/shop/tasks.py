import logging

from celery import shared_task

from shop.catalog_import import (
    create_product,
    get_catalog_data,
    run_product_sync,
    update_product,
)
from shop.catalog_sheet_sources import iter_catalog_import_jobs
from shop.models import Product

_runlog = logging.getLogger(__name__)


@shared_task(
    queue="default",
    time_limit=7200,
    soft_time_limit=7000,
    ignore_result=True,
    acks_late=True,
)
def sync_products_from_sheets(trigger: str = "schedule"):
    """
    Повний імпорт каталогу з Google Таблиць.
    Завжди в Celery — не в gunicorn (інакше 502 на 1 worker під час sync).
    """
    _runlog.info("Celery: sync_products_from_sheets started trigger=%s", trigger)
    try:
        run_product_sync(
            log=lambda m: _runlog.info(m.rstrip("\n")),
            trigger=trigger or "schedule",
        )
    except Exception:
        _runlog.exception("Celery: sync_products_from_sheets failed")
        raise
    _runlog.info("Celery: sync_products_from_sheets finished OK")


def enqueue_catalog_sync(*, trigger: str = "manual") -> bool:
    """
    Ставить імпорт у чергу Celery.
    Повертає False, якщо sync уже running (не дублюємо задачу).
    """
    from shop.sync_schedule import get_sync_state

    state = get_sync_state()
    if state.status == "running":
        return False
    sync_products_from_sheets.apply_async(kwargs={"trigger": trigger})
    return True


@shared_task(queue="default")
def process_catalog_data():
    for catalog_title, spreadsheet_id, fields in iter_catalog_import_jobs():
        range_name = fields["sheet"]
        if not isinstance(range_name, list):
            range_name = [range_name]

        rows = get_catalog_data(spreadsheet_id, range_name)
        if len(rows) == 0:
            print("Таблиця порожня або діапазон не знайдено.")
        else:
            ind = 1
            for row in rows:
                print(f"{ind} / {len(rows)}")
                ind += 1
                if fields["article"] >= len(row) or row[fields["article"]] == "":
                    continue

                if not Product.objects.filter(article=row[fields["article"]]).exists():
                    create_product(row, fields, catalog_title)
                else:
                    update_product(row, fields)

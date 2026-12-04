from django.core.cache import cache
from django.http import HttpResponse
from django.utils import timezone
from django.utils.cache import patch_cache_control
from django.utils.http import http_date
from django.views import View

from shop.feed_xml import build_shop_feed_xml

_FEED_CACHE_KEY = "shop:feed.xml:v2"
_FEED_CACHE_TTL = 120


class ShopFeedXmlView(View):
    """Повний XML-фід; кеш 2 хв, щоб не збирати весь каталог на кожен запит."""

    def get(self, request, *args, **kwargs):
        cached = cache.get(_FEED_CACHE_KEY)
        if cached and isinstance(cached, dict) and cached.get("body"):
            xml_bytes = cached["body"]
            last_modified = cached.get("last_modified")
        else:
            xml_bytes, last_modified = build_shop_feed_xml(request)
            cache.set(
                _FEED_CACHE_KEY,
                {"body": xml_bytes, "last_modified": last_modified},
                timeout=_FEED_CACHE_TTL,
            )

        response = HttpResponse(xml_bytes, content_type="application/xml; charset=utf-8")
        if last_modified:
            ts = last_modified
            if timezone.is_naive(ts):
                ts = timezone.make_aware(ts)
            response["Last-Modified"] = http_date(ts.timestamp())
        patch_cache_control(response, public=True, max_age=_FEED_CACHE_TTL, must_revalidate=True)
        return response

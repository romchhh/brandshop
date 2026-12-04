"""
URL configuration for server project.

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/5.1/topics/http/urls/
Examples:
Function views
    1. Add an import:  from my_app import views
    2. Add a URL to urlpatterns:  path('', views.home, name='home')
Class-based views
    1. Add an import:  from other_app.views import Home
    2. Add a URL to urlpatterns:  path('', Home.as_view(), name='home')
Including another URLconf
    1. Import the include() function: from django.urls import include, path
    2. Add a URL to urlpatterns:  path('blog/', include('blog.urls'))
"""
from django.contrib import admin
from django.urls import include, path, re_path
from django.conf import settings
from django.conf.urls.static import static
from django.views.static import serve

from shop.admin_views import catalog_sync_status, update_products_from_sheets
from shop.feed_views import ShopFeedXmlView
from shop.health_views import HealthzView, ReadyzView

urlpatterns = [
    path("healthz/", HealthzView.as_view(), name="healthz"),
    path("readyz/", ReadyzView.as_view(), name="readyz"),
    path("feed.xml", ShopFeedXmlView.as_view(), name="shop-feed-xml"),
    path(
        "admin/update-products-from-sheets/",
        update_products_from_sheets,
        name="admin_update_products_sheets",
    ),
    path(
        "admin/catalog-sync-status/",
        catalog_sync_status,
        name="admin_catalog_sync_status",
    ),
    path('admin/', admin.site.urls),
    path('api/', include('shop.urls')),
]

urlpatterns += static(settings.STATIC_URL, document_root=settings.STATIC_ROOT)
urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)

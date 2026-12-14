from django.contrib import admin
from django.http import JsonResponse
from django.urls import include, path

from accounts.views import EmployeeListView
from attendance.views import AdminAttendanceView
from leave_management.views import (
    AdminLeaveRequestListView,
    AdminLeaveReviewView,
)

from drf_spectacular.views import (
    SpectacularAPIView,
    SpectacularSwaggerView,
)


def health_check(request):
    return JsonResponse({
        "success": True,
        "message": "Django API is running",
        "data": {
            "status": "healthy",
        },
    })


urlpatterns = [
    path("admin/", admin.site.urls),

    path("health/", health_check, name="health-check"),

    path("api/auth/", include("accounts.urls")),
    path("api/attendance/", include("attendance.urls")),
    path("api/leave/", include("leave_management.urls")),
    path("api/admin/", include("dashboard.urls")),

    path("api/schema/", SpectacularAPIView.as_view(), name="schema"),
    path(
        "api/docs/",
        SpectacularSwaggerView.as_view(url_name="schema"),
        name="swagger-ui",
    ),

    # Admin endpoints
    path(
        "api/admin/employees",
        EmployeeListView.as_view(),
        name="admin-employees",
    ),
    path(
        "api/admin/attendance",
        AdminAttendanceView.as_view(),
        name="admin-attendance",
    ),
    path(
        "api/admin/leave-requests",
        AdminLeaveRequestListView.as_view(),
        name="admin-leave-requests",
    ),
    path(
        "api/admin/leave-requests/<int:pk>/review",
        AdminLeaveReviewView.as_view(),
        name="admin-review-leave-request",
    ),
]
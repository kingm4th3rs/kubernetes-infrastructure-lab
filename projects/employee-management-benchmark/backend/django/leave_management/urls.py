from django.urls import path

from .views import (
    CancelLeaveRequestView,
    LeaveRequestView,
    MyLeaveRequestsView,
)

urlpatterns = [
    # Employee endpoints
    path("request", LeaveRequestView.as_view(), name="leave-request"),
    path("my-requests", MyLeaveRequestsView.as_view(), name="my-leave-requests"),
    path(
        "cancel/<int:pk>",
        CancelLeaveRequestView.as_view(),
        name="cancel-leave-request",
    ),
]
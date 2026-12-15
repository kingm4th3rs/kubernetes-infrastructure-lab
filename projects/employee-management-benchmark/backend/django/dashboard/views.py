import logging

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.utils import timezone
from rest_framework.response import Response
from rest_framework.views import APIView

from attendance.models import AttendanceRecord
from leave_management.models import LeaveRequest
from accounts.permissions import IsAdminRole


logger = logging.getLogger(__name__)

User = get_user_model()


class AdminDashboardView(APIView):
    permission_classes = [IsAdminRole]

    def get(self, request):
        today = timezone.localdate()
        cache_key = f"admin:dashboard:metrics:django:{today.isoformat()}"

        # Try Redis first. If Redis is unavailable, continue with PostgreSQL.
        try:
            cached_metrics = cache.get(cache_key)
            if cached_metrics is not None:
                return Response({
                    "success": True,
                    "message": "Dashboard data retrieved successfully.",
                    "data": cached_metrics,
                })
        except Exception:
            logger.warning("Dashboard cache read failed; using PostgreSQL.")

        # Employees currently clocked in today.
        present_employees = AttendanceRecord.objects.filter(
            clock_in__date=today,
            clock_out__isnull=True,
            employee__role=User.Role.EMPLOYEE,
        ).values("employee_id").distinct().count()

        # Leave requests waiting for admin review.
        pending_leave_requests = LeaveRequest.objects.filter(
            status=LeaveRequest.Status.PENDING,
        ).count()

        # Total clock-ins recorded today.
        total_clock_ins_today = AttendanceRecord.objects.filter(
            clock_in__date=today,
            employee__role=User.Role.EMPLOYEE,
        ).count()

        # Distinct employees with approved leave covering today.
        employees_on_leave_today = LeaveRequest.objects.filter(
            status=LeaveRequest.Status.APPROVED,
            start_date__lte=today,
            end_date__gte=today,
            employee__role=User.Role.EMPLOYEE,
        ).values("employee_id").distinct().count()

        metrics = {
            "present_employees": present_employees,
            "pending_leave_requests": pending_leave_requests,
            "total_clock_ins_today": total_clock_ins_today,
            "employees_on_leave_today": employees_on_leave_today,
        }

        # Cache failures must never break the dashboard.
        try:
            cache.set(cache_key, metrics, timeout=30)
        except Exception:
            logger.warning("Dashboard cache write failed.")

        return Response({
            "success": True,
            "message": "Dashboard data retrieved successfully.",
            "data": metrics,
        })

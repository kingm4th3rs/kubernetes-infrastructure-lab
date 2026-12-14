from datetime import timedelta

from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework.test import APIClient

from attendance.models import AttendanceRecord
from leave_management.models import LeaveRequest


User = get_user_model()
today = timezone.localdate()
now = timezone.now()

employees = []

try:
    admin = User.objects.get(email="kingm4th3rs@gmail.com")

    for i in (1, 2):
        employees.append(
            User.objects.create_user(
                email=f"dashboard-metric-{i}@example.com",
                name=f"Dashboard Employee {i}",
                password="TestPassword123!",
            )
        )

    e1, e2 = employees

    AttendanceRecord.objects.create(
        employee=e1,
        clock_in=now - timedelta(hours=2),
    )

    AttendanceRecord.objects.create(
        employee=e2,
        clock_in=now - timedelta(hours=3),
        clock_out=now - timedelta(hours=2),
    )

    LeaveRequest.objects.create(
        employee=e1,
        leave_type="annual",
        start_date=today + timedelta(days=5),
        end_date=today + timedelta(days=6),
        reason="Dashboard pending test",
        status="pending",
    )

    LeaveRequest.objects.create(
        employee=e2,
        leave_type="sick",
        start_date=today,
        end_date=today + timedelta(days=2),
        reason="Dashboard approved test",
        status="approved",
    )

    client = APIClient()
    client.defaults["HTTP_HOST"] = "localhost"
    client.force_authenticate(user=admin)

    data = client.get("/api/admin/dashboard").data["data"]

    print("\n========== DASHBOARD RESULTS ==========")

    for key, value in data.items():
        print(f"{key}: {value}")

    assert data["present_employees"] >= 1
    assert data["pending_leave_requests"] >= 1
    assert data["total_clock_ins_today"] >= 2
    assert data["employees_on_leave_today"] >= 1

    print("\nALL DASHBOARD METRIC TESTS PASSED")

finally:
    for employee in employees:
        employee.delete()

    print("Temporary test data cleaned up.")
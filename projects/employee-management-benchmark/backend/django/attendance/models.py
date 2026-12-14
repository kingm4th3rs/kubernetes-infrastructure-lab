# Create your models here.
from django.conf import settings
from django.db import models
from django.db.models import F, Q
from django.utils import timezone


class AttendanceRecord(models.Model):
    employee = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="attendance_records",
    )

    clock_in = models.DateTimeField(default=timezone.now)

    clock_out = models.DateTimeField(
        null=True,
        blank=True,
    )

    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "attendance_records"

        ordering = ["-clock_in"]

        constraints = [
            models.UniqueConstraint(
                fields=["employee"],
                condition=Q(clock_out__isnull=True),
                name="uniq_active_attendance",
            ),
            models.CheckConstraint(
                condition=(
                    Q(clock_out__isnull=True)
                    | Q(clock_out__gte=F("clock_in"))
                ),
                name="valid_attendance_times",
            ),
        ]

        indexes = [
            models.Index(
                fields=["employee", "-clock_in"],
                name="att_emp_clock_idx",
            ),
            models.Index(
                fields=["clock_in"],
                name="att_clock_in_idx",
            ),
        ]

    def __str__(self):
        return f"{self.employee.email} - {self.clock_in}"
from django.db import IntegrityError, transaction
from django.utils import timezone

from rest_framework import status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from rest_framework.pagination import PageNumberPagination

from accounts.permissions import IsAdminRole
from .serializers import AdminAttendanceSerializer

from .models import AttendanceRecord
from .serializers import AttendanceSerializer

from .serializers import (
    AdminAttendanceFilterSerializer,
    AdminAttendanceSerializer,
)


class ClockInView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        try:
            with transaction.atomic():
                attendance = AttendanceRecord.objects.create(
                    employee=request.user
                )

        except IntegrityError:
            return Response(
                {
                    "success": False,
                    "message": "You are already clocked in.",
                    "errors": {
                        "attendance": [
                            "An active attendance record already exists."
                        ]
                    },
                },
                status=status.HTTP_409_CONFLICT,
            )

        return Response(
            {
                "success": True,
                "message": "Clock-in successful.",
                "data": AttendanceSerializer(attendance).data,
            },
            status=status.HTTP_201_CREATED,
        )


class ClockOutView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        try:
            with transaction.atomic():
                attendance = (
                    AttendanceRecord.objects
                    .select_for_update()
                    .filter(
                        employee=request.user,
                        clock_out__isnull=True,
                    )
                    .first()
                )

                if attendance is None:
                    return Response(
                        {
                            "success": False,
                            "message": "You are not currently clocked in.",
                            "errors": {
                                "attendance": [
                                    "No active attendance record exists."
                                ]
                            },
                        },
                        status=status.HTTP_409_CONFLICT,
                    )

                attendance.clock_out = timezone.now()
                attendance.save(update_fields=["clock_out"])

        except IntegrityError:
            return Response(
                {
                    "success": False,
                    "message": "Unable to complete clock-out.",
                    "errors": {
                        "attendance": [
                            "The attendance record could not be updated."
                        ]
                    },
                },
                status=status.HTTP_409_CONFLICT,
            )

        return Response(
            {
                "success": True,
                "message": "Clock-out successful.",
                "data": AttendanceSerializer(attendance).data,
            },
            status=status.HTTP_200_OK,
        )
class AttendanceHistoryView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        queryset = AttendanceRecord.objects.filter(
            employee=request.user
        )

        start_date = request.query_params.get("start_date")
        end_date = request.query_params.get("end_date")

        if start_date:
            queryset = queryset.filter(
                clock_in__date__gte=start_date
            )

        if end_date:
            queryset = queryset.filter(
                clock_in__date__lte=end_date
            )

        from rest_framework.pagination import PageNumberPagination

        paginator = PageNumberPagination()
        paginator.page_size = 20

        page = paginator.paginate_queryset(
            queryset,
            request,
            view=self,
        )

        serializer = AttendanceSerializer(page, many=True)

        return Response(
            {
                "success": True,
                "message": "Attendance history retrieved successfully.",
                "data": {
                    "count": paginator.page.paginator.count,
                    "next": paginator.get_next_link(),
                    "previous": paginator.get_previous_link(),
                    "results": serializer.data,
                },
            },
            status=status.HTTP_200_OK,
        )
class AdminAttendanceView(APIView):
    permission_classes = [IsAdminRole]

    def get(self, request):
        filter_serializer = AdminAttendanceFilterSerializer(
            data=request.query_params
        )
        filter_serializer.is_valid(raise_exception=True)

        filters = filter_serializer.validated_data

        queryset = AttendanceRecord.objects.select_related(
            "employee"
        ).all()

        if "employee_id" in filters:
            queryset = queryset.filter(
                employee_id=filters["employee_id"]
            )

        if "start_date" in filters:
            queryset = queryset.filter(
                clock_in__date__gte=filters["start_date"]
            )

        if "end_date" in filters:
            queryset = queryset.filter(
                clock_in__date__lte=filters["end_date"]
            )

        paginator = PageNumberPagination()
        paginator.page_size = 20

        page = paginator.paginate_queryset(queryset, request)

        serializer = AdminAttendanceSerializer(page, many=True)

        return Response({
            "success": True,
            "message": "Attendance records retrieved successfully.",
            "data": {
                "count": paginator.page.paginator.count,
                "next": paginator.get_next_link(),
                "previous": paginator.get_previous_link(),
                "results": serializer.data,
            },
        })
from django.contrib.auth import get_user_model
from django.db import transaction
from django.shortcuts import get_object_or_404
from django.utils import timezone

from rest_framework import status
from rest_framework.pagination import PageNumberPagination
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import IsAdminRole

from .models import LeaveRequest
from .serializers import (
    LeaveRequestSerializer,
    AdminLeaveRequestFilterSerializer,
    AdminLeaveReviewSerializer,
)

User = get_user_model()


class LeaveRequestView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        serializer = LeaveRequestSerializer(
            data=request.data,
            context={"request": request},
        )

        serializer.is_valid(raise_exception=True)
        leave_request = serializer.save()

        return Response(
            {
                "success": True,
                "message": "Leave request submitted successfully.",
                "data": LeaveRequestSerializer(leave_request).data,
            },
            status=status.HTTP_201_CREATED,
        )


class MyLeaveRequestsView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        queryset = LeaveRequest.objects.filter(
            employee=request.user
        ).select_related("reviewed_by")

        paginator = PageNumberPagination()
        paginator.page_size = 20

        page = paginator.paginate_queryset(queryset, request)
        serializer = LeaveRequestSerializer(page, many=True)

        return Response({
            "success": True,
            "message": "Leave requests retrieved successfully.",
            "data": {
                "count": paginator.page.paginator.count,
                "next": paginator.get_next_link(),
                "previous": paginator.get_previous_link(),
                "results": serializer.data,
            },
        })


class CancelLeaveRequestView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        with transaction.atomic():
            leave_request = get_object_or_404(
                LeaveRequest.objects.select_for_update(),
                pk=pk,
                employee=request.user,
            )

            if leave_request.status != LeaveRequest.Status.PENDING:
                return Response(
                    {
                        "success": False,
                        "message": "Only pending leave requests can be cancelled.",
                        "errors": {
                            "status": [
                                "This leave request cannot be cancelled."
                            ]
                        },
                    },
                    status=status.HTTP_409_CONFLICT,
                )

            leave_request.status = LeaveRequest.Status.CANCELLED
            leave_request.save(update_fields=["status", "updated_at"])

        return Response({
            "success": True,
            "message": "Leave request cancelled successfully.",
            "data": LeaveRequestSerializer(leave_request).data,
        })


class AdminLeaveRequestListView(APIView):
    permission_classes = [IsAdminRole]

    def get(self, request):
        filter_serializer = AdminLeaveRequestFilterSerializer(
            data=request.query_params
        )
        filter_serializer.is_valid(raise_exception=True)

        filters = filter_serializer.validated_data

        queryset = LeaveRequest.objects.select_related(
            "employee",
            "reviewed_by",
        ).all()

        if "status" in filters:
            queryset = queryset.filter(status=filters["status"])

        if "employee_id" in filters:
            queryset = queryset.filter(
                employee_id=filters["employee_id"]
            )

        # Filter by overlapping leave periods.
        if "start_date" in filters:
            queryset = queryset.filter(
                end_date__gte=filters["start_date"]
            )

        if "end_date" in filters:
            queryset = queryset.filter(
                start_date__lte=filters["end_date"]
            )

        paginator = PageNumberPagination()
        paginator.page_size = 20

        page = paginator.paginate_queryset(queryset, request)
        serializer = LeaveRequestSerializer(page, many=True)

        results = []

        for leave_request, serialized in zip(page, serializer.data):
            item = dict(serialized)
            item["employee"] = {
                "id": leave_request.employee.id,
                "name": leave_request.employee.name,
                "email": leave_request.employee.email,
            }
            results.append(item)

        return Response({
            "success": True,
            "message": "Leave requests retrieved successfully.",
            "data": {
                "count": paginator.page.paginator.count,
                "next": paginator.get_next_link(),
                "previous": paginator.get_previous_link(),
                "results": results,
            },
        })


class AdminLeaveReviewView(APIView):
    permission_classes = [IsAdminRole]

    def post(self, request, pk):
        review_serializer = AdminLeaveReviewSerializer(data=request.data)
        review_serializer.is_valid(raise_exception=True)

        new_status = review_serializer.validated_data["status"]
        admin_comment = review_serializer.validated_data.get(
            "admin_comment", ""
        )

        with transaction.atomic():
            # Find the employee associated with this request.
            initial_request = get_object_or_404(
                LeaveRequest.objects.only("id", "employee_id"),
                pk=pk,
            )

            # Lock the employee first to serialize leave submissions
            # and reviews for the same employee.
            User.objects.select_for_update().get(
                pk=initial_request.employee_id
            )

            # Lock the leave request before changing its status.
            leave_request = get_object_or_404(
                LeaveRequest.objects.select_for_update().select_related(
                    "employee"
                ),
                pk=pk,
            )

            if leave_request.status != LeaveRequest.Status.PENDING:
                return Response(
                    {
                        "success": False,
                        "message": "Only pending leave requests can be reviewed.",
                        "errors": {
                            "status": [
                                "This leave request has already been reviewed or cancelled."
                            ]
                        },
                    },
                    status=status.HTTP_409_CONFLICT,
                )

            if new_status == LeaveRequest.Status.APPROVED:
                overlapping_requests = LeaveRequest.objects.filter(
                    employee=leave_request.employee,
                    status=LeaveRequest.Status.APPROVED,
                    start_date__lte=leave_request.end_date,
                    end_date__gte=leave_request.start_date,
                ).exclude(pk=leave_request.pk)

                if overlapping_requests.exists():
                    return Response(
                        {
                            "success": False,
                            "message": "This leave request overlaps with an existing approved request.",
                            "errors": {
                                "start_date": [
                                    "An overlapping approved leave request already exists."
                                ]
                            },
                        },
                        status=status.HTTP_409_CONFLICT,
                    )

            leave_request.status = new_status
            leave_request.admin_comment = admin_comment
            leave_request.reviewed_by = request.user
            leave_request.reviewed_at = timezone.now()

            leave_request.save(update_fields=[
                "status",
                "admin_comment",
                "reviewed_by",
                "reviewed_at",
                "updated_at",
            ])

        return Response({
            "success": True,
            "message": (
                "Leave request approved successfully."
                if new_status == LeaveRequest.Status.APPROVED
                else "Leave request rejected successfully."
            ),
            "data": LeaveRequestSerializer(leave_request).data,
        })
from django.db import transaction
from rest_framework import serializers

from .models import LeaveRequest


class LeaveRequestSerializer(serializers.ModelSerializer):
    class Meta:
        model = LeaveRequest
        fields = [
            "id",
            "leave_type",
            "start_date",
            "end_date",
            "reason",
            "status",
            "admin_comment",
            "reviewed_by",
            "reviewed_at",
            "created_at",
            "updated_at",
        ]
        read_only_fields = [
            "id",
            "status",
            "admin_comment",
            "reviewed_by",
            "reviewed_at",
            "created_at",
            "updated_at",
        ]

    def validate(self, attrs):
        start_date = attrs.get("start_date")
        end_date = attrs.get("end_date")

        if start_date and end_date and end_date < start_date:
            raise serializers.ValidationError({
                "end_date": ["End date cannot be earlier than start date."]
            })

        return attrs

    def create(self, validated_data):
        employee = self.context["request"].user

        with transaction.atomic():
            type(employee).objects.select_for_update().get(pk=employee.pk)

            overlapping_requests = LeaveRequest.objects.filter(
                employee=employee,
                status__in=[
                    LeaveRequest.Status.PENDING,
                    LeaveRequest.Status.APPROVED,
                ],
                start_date__lte=validated_data["end_date"],
                end_date__gte=validated_data["start_date"],
            )

            if overlapping_requests.exists():
                raise serializers.ValidationError({
                    "start_date": [
                        "This leave request overlaps with an existing pending or approved request."
                    ]
                })

            return LeaveRequest.objects.create(
                employee=employee,
                **validated_data,
            )


class AdminLeaveRequestFilterSerializer(serializers.Serializer):
    status = serializers.ChoiceField(
        choices=LeaveRequest.Status.choices,
        required=False,
    )
    employee_id = serializers.IntegerField(
        required=False,
        min_value=1,
    )
    start_date = serializers.DateField(required=False)
    end_date = serializers.DateField(required=False)

    def validate(self, attrs):
        start_date = attrs.get("start_date")
        end_date = attrs.get("end_date")

        if start_date and end_date and start_date > end_date:
            raise serializers.ValidationError({
                "start_date": [
                    "Start date cannot be later than end date."
                ]
            })

        return attrs


class AdminLeaveReviewSerializer(serializers.Serializer):
    status = serializers.ChoiceField(
        choices=[
            LeaveRequest.Status.APPROVED,
            LeaveRequest.Status.REJECTED,
        ]
    )
    admin_comment = serializers.CharField(
        required=False,
        allow_blank=True,
        max_length=1000,
    )
from rest_framework import serializers

from .models import AttendanceRecord


class AttendanceSerializer(serializers.ModelSerializer):
    class Meta:
        model = AttendanceRecord
        fields = [
            "id",
            "clock_in",
            "clock_out",
            "created_at",
        ]
        read_only_fields = fields
class AdminAttendanceSerializer(serializers.ModelSerializer):
    employee = serializers.SerializerMethodField()

    class Meta:
        model = AttendanceRecord
        fields = [
            "id",
            "employee",
            "clock_in",
            "clock_out",
            "created_at",
        ]
        read_only_fields = fields

    def get_employee(self, obj):
        return {
            "id": obj.employee.id,
            "name": obj.employee.name,
            "email": obj.employee.email,
        }      
class AdminAttendanceFilterSerializer(serializers.Serializer):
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
package repositories

import (
	"time"

	"employee-management/go-backend/models"

	"gorm.io/gorm"
)

type DashboardMetrics struct {
	PresentEmployees      int64 `json:"present_employees"`
	PendingLeaveRequests  int64 `json:"pending_leave_requests"`
	TotalClockInsToday    int64 `json:"total_clock_ins_today"`
	EmployeesOnLeaveToday int64 `json:"employees_on_leave_today"`
}

type DashboardRepository struct {
	DB *gorm.DB
}

func NewDashboardRepository(db *gorm.DB) *DashboardRepository {
	return &DashboardRepository{DB: db}
}

func (r *DashboardRepository) GetMetrics(today time.Time) (DashboardMetrics, error) {
	var metrics DashboardMetrics

	dayStart := time.Date(
		today.Year(), today.Month(), today.Day(),
		0, 0, 0, 0, time.UTC,
	)
	dayEnd := dayStart.AddDate(0, 0, 1)

	// Employees currently clocked in today.
	err := r.DB.Model(&models.AttendanceRecord{}).
		Table("attendance_records AS ar").
		Joins("JOIN accounts_user AS u ON u.id = ar.employee_id").
		Where("ar.clock_in >= ? AND ar.clock_in < ?", dayStart, dayEnd).
		Where("ar.clock_out IS NULL").
		Where("u.role = ?", models.RoleEmployee).
		Distinct("ar.employee_id").
		Count(&metrics.PresentEmployees).Error
	if err != nil {
		return metrics, err
	}

	// Leave requests waiting for admin review.
	err = r.DB.Model(&models.LeaveRequest{}).
		Where("status = ?", models.LeavePending).
		Count(&metrics.PendingLeaveRequests).Error
	if err != nil {
		return metrics, err
	}

	// Total clock-ins recorded today.
	err = r.DB.Model(&models.AttendanceRecord{}).
		Table("attendance_records AS ar").
		Joins("JOIN accounts_user AS u ON u.id = ar.employee_id").
		Where("ar.clock_in >= ? AND ar.clock_in < ?", dayStart, dayEnd).
		Where("u.role = ?", models.RoleEmployee).
		Count(&metrics.TotalClockInsToday).Error
	if err != nil {
		return metrics, err
	}

	// Distinct employees with approved leave covering today.
	err = r.DB.Model(&models.LeaveRequest{}).
		Joins("JOIN accounts_user AS u ON u.id = leave_requests.employee_id").
		Where("leave_requests.status = ?", models.LeaveApproved).
		Where("leave_requests.start_date <= ?", dayStart).
		Where("leave_requests.end_date >= ?", dayStart).
		Where("u.role = ?", models.RoleEmployee).
		Distinct("leave_requests.employee_id").
		Count(&metrics.EmployeesOnLeaveToday).Error
	if err != nil {
		return metrics, err
	}

	return metrics, nil
}

package repositories

import (
	"time"

	"employee-management/go-backend/models"

	"gorm.io/gorm"
)

type AttendanceRepository struct {
	DB *gorm.DB
}

func NewAttendanceRepository(db *gorm.DB) *AttendanceRepository {
	return &AttendanceRepository{DB: db}
}

func (r *AttendanceRepository) Create(record *models.AttendanceRecord) error {
	return r.DB.Create(record).Error
}

func (r *AttendanceRepository) FindActiveByEmployee(employeeID uint) (*models.AttendanceRecord, error) {
	var record models.AttendanceRecord

	err := r.DB.
		Where("employee_id = ? AND clock_out IS NULL", employeeID).
		First(&record).Error

	if err != nil {
		return nil, err
	}

	return &record, nil
}

func (r *AttendanceRepository) ClockOut(record *models.AttendanceRecord, clockOut time.Time) error {
	return r.DB.Model(record).Update("clock_out", clockOut).Error
}

func (r *AttendanceRepository) FindByEmployee(
	employeeID uint,
	startDate string,
	endDate string,
	limit int,
	offset int,
) ([]models.AttendanceRecord, int64, error) {
	var records []models.AttendanceRecord
	var total int64

	query := r.DB.Model(&models.AttendanceRecord{}).
		Where("employee_id = ?", employeeID)

	if startDate != "" {
		query = query.Where("clock_in >= ?::date", startDate)
	}

	if endDate != "" {
		query = query.Where("clock_in < (?::date + INTERVAL '1 day')", endDate)
	}

	if err := query.Count(&total).Error; err != nil {
		return nil, 0, err
	}

	err := query.
		Order("clock_in DESC").
		Limit(limit).
		Offset(offset).
		Find(&records).Error

	return records, total, err
}

func (r *AttendanceRepository) FindAll(
	employeeID *uint,
	startDate string,
	endDate string,
	limit int,
	offset int,
) ([]models.AttendanceRecord, int64, error) {
	var records []models.AttendanceRecord
	var total int64

	query := r.DB.Model(&models.AttendanceRecord{}).
		Preload("Employee")

	if employeeID != nil {
		query = query.Where("employee_id = ?", *employeeID)
	}

	if startDate != "" {
		query = query.Where("clock_in >= ?::date", startDate)
	}

	if endDate != "" {
		query = query.Where("clock_in < (?::date + INTERVAL '1 day')", endDate)
	}

	if err := query.Count(&total).Error; err != nil {
		return nil, 0, err
	}

	err := query.
		Order("clock_in DESC").
		Limit(limit).
		Offset(offset).
		Find(&records).Error

	return records, total, err
}

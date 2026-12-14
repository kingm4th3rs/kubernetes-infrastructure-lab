package services

import (
	"errors"
	"time"

	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"

	"gorm.io/gorm"
)

var (
	ErrAlreadyClockedIn = errors.New("You are already clocked in")
	ErrNotClockedIn     = errors.New("You are not currently clocked in")
)

type AttendanceService struct {
	AttendanceRepo *repositories.AttendanceRepository
}

func NewAttendanceService(repo *repositories.AttendanceRepository) *AttendanceService {
	return &AttendanceService{AttendanceRepo: repo}
}

func (s *AttendanceService) ClockIn(employeeID uint) (*models.AttendanceRecord, error) {
	_, err := s.AttendanceRepo.FindActiveByEmployee(employeeID)
	if err == nil {
		return nil, ErrAlreadyClockedIn
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}

	record := &models.AttendanceRecord{
		EmployeeID: employeeID,
		ClockIn:    time.Now().UTC().Truncate(time.Microsecond),
	}

	if err := s.AttendanceRepo.Create(record); err != nil {
		return nil, err
	}

	return record, nil
}

func (s *AttendanceService) ClockOut(employeeID uint) (*models.AttendanceRecord, error) {
	record, err := s.AttendanceRepo.FindActiveByEmployee(employeeID)
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, ErrNotClockedIn
	}
	if err != nil {
		return nil, err
	}

	clockOut := time.Now().UTC().Truncate(time.Microsecond)

	if err := s.AttendanceRepo.ClockOut(record, clockOut); err != nil {
		return nil, err
	}

	record.ClockOut = &clockOut

	return record, nil
}

func (s *AttendanceService) GetMyHistory(
	employeeID uint,
	startDate string,
	endDate string,
	page int,
	pageSize int,
) ([]models.AttendanceRecord, int64, error) {
	offset := (page - 1) * pageSize

	return s.AttendanceRepo.FindByEmployee(
		employeeID,
		startDate,
		endDate,
		pageSize,
		offset,
	)
}

func (s *AttendanceService) GetAllAttendance(
	employeeID *uint,
	startDate string,
	endDate string,
	page int,
	pageSize int,
) ([]models.AttendanceRecord, int64, error) {
	offset := (page - 1) * pageSize

	return s.AttendanceRepo.FindAll(
		employeeID,
		startDate,
		endDate,
		pageSize,
		offset,
	)
}

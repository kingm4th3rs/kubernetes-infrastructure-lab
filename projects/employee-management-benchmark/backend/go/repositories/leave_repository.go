package repositories

import (
	"errors"
	"time"

	"employee-management/go-backend/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

var (
	ErrLeaveNotFound = errors.New("Leave request not found.")
)

type LeaveRepository struct {
	DB *gorm.DB
}

func NewLeaveRepository(db *gorm.DB) *LeaveRepository {
	return &LeaveRepository{DB: db}
}

func (r *LeaveRepository) Create(employeeID uint, leaveType models.LeaveType, startDate, endDate time.Time, reason string) (*models.LeaveRequest, error) {
	var leaveRequest models.LeaveRequest

	err := r.DB.Transaction(func(tx *gorm.DB) error {
		var employee models.User

		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			First(&employee, employeeID).Error; err != nil {
			return err
		}

		var count int64
		if err := tx.Model(&models.LeaveRequest{}).
			Where("employee_id = ?", employeeID).
			Where("status IN ?", []models.LeaveStatus{
				models.LeavePending,
				models.LeaveApproved,
			}).
			Where("start_date <= ? AND end_date >= ?", endDate, startDate).
			Count(&count).Error; err != nil {
			return err
		}

		if count > 0 {
			return errors.New("This leave request overlaps with an existing pending or approved request.")
		}

		leaveRequest = models.LeaveRequest{
			EmployeeID: employeeID,
			LeaveType:  leaveType,
			StartDate:  startDate,
			EndDate:    endDate,
			Reason:     reason,
			Status:     models.LeavePending,
		}

		return tx.Create(&leaveRequest).Error
	})

	if err != nil {
		return nil, err
	}

	return &leaveRequest, nil
}

func (r *LeaveRepository) FindByEmployee(employeeID uint, limit, offset int) ([]models.LeaveRequest, int64, error) {
	var requests []models.LeaveRequest
	var count int64

	query := r.DB.Model(&models.LeaveRequest{}).
		Where("employee_id = ?", employeeID)

	if err := query.Count(&count).Error; err != nil {
		return nil, 0, err
	}

	err := query.
		Preload("ReviewedBy").
		Order("created_at DESC").
		Limit(limit).
		Offset(offset).
		Find(&requests).Error

	return requests, count, err
}

func (r *LeaveRepository) FindByIDForEmployee(id, employeeID uint) (*models.LeaveRequest, error) {
	var request models.LeaveRequest

	err := r.DB.
		Where("id = ? AND employee_id = ?", id, employeeID).
		First(&request).Error

	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, ErrLeaveNotFound
	}
	if err != nil {
		return nil, err
	}

	return &request, nil
}

func (r *LeaveRepository) Cancel(id, employeeID uint) (*models.LeaveRequest, error) {
	var request models.LeaveRequest

	err := r.DB.Transaction(func(tx *gorm.DB) error {
		err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Where("id = ? AND employee_id = ?", id, employeeID).
			First(&request).Error

		if errors.Is(err, gorm.ErrRecordNotFound) {
			return ErrLeaveNotFound
		}
		if err != nil {
			return err
		}

		if request.Status != models.LeavePending {
			return errors.New("Only pending leave requests can be cancelled.")
		}

		request.Status = models.LeaveCancelled
		return tx.Save(&request).Error
	})

	if err != nil {
		return nil, err
	}

	return &request, nil
}

func (r *LeaveRepository) FindAll(status *models.LeaveStatus, employeeID *uint, startDate, endDate *time.Time, limit, offset int) ([]models.LeaveRequest, int64, error) {
	var requests []models.LeaveRequest
	var count int64

	query := r.DB.Model(&models.LeaveRequest{})

	if status != nil {
		query = query.Where("status = ?", *status)
	}

	if employeeID != nil {
		query = query.Where("employee_id = ?", *employeeID)
	}

	if startDate != nil {
		query = query.Where("end_date >= ?", *startDate)
	}

	if endDate != nil {
		query = query.Where("start_date <= ?", *endDate)
	}

	if err := query.Count(&count).Error; err != nil {
		return nil, 0, err
	}

	err := query.
		Preload("Employee").
		Preload("ReviewedBy").
		Order("created_at DESC").
		Limit(limit).
		Offset(offset).
		Find(&requests).Error

	return requests, count, err
}

func (r *LeaveRepository) Review(id, adminID uint, newStatus models.LeaveStatus, adminComment string) (*models.LeaveRequest, error) {
	var request models.LeaveRequest

	err := r.DB.Transaction(func(tx *gorm.DB) error {
		var initial models.LeaveRequest

		if err := tx.Select("id", "employee_id").
			First(&initial, id).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return ErrLeaveNotFound
			}
			return err
		}

		var employee models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			First(&employee, initial.EmployeeID).Error; err != nil {
			return err
		}

		err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Preload("Employee").
			First(&request, id).Error

		if errors.Is(err, gorm.ErrRecordNotFound) {
			return ErrLeaveNotFound
		}
		if err != nil {
			return err
		}

		if request.Status != models.LeavePending {
			return errors.New("Only pending leave requests can be reviewed.")
		}

		if newStatus == models.LeaveApproved {
			var count int64
			if err := tx.Model(&models.LeaveRequest{}).
				Where("employee_id = ?", request.EmployeeID).
				Where("status = ?", models.LeaveApproved).
				Where("start_date <= ? AND end_date >= ?", request.EndDate, request.StartDate).
				Where("id <> ?", request.ID).
				Count(&count).Error; err != nil {
				return err
			}

			if count > 0 {
				return errors.New("This leave request overlaps with an existing approved request.")
			}
		}

		now := time.Now().UTC()
		request.Status = newStatus
		request.AdminComment = adminComment
		request.ReviewedByID = &adminID
		request.ReviewedAt = &now

		return tx.Save(&request).Error
	})

	if err != nil {
		return nil, err
	}

	return &request, nil
}

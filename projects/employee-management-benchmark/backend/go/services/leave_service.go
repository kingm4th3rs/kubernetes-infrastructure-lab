package services

import (
	"errors"
	"strings"
	"time"

	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"
)

var (
	ErrInvalidLeaveType = errors.New("Invalid leave type.")
	ErrInvalidLeaveDate = errors.New("End date cannot be earlier than start date.")
	ErrInvalidReason    = errors.New("Reason is required.")
)

type LeaveService struct {
	LeaveRepo *repositories.LeaveRepository
}

func NewLeaveService(repo *repositories.LeaveRepository) *LeaveService {
	return &LeaveService{
		LeaveRepo: repo,
	}
}

func (s *LeaveService) CreateRequest(
	employeeID uint,
	leaveType models.LeaveType,
	startDate time.Time,
	endDate time.Time,
	reason string,
) (*models.LeaveRequest, error) {
	switch leaveType {
	case models.LeaveAnnual,
		models.LeaveSick,
		models.LeaveUnpaid,
		models.LeaveOther:
	default:
		return nil, ErrInvalidLeaveType
	}

	if endDate.Before(startDate) {
		return nil, ErrInvalidLeaveDate
	}

	reason = strings.TrimSpace(reason)
	if reason == "" {
		return nil, ErrInvalidReason
	}

	return s.LeaveRepo.Create(
		employeeID,
		leaveType,
		startDate,
		endDate,
		reason,
	)
}

func (s *LeaveService) GetMyRequests(
	employeeID uint,
	page int,
	pageSize int,
) ([]models.LeaveRequest, int64, error) {
	offset := (page - 1) * pageSize

	return s.LeaveRepo.FindByEmployee(
		employeeID,
		pageSize,
		offset,
	)
}

func (s *LeaveService) CancelRequest(
	requestID uint,
	employeeID uint,
) (*models.LeaveRequest, error) {
	return s.LeaveRepo.Cancel(requestID, employeeID)
}

func (s *LeaveService) GetAllRequests(
	status *models.LeaveStatus,
	employeeID *uint,
	startDate *time.Time,
	endDate *time.Time,
	page int,
	pageSize int,
) ([]models.LeaveRequest, int64, error) {
	offset := (page - 1) * pageSize

	return s.LeaveRepo.FindAll(
		status,
		employeeID,
		startDate,
		endDate,
		pageSize,
		offset,
	)
}

func (s *LeaveService) ReviewRequest(
	requestID uint,
	adminID uint,
	newStatus models.LeaveStatus,
	adminComment string,
) (*models.LeaveRequest, error) {
	if newStatus != models.LeaveApproved &&
		newStatus != models.LeaveRejected {
		return nil, ErrInvalidLeaveType
	}

	if len(adminComment) > 1000 {
		return nil, errors.New("Ensure this field has no more than 1000 characters.")
	}

	return s.LeaveRepo.Review(
		requestID,
		adminID,
		newStatus,
		adminComment,
	)
}

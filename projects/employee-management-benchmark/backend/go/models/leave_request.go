package models

import "time"

type LeaveType string

const (
	LeaveAnnual LeaveType = "annual"
	LeaveSick   LeaveType = "sick"
	LeaveUnpaid LeaveType = "unpaid"
	LeaveOther  LeaveType = "other"
)

type LeaveStatus string

const (
	LeavePending   LeaveStatus = "pending"
	LeaveApproved  LeaveStatus = "approved"
	LeaveRejected  LeaveStatus = "rejected"
	LeaveCancelled LeaveStatus = "cancelled"
)

type LeaveRequest struct {
	ID           uint        `gorm:"column:id;primaryKey;autoIncrement" json:"id"`
	EmployeeID   uint        `gorm:"column:employee_id;not null" json:"employee_id"`
	LeaveType    LeaveType   `gorm:"column:leave_type;not null" json:"leave_type"`
	StartDate    time.Time   `gorm:"column:start_date;type:date;not null" json:"start_date"`
	EndDate      time.Time   `gorm:"column:end_date;type:date;not null" json:"end_date"`
	Reason       string      `gorm:"column:reason;type:text;not null" json:"reason"`
	Status       LeaveStatus `gorm:"column:status;not null" json:"status"`
	AdminComment string      `gorm:"column:admin_comment;type:text;not null" json:"admin_comment"`
	ReviewedByID *uint       `gorm:"column:reviewed_by_id" json:"reviewed_by_id"`
	ReviewedAt   *time.Time  `gorm:"column:reviewed_at" json:"reviewed_at"`
	CreatedAt    time.Time   `gorm:"column:created_at;not null" json:"created_at"`
	UpdatedAt    time.Time   `gorm:"column:updated_at;not null" json:"updated_at"`

	Employee  User  `gorm:"foreignKey:EmployeeID;references:ID" json:"-"`
	ReviewedBy *User `gorm:"foreignKey:ReviewedByID;references:ID" json:"-"`
}

func (LeaveRequest) TableName() string {
	return "leave_requests"
}
package models

import "time"

type AttendanceRecord struct {
	ID         uint       `gorm:"column:id;primaryKey;autoIncrement" json:"id"`
	EmployeeID uint       `gorm:"column:employee_id;not null" json:"employee_id"`
	ClockIn    time.Time  `gorm:"column:clock_in;not null" json:"clock_in"`
	ClockOut   *time.Time `gorm:"column:clock_out" json:"clock_out"`
	CreatedAt  time.Time  `gorm:"column:created_at;not null" json:"created_at"`

	Employee User `gorm:"foreignKey:EmployeeID;references:ID" json:"-"`
}

func (AttendanceRecord) TableName() string {
	return "attendance_records"
}
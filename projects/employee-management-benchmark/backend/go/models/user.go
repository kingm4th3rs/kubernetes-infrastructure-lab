package models

import "time"

type UserRole string

const (
	RoleEmployee UserRole = "employee"
	RoleAdmin    UserRole = "admin"
)

type User struct {
	ID          uint       `gorm:"column:id;primaryKey;autoIncrement" json:"id"`
	Password    string     `gorm:"column:password;not null" json:"-"`
	LastLogin   *time.Time `gorm:"column:last_login" json:"-"`
	IsSuperuser bool       `gorm:"column:is_superuser;not null" json:"-"`
	FirstName   string     `gorm:"column:first_name;not null" json:"-"`
	LastName    string     `gorm:"column:last_name;not null" json:"-"`
	IsStaff     bool       `gorm:"column:is_staff;not null" json:"-"`
	IsActive    bool       `gorm:"column:is_active;not null" json:"-"`
	DateJoined  time.Time  `gorm:"column:date_joined;not null" json:"date_joined"`
	Email       string     `gorm:"column:email;not null" json:"email"`
	Name        string     `gorm:"column:name;not null" json:"name"`
	Role        UserRole   `gorm:"column:role;not null" json:"role"`
}

func (User) TableName() string {
	return "accounts_user"
}
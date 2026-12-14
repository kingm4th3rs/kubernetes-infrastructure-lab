package repositories

import (
	"strings"

	"employee-management/go-backend/models"

	"gorm.io/gorm"
)

type UserRepository struct {
	DB *gorm.DB
}

func NewUserRepository(db *gorm.DB) *UserRepository {
	return &UserRepository{DB: db}
}

func (r *UserRepository) Create(user *models.User) error {
	return r.DB.Create(user).Error
}

func (r *UserRepository) FindByEmail(email string) (*models.User, error) {
	var user models.User

	err := r.DB.
		Where("LOWER(email) = ?", strings.ToLower(email)).
		First(&user).Error

	if err != nil {
		return nil, err
	}

	return &user, nil
}

func (r *UserRepository) EmailExists(email string) (bool, error) {
	var count int64

	err := r.DB.Model(&models.User{}).
		Where("LOWER(email) = ?", strings.ToLower(email)).
		Count(&count).Error

	return count > 0, err
}

func (r *UserRepository) FindByID(id uint) (*models.User, error) {
	var user models.User

	err := r.DB.First(&user, id).Error
	if err != nil {
		return nil, err
	}

	return &user, nil
}
func (r *UserRepository) ListEmployees(offset, limit int) ([]models.User, int64, error) {
	var employees []models.User
	var count int64

	query := r.DB.Model(&models.User{}).
		Where("role = ?", models.RoleEmployee)

	if err := query.Count(&count).Error; err != nil {
		return nil, 0, err
	}

	err := query.
		Select("id", "name", "email", "role", "date_joined").
		Order("id ASC").
		Limit(limit).
		Offset(offset).
		Find(&employees).Error

	return employees, count, err
}

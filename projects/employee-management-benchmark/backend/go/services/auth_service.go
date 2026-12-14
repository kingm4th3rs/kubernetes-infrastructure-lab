package services

import (
	"errors"
	"net/mail"
	"strconv"
	"strings"
	"time"

	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"
	"employee-management/go-backend/utils"
)

var (
	ErrInvalidName        = errors.New("Name is required.")
	ErrInvalidEmail       = errors.New("Enter a valid email address.")
	ErrInvalidPassword    = errors.New("Password must contain at least 8 characters.")
	ErrEmailExists        = errors.New("A user with this email already exists.")
	ErrInvalidCredentials = errors.New("No active account found with the given credentials.")
)

type AuthService struct {
	UserRepo *repositories.UserRepository
}

func NewAuthService(userRepo *repositories.UserRepository) *AuthService {
	return &AuthService{
		UserRepo: userRepo,
	}
}

func (s *AuthService) Register(name, email, password string) (*models.User, error) {
	name = strings.TrimSpace(name)
	email = strings.ToLower(strings.TrimSpace(email))

	if name == "" {
		return nil, ErrInvalidName
	}

	if _, err := mail.ParseAddress(email); err != nil {
		return nil, ErrInvalidEmail
	}

	if len(password) < 8 {
		return nil, ErrInvalidPassword
	}

	exists, err := s.UserRepo.EmailExists(email)
	if err != nil {
		return nil, err
	}

	if exists {
		return nil, ErrEmailExists
	}

	hashedPassword, err := utils.HashPassword(password)
	if err != nil {
		return nil, err
	}

	user := &models.User{
		Password:    hashedPassword,
		FirstName:   "",
		LastName:    "",
		IsSuperuser: false,
		IsStaff:     false,
		IsActive:    true,
		DateJoined:  time.Now().UTC(),
		Email:       email,
		Name:        name,
		Role:        models.RoleEmployee,
	}

	if err := s.UserRepo.Create(user); err != nil {
		return nil, err
	}

	return user, nil
}

func (s *AuthService) Login(email, password string) (*models.User, *utils.TokenPair, error) {
	email = strings.ToLower(strings.TrimSpace(email))

	user, err := s.UserRepo.FindByEmail(email)
	if err != nil {
		return nil, nil, ErrInvalidCredentials
	}

	if !user.IsActive || !utils.CheckPassword(password, user.Password) {
		return nil, nil, ErrInvalidCredentials
	}

	tokens, err := utils.GenerateTokenPair(user.ID)
	if err != nil {
		return nil, nil, err
	}

	return user, tokens, nil
}
func (s *AuthService) GetCurrentUser(userID uint) (*models.User, error) {
	user, err := s.UserRepo.FindByID(userID)
	if err != nil {
		return nil, err
	}

	if !user.IsActive {
		return nil, ErrInvalidCredentials
	}

	return user, nil
}

func (s *AuthService) Refresh(refreshToken string) (*utils.TokenPair, error) {
	claims, err := utils.ValidateRefreshToken(refreshToken)
	if err != nil {
		return nil, ErrInvalidCredentials
	}

	userID, err := strconv.ParseUint(claims.UserID, 10, 64)
	if err != nil || userID == 0 {
		return nil, ErrInvalidCredentials
	}

	user, err := s.UserRepo.FindByID(uint(userID))
	if err != nil || !user.IsActive {
		return nil, ErrInvalidCredentials
	}

	return utils.GenerateTokenPair(user.ID)
}

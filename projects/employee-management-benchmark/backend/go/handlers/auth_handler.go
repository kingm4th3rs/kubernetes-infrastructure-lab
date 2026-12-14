package handlers

import (
	"errors"
	"net/http"

	"employee-management/go-backend/services"

	"github.com/gin-gonic/gin"
)

type AuthHandler struct {
	AuthService *services.AuthService
}

func NewAuthHandler(authService *services.AuthService) *AuthHandler {
	return &AuthHandler{
		AuthService: authService,
	}
}

type RegisterRequest struct {
	Name     string `json:"name" binding:"required"`
	Email    string `json:"email" binding:"required"`
	Password string `json:"password" binding:"required"`
}

type LoginRequest struct {
	Email    string `json:"email" binding:"required"`
	Password string `json:"password" binding:"required"`
}

func (h *AuthHandler) Register(c *gin.Context) {
	var request RegisterRequest

	if err := c.ShouldBindJSON(&request); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Invalid registration data.",
			"errors": gin.H{
				"detail": []string{"Name, email, and password are required."},
			},
		})
		return
	}

	user, err := h.AuthService.Register(
		request.Name,
		request.Email,
		request.Password,
	)

	if err != nil {
		switch {
		case errors.Is(err, services.ErrInvalidName):
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "Name is required.",
				"errors": gin.H{
					"name": []string{"This field is required."},
				},
			})

		case errors.Is(err, services.ErrInvalidEmail):
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "Enter a valid email address.",
				"errors": gin.H{
					"email": []string{"Enter a valid email address."},
				},
			})

		case errors.Is(err, services.ErrInvalidPassword):
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "Password must contain at least 8 characters.",
				"errors": gin.H{
					"password": []string{"Ensure this field has at least 8 characters."},
				},
			})

		case errors.Is(err, services.ErrEmailExists):
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "A user with this email already exists.",
				"errors": gin.H{
					"email": []string{"A user with this email already exists."},
				},
			})

		default:
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"message": "Registration failed.",
				"errors": gin.H{
					"detail": []string{"An unexpected error occurred."},
				},
			})
		}

		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"success": true,
		"message": "Registration successful.",
		"data": gin.H{
			"id":          user.ID,
			"name":        user.Name,
			"email":       user.Email,
			"role":        user.Role,
			"date_joined": user.DateJoined,
		},
	})
}

func (h *AuthHandler) Login(c *gin.Context) {
	var request LoginRequest

	if err := c.ShouldBindJSON(&request); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Invalid login data.",
			"errors": gin.H{
				"detail": []string{"Email and password are required."},
			},
		})
		return
	}

	user, tokens, err := h.AuthService.Login(
		request.Email,
		request.Password,
	)

	if err != nil {
		if errors.Is(err, services.ErrInvalidCredentials) {
			c.JSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "No active account found with the given credentials.",
				"errors": gin.H{
					"detail": []string{"No active account found with the given credentials."},
				},
			})
			return
		}

		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"message": "Login failed.",
			"errors": gin.H{
				"detail": []string{"An unexpected error occurred."},
			},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Login successful.",
		"data": gin.H{
			"id":          user.ID,
			"name":        user.Name,
			"email":       user.Email,
			"role":        user.Role,
			"date_joined": user.DateJoined,
		},
		"access":  tokens.Access,
		"refresh": tokens.Refresh,
	})
}
func (h *AuthHandler) Me(c *gin.Context) {
	userIDValue, exists := c.Get("user_id")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Authentication credentials were not provided.",
			"errors": gin.H{
				"detail": []string{"Authentication credentials were not provided."},
			},
		})
		return
	}

	userID, ok := userIDValue.(uint)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Invalid authentication credentials.",
			"errors": gin.H{
				"detail": []string{"Invalid authentication credentials."},
			},
		})
		return
	}

	user, err := h.AuthService.GetCurrentUser(userID)
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "No active account found.",
			"errors": gin.H{
				"detail": []string{"No active account found."},
			},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "User retrieved successfully.",
		"data": gin.H{
			"id":          user.ID,
			"name":        user.Name,
			"email":       user.Email,
			"role":        user.Role,
			"date_joined": user.DateJoined,
		},
	})
}
func (h *AuthHandler) Refresh(c *gin.Context) {
	var request struct {
		Refresh string `json:"refresh" binding:"required"`
	}

	if err := c.ShouldBindJSON(&request); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Validation failed.",
			"errors": gin.H{
				"refresh": []string{"This field is required."},
			},
		})
		return
	}

	tokens, err := h.AuthService.Refresh(request.Refresh)
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Token is invalid",
			"errors": gin.H{
				"detail": []string{"Token is invalid"},
			},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"access":  tokens.Access,
		"refresh": tokens.Refresh,
	})
}

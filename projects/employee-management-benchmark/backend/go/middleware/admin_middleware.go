package middleware

import (
	"net/http"

	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

func AdminMiddleware(db *gorm.DB) gin.HandlerFunc {
	userRepo := repositories.NewUserRepository(db)

	return func(c *gin.Context) {
		userID, exists := c.Get("user_id")
		if !exists {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "Authentication credentials were not provided.",
				"errors": gin.H{
					"detail": []string{"Authentication credentials were not provided."},
				},
			})
			return
		}

		user, err := userRepo.FindByID(userID.(uint))
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "User not found.",
				"errors": gin.H{
					"detail": []string{"User not found."},
				},
			})
			return
		}

		if !user.IsActive || user.Role != models.RoleAdmin {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"success": false,
				"message": "You do not have permission to access this resource.",
				"errors": gin.H{
					"detail": []string{"You do not have permission to access this resource."},
				},
			})
			return
		}

		c.Next()
	}
}

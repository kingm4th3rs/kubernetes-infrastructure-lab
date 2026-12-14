package middleware

import (
	"net/http"
	"strconv"
	"strings"

	"employee-management/go-backend/utils"

	"github.com/gin-gonic/gin"
)

func AuthMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		authHeader := c.GetHeader("Authorization")
		parts := strings.SplitN(authHeader, " ", 2)

		if len(parts) != 2 || !strings.EqualFold(parts[0], "Bearer") {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "Authentication credentials were not provided.",
				"errors": gin.H{
					"detail": []string{
						"Authentication credentials were not provided.",
					},
				},
			})
			return
		}

		claims, err := utils.ValidateAccessToken(parts[1])
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "Given token not valid for any token type.",
				"errors": gin.H{
					"detail": []string{"Token is invalid or expired."},
				},
			})
			return
		}

		userID, err := strconv.ParseUint(claims.UserID, 10, 64)
		if err != nil || userID == 0 {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"success": false,
				"message": "Given token not valid for any token type.",
				"errors": gin.H{
					"detail": []string{"Token is invalid or expired."},
				},
			})
			return
		}

		c.Set("user_id", uint(userID))
		c.Next()
	}
}

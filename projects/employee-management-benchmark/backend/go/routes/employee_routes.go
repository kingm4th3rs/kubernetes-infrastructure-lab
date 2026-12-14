package routes

import (
	"employee-management/go-backend/handlers"
	"employee-management/go-backend/middleware"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

func RegisterEmployeeRoutes(
	router *gin.Engine,
	handler *handlers.EmployeeHandler,
	db *gorm.DB,
) {
	adminEmployees := router.Group("/api/admin/employees")
	adminEmployees.Use(
		middleware.AuthMiddleware(),
		middleware.AdminMiddleware(db),
	)
	{
		adminEmployees.GET("", handler.ListEmployees)
	}
}

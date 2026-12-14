package routes

import (
	"employee-management/go-backend/handlers"
	"employee-management/go-backend/middleware"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

func RegisterDashboardRoutes(
	router *gin.Engine,
	handler *handlers.DashboardHandler,
	db *gorm.DB,
) {
	adminDashboard := router.Group("/api/admin/dashboard")
	adminDashboard.Use(
		middleware.AuthMiddleware(),
		middleware.AdminMiddleware(db),
	)
	{
		adminDashboard.GET("", handler.GetDashboard)
	}
}

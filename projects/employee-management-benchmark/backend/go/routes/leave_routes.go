package routes

import (
	"employee-management/go-backend/handlers"
	"employee-management/go-backend/middleware"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

func RegisterLeaveRoutes(
	router *gin.Engine,
	handler *handlers.LeaveHandler,
	db *gorm.DB,
) {
	leave := router.Group("/api/leave")
	leave.Use(middleware.AuthMiddleware())
	{
		leave.POST("/request", handler.RequestLeave)
		leave.GET("/my-requests", handler.MyRequests)
		leave.POST("/cancel/:id", handler.CancelRequest)
	}

	adminLeave := router.Group("/api/admin/leave-requests")
	adminLeave.Use(middleware.AuthMiddleware(), middleware.AdminMiddleware(db))
	{
		adminLeave.GET("", handler.AdminLeaveRequests)
		adminLeave.POST("/:id/review", handler.ReviewRequest)
	}
}

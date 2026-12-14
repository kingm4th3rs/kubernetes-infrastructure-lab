package routes

import (
	"employee-management/go-backend/handlers"
	"employee-management/go-backend/middleware"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

func RegisterAttendanceRoutes(
	router *gin.Engine,
	handler *handlers.AttendanceHandler,
	db *gorm.DB,
) {
	attendance := router.Group("/api/attendance")
	attendance.Use(middleware.AuthMiddleware())
	{
		attendance.POST("/clock-in", handler.ClockIn)
		attendance.POST("/clock-out", handler.ClockOut)
		attendance.GET("/my-history", handler.MyHistory)
	}

	adminAttendance := router.Group("/api/admin/attendance")
	adminAttendance.Use(middleware.AuthMiddleware(), middleware.AdminMiddleware(db))
	{
		adminAttendance.GET("", handler.AdminAttendance)
	}
}

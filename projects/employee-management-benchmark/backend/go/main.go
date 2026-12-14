package main

import (
	"log"
	"net/http"

	"employee-management/go-backend/database"
	"employee-management/go-backend/handlers"
	"employee-management/go-backend/repositories"
	"employee-management/go-backend/routes"
	"employee-management/go-backend/services"

	"github.com/gin-gonic/gin"
)

func main() {
	log.Println("Connecting to PostgreSQL...")

	db, err := database.Connect()
	if err != nil {
		log.Fatalf("Database connection failed: %v", err)
	}

	sqlDB, err := db.DB()
	if err != nil {
		log.Fatalf("Failed to access database connection: %v", err)
	}
	defer sqlDB.Close()

	log.Println("PostgreSQL connection established successfully.")

	// Authentication
	userRepo := repositories.NewUserRepository(db)
	authService := services.NewAuthService(userRepo)
	authHandler := handlers.NewAuthHandler(authService)

	// Attendance
	attendanceRepo := repositories.NewAttendanceRepository(db)
	attendanceService := services.NewAttendanceService(attendanceRepo)
	attendanceHandler := handlers.NewAttendanceHandler(attendanceService)

	// Leave Management
	leaveRepo := repositories.NewLeaveRepository(db)
	leaveService := services.NewLeaveService(leaveRepo)
	leaveHandler := handlers.NewLeaveHandler(leaveService)

	// Dashboard
	dashboardRepo := repositories.NewDashboardRepository(db)
	dashboardService := services.NewDashboardService(dashboardRepo)
	dashboardHandler := handlers.NewDashboardHandler(dashboardService)

	// Employee Management
	employeeHandler := handlers.NewEmployeeHandler(userRepo)

	// Router
	router := gin.New()

	// Allow the shared React frontend to access the Go API.
	router.Use(gin.HandlerFunc(func(c *gin.Context) {
		origin := c.GetHeader("Origin")

		if origin == "http://localhost:5173" || origin == "http://localhost:8082" || origin == "http://localhost:8083" {
			c.Header("Access-Control-Allow-Origin", origin)
			c.Header("Vary", "Origin")
			c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			c.Header("Access-Control-Allow-Headers", "Origin, Content-Type, Accept, Authorization")
		}

		if c.Request.Method == http.MethodOptions {
			c.AbortWithStatus(http.StatusNoContent)
			return
		}

		c.Next()
	}))

	router.Use(gin.Logger(), gin.Recovery())

	router.GET("/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{
			"success": true,
			"message": "Service is healthy.",
			"data": gin.H{
				"status":   "ok",
				"database": "connected",
			},
		})
	})

	// Register API routes
	routes.RegisterAuthRoutes(router, authHandler)
	routes.RegisterAttendanceRoutes(router, attendanceHandler, db)
	routes.RegisterLeaveRoutes(router, leaveHandler, db)
	routes.RegisterDashboardRoutes(router, dashboardHandler, db)
	routes.RegisterEmployeeRoutes(router, employeeHandler, db)

	log.Println("Authentication routes registered.")
	log.Println("Attendance routes registered.")
	log.Println("Leave routes registered.")
	log.Println("Dashboard routes registered.")
	log.Println("Employee routes registered.")

	if err := router.Run(":8080"); err != nil {
		log.Fatalf("Server failed: %v", err)
	}
}

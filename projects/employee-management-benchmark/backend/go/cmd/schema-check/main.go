package main

import (
	"fmt"
	"log"

	"employee-management/go-backend/database"
	"employee-management/go-backend/models"
)

func main() {
	fmt.Println("========== CONNECT TO EMPLOYEE GO DATABASE ==========")

	db, err := database.Connect()
	if err != nil {
		log.Fatalf("Database connection failed: %v", err)
	}

	sqlDB, err := db.DB()
	if err != nil {
		log.Fatalf("Failed to access database connection: %v", err)
	}
	defer sqlDB.Close()

	fmt.Println("PostgreSQL connection successful.")

	fmt.Println("\n========== CHECK GO EMPLOYEE ACCOUNT ==========")

	var account struct {
		ID       uint
		Email    string
		IsActive bool
		Role     string
	}

	result := db.Model(&models.User{}).
		Select("id", "email", "is_active", "role").
		Where("email = ?", "go.employee@example.com").
		Scan(&account)

	if result.Error != nil {
		log.Fatalf("Account query failed: %v", result.Error)
	}

	if result.RowsAffected == 0 {
		fmt.Println("Account not found.")
	} else {
		fmt.Printf("ID: %d\\nEmail: %s\\nActive: %t\\nRole: %s\\n",
			account.ID, account.Email, account.IsActive, account.Role)
	}

	fmt.Println("\n========== VERIFY EXISTING DATABASE TABLES ==========")

	var userCount int64
	var attendanceCount int64
	var leaveCount int64

	checks := []struct {
		name  string
		model interface{}
		count *int64
	}{
		{"Users", &models.User{}, &userCount},
		{"Attendance records", &models.AttendanceRecord{}, &attendanceCount},
		{"Leave requests", &models.LeaveRequest{}, &leaveCount},
	}

	for _, check := range checks {
		if err := db.Model(check.model).Count(check.count).Error; err != nil {
			log.Fatalf("Failed to query %s: %v", check.name, err)
		}

		fmt.Printf("%s: %d\n", check.name, *check.count)
	}

	fmt.Println("\nAll three existing tables are accessible.")
}
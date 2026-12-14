package main

import (
	"fmt"
	"os"

	"employee-management/go-backend/database"
	"employee-management/go-backend/models"
	"employee-management/go-backend/utils"
)

func main() {
	fmt.Println("========== RESET GO EMPLOYEE PASSWORD ==========")

	password := os.Getenv("NEW_EMPLOYEE_PASSWORD")
	confirmation := os.Getenv("CONFIRM_EMPLOYEE_PASSWORD")

	if len(password) < 8 {
		fmt.Println("Password must contain at least 8 characters.")
		os.Exit(1)
	}

	if password != confirmation {
		fmt.Println("Passwords do not match.")
		os.Exit(1)
	}

	hash, err := utils.HashPassword(password)
	if err != nil {
		fmt.Printf("Password hashing failed: %v\n", err)
		os.Exit(1)
	}

	db, err := database.Connect()
	if err != nil {
		fmt.Printf("Database connection failed: %v\n", err)
		os.Exit(1)
	}

	result := db.Model(&models.User{}).
		Where("email = ?", "go.employee@example.com").
		Update("password", hash)

	if result.Error != nil {
		fmt.Printf("Password update failed: %v\n", result.Error)
		os.Exit(1)
	}

	if result.RowsAffected != 1 {
		fmt.Printf("Expected one account, updated %d.\n", result.RowsAffected)
		os.Exit(1)
	}

	fmt.Println("Go employee password updated successfully.")
}

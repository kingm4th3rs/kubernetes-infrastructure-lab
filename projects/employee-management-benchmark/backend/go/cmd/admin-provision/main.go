package main

import (
	"fmt"
	"os"
	"time"

	"employee-management/go-backend/database"
	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"
	"employee-management/go-backend/utils"
)

func main() {
	password := os.Getenv("ADMIN_PASSWORD")
	if len(password) < 8 {
		fmt.Println("ADMIN_PASSWORD must contain at least 8 characters.")
		os.Exit(1)
	}

	db, err := database.Connect()
	if err != nil {
		fmt.Printf("Database connection failed: %v\n", err)
		os.Exit(1)
	}

	repo := repositories.NewUserRepository(db)

	const email = "go.admin.test@example.com"

	exists, err := repo.EmailExists(email)
	if err != nil {
		fmt.Printf("Could not check existing users: %v\n", err)
		os.Exit(1)
	}
	if exists {
		fmt.Println("Admin test account already exists; no changes made.")
		return
	}

	hash, err := utils.HashPassword(password)
	if err != nil {
		fmt.Printf("Password hashing failed: %v\n", err)
		os.Exit(1)
	}

	user := &models.User{
		Password:    hash,
		IsSuperuser: false,
		IsStaff:     true,
		IsActive:    true,
		DateJoined:  time.Now().UTC(),
		Email:       email,
		Name:        "Go Admin Test",
		Role:        models.RoleAdmin,
	}

	if err := repo.Create(user); err != nil {
		fmt.Printf("Admin provisioning failed: %v\n", err)
		os.Exit(1)
	}

	fmt.Printf("Admin test account created successfully. User ID: %d\n", user.ID)
}

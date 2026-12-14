package main

import (
	"fmt"
	"log"

	"employee-management/go-backend/utils"
)

func main() {
	password := "CrossBackendTest123!"

	hash, err := utils.HashPassword(password)
	if err != nil {
		log.Fatalf("Password hashing failed: %v", err)
	}

	fmt.Println("Test password:", password)
	fmt.Println("Generated hash:", hash)
}
package utils

import (
	"strings"
	"testing"
)

func TestHashPassword(t *testing.T) {
	password := "TestPassword123!"

	hash, err := HashPassword(password)
	if err != nil {
		t.Fatalf("HashPassword failed: %v", err)
	}

	if !strings.HasPrefix(hash, "bcrypt_sha256$$2a$12$") {
		t.Fatalf("Unexpected Django password hash format: %s", hash)
	}

	if !CheckPassword(password, hash) {
		t.Fatal("Correct password was rejected")
	}

	if CheckPassword("WrongPassword123!", hash) {
		t.Fatal("Incorrect password was accepted")
	}
}
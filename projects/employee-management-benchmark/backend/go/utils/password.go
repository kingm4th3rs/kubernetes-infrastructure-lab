package utils

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"strings"

	"golang.org/x/crypto/bcrypt"
)

const (
	djangoBCryptSHA256Prefix = "bcrypt_sha256$"
	djangoBCryptCost         = 12
)

func HashPassword(password string) (string, error) {
	sha256Hash := sha256.Sum256([]byte(password))
	processedPassword := hex.EncodeToString(sha256Hash[:])

	bcryptHash, err := bcrypt.GenerateFromPassword(
		[]byte(processedPassword),
		djangoBCryptCost,
	)
	if err != nil {
		return "", fmt.Errorf("failed to hash password: %w", err)
	}

	return djangoBCryptSHA256Prefix + string(bcryptHash), nil
}

func CheckPassword(password, encodedHash string) bool {
	if !strings.HasPrefix(encodedHash, djangoBCryptSHA256Prefix) {
		return false
	}

	bcryptHash := strings.TrimPrefix(encodedHash, djangoBCryptSHA256Prefix)

	sha256Hash := sha256.Sum256([]byte(password))
	processedPassword := hex.EncodeToString(sha256Hash[:])

	return bcrypt.CompareHashAndPassword(
		[]byte(bcryptHash),
		[]byte(processedPassword),
	) == nil
}
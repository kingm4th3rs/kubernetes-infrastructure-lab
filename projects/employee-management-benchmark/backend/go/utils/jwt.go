package utils

import (
	"fmt"
	"os"
	"strconv"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

type TokenPair struct {
	Access  string `json:"access"`
	Refresh string `json:"refresh"`
}

type TokenClaims struct {
	UserID    string `json:"user_id"`
	TokenType string `json:"token_type"`
	jwt.RegisteredClaims
}

func GenerateTokenPair(userID uint) (*TokenPair, error) {
	signingKey := os.Getenv("JWT_SIGNING_KEY")
	if signingKey == "" {
		return nil, fmt.Errorf("JWT_SIGNING_KEY must be configured")
	}

	now := time.Now().UTC()

	access, err := generateToken(userID, signingKey, now, 15*time.Minute, "access")
	if err != nil {
		return nil, err
	}

	refresh, err := generateToken(userID, signingKey, now, 7*24*time.Hour, "refresh")
	if err != nil {
		return nil, err
	}

	return &TokenPair{Access: access, Refresh: refresh}, nil
}

func generateToken(userID uint, signingKey string, now time.Time, lifetime time.Duration, tokenType string) (string, error) {
	claims := TokenClaims{
		UserID:    strconv.FormatUint(uint64(userID), 10),
		TokenType: tokenType,
		RegisteredClaims: jwt.RegisteredClaims{
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(lifetime)),
			ID:        fmt.Sprintf("%d-%d", userID, now.UnixNano()),
		},
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return token.SignedString([]byte(signingKey))
}

func ValidateToken(tokenString, expectedType string) (*TokenClaims, error) {
	signingKey := os.Getenv("JWT_SIGNING_KEY")
	if signingKey == "" {
		return nil, fmt.Errorf("JWT_SIGNING_KEY must be configured")
	}

	claims := &TokenClaims{}
	token, err := jwt.ParseWithClaims(tokenString, claims,
		func(token *jwt.Token) (interface{}, error) {
			if token.Method != jwt.SigningMethodHS256 {
				return nil, fmt.Errorf("unexpected signing algorithm")
			}
			return []byte(signingKey), nil
		},
		jwt.WithValidMethods([]string{"HS256"}),
		jwt.WithExpirationRequired(),
	)
	if err != nil {
		return nil, fmt.Errorf("invalid JWT: %w", err)
	}

	if !token.Valid || claims.TokenType != expectedType || claims.UserID == "" {
		return nil, fmt.Errorf("invalid token")
	}

	return claims, nil
}

func ValidateAccessToken(tokenString string) (*TokenClaims, error) {
	return ValidateToken(tokenString, "access")
}

func ValidateRefreshToken(tokenString string) (*TokenClaims, error) {
	return ValidateToken(tokenString, "refresh")
}

func GenerateAccessToken(userID uint) (string, error) {
	signingKey := os.Getenv("JWT_SIGNING_KEY")
	if signingKey == "" {
		return "", fmt.Errorf("JWT_SIGNING_KEY must be configured")
	}

	return generateToken(userID, signingKey, time.Now().UTC(), 15*time.Minute, "access")
}

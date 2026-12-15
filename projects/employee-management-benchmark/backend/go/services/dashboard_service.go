package services

import (
	"context"
	"encoding/json"
	"log"
	"time"

	"employee-management/go-backend/repositories"

	"github.com/redis/go-redis/v9"
)

type DashboardService struct {
	DashboardRepo *repositories.DashboardRepository
	RedisClient   *redis.Client
	CacheEnabled  bool
}

func NewDashboardService(
	repo *repositories.DashboardRepository,
	redisClient *redis.Client,
	cacheEnabled bool,
) *DashboardService {
	return &DashboardService{
		DashboardRepo: repo,
		RedisClient:   redisClient,
		CacheEnabled:  cacheEnabled,
	}
}

func (s *DashboardService) GetMetrics() (repositories.DashboardMetrics, error) {
	today := time.Now().UTC()
	cacheKey := "admin:dashboard:metrics:go:" + today.Format("2006-01-02")

	// Try Redis first.
	if s.CacheEnabled && s.RedisClient != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		cachedData, err := s.RedisClient.Get(ctx, cacheKey).Bytes()
		cancel()

		if err == nil {
			var metrics repositories.DashboardMetrics

			if err := json.Unmarshal(cachedData, &metrics); err == nil {
				return metrics, nil
			}

			log.Println("Dashboard cache data is invalid; using PostgreSQL.")
		} else if err != redis.Nil {
			log.Printf("Dashboard cache read failed; using PostgreSQL: %v", err)
		}
	}

	// Redis miss or failure: PostgreSQL remains the source of truth.
	metrics, err := s.DashboardRepo.GetMetrics(today)
	if err != nil {
		return metrics, err
	}

	// Store the database result in Redis for 30 seconds.
	if s.CacheEnabled && s.RedisClient != nil {
		cachedData, err := json.Marshal(metrics)
		if err != nil {
			log.Printf("Dashboard cache serialization failed: %v", err)
			return metrics, nil
		}

		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		err = s.RedisClient.Set(ctx, cacheKey, cachedData, 30*time.Second).Err()
		cancel()

		if err != nil {
			log.Printf("Dashboard cache write failed: %v", err)
		}
	}

	return metrics, nil
}

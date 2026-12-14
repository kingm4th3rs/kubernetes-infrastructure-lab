package services

import (
	"time"

	"employee-management/go-backend/repositories"
)

type DashboardService struct {
	DashboardRepo *repositories.DashboardRepository
}

func NewDashboardService(repo *repositories.DashboardRepository) *DashboardService {
	return &DashboardService{
		DashboardRepo: repo,
	}
}

func (s *DashboardService) GetMetrics() (repositories.DashboardMetrics, error) {
	today := time.Now().UTC()

	return s.DashboardRepo.GetMetrics(today)
}

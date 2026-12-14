package handlers

import (
	"net/http"

	"employee-management/go-backend/services"

	"github.com/gin-gonic/gin"
)

type DashboardHandler struct {
	DashboardService *services.DashboardService
}

func NewDashboardHandler(service *services.DashboardService) *DashboardHandler {
	return &DashboardHandler{
		DashboardService: service,
	}
}

func (h *DashboardHandler) GetDashboard(c *gin.Context) {
	metrics, err := h.DashboardService.GetMetrics()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"message": "An unexpected error occurred.",
			"errors": gin.H{
				"detail": []string{"An unexpected error occurred."},
			},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Dashboard data retrieved successfully.",
		"data": gin.H{
			"present_employees":        metrics.PresentEmployees,
			"pending_leave_requests":   metrics.PendingLeaveRequests,
			"total_clock_ins_today":    metrics.TotalClockInsToday,
			"employees_on_leave_today": metrics.EmployeesOnLeaveToday,
		},
	})
}

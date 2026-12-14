package handlers

import (
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"employee-management/go-backend/services"

	"github.com/gin-gonic/gin"
)

type AttendanceHandler struct {
	AttendanceService *services.AttendanceService
}

func NewAttendanceHandler(service *services.AttendanceService) *AttendanceHandler {
	return &AttendanceHandler{AttendanceService: service}
}

func (h *AttendanceHandler) ClockIn(c *gin.Context) {
	userID, exists := c.Get("user_id")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Authentication credentials were not provided.",
			"errors":  gin.H{"detail": "Authentication credentials were not provided."},
		})
		return
	}

	record, err := h.AttendanceService.ClockIn(userID.(uint))
	if errors.Is(err, services.ErrAlreadyClockedIn) {
		c.JSON(http.StatusConflict, gin.H{
			"success": false,
			"message": "You are already clocked in.",
			"errors":  gin.H{"attendance": []string{"An active attendance record already exists."}},
		})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"message": "An unexpected error occurred.",
			"errors":  gin.H{"detail": "An unexpected error occurred."},
		})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"success": true,
		"message": "Clock-in successful.",
		"data": gin.H{
			"id":         record.ID,
			"clock_in":   record.ClockIn.UTC(),
			"clock_out":  nil,
			"created_at": record.CreatedAt.UTC(),
		},
	})
}

func (h *AttendanceHandler) ClockOut(c *gin.Context) {
	userID, exists := c.Get("user_id")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Authentication credentials were not provided.",
			"errors":  gin.H{"detail": "Authentication credentials were not provided."},
		})
		return
	}

	record, err := h.AttendanceService.ClockOut(userID.(uint))
	if errors.Is(err, services.ErrNotClockedIn) {
		c.JSON(http.StatusConflict, gin.H{
			"success": false,
			"message": "You are not currently clocked in.",
			"errors":  gin.H{"attendance": []string{"No active attendance record exists."}},
		})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"message": "An unexpected error occurred.",
			"errors":  gin.H{"detail": "An unexpected error occurred."},
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Clock-out successful.",
		"data": gin.H{
			"id":         record.ID,
			"clock_in":   record.ClockIn.UTC(),
			"clock_out":  record.ClockOut.UTC(),
			"created_at": record.CreatedAt.UTC(),
		},
	})
}

func (h *AttendanceHandler) MyHistory(c *gin.Context) {
	userID, exists := c.Get("user_id")
	if !exists {
		c.JSON(http.StatusUnauthorized, gin.H{
			"success": false,
			"message": "Authentication credentials were not provided.",
			"errors":  gin.H{"detail": "Authentication credentials were not provided."},
		})
		return
	}

	startDate := c.Query("start_date")
	endDate := c.Query("end_date")

	for field, value := range map[string]string{
		"start_date": startDate,
		"end_date":   endDate,
	} {
		if value == "" {
			continue
		}
		if _, err := time.Parse("2006-01-02", value); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "Validation failed.",
				"errors":  gin.H{field: []string{"Date has wrong format. Use one of these formats instead: YYYY-MM-DD."}},
			})
			return
		}
	}

	page := 1
	if rawPage := c.DefaultQuery("page", "1"); rawPage != "" {
		parsedPage, err := strconv.Atoi(rawPage)
		if err != nil || parsedPage < 1 {
			c.JSON(http.StatusNotFound, gin.H{
				"success": false,
				"message": "Invalid page.",
				"errors":  gin.H{"detail": "Invalid page."},
			})
			return
		}
		page = parsedPage
	}

	const pageSize = 20

	records, count, err := h.AttendanceService.GetMyHistory(
		userID.(uint),
		startDate,
		endDate,
		page,
		pageSize,
	)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"message": "An unexpected error occurred.",
			"errors":  gin.H{"detail": "An unexpected error occurred."},
		})
		return
	}

	if page > 1 && int64((page-1)*pageSize) >= count {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors":  gin.H{"detail": "Invalid page."},
		})
		return
	}

	results := make([]gin.H, 0, len(records))
	for _, record := range records {
		var clockOut interface{}
		if record.ClockOut != nil {
			clockOut = record.ClockOut.UTC()
		}

		results = append(results, gin.H{
			"id":         record.ID,
			"clock_in":   record.ClockIn.UTC(),
			"clock_out":  clockOut,
			"created_at": record.CreatedAt.UTC(),
		})
	}

	var next interface{}
	var previous interface{}

	totalPages := (int(count) + pageSize - 1) / pageSize

	if page < totalPages {
		next = buildPageURL(c, page+1)
	}
	if page > 1 && page <= totalPages {
		previous = buildPageURL(c, page-1)
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Attendance history retrieved successfully.",
		"data": gin.H{
			"count":    count,
			"next":     next,
			"previous": previous,
			"results":  results,
		},
	})
}

func buildPageURL(c *gin.Context, page int) string {
	query := c.Request.URL.Query()
	query.Set("page", strconv.Itoa(page))

	return fmt.Sprintf(
		"%s://%s%s?%s",
		requestScheme(c),
		c.Request.Host,
		c.Request.URL.Path,
		query.Encode(),
	)
}

func requestScheme(c *gin.Context) string {
	if forwarded := c.GetHeader("X-Forwarded-Proto"); forwarded != "" {
		return forwarded
	}
	if c.Request.TLS != nil {
		return "https"
	}
	return "http"
}

// Keep url imported for URL query compatibility.
var _ = url.Values{}

func (h *AttendanceHandler) AdminAttendance(c *gin.Context) {
	employeeIDParam := c.Query("employee_id")
	startDate := c.Query("start_date")
	endDate := c.Query("end_date")

	var employeeID *uint

	if employeeIDParam != "" {
		parsedID, err := strconv.ParseInt(employeeIDParam, 10, 64)
		if err != nil {
			c.JSON(http.StatusBadRequest, validationError(
				"employee_id",
				"A valid integer is required.",
			))
			return
		}

		if parsedID < 1 {
			c.JSON(http.StatusBadRequest, validationError(
				"employee_id",
				"Ensure this value is greater than or equal to 1.",
			))
			return
		}

		id := uint(parsedID)
		employeeID = &id
	}

	for field, value := range map[string]string{
		"start_date": startDate,
		"end_date":   endDate,
	} {
		if value == "" {
			continue
		}

		if _, err := time.Parse("2006-01-02", value); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"message": "Validation failed.",
				"errors": gin.H{
					field: []string{"Date has wrong format. Use one of these formats instead: YYYY-MM-DD."},
				},
			})
			return
		}
	}

	if startDate != "" && endDate != "" && startDate > endDate {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Validation failed.",
			"errors": gin.H{
				"start_date": []string{"Start date cannot be later than end date."},
			},
		})
		return
	}

	page, valid := parsePage(c)
	if !valid {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors": gin.H{
				"detail": []string{"Invalid page."},
			},
		})
		return
	}

	const pageSize = 20

	records, count, err := h.AttendanceService.GetAllAttendance(
		employeeID,
		startDate,
		endDate,
		page,
		pageSize,
	)
	if err != nil {
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	offset := (page - 1) * pageSize
	if page > 1 && int64(offset) >= count {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors": gin.H{
				"detail": []string{"Invalid page."},
			},
		})
		return
	}

	results := make([]gin.H, 0, len(records))

	for _, record := range records {
		var clockOut interface{}

		if record.ClockOut != nil {
			clockOut = record.ClockOut.UTC()
		}

		results = append(results, gin.H{
			"id": record.ID,
			"employee": gin.H{
				"id":    record.Employee.ID,
				"name":  record.Employee.Name,
				"email": record.Employee.Email,
			},
			"clock_in":   record.ClockIn.UTC(),
			"clock_out":  clockOut,
			"created_at": record.CreatedAt.UTC(),
		})
	}

	var next interface{}
	var previous interface{}

	totalPages := (int(count) + pageSize - 1) / pageSize

	if page < totalPages {
		next = buildPageURL(c, page+1)
	}

	if page > 1 && page <= totalPages {
		previous = buildPageURL(c, page-1)
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Attendance records retrieved successfully.",
		"data": gin.H{
			"count":    count,
			"next":     next,
			"previous": previous,
			"results":  results,
		},
	})
}

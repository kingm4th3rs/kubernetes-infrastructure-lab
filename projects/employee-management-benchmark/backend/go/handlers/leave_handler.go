package handlers

import (
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"time"

	"employee-management/go-backend/models"
	"employee-management/go-backend/repositories"
	"employee-management/go-backend/services"

	"github.com/gin-gonic/gin"
)

type LeaveHandler struct {
	LeaveService *services.LeaveService
}

func NewLeaveHandler(service *services.LeaveService) *LeaveHandler {
	return &LeaveHandler{LeaveService: service}
}

func (h *LeaveHandler) RequestLeave(c *gin.Context) {
	userID := c.GetUint("user_id")

	var input struct {
		LeaveType string `json:"leave_type"`
		StartDate string `json:"start_date"`
		EndDate   string `json:"end_date"`
		Reason    string `json:"reason"`
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Invalid request data.",
			"errors":  gin.H{"detail": []string{"Invalid request data."}},
		})
		return
	}

	startDate, err := time.Parse("2006-01-02", input.StartDate)
	if err != nil {
		c.JSON(http.StatusBadRequest, validationError(
			"start_date",
			"Date has wrong format. Use one of these formats instead: YYYY-MM-DD.",
		))
		return
	}

	endDate, err := time.Parse("2006-01-02", input.EndDate)
	if err != nil {
		c.JSON(http.StatusBadRequest, validationError(
			"end_date",
			"Date has wrong format. Use one of these formats instead: YYYY-MM-DD.",
		))
		return
	}

	request, err := h.LeaveService.CreateRequest(
		userID,
		models.LeaveType(input.LeaveType),
		startDate,
		endDate,
		input.Reason,
	)

	switch {
	case errors.Is(err, services.ErrInvalidLeaveType):
		c.JSON(http.StatusBadRequest, validationError(
			"leave_type",
			fmt.Sprintf("%q is not a valid choice.", input.LeaveType),
		))
		return

	case errors.Is(err, services.ErrInvalidLeaveDate):
		c.JSON(http.StatusBadRequest, validationError(
			"end_date",
			"End date cannot be earlier than start date.",
		))
		return

	case errors.Is(err, services.ErrInvalidReason):
		c.JSON(http.StatusBadRequest, validationError(
			"reason",
			"This field may not be blank.",
		))
		return

	case err != nil && err.Error() == "This leave request overlaps with an existing pending or approved request.":
		c.JSON(http.StatusBadRequest, validationError(
			"start_date",
			err.Error(),
		))
		return

	case err != nil:
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"success": true,
		"message": "Leave request submitted successfully.",
		"data":    serializeLeaveRequest(request),
	})
}

func (h *LeaveHandler) MyRequests(c *gin.Context) {
	userID := c.GetUint("user_id")

	page, valid := parsePage(c)
	if !valid {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors":  gin.H{"detail": []string{"Invalid page."}},
		})
		return
	}

	const pageSize = 20

	requests, count, err := h.LeaveService.GetMyRequests(
		userID,
		page,
		pageSize,
	)
	if err != nil {
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	results := make([]gin.H, 0, len(requests))

	for i := range requests {
		results = append(results, serializeLeaveRequest(&requests[i]))
	}

	var next interface{}
	var previous interface{}

	if int64(page*pageSize) < count {
		next = buildPageURL(c, page+1)
	}

	if page > 1 {
		previous = buildPageURL(c, page-1)
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Leave requests retrieved successfully.",
		"data": gin.H{
			"count":    count,
			"next":     next,
			"previous": previous,
			"results":  results,
		},
	})
}

func (h *LeaveHandler) CancelRequest(c *gin.Context) {
	userID := c.GetUint("user_id")

	requestID, err := strconv.ParseUint(c.Param("id"), 10, 64)
	if err != nil || requestID == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Not found.",
			"errors":  gin.H{"detail": []string{"Not found."}},
		})
		return
	}

	request, err := h.LeaveService.CancelRequest(uint(requestID), userID)

	switch {
	case errors.Is(err, repositories.ErrLeaveNotFound):
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Not found.",
			"errors":  gin.H{"detail": []string{"Not found."}},
		})
		return

	case err != nil && err.Error() == "Only pending leave requests can be cancelled.":
		c.JSON(http.StatusConflict, gin.H{
			"success": false,
			"message": "Only pending leave requests can be cancelled.",
			"errors": gin.H{
				"status": []string{"This leave request cannot be cancelled."},
			},
		})
		return

	case err != nil:
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Leave request cancelled successfully.",
		"data":    serializeLeaveRequest(request),
	})
}

func serializeLeaveRequest(request *models.LeaveRequest) gin.H {
	var reviewedBy interface{}
	if request.ReviewedByID != nil {
		reviewedBy = *request.ReviewedByID
	}

	var reviewedAt interface{}
	if request.ReviewedAt != nil {
		reviewedAt = request.ReviewedAt.UTC()
	}

	return gin.H{
		"id":            request.ID,
		"leave_type":    request.LeaveType,
		"start_date":    request.StartDate.Format("2006-01-02"),
		"end_date":      request.EndDate.Format("2006-01-02"),
		"reason":        request.Reason,
		"status":        request.Status,
		"admin_comment": request.AdminComment,
		"reviewed_by":   reviewedBy,
		"reviewed_at":   reviewedAt,
		"created_at":    request.CreatedAt.UTC(),
		"updated_at":    request.UpdatedAt.UTC(),
	}
}

func validationError(field, message string) gin.H {
	return gin.H{
		"success": false,
		"message": "Validation failed.",
		"errors":  gin.H{field: []string{message}},
	}
}

func unexpectedError() gin.H {
	return gin.H{
		"success": false,
		"message": "An unexpected error occurred.",
		"errors":  gin.H{"detail": []string{"An unexpected error occurred."}},
	}
}

func parsePage(c *gin.Context) (int, bool) {
	raw := c.DefaultQuery("page", "1")

	page, err := strconv.Atoi(raw)
	if err != nil || page < 1 {
		return 0, false
	}

	return page, true
}

func (h *LeaveHandler) AdminLeaveRequests(c *gin.Context) {
	page, valid := parsePage(c)
	if !valid {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors":  gin.H{"detail": []string{"Invalid page."}},
		})
		return
	}

	var status *models.LeaveStatus
	if raw := c.Query("status"); raw != "" {
		value := models.LeaveStatus(raw)

		switch value {
		case models.LeavePending, models.LeaveApproved,
			models.LeaveRejected, models.LeaveCancelled:
			status = &value
		default:
			c.JSON(http.StatusBadRequest, validationError(
				"status",
				strconv.Quote(raw)+" is not a valid choice.",
			))
			return
		}
	}

	var employeeID *uint
	if raw := c.Query("employee_id"); raw != "" {
		value, err := strconv.ParseUint(raw, 10, 64)
		if err != nil {
			c.JSON(http.StatusBadRequest, validationError(
				"employee_id",
				"A valid integer is required.",
			))
			return
		}

		if value == 0 {
			c.JSON(http.StatusBadRequest, validationError(
				"employee_id",
				"Ensure this value is greater than or equal to 1.",
			))
			return
		}

		id := uint(value)
		employeeID = &id
	}

	var startDate *time.Time
	if raw := c.Query("start_date"); raw != "" {
		value, err := time.Parse("2006-01-02", raw)
		if err != nil {
			c.JSON(http.StatusBadRequest, validationError(
				"start_date",
				"Date has wrong format. Use one of these formats instead: YYYY-MM-DD.",
			))
			return
		}
		startDate = &value
	}

	var endDate *time.Time
	if raw := c.Query("end_date"); raw != "" {
		value, err := time.Parse("2006-01-02", raw)
		if err != nil {
			c.JSON(http.StatusBadRequest, validationError(
				"end_date",
				"Date has wrong format. Use one of these formats instead: YYYY-MM-DD.",
			))
			return
		}
		endDate = &value
	}

	if startDate != nil && endDate != nil && startDate.After(*endDate) {
		c.JSON(http.StatusBadRequest, validationError(
			"start_date",
			"Start date cannot be later than end date.",
		))
		return
	}

	const pageSize = 20

	requests, count, err := h.LeaveService.GetAllRequests(
		status,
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

	if page > 1 && int64(page-1)*int64(pageSize) >= count {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Invalid page.",
			"errors":  gin.H{"detail": []string{"Invalid page."}},
		})
		return
	}

	results := make([]gin.H, 0, len(requests))

	for i := range requests {
		request := &requests[i]

		data := serializeLeaveRequest(request)
		data["employee"] = gin.H{
			"id":    request.Employee.ID,
			"name":  request.Employee.Name,
			"email": request.Employee.Email,
		}

		results = append(results, data)
	}

	var next interface{}
	var previous interface{}

	if int64(page*pageSize) < count {
		next = buildPageURL(c, page+1)
	}

	if page > 1 {
		previous = buildPageURL(c, page-1)
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Leave requests retrieved successfully.",
		"data": gin.H{
			"count":    count,
			"next":     next,
			"previous": previous,
			"results":  results,
		},
	})
}

func (h *LeaveHandler) ReviewRequest(c *gin.Context) {
	adminID := c.GetUint("user_id")

	requestID, err := strconv.ParseUint(c.Param("id"), 10, 64)
	if err != nil || requestID == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Not found.",
			"errors":  gin.H{"detail": []string{"Not found."}},
		})
		return
	}

	var input struct {
		Status       string `json:"status"`
		AdminComment string `json:"admin_comment"`
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"message": "Validation failed.",
			"errors":  gin.H{"detail": []string{"Invalid request data."}},
		})
		return
	}

	newStatus := models.LeaveStatus(input.Status)

	if newStatus != models.LeaveApproved &&
		newStatus != models.LeaveRejected {
		c.JSON(http.StatusBadRequest, validationError(
			"status",
			strconv.Quote(input.Status)+" is not a valid choice.",
		))
		return
	}

	if len(input.AdminComment) > 1000 {
		c.JSON(http.StatusBadRequest, validationError(
			"admin_comment",
			"Ensure this field has no more than 1000 characters.",
		))
		return
	}

	request, err := h.LeaveService.ReviewRequest(
		uint(requestID),
		adminID,
		newStatus,
		input.AdminComment,
	)

	switch {
	case errors.Is(err, repositories.ErrLeaveNotFound):
		c.JSON(http.StatusNotFound, gin.H{
			"success": false,
			"message": "Not found.",
			"errors":  gin.H{"detail": []string{"Not found."}},
		})
		return

	case err != nil && err.Error() == "Only pending leave requests can be reviewed.":
		c.JSON(http.StatusConflict, gin.H{
			"success": false,
			"message": "Only pending leave requests can be reviewed.",
			"errors": gin.H{
				"status": []string{
					"This leave request has already been reviewed or cancelled.",
				},
			},
		})
		return

	case err != nil && err.Error() == "This leave request overlaps with an existing approved request.":
		c.JSON(http.StatusConflict, gin.H{
			"success": false,
			"message": "This leave request overlaps with an existing approved request.",
			"errors": gin.H{
				"start_date": []string{
					"An overlapping approved leave request already exists.",
				},
			},
		})
		return

	case err != nil:
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	message := "Leave request rejected successfully."
	if newStatus == models.LeaveApproved {
		message = "Leave request approved successfully."
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": message,
		"data":    serializeLeaveRequest(request),
	})
}

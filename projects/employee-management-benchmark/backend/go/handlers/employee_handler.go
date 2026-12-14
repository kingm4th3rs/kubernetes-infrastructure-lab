package handlers

import (
	"net/http"

	"employee-management/go-backend/repositories"

	"github.com/gin-gonic/gin"
)

const employeePageSize = 20

type EmployeeHandler struct {
	UserRepository *repositories.UserRepository
}

func NewEmployeeHandler(userRepository *repositories.UserRepository) *EmployeeHandler {
	return &EmployeeHandler{
		UserRepository: userRepository,
	}
}

func (h *EmployeeHandler) ListEmployees(c *gin.Context) {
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

	offset := (page - 1) * employeePageSize

	employees, count, err := h.UserRepository.ListEmployees(
		offset,
		employeePageSize,
	)
	if err != nil {
		c.JSON(http.StatusInternalServerError, unexpectedError())
		return
	}

	// Match Django's pagination behavior for out-of-range pages.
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

	results := make([]gin.H, 0, len(employees))

	for _, employee := range employees {
		results = append(results, gin.H{
			"id":          employee.ID,
			"name":        employee.Name,
			"email":       employee.Email,
			"role":        employee.Role,
			"date_joined": employee.DateJoined.UTC(),
		})
	}

	var next interface{}
	var previous interface{}

	if int64(offset+employeePageSize) < count {
		next = buildPageURL(c, page+1)
	}

	if page > 1 {
		previous = buildPageURL(c, page-1)
	}

	c.JSON(http.StatusOK, gin.H{
		"success": true,
		"message": "Employees retrieved successfully.",
		"data": gin.H{
			"count":    count,
			"next":     next,
			"previous": previous,
			"results":  results,
		},
	})
}

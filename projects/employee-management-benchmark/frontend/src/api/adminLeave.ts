import api from './client'
import type { LeaveRequest, LeaveStatus } from './leave'

export interface AdminLeaveRequest extends LeaveRequest {
  employee: {
    id: number
    name: string
    email: string
  }
}

export interface AdminLeaveHistory {
  count: number
  next: string | null
  previous: string | null
  results: AdminLeaveRequest[]
}

interface ApiResponse<T> {
  success: boolean
  message: string
  data: T
}

export interface AdminLeaveFilters {
  status?: LeaveStatus | ''
  employee_id?: string
  start_date?: string
  end_date?: string
  page?: number
}

export async function getAdminLeaveRequests(filters: AdminLeaveFilters = {}) {
  const params = Object.fromEntries(
    Object.entries(filters).filter(
      ([, value]) => value !== '' && value !== undefined,
    ),
  )

  const response = await api.get<ApiResponse<AdminLeaveHistory>>(
    '/api/admin/leave-requests',
    { params },
  )

  return response.data.data
}

export async function reviewLeaveRequest(
  id: number,
  status: 'approved' | 'rejected',
  admin_comment: string,
) {
  const response = await api.post<ApiResponse<LeaveRequest>>(
    `/api/admin/leave-requests/${id}/review`,
    { status, admin_comment },
  )

  return response.data
}

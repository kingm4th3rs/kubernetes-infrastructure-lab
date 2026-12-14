import api from './client'

export type LeaveType = 'annual' | 'sick' | 'unpaid' | 'other'

export type LeaveStatus =
  | 'pending'
  | 'approved'
  | 'rejected'
  | 'cancelled'

export interface LeaveRequest {
  id: number
  leave_type: LeaveType
  start_date: string
  end_date: string
  reason: string
  status: LeaveStatus
  admin_comment: string
  reviewed_by: number | null
  reviewed_at: string | null
  created_at: string
  updated_at: string
}

interface ApiResponse<T> {
  success: boolean
  message: string
  data: T
}

export interface LeaveHistory {
  count: number
  next: string | null
  previous: string | null
  results: LeaveRequest[]
}

export interface CreateLeaveRequest {
  leave_type: LeaveType
  start_date: string
  end_date: string
  reason: string
}

export async function getMyLeaveRequests() {
  const response = await api.get<ApiResponse<LeaveHistory>>(
    '/api/leave/my-requests',
  )

  return response.data.data
}

export async function submitLeaveRequest(data: CreateLeaveRequest) {
  const response = await api.post<ApiResponse<LeaveRequest>>(
    '/api/leave/request',
    data,
  )

  return response.data
}

export async function cancelLeaveRequest(id: number) {
  const response = await api.post<ApiResponse<LeaveRequest>>(
    `/api/leave/cancel/${id}`,
  )

  return response.data
}

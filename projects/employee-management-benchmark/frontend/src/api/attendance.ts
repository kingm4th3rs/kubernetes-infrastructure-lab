import api from './client'

export interface AttendanceRecord {
  id: number
  clock_in: string
  clock_out: string | null
  created_at: string
}

interface ApiResponse<T> {
  success: boolean
  message: string
  data: T
}

export interface AttendanceHistory {
  count: number
  next: string | null
  previous: string | null
  results: AttendanceRecord[]
}

export async function getAttendanceHistory() {
  const response = await api.get<ApiResponse<AttendanceHistory>>(
    '/api/attendance/my-history',
  )

  return response.data.data
}

export async function clockIn() {
  const response = await api.post<ApiResponse<AttendanceRecord>>(
    '/api/attendance/clock-in',
  )

  return response.data
}

export async function clockOut() {
  const response = await api.post<ApiResponse<AttendanceRecord>>(
    '/api/attendance/clock-out',
  )

  return response.data
}

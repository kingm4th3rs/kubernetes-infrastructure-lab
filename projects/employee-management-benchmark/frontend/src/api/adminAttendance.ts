import api from './client'

export interface AdminAttendanceRecord {
  id: number
  employee: {
    id: number
    name: string
    email: string
  }
  clock_in: string
  clock_out: string | null
  created_at: string
}

export interface AdminAttendanceHistory {
  count: number
  next: string | null
  previous: string | null
  results: AdminAttendanceRecord[]
}

interface ApiResponse<T> {
  success: boolean
  message: string
  data: T
}

export interface AdminAttendanceFilters {
  employee_id?: string
  start_date?: string
  end_date?: string
  page?: number
}

export async function getAdminAttendance(
  filters: AdminAttendanceFilters = {},
) {
  const params = Object.fromEntries(
    Object.entries(filters).filter(
      ([, value]) => value !== '' && value !== undefined,
    ),
  )

  const response = await api.get<ApiResponse<AdminAttendanceHistory>>(
    '/api/admin/attendance',
    { params },
  )

  return response.data.data
}

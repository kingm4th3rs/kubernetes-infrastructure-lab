import api from './client'

export interface AdminEmployee {
  id: number
  name: string
  email: string
  role: 'employee'
  date_joined: string
}

export interface AdminEmployeeHistory {
  count: number
  next: string | null
  previous: string | null
  results: AdminEmployee[]
}

interface ApiResponse<T> {
  success: boolean
  message: string
  data: T
}

export async function getAdminEmployees(page = 1) {
  const response = await api.get<ApiResponse<AdminEmployeeHistory>>(
    '/api/admin/employees',
    { params: { page } },
  )

  return response.data.data
}

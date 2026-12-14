export interface User {
  id: number
  name: string
  email: string
  role: 'employee' | 'admin'
  date_joined?: string
}

export interface AuthTokens {
  access: string
  refresh: string
}

export interface AuthResponse {
  success: boolean
  message: string
  data: User | {
    user?: User
    access?: string
    refresh?: string
  }
  access?: string
  refresh?: string
}

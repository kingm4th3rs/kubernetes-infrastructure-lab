import api from './client'
import type { AuthResponse, AuthTokens, User } from '../types/auth'

interface LoginCredentials {
  email: string
  password: string
}

interface RegisterData {
  name: string
  email: string
  password: string
}

export async function login(credentials: LoginCredentials) {
  const response = await api.post<AuthResponse>('/api/auth/login', credentials)
  const payload = response.data

  const data = payload.data as {
    user?: User
    access?: string
    refresh?: string
  }

  const user = data.user ?? data as User

  const tokens: AuthTokens = {
    access: data.access ?? payload.access ?? '',
    refresh: data.refresh ?? payload.refresh ?? '',
  }

  if (!tokens.access || !tokens.refresh) {
    throw new Error('The authentication response did not contain valid tokens.')
  }

  localStorage.setItem('access_token', tokens.access)
  localStorage.setItem('refresh_token', tokens.refresh)
  localStorage.setItem('user', JSON.stringify(user))

  return user
}

export async function register(data: RegisterData) {
  const response = await api.post('/api/auth/register', data)
  return response.data
}

export async function getCurrentUser() {
  const response = await api.get<{ data: User }>('/api/auth/me')
  const user = response.data.data

  localStorage.setItem('user', JSON.stringify(user))

  return user
}

export async function refreshAccessToken() {
  const refresh = localStorage.getItem('refresh_token')

  if (!refresh) {
    throw new Error('No refresh token available.')
  }

  const response = await api.post('/api/auth/refresh', { refresh })

  const access = response.data.access ?? response.data.data?.access
  const newRefresh = response.data.refresh ?? response.data.data?.refresh ?? refresh

  if (!access) {
    throw new Error('The refresh response did not contain an access token.')
  }

  localStorage.setItem('access_token', access)
  localStorage.setItem('refresh_token', newRefresh)

  return access
}

export function logout() {
  localStorage.removeItem('access_token')
  localStorage.removeItem('refresh_token')
  localStorage.removeItem('user')
}

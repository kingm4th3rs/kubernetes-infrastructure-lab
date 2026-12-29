import {
  useEffect,
  useState,
  type ReactNode,
} from 'react'
import api from '../api/client'
import { login as loginRequest, logout as logoutRequest } from '../api/auth'
import type { User } from '../types/auth'
import { AuthContext } from './auth-context'

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null)
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    async function restoreSession() {
      const token = localStorage.getItem('access_token')
      const refresh = localStorage.getItem('refresh_token')

      if (!token && !refresh) {
        setLoading(false)
        return
      }

      try {
        const response = await api.get<{ data: User }>('/api/auth/me')
        setUser(response.data.data)
      } catch {
        logoutRequest()
        setUser(null)
      } finally {
        setLoading(false)
      }
    }

    void restoreSession()
  }, [])

  useEffect(() => {
    function handleSessionExpired() {
      setUser(null)
    }

    window.addEventListener('auth:session-expired', handleSessionExpired)

    return () => {
      window.removeEventListener('auth:session-expired', handleSessionExpired)
    }
  }, [])

  async function login(email: string, password: string) {
    const authenticatedUser = await loginRequest({ email, password })
    setUser(authenticatedUser)
    return authenticatedUser
  }

  function logout() {
    logoutRequest()
    setUser(null)
  }

  return (
    <AuthContext.Provider
      value={{
        user,
        loading,
        isAuthenticated: Boolean(user),
        login,
        logout,
      }}
    >
      {children}
    </AuthContext.Provider>
  )
}

import { Navigate, Route, Routes } from 'react-router-dom'
import LoginPage from './pages/auth/LoginPage'
import RegisterPage from './pages/auth/RegisterPage'
import EmployeeDashboard from './pages/employee/EmployeeDashboard'
import LeavePage from './pages/employee/LeavePage'
import AttendancePage from './pages/employee/AttendancePage'
import ProfilePage from './pages/employee/ProfilePage'
import AdminDashboard from './pages/admin/AdminDashboard'
import AdminLeaveRequestsPage from './pages/admin/AdminLeaveRequestsPage'
import AdminEmployeesPage from './pages/admin/AdminEmployeesPage'
import AdminAttendancePage from './pages/admin/AdminAttendancePage'
import AdminProfilePage from './pages/admin/AdminProfilePage'
import ProtectedRoute from './components/ProtectedRoute'
import { useAuth } from './context/AuthContext'

function HomeRedirect() {
  const { user } = useAuth()
  return <Navigate to={user?.role === 'admin' ? '/admin' : '/dashboard'} replace />
}

export default function App() {
  return (
    <Routes>
      <Route path="/login" element={<LoginPage />} />
      <Route path="/register" element={<RegisterPage />} />

      <Route element={<ProtectedRoute allowedRole="employee" />}>
        <Route path="/dashboard" element={<EmployeeDashboard />} />
        <Route path="/attendance" element={<AttendancePage />} />
        <Route path="/leave" element={<LeavePage />} />
        <Route path="/profile" element={<ProfilePage />} />
      </Route>

      <Route element={<ProtectedRoute allowedRole="admin" />}>
        <Route path="/admin" element={<AdminDashboard />} />
        <Route path="/admin/profile" element={<AdminProfilePage />} />
        <Route path="/admin/leave-requests" element={<AdminLeaveRequestsPage />} />
        <Route path="/admin/employees" element={<AdminEmployeesPage />} />
        <Route path="/admin/attendance" element={<AdminAttendancePage />} />
      </Route>

      <Route path="/" element={<HomeRedirect />} />
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  )
}

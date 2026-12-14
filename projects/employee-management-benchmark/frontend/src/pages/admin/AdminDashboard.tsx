import { useEffect, useState } from 'react'
import { Activity, CalendarDays, Clock3, LogOut, Users } from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import api from '../../api/client'
import { useAuth } from '../../context/AuthContext'

interface DashboardMetrics {
  present_employees: number
  pending_leave_requests: number
  total_clock_ins_today: number
  employees_on_leave_today: number
}

const emptyMetrics: DashboardMetrics = {
  present_employees: 0,
  pending_leave_requests: 0,
  total_clock_ins_today: 0,
  employees_on_leave_today: 0,
}

export default function AdminDashboard() {
  const { user, logout } = useAuth()
  const navigate = useNavigate()
  const [metrics, setMetrics] = useState<DashboardMetrics>(emptyMetrics)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  useEffect(() => {
    async function loadDashboard() {
      try {
        const response = await api.get('/api/admin/dashboard')
        setMetrics(response.data.data)
      } catch {
        setError('Unable to load dashboard metrics. Please try again.')
      } finally {
        setLoading(false)
      }
    }

    void loadDashboard()
  }, [])

  function handleLogout() {
    logout()
    navigate('/login', { replace: true })
  }

  return (
    <main className="min-h-screen bg-slate-50">
      <header className="flex items-center justify-between border-b border-slate-200 bg-white px-6 py-5">
        <div className="flex items-center gap-3">
          <div className="rounded-xl bg-blue-600 p-2.5 text-white"><Activity size={22} /></div>
          <span className="text-xl font-bold text-slate-900">WorkSync</span>
          <span className="hidden rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700 sm:inline-flex">Admin</span>
        </div>
        <button onClick={handleLogout} className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-500 hover:bg-slate-100">
          <LogOut size={17} /> Sign out
        </button>
      </header>

      <div className="mx-auto max-w-7xl p-6 md:p-10">
        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">ADMIN WORKSPACE</p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            Welcome, {user?.name || 'Administrator'}!
          </h1>
          <p className="mt-2 text-slate-500">Here's an overview of your organization's activity.</p>
        </div>

        {error && (
          <div role="alert" className="mb-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        <section className="grid gap-5 sm:grid-cols-2 xl:grid-cols-4">
          <MetricCard title="Present employees" value={metrics.present_employees} icon={<Users size={21} />} color="blue" loading={loading} />
          <MetricCard title="Pending leave requests" value={metrics.pending_leave_requests} icon={<CalendarDays size={21} />} color="amber" loading={loading} />
          <MetricCard title="Clock-ins today" value={metrics.total_clock_ins_today} icon={<Clock3 size={21} />} color="violet" loading={loading} />
          <MetricCard title="Employees on leave" value={metrics.employees_on_leave_today} icon={<Activity size={21} />} color="emerald" loading={loading} />
        </section>

        <section className="mt-8 rounded-2xl border border-slate-200 bg-white p-6">
          <h2 className="text-lg font-bold text-slate-900">Management</h2>
          <p className="mt-1 text-sm text-slate-500">Access employee and attendance administration.</p>
          <div className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            <ManagementLink label="My Profile" description="View administrator account information" onClick={() => navigate('/admin/profile')} />
            <ManagementLink label="Employees" description="View employee accounts" onClick={() => navigate('/admin/employees')} />
            <ManagementLink label="Attendance" description="Review attendance records" onClick={() => navigate('/admin/attendance')} />
            <ManagementLink label="Leave requests" description="Review employee leave requests" onClick={() => navigate('/admin/leave-requests')} />
          </div>
        </section>
      </div>
    </main>
  )
}

function MetricCard({ title, value, icon, color, loading }: {
  title: string
  value: number
  icon: React.ReactNode
  color: string
  loading: boolean
}) {
  const styles: Record<string, string> = {
    blue: 'bg-blue-50 text-blue-600',
    amber: 'bg-amber-50 text-amber-600',
    violet: 'bg-violet-50 text-violet-600',
    emerald: 'bg-emerald-50 text-emerald-600',
  }

  return (
    <article className="rounded-2xl border border-slate-200 bg-white p-5">
      <div className="flex items-center justify-between">
        <p className="text-sm font-medium text-slate-500">{title}</p>
        <div className={`rounded-xl p-2.5 ${styles[color]}`}>{icon}</div>
      </div>
      <p className="mt-5 text-3xl font-bold text-slate-900">{loading ? '—' : value}</p>
    </article>
  )
}

function ManagementLink({ label, description, onClick }: {
  label: string
  description: string
  onClick: () => void
}) {
  return (
    <button onClick={onClick} className="rounded-xl border border-slate-200 p-4 text-left transition hover:border-blue-300 hover:bg-blue-50/50">
      <p className="font-semibold text-slate-800">{label} →</p>
      <p className="mt-1 text-sm text-slate-500">{description}</p>
    </button>
  )
}

import { Activity, CalendarDays, Clock3, LogOut, UserRound } from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import { useAuth } from '../../context/AuthContext'

export default function EmployeeDashboard() {
  const { user, logout } = useAuth()
  const navigate = useNavigate()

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
        </div>
        <button onClick={handleLogout} className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-500 hover:bg-slate-100">
          <LogOut size={17} /> Sign out
        </button>
      </header>

      <div className="mx-auto max-w-7xl p-6 md:p-10">
        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">EMPLOYEE WORKSPACE</p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            Welcome, {user?.name || 'Employee'}!
          </h1>
          <p className="mt-2 text-slate-500">Manage your attendance and leave requests.</p>
        </div>

        <section className="grid gap-5 md:grid-cols-3">
          <DashboardCard
            icon={<Clock3 size={23} />}
            title="Attendance"
            description="Clock in, clock out, and review your attendance history."
            action="View attendance"
            onClick={() => navigate('/attendance')}
          />
          <DashboardCard
            icon={<CalendarDays size={23} />}
            title="Leave management"
            description="Submit leave requests and track their approval status."
            action="Manage leave"
            onClick={() => navigate('/leave')}
          />
          <DashboardCard
            icon={<UserRound size={23} />}
            title="My profile"
            description="View your account information."
            action="View profile"
            onClick={() => navigate('/profile')}
          />
        </section>

        <section className="mt-8 rounded-2xl border border-slate-200 bg-white p-6">
          <h2 className="font-bold text-slate-900">Account information</h2>
          <div className="mt-5 grid gap-5 sm:grid-cols-2">
            <div>
              <p className="text-xs font-medium uppercase tracking-wide text-slate-400">Full name</p>
              <p className="mt-1 font-semibold text-slate-800">{user?.name}</p>
            </div>
            <div>
              <p className="text-xs font-medium uppercase tracking-wide text-slate-400">Email address</p>
              <p className="mt-1 font-semibold text-slate-800">{user?.email}</p>
            </div>
            <div>
              <p className="text-xs font-medium uppercase tracking-wide text-slate-400">Account role</p>
              <p className="mt-1 font-semibold capitalize text-slate-800">{user?.role}</p>
            </div>
          </div>
        </section>
      </div>
    </main>
  )
}

function DashboardCard({ icon, title, description, action, onClick }: {
  icon: React.ReactNode
  title: string
  description: string
  action: string
  onClick: () => void
}) {
  return (
    <article className="rounded-2xl border border-slate-200 bg-white p-6">
      <div className="mb-5 inline-flex rounded-xl bg-blue-50 p-3 text-blue-600">{icon}</div>
      <h2 className="text-lg font-bold text-slate-900">{title}</h2>
      <p className="mt-2 min-h-12 text-sm leading-6 text-slate-500">{description}</p>
      <button onClick={onClick} className="mt-5 text-sm font-semibold text-blue-600 hover:text-blue-700">
        {action} →
      </button>
    </article>
  )
}

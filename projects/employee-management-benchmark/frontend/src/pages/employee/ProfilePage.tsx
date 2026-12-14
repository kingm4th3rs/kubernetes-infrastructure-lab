import { ArrowLeft, CalendarDays, Mail, ShieldCheck, UserRound } from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import { useAuth } from '../../context/AuthContext'

function formatDate(value?: string) {
  if (!value) return 'Not available'

  return new Intl.DateTimeFormat('en-GB', {
    dateStyle: 'long',
  }).format(new Date(value))
}

export default function ProfilePage() {
  const { user } = useAuth()
  const navigate = useNavigate()

  if (!user) return null

  const details = [
    {
      label: 'Full name',
      value: user.name,
      icon: <UserRound size={20} />,
    },
    {
      label: 'Email address',
      value: user.email,
      icon: <Mail size={20} />,
    },
    {
      label: 'Employee ID',
      value: `#${user.id}`,
      icon: <ShieldCheck size={20} />,
    },
    {
      label: 'Account role',
      value: user.role,
      icon: <ShieldCheck size={20} />,
    },
    {
      label: 'Date joined',
      value: formatDate(user.date_joined),
      icon: <CalendarDays size={20} />,
    },
  ]

  return (
    <main className="min-h-screen bg-slate-50">
      <header className="flex items-center justify-between border-b border-slate-200 bg-white px-6 py-5">
        <span className="text-xl font-bold text-slate-900">WorkSync</span>

        <button
          onClick={() => navigate('/dashboard')}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-100"
        >
          <ArrowLeft size={17} />
          Back to dashboard
        </button>
      </header>

      <div className="mx-auto max-w-4xl p-6 md:p-10">
        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">EMPLOYEE WORKSPACE</p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            My Profile
          </h1>
          <p className="mt-2 text-slate-500">
            View your personal account information.
          </p>
        </div>

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="flex items-center gap-5 border-b border-slate-200 bg-gradient-to-r from-blue-50 to-white p-8">
            <div className="flex h-16 w-16 items-center justify-center rounded-2xl bg-blue-600 text-2xl font-bold text-white">
              {user.name.charAt(0).toUpperCase()}
            </div>

            <div>
              <h2 className="text-xl font-bold text-slate-900">
                {user.name}
              </h2>
              <p className="mt-1 text-sm text-slate-500">{user.email}</p>
              <span className="mt-2 inline-flex rounded-full bg-blue-100 px-3 py-1 text-xs font-semibold capitalize text-blue-700">
                {user.role}
              </span>
            </div>
          </div>

          <div className="p-6 md:p-8">
            <h3 className="mb-6 text-lg font-bold text-slate-900">
              Account details
            </h3>

            <div className="divide-y divide-slate-100">
              {details.map((detail) => (
                <div
                  key={detail.label}
                  className="flex items-center gap-4 py-5 first:pt-0 last:pb-0"
                >
                  <div className="rounded-xl bg-slate-100 p-3 text-slate-600">
                    {detail.icon}
                  </div>

                  <div className="min-w-0">
                    <p className="text-xs font-medium uppercase tracking-wide text-slate-400">
                      {detail.label}
                    </p>
                    <p className="mt-1 break-words font-semibold capitalize text-slate-800">
                      {detail.value}
                    </p>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </section>

        <p className="mt-5 text-sm text-slate-400">
          Profile information is retrieved from your authenticated account.
        </p>
      </div>
    </main>
  )
}

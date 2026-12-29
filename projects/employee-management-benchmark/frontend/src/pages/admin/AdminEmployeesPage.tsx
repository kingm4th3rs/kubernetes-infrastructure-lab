import { useCallback, useEffect, useState } from 'react'
import {
  ArrowLeft,
  ChevronLeft,
  ChevronRight,
  Mail,
  RefreshCw,
  Users,
} from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import {
  getAdminEmployees,
  type AdminEmployee,
} from '../../api/adminEmployees'

function getErrorMessage(error: unknown): string {
  if (
    typeof error === 'object' &&
    error !== null &&
    'response' in error
  ) {
    const response = (error as {
      response?: {
        data?: {
          message?: string
        }
      }
    }).response

    if (response?.data?.message) return response.data.message
  }

  return 'Unable to load employees. Please try again.'
}

function formatDate(value: string) {
  return new Date(value).toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'long',
    day: 'numeric',
  })
}

export default function AdminEmployeesPage() {
  const navigate = useNavigate()

  const [employees, setEmployees] = useState<AdminEmployee[]>([])
  const [count, setCount] = useState(0)
  const [page, setPage] = useState(1)
  const [hasNext, setHasNext] = useState(false)
  const [hasPrevious, setHasPrevious] = useState(false)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const loadEmployees = useCallback(async (targetPage = 1) => {
    setLoading(true)
    setError('')

    try {
      const data = await getAdminEmployees(targetPage)

      setEmployees(data.results)
      setCount(data.count)
      setPage(targetPage)
      setHasNext(Boolean(data.next))
      setHasPrevious(Boolean(data.previous))
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadEmployees(1)
    }, 0)
    return () => window.clearTimeout(timer)
  }, [loadEmployees])

  return (
    <main className="min-h-screen bg-slate-50">
      <header className="flex items-center justify-between border-b border-slate-200 bg-white px-6 py-5">
        <div className="flex items-center gap-3">
          <div className="rounded-xl bg-blue-600 p-2.5 text-white">
            <Users size={22} />
          </div>
          <span className="text-xl font-bold text-slate-900">WorkSync</span>
          <span className="hidden rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700 sm:inline-flex">
            Admin
          </span>
        </div>

        <button
          onClick={() => navigate('/admin')}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-500 hover:bg-slate-100"
        >
          <ArrowLeft size={17} />
          Back to dashboard
        </button>
      </header>

      <div className="mx-auto max-w-7xl p-6 md:p-10">
        <div className="mb-8 flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div>
            <p className="text-sm font-medium text-blue-600">ADMIN WORKSPACE</p>
            <h1 className="mt-2 text-3xl font-bold text-slate-900">
              Employee Management
            </h1>
            <p className="mt-2 text-slate-500">
              View and manage employee accounts.
            </p>
          </div>

          <button
            onClick={() => void loadEmployees(page)}
            disabled={loading}
            className="inline-flex items-center justify-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-sm font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
          >
            <RefreshCw size={16} className={loading ? 'animate-spin' : ''} />
            Refresh
          </button>
        </div>

        <section className="mb-6 rounded-2xl border border-slate-200 bg-white p-6">
          <div className="flex items-center gap-4">
            <div className="rounded-xl bg-blue-50 p-3 text-blue-600">
              <Users size={24} />
            </div>
            <div>
              <p className="text-sm font-medium text-slate-500">
                Total employees
              </p>
              <p className="mt-1 text-3xl font-bold text-slate-900">
                {loading ? '—' : count}
              </p>
            </div>
          </div>
        </section>

        {error && (
          <div
            role="alert"
            className="mb-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700"
          >
            {error}
          </div>
        )}

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="border-b border-slate-200 px-6 py-5">
            <h2 className="text-lg font-bold text-slate-900">
              Employee directory
            </h2>
            <p className="mt-1 text-sm text-slate-500">
              Employee accounts registered in the system.
            </p>
          </div>

          {loading ? (
            <div className="p-10 text-center text-sm text-slate-500">
              Loading employees...
            </div>
          ) : employees.length === 0 ? (
            <div className="p-10 text-center text-sm text-slate-500">
              No employees found.
            </div>
          ) : (
            <div className="divide-y divide-slate-100">
              {employees.map((employee) => (
                <article
                  key={employee.id}
                  className="flex flex-col gap-4 px-6 py-5 sm:flex-row sm:items-center sm:justify-between"
                >
                  <div className="flex items-center gap-4">
                    <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full bg-blue-50 text-lg font-bold text-blue-600">
                      {employee.name.charAt(0).toUpperCase()}
                    </div>

                    <div>
                      <h3 className="font-semibold text-slate-900">
                        {employee.name}
                      </h3>
                      <p className="mt-1 flex items-center gap-2 text-sm text-slate-500">
                        <Mail size={14} />
                        {employee.email}
                      </p>
                    </div>
                  </div>

                  <div className="flex flex-wrap items-center gap-4 sm:justify-end">
                    <span className="rounded-full bg-emerald-50 px-3 py-1 text-xs font-semibold capitalize text-emerald-700">
                      {employee.role}
                    </span>

                    <div className="text-sm sm:text-right">
                      <p className="text-xs text-slate-400">Employee ID</p>
                      <p className="font-medium text-slate-700">
                        #{employee.id}
                      </p>
                    </div>

                    <div className="text-sm sm:text-right">
                      <p className="text-xs text-slate-400">Joined</p>
                      <p className="font-medium text-slate-700">
                        {formatDate(employee.date_joined)}
                      </p>
                    </div>
                  </div>
                </article>
              ))}
            </div>
          )}

          <div className="flex flex-col gap-3 border-t border-slate-200 px-6 py-4 sm:flex-row sm:items-center sm:justify-between">
            <p className="text-sm text-slate-500">
              Page {page} · {count} matching employees
            </p>

            <div className="flex items-center gap-2">
              <button
                onClick={() => void loadEmployees(page - 1)}
                disabled={!hasPrevious || loading}
                className="inline-flex items-center gap-1 rounded-lg border border-slate-200 px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-40"
              >
                <ChevronLeft size={16} />
                Previous
              </button>

              <button
                onClick={() => void loadEmployees(page + 1)}
                disabled={!hasNext || loading}
                className="inline-flex items-center gap-1 rounded-lg border border-slate-200 px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-40"
              >
                Next
                <ChevronRight size={16} />
              </button>
            </div>
          </div>
        </section>
      </div>
    </main>
  )
}

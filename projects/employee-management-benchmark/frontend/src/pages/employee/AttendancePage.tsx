import { useCallback, useEffect, useState } from 'react'
import {
  Activity,
  ArrowLeft,
  Clock3,
  LogOut,
  RefreshCw,
  Timer,
} from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import {
  clockIn,
  clockOut,
  getAttendanceHistory,
  type AttendanceRecord,
} from '../../api/attendance'
import { useAuth } from '../../context/useAuth'

function getErrorMessage(error: unknown) {
  if (
    typeof error === 'object' &&
    error !== null &&
    'response' in error
  ) {
    const response = (
      error as {
        response?: {
          data?: { message?: string }
        }
      }
    ).response

    return response?.data?.message || 'The request could not be completed.'
  }

  return 'An unexpected error occurred.'
}

function formatDate(value: string) {
  return new Date(value).toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
  })
}

function formatTime(value: string | null) {
  if (!value) return '—'

  return new Date(value).toLocaleTimeString('en-US', {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  })
}

export default function AttendancePage() {
  const { user, logout } = useAuth()
  const navigate = useNavigate()

  const [records, setRecords] = useState<AttendanceRecord[]>([])
  const [count, setCount] = useState(0)
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const isClockedIn = records.some((record) => record.clock_out === null)

  const loadHistory = useCallback(async () => {
    setLoading(true)
    setError('')

    try {
      const history = await getAttendanceHistory()
      setRecords(history.results)
      setCount(history.count)
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadHistory()
    }, 0)
    return () => window.clearTimeout(timer)
  }, [loadHistory])

  async function handleAttendanceAction(action: 'in' | 'out') {
    setBusy(true)
    setError('')
    setSuccess('')

    try {
      const response = action === 'in' ? await clockIn() : await clockOut()
      setSuccess(response.message)
      await loadHistory()
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setBusy(false)
    }
  }

  function handleLogout() {
    logout()
    navigate('/login', { replace: true })
  }

  return (
    <main className="min-h-screen bg-slate-50">
      <header className="flex items-center justify-between border-b border-slate-200 bg-white px-6 py-5">
        <div className="flex items-center gap-3">
          <div className="rounded-xl bg-blue-600 p-2.5 text-white">
            <Activity size={22} />
          </div>
          <span className="text-xl font-bold text-slate-900">WorkSync</span>
        </div>

        <button
          onClick={handleLogout}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-500 hover:bg-slate-100"
        >
          <LogOut size={17} />
          Sign out
        </button>
      </header>

      <div className="mx-auto max-w-7xl p-6 md:p-10">
        <button
          onClick={() => navigate('/dashboard')}
          className="mb-6 flex items-center gap-2 text-sm font-medium text-slate-500 hover:text-blue-600"
        >
          <ArrowLeft size={17} />
          Back to dashboard
        </button>

        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">
            EMPLOYEE WORKSPACE
          </p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            Attendance
          </h1>
          <p className="mt-2 text-slate-500">
            Welcome, {user?.name || 'Employee'}. Manage your working hours.
          </p>
        </div>

        <section className="mb-6 grid gap-5 md:grid-cols-2">
          <article className="rounded-2xl border border-slate-200 bg-white p-6">
            <div className="flex items-center gap-3">
              <div className="rounded-xl bg-blue-50 p-3 text-blue-600">
                <Timer size={23} />
              </div>
              <div>
                <p className="text-sm text-slate-500">Current status</p>
                <p className="mt-1 text-xl font-bold text-slate-900">
                  {isClockedIn ? 'Clocked in' : 'Clocked out'}
                </p>
              </div>
            </div>

            <div className="mt-6 flex flex-wrap gap-3">
              <button
                onClick={() => handleAttendanceAction('in')}
                disabled={busy || loading || isClockedIn}
                className="rounded-lg bg-blue-600 px-5 py-3 text-sm font-semibold text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
              >
                {busy ? 'Processing...' : 'Clock in'}
              </button>

              <button
                onClick={() => handleAttendanceAction('out')}
                disabled={busy || loading || !isClockedIn}
                className="rounded-lg bg-slate-800 px-5 py-3 text-sm font-semibold text-white hover:bg-slate-900 disabled:cursor-not-allowed disabled:opacity-50"
              >
                {busy ? 'Processing...' : 'Clock out'}
              </button>
            </div>
          </article>

          <article className="rounded-2xl border border-slate-200 bg-white p-6">
            <div className="flex items-center gap-3">
              <div className="rounded-xl bg-emerald-50 p-3 text-emerald-600">
                <Clock3 size={23} />
              </div>
              <div>
                <p className="text-sm text-slate-500">Total attendance records</p>
                <p className="mt-1 text-3xl font-bold text-slate-900">
                  {count}
                </p>
              </div>
            </div>
          </article>
        </section>

        {error && (
          <div className="mb-5 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        {success && (
          <div className="mb-5 rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-sm text-emerald-700">
            {success}
          </div>
        )}

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-200 px-6 py-5">
            <div>
              <h2 className="text-lg font-bold text-slate-900">
                Attendance history
              </h2>
              <p className="mt-1 text-sm text-slate-500">
                Your recent clock-in and clock-out records.
              </p>
            </div>

            <button
              onClick={() => void loadHistory()}
              disabled={loading}
              className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-blue-600 hover:bg-blue-50 disabled:opacity-50"
            >
              <RefreshCw size={16} />
              Refresh
            </button>
          </div>

          {loading ? (
            <div className="p-10 text-center text-sm text-slate-500">
              Loading attendance history...
            </div>
          ) : records.length === 0 ? (
            <div className="p-10 text-center text-sm text-slate-500">
              No attendance records found.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase tracking-wide text-slate-500">
                  <tr>
                    <th className="px-6 py-4">Date</th>
                    <th className="px-6 py-4">Clock in</th>
                    <th className="px-6 py-4">Clock out</th>
                    <th className="px-6 py-4">Status</th>
                  </tr>
                </thead>

                <tbody className="divide-y divide-slate-100">
                  {records.map((record) => (
                    <tr key={record.id} className="hover:bg-slate-50">
                      <td className="whitespace-nowrap px-6 py-4 font-medium text-slate-800">
                        {formatDate(record.clock_in)}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatTime(record.clock_in)}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatTime(record.clock_out)}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4">
                        {record.clock_out === null ? (
                          <span className="rounded-full bg-emerald-100 px-3 py-1 text-xs font-semibold text-emerald-700">
                            Active
                          </span>
                        ) : (
                          <span className="rounded-full bg-slate-100 px-3 py-1 text-xs font-semibold text-slate-600">
                            Completed
                          </span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </div>
    </main>
  )
}

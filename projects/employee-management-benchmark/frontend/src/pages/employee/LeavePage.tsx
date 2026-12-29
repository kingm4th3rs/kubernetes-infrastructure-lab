import { useCallback, useEffect, useState } from 'react'
import {
  Activity,
  ArrowLeft,
  CalendarDays,
  LogOut,
  RefreshCw,
  Send,
  XCircle,
} from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import {
  cancelLeaveRequest,
  getMyLeaveRequests,
  submitLeaveRequest,
  type LeaveRequest,
  type LeaveStatus,
  type LeaveType,
} from '../../api/leave'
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
          data?: {
            message?: string
            errors?: Record<string, string[] | string>
          }
        }
      }
    ).response

    const errors = response?.data?.errors

    if (errors) {
      const firstError = Object.values(errors)[0]
      if (Array.isArray(firstError)) return firstError[0]
      if (typeof firstError === 'string') return firstError
    }

    return response?.data?.message || 'The request could not be completed.'
  }

  return 'An unexpected error occurred.'
}

function formatDate(value: string) {
  return new Date(`${value}T00:00:00`).toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
  })
}

function statusStyle(status: LeaveStatus) {
  switch (status) {
    case 'approved':
      return 'bg-emerald-100 text-emerald-700'
    case 'rejected':
      return 'bg-red-100 text-red-700'
    case 'cancelled':
      return 'bg-slate-100 text-slate-600'
    default:
      return 'bg-amber-100 text-amber-700'
  }
}

export default function LeavePage() {
  const { user, logout } = useAuth()
  const navigate = useNavigate()

  const [requests, setRequests] = useState<LeaveRequest[]>([])
  const [count, setCount] = useState(0)
  const [loading, setLoading] = useState(true)
  const [submitting, setSubmitting] = useState(false)
  const [cancellingId, setCancellingId] = useState<number | null>(null)

  const [leaveType, setLeaveType] = useState<LeaveType>('annual')
  const [startDate, setStartDate] = useState('')
  const [endDate, setEndDate] = useState('')
  const [reason, setReason] = useState('')

  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const loadRequests = useCallback(async () => {
    setLoading(true)
    setError('')

    try {
      const history = await getMyLeaveRequests()
      setRequests(history.results)
      setCount(history.count)
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadRequests()
    }, 0)
    return () => window.clearTimeout(timer)
  }, [loadRequests])

  async function handleSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    setError('')
    setSuccess('')

    if (endDate < startDate) {
      setError('End date cannot be earlier than start date.')
      return
    }

    setSubmitting(true)

    try {
      const response = await submitLeaveRequest({
        leave_type: leaveType,
        start_date: startDate,
        end_date: endDate,
        reason,
      })

      setSuccess(response.message)
      setStartDate('')
      setEndDate('')
      setReason('')

      await loadRequests()
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setSubmitting(false)
    }
  }

  async function handleCancel(id: number) {
    setError('')
    setSuccess('')
    setCancellingId(id)

    try {
      const response = await cancelLeaveRequest(id)
      setSuccess(response.message)
      await loadRequests()
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setCancellingId(null)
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
            Leave Management
          </h1>
          <p className="mt-2 text-slate-500">
            Welcome, {user?.name || 'Employee'}. Submit and track your leave
            requests.
          </p>
        </div>

        <section className="mb-6 grid gap-5 sm:grid-cols-2">
          <article className="rounded-2xl border border-slate-200 bg-white p-6">
            <div className="flex items-center gap-3">
              <div className="rounded-xl bg-blue-50 p-3 text-blue-600">
                <CalendarDays size={23} />
              </div>
              <div>
                <p className="text-sm text-slate-500">Total leave requests</p>
                <p className="mt-1 text-3xl font-bold text-slate-900">
                  {count}
                </p>
              </div>
            </div>
          </article>

          <article className="rounded-2xl border border-slate-200 bg-white p-6">
            <div className="flex items-center gap-3">
              <div className="rounded-xl bg-amber-50 p-3 text-amber-600">
                <CalendarDays size={23} />
              </div>
              <div>
                <p className="text-sm text-slate-500">Pending requests</p>
                <p className="mt-1 text-3xl font-bold text-slate-900">
                  {requests.filter((request) => request.status === 'pending').length}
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

        <section className="mb-6 rounded-2xl border border-slate-200 bg-white p-6">
          <div className="mb-6">
            <h2 className="text-lg font-bold text-slate-900">
              Submit a leave request
            </h2>
            <p className="mt-1 text-sm text-slate-500">
              Complete the form to request time off.
            </p>
          </div>

          <form onSubmit={handleSubmit} className="space-y-5">
            <div>
              <label
                htmlFor="leave-type"
                className="mb-2 block text-sm font-medium text-slate-700"
              >
                Leave type
              </label>
              <select
                id="leave-type"
                value={leaveType}
                onChange={(event) => setLeaveType(event.target.value as LeaveType)}
                className="w-full rounded-lg border border-slate-300 bg-white px-4 py-3 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
              >
                <option value="annual">Annual leave</option>
                <option value="sick">Sick leave</option>
                <option value="unpaid">Unpaid leave</option>
                <option value="other">Other</option>
              </select>
            </div>

            <div className="grid gap-5 sm:grid-cols-2">
              <div>
                <label
                  htmlFor="start-date"
                  className="mb-2 block text-sm font-medium text-slate-700"
                >
                  Start date
                </label>
                <input
                  id="start-date"
                  type="date"
                  value={startDate}
                  onChange={(event) => setStartDate(event.target.value)}
                  required
                  className="w-full rounded-lg border border-slate-300 px-4 py-3 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
                />
              </div>

              <div>
                <label
                  htmlFor="end-date"
                  className="mb-2 block text-sm font-medium text-slate-700"
                >
                  End date
                </label>
                <input
                  id="end-date"
                  type="date"
                  value={endDate}
                  min={startDate || undefined}
                  onChange={(event) => setEndDate(event.target.value)}
                  required
                  className="w-full rounded-lg border border-slate-300 px-4 py-3 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
                />
              </div>
            </div>

            <div>
              <label
                htmlFor="reason"
                className="mb-2 block text-sm font-medium text-slate-700"
              >
                Reason
              </label>
              <textarea
                id="reason"
                value={reason}
                onChange={(event) => setReason(event.target.value)}
                required
                rows={4}
                placeholder="Explain why you need leave..."
                className="w-full resize-y rounded-lg border border-slate-300 px-4 py-3 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
              />
            </div>

            <button
              type="submit"
              disabled={submitting}
              className="flex items-center gap-2 rounded-lg bg-blue-600 px-5 py-3 text-sm font-semibold text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
            >
              <Send size={16} />
              {submitting ? 'Submitting...' : 'Submit leave request'}
            </button>
          </form>
        </section>

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-200 px-6 py-5">
            <div>
              <h2 className="text-lg font-bold text-slate-900">
                My leave requests
              </h2>
              <p className="mt-1 text-sm text-slate-500">
                Review your request history and approval status.
              </p>
            </div>

            <button
              onClick={() => void loadRequests()}
              disabled={loading}
              className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-blue-600 hover:bg-blue-50 disabled:opacity-50"
            >
              <RefreshCw size={16} />
              Refresh
            </button>
          </div>

          {loading ? (
            <div className="p-10 text-center text-sm text-slate-500">
              Loading leave requests...
            </div>
          ) : requests.length === 0 ? (
            <div className="p-10 text-center text-sm text-slate-500">
              You haven't submitted any leave requests yet.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase tracking-wide text-slate-500">
                  <tr>
                    <th className="px-6 py-4">Type</th>
                    <th className="px-6 py-4">Start date</th>
                    <th className="px-6 py-4">End date</th>
                    <th className="px-6 py-4">Reason</th>
                    <th className="px-6 py-4">Status</th>
                    <th className="px-6 py-4">Admin comment</th>
                    <th className="px-6 py-4">Action</th>
                  </tr>
                </thead>

                <tbody className="divide-y divide-slate-100">
                  {requests.map((request) => (
                    <tr key={request.id} className="hover:bg-slate-50">
                      <td className="whitespace-nowrap px-6 py-4 font-medium capitalize text-slate-800">
                        {request.leave_type}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatDate(request.start_date)}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatDate(request.end_date)}
                      </td>
                      <td className="min-w-48 px-6 py-4 text-slate-600">
                        {request.reason}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4">
                        <span
                          className={`rounded-full px-3 py-1 text-xs font-semibold capitalize ${statusStyle(request.status)}`}
                        >
                          {request.status}
                        </span>
                      </td>
                      <td className="min-w-40 px-6 py-4 text-slate-600">
                        {request.admin_comment || '—'}
                      </td>
                      <td className="whitespace-nowrap px-6 py-4">
                        {request.status === 'pending' && (
                          <button
                            onClick={() => void handleCancel(request.id)}
                            disabled={cancellingId === request.id}
                            className="flex items-center gap-1 text-sm font-medium text-red-600 hover:text-red-700 disabled:opacity-50"
                          >
                            <XCircle size={16} />
                            {cancellingId === request.id ? 'Cancelling...' : 'Cancel'}
                          </button>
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

import { useCallback, useEffect, useState, type FormEvent } from 'react'
import {
  ArrowLeft,
  CheckCircle,
  ChevronLeft,
  ChevronRight,
  Clock,
  LogOut,
  RefreshCw,
  XCircle,
} from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import {
  getAdminLeaveRequests,
  reviewLeaveRequest,
  type AdminLeaveRequest,
} from '../../api/adminLeave'
import type { LeaveStatus } from '../../api/leave'
import { useAuth } from '../../context/useAuth'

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
          errors?: Record<string, string[]>
        }
      }
    }).response

    const errors = response?.data?.errors

    if (errors) {
      const firstError = Object.values(errors).flat()[0]
      if (firstError) return firstError
    }

    if (response?.data?.message) return response.data.message
  }

  return 'Something went wrong. Please try again.'
}

function formatDate(value: string) {
  return new Date(`${value}T00:00:00`).toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
  })
}

function StatusBadge({ status }: { status: LeaveStatus }) {
  const styles: Record<LeaveStatus, string> = {
    pending: 'bg-amber-100 text-amber-700',
    approved: 'bg-emerald-100 text-emerald-700',
    rejected: 'bg-red-100 text-red-700',
    cancelled: 'bg-slate-100 text-slate-600',
  }

  return (
    <span className={`inline-flex rounded-full px-3 py-1 text-xs font-semibold capitalize ${styles[status]}`}>
      {status}
    </span>
  )
}

export default function AdminLeaveRequestsPage() {
  const { user, logout } = useAuth()
  const navigate = useNavigate()

  const [requests, setRequests] = useState<AdminLeaveRequest[]>([])
  const [count, setCount] = useState(0)
  const [page, setPage] = useState(1)
  const [hasNext, setHasNext] = useState(false)
  const [hasPrevious, setHasPrevious] = useState(false)

  const [statusFilter, setStatusFilter] = useState<LeaveStatus | ''>('pending')
  const [employeeFilter, setEmployeeFilter] = useState('')
  const [startDate, setStartDate] = useState('')
  const [endDate, setEndDate] = useState('')

  const [comments, setComments] = useState<Record<number, string>>({})
  const [loading, setLoading] = useState(true)
  const [reviewingId, setReviewingId] = useState<number | null>(null)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const activeFilters = {
    status: statusFilter,
    employee_id: employeeFilter,
    start_date: startDate,
    end_date: endDate,
  }

  const loadRequests = useCallback(async (
    targetPage: number,
    filters: {
      status: LeaveStatus | ''
      employee_id: string
      start_date: string
      end_date: string
    },
  ) => {
    setLoading(true)
    setError('')

    try {
      const data = await getAdminLeaveRequests({
        ...filters,
        page: targetPage,
      })

      setRequests(data.results)
      setCount(data.count)
      setHasNext(Boolean(data.next))
      setHasPrevious(Boolean(data.previous))
      setPage(targetPage)
    } catch (err) {
      setError(getErrorMessage(err))
      setRequests([])
      setCount(0)
      setHasNext(false)
      setHasPrevious(false)
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadRequests(1, {
        status: 'pending',
        employee_id: '',
        start_date: '',
        end_date: '',
      })
    }, 0)
    return () => window.clearTimeout(timer)
  }, [loadRequests])

  async function handleFilterSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    setSuccess('')
    await loadRequests(1, activeFilters)
  }

  async function handleReview(
    request: AdminLeaveRequest,
    newStatus: 'approved' | 'rejected',
  ) {
    const comment = comments[request.id] || ''

    if (comment.length > 1000) {
      setError('Admin comment cannot exceed 1000 characters.')
      return
    }

    const action = newStatus === 'approved' ? 'approve' : 'reject'

    if (!window.confirm(`Are you sure you want to ${action} this leave request from ${request.employee.name}?`)) {
      return
    }

    setReviewingId(request.id)
    setError('')
    setSuccess('')

    try {
      const result = await reviewLeaveRequest(
        request.id,
        newStatus,
        comment,
      )

      setSuccess(result.message)
      await loadRequests(page, activeFilters)
    } catch (err) {
      setError(getErrorMessage(err))
    } finally {
      setReviewingId(null)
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
            <Clock size={22} />
          </div>
          <span className="text-xl font-bold text-slate-900">WorkSync</span>
          <span className="hidden rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700 sm:inline-flex">
            Admin
          </span>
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
          onClick={() => navigate('/admin')}
          className="mb-6 flex items-center gap-2 text-sm font-medium text-slate-500 hover:text-blue-600"
        >
          <ArrowLeft size={17} />
          Back to dashboard
        </button>

        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">ADMIN WORKSPACE</p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            Leave Management
          </h1>
          <p className="mt-2 text-slate-500">
            Welcome, {user?.name || 'Administrator'}. Review and manage employee leave requests.
          </p>
        </div>

        <section className="mb-6 grid gap-5 sm:grid-cols-2">
          <article className="rounded-2xl border border-slate-200 bg-white p-5">
            <p className="text-sm font-medium text-slate-500">Total matching requests</p>
            <p className="mt-3 text-3xl font-bold text-slate-900">
              {loading ? '—' : count}
            </p>
          </article>

          <article className="rounded-2xl border border-slate-200 bg-white p-5">
            <p className="text-sm font-medium text-slate-500">Requests on this page</p>
            <p className="mt-3 text-3xl font-bold text-slate-900">
              {loading ? '—' : requests.length}
            </p>
          </article>
        </section>

        <form
          onSubmit={handleFilterSubmit}
          className="mb-6 rounded-2xl border border-slate-200 bg-white p-6"
        >
          <h2 className="text-lg font-bold text-slate-900">Filter requests</h2>

          <div className="mt-5 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <label className="text-sm font-medium text-slate-700">
              Status
              <select
                value={statusFilter}
                onChange={(event) => setStatusFilter(event.target.value as LeaveStatus | '')}
                className="mt-2 w-full rounded-lg border border-slate-300 bg-white px-3 py-2.5"
              >
                <option value="">All statuses</option>
                <option value="pending">Pending</option>
                <option value="approved">Approved</option>
                <option value="rejected">Rejected</option>
                <option value="cancelled">Cancelled</option>
              </select>
            </label>

            <label className="text-sm font-medium text-slate-700">
              Employee ID
              <input
                type="number"
                min="1"
                value={employeeFilter}
                onChange={(event) => setEmployeeFilter(event.target.value)}
                placeholder="Any employee"
                className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5"
              />
            </label>

            <label className="text-sm font-medium text-slate-700">
              Start date
              <input
                type="date"
                value={startDate}
                onChange={(event) => setStartDate(event.target.value)}
                className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5"
              />
            </label>

            <label className="text-sm font-medium text-slate-700">
              End date
              <input
                type="date"
                value={endDate}
                onChange={(event) => setEndDate(event.target.value)}
                className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5"
              />
            </label>
          </div>

          <div className="mt-5 flex flex-wrap gap-3">
            <button
              type="submit"
              disabled={loading}
              className="rounded-lg bg-blue-600 px-5 py-2.5 text-sm font-semibold text-white hover:bg-blue-700 disabled:opacity-50"
            >
              Apply filters
            </button>

            <button
              type="button"
              onClick={() => {
                setStatusFilter('')
                setEmployeeFilter('')
                setStartDate('')
                setEndDate('')
                setSuccess('')
                void getAdminLeaveRequests({ page: 1 }).then((data) => {
                  setRequests(data.results)
                  setCount(data.count)
                  setHasNext(Boolean(data.next))
                  setHasPrevious(Boolean(data.previous))
                  setPage(1)
                  setError('')
                }).catch((err) => setError(getErrorMessage(err)))
              }}
              className="rounded-lg border border-slate-300 px-5 py-2.5 text-sm font-semibold text-slate-600 hover:bg-slate-50"
            >
              Clear filters
            </button>

            <button
              type="button"
              onClick={() => void loadRequests(page, activeFilters)}
              disabled={loading}
              className="flex items-center gap-2 rounded-lg border border-slate-300 px-5 py-2.5 text-sm font-semibold text-slate-600 hover:bg-slate-50 disabled:opacity-50"
            >
              <RefreshCw size={16} />
              Refresh
            </button>
          </div>
        </form>

        {error && (
          <div role="alert" className="mb-5 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        {success && (
          <div role="status" className="mb-5 rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-sm text-emerald-700">
            {success}
          </div>
        )}

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-200 p-6">
            <div>
              <h2 className="text-lg font-bold text-slate-900">Employee leave requests</h2>
              <p className="mt-1 text-sm text-slate-500">
                Approve or reject pending requests.
              </p>
            </div>
          </div>

          {loading ? (
            <div className="p-12 text-center text-slate-500">
              Loading leave requests...
            </div>
          ) : requests.length === 0 ? (
            <div className="p-12 text-center text-slate-500">
              No leave requests found.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full min-w-[1100px] text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                  <tr>
                    <th className="px-5 py-4">Employee</th>
                    <th className="px-5 py-4">Leave type</th>
                    <th className="px-5 py-4">Dates</th>
                    <th className="px-5 py-4">Reason</th>
                    <th className="px-5 py-4">Status</th>
                    <th className="px-5 py-4">Admin comment</th>
                    <th className="px-5 py-4">Actions</th>
                  </tr>
                </thead>

                <tbody className="divide-y divide-slate-100">
                  {requests.map((request) => (
                    <tr key={request.id} className="align-top hover:bg-slate-50/70">
                      <td className="px-5 py-5">
                        <p className="font-semibold text-slate-900">{request.employee.name}</p>
                        <p className="mt-1 text-xs text-slate-500">{request.employee.email}</p>
                        <p className="mt-1 text-xs text-slate-400">ID: {request.employee.id}</p>
                      </td>

                      <td className="px-5 py-5 capitalize text-slate-700">
                        {request.leave_type}
                      </td>

                      <td className="whitespace-nowrap px-5 py-5 text-slate-600">
                        <p>{formatDate(request.start_date)}</p>
                        <p className="mt-1">to {formatDate(request.end_date)}</p>
                      </td>

                      <td className="max-w-52 px-5 py-5 text-slate-600">
                        {request.reason}
                      </td>

                      <td className="px-5 py-5">
                        <StatusBadge status={request.status} />
                      </td>

                      <td className="min-w-56 px-5 py-5">
                        {request.status === 'pending' ? (
                          <>
                            <textarea
                              value={comments[request.id] ?? ''}
                              onChange={(event) => setComments((previous) => ({
                                ...previous,
                                [request.id]: event.target.value,
                              }))}
                              maxLength={1000}
                              rows={2}
                              placeholder="Optional comment..."
                              className="w-full rounded-lg border border-slate-300 p-2 text-sm"
                            />
                            <p className="mt-1 text-right text-xs text-slate-400">
                              {(comments[request.id] ?? '').length}/1000
                            </p>
                          </>
                        ) : (
                          <span className="text-slate-500">
                            {request.admin_comment || '—'}
                          </span>
                        )}
                      </td>

                      <td className="px-5 py-5">
                        {request.status === 'pending' ? (
                          <div className="flex flex-col gap-2">
                            <button
                              onClick={() => void handleReview(request, 'approved')}
                              disabled={reviewingId !== null}
                              className="flex items-center justify-center gap-2 rounded-lg bg-emerald-600 px-3 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:opacity-50"
                            >
                              <CheckCircle size={15} />
                              {reviewingId === request.id ? 'Processing...' : 'Approve'}
                            </button>

                            <button
                              onClick={() => void handleReview(request, 'rejected')}
                              disabled={reviewingId !== null}
                              className="flex items-center justify-center gap-2 rounded-lg bg-red-600 px-3 py-2 text-xs font-semibold text-white hover:bg-red-700 disabled:opacity-50"
                            >
                              <XCircle size={15} />
                              Reject
                            </button>
                          </div>
                        ) : (
                          <span className="text-xs text-slate-400">Reviewed</span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          <div className="flex items-center justify-between border-t border-slate-200 p-5">
            <p className="text-sm text-slate-500">
              Page {page} · {count} matching requests
            </p>

            <div className="flex gap-2">
              <button
                onClick={() => void loadRequests(page - 1, activeFilters)}
                disabled={!hasPrevious || loading}
                className="flex items-center gap-1 rounded-lg border border-slate-300 px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-50 disabled:opacity-40"
              >
                <ChevronLeft size={16} />
                Previous
              </button>

              <button
                onClick={() => void loadRequests(page + 1, activeFilters)}
                disabled={!hasNext || loading}
                className="flex items-center gap-1 rounded-lg border border-slate-300 px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-50 disabled:opacity-40"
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

import { useCallback, useEffect, useState } from 'react'
import { ArrowLeft, Clock3, RefreshCw, Users } from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import {
  getAdminAttendance,
  type AdminAttendanceRecord,
} from '../../api/adminAttendance'

interface Filters {
  employee_id: string
  start_date: string
  end_date: string
}

const emptyFilters: Filters = {
  employee_id: '',
  start_date: '',
  end_date: '',
}

function formatDateTime(value: string | null) {
  if (!value) return '—'

  return new Intl.DateTimeFormat('en-GB', {
    dateStyle: 'medium',
    timeStyle: 'short',
  }).format(new Date(value))
}

function getErrorMessage(error: unknown) {
  const response = (
    error as {
      response?: {
        data?: {
          message?: string
          errors?: Record<string, string[]>
        }
      }
    }
  )?.response?.data

  if (response?.errors) {
    const firstError = Object.values(response.errors)[0]?.[0]
    if (firstError) return firstError
  }

  return response?.message || 'Unable to load attendance records. Please try again.'
}

export default function AdminAttendancePage() {
  const navigate = useNavigate()

  const [records, setRecords] = useState<AdminAttendanceRecord[]>([])
  const [total, setTotal] = useState(0)
  const [page, setPage] = useState(1)
  const [hasNext, setHasNext] = useState(false)
  const [hasPrevious, setHasPrevious] = useState(false)

  const [filters, setFilters] = useState<Filters>(emptyFilters)
  const [appliedFilters, setAppliedFilters] = useState<Filters>(emptyFilters)

  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const loadAttendance = useCallback(async () => {
    setLoading(true)
    setError('')

    try {
      const result = await getAdminAttendance({
        ...appliedFilters,
        page,
      })

      setRecords(result.results)
      setTotal(result.count)
      setHasNext(Boolean(result.next))
      setHasPrevious(Boolean(result.previous))
    } catch (err) {
      setError(getErrorMessage(err))
      setRecords([])
      setTotal(0)
      setHasNext(false)
      setHasPrevious(false)
    } finally {
      setLoading(false)
    }
  }, [appliedFilters, page])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadAttendance()
    }, 0)
    return () => window.clearTimeout(timer)
  }, [loadAttendance])

  function applyFilters(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()

    if (
      filters.start_date &&
      filters.end_date &&
      filters.start_date > filters.end_date
    ) {
      setError('Start date cannot be later than end date.')
      return
    }

    setPage(1)
    setAppliedFilters({ ...filters })
  }

  function clearFilters() {
    setFilters(emptyFilters)
    setAppliedFilters(emptyFilters)
    setPage(1)
  }

  return (
    <main className="min-h-screen bg-slate-50">
      <header className="flex items-center justify-between border-b border-slate-200 bg-white px-6 py-5">
        <div>
          <span className="text-xl font-bold text-slate-900">WorkSync</span>
          <span className="ml-3 rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700">
            Admin
          </span>
        </div>

        <button
          onClick={() => navigate('/admin')}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-slate-600 hover:bg-slate-100"
        >
          <ArrowLeft size={17} />
          Back to dashboard
        </button>
      </header>

      <div className="mx-auto max-w-7xl p-6 md:p-10">
        <div className="mb-8">
          <p className="text-sm font-medium text-blue-600">ADMIN WORKSPACE</p>
          <h1 className="mt-2 text-3xl font-bold text-slate-900">
            Attendance Management
          </h1>
          <p className="mt-2 text-slate-500">
            Review and filter employee attendance records.
          </p>
        </div>

        <section className="mb-6 grid gap-5 sm:grid-cols-2">
          <article className="rounded-2xl border border-slate-200 bg-white p-5">
            <div className="flex items-center justify-between">
              <p className="text-sm font-medium text-slate-500">
                Total attendance records
              </p>
              <div className="rounded-xl bg-blue-50 p-2.5 text-blue-600">
                <Clock3 size={21} />
              </div>
            </div>
            <p className="mt-5 text-3xl font-bold text-slate-900">
              {loading ? '—' : total}
            </p>
          </article>

          <article className="rounded-2xl border border-slate-200 bg-white p-5">
            <div className="flex items-center justify-between">
              <p className="text-sm font-medium text-slate-500">
                Records on this page
              </p>
              <div className="rounded-xl bg-violet-50 p-2.5 text-violet-600">
                <Users size={21} />
              </div>
            </div>
            <p className="mt-5 text-3xl font-bold text-slate-900">
              {loading ? '—' : records.length}
            </p>
          </article>
        </section>

        <section className="mb-6 rounded-2xl border border-slate-200 bg-white p-6">
          <h2 className="text-lg font-bold text-slate-900">
            Filter attendance
          </h2>

          <form onSubmit={applyFilters}>
            <div className="mt-5 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
              <label className="text-sm font-medium text-slate-700">
                Employee ID
                <input
                  type="number"
                  min="1"
                  value={filters.employee_id}
                  onChange={(event) =>
                    setFilters({ ...filters, employee_id: event.target.value })
                  }
                  placeholder="Enter employee ID"
                  className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5 font-normal outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
                />
              </label>

              <label className="text-sm font-medium text-slate-700">
                Start date
                <input
                  type="date"
                  value={filters.start_date}
                  onChange={(event) =>
                    setFilters({ ...filters, start_date: event.target.value })
                  }
                  className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5 font-normal outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
                />
              </label>

              <label className="text-sm font-medium text-slate-700">
                End date
                <input
                  type="date"
                  value={filters.end_date}
                  onChange={(event) =>
                    setFilters({ ...filters, end_date: event.target.value })
                  }
                  className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2.5 font-normal outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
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
                onClick={clearFilters}
                className="rounded-lg border border-slate-300 px-5 py-2.5 text-sm font-semibold text-slate-700 hover:bg-slate-50"
              >
                Clear filters
              </button>

              <button
                type="button"
                onClick={() => void loadAttendance()}
                disabled={loading}
                className="flex items-center gap-2 rounded-lg border border-slate-300 px-5 py-2.5 text-sm font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
              >
                <RefreshCw size={16} />
                Refresh
              </button>
            </div>
          </form>
        </section>

        <section className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          <div className="border-b border-slate-200 p-6">
            <h2 className="text-lg font-bold text-slate-900">
              Employee attendance records
            </h2>
            <p className="mt-1 text-sm text-slate-500">
              Attendance history across all employees.
            </p>
          </div>

          {error && (
            <div
              role="alert"
              className="m-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700"
            >
              {error}
            </div>
          )}

          {loading ? (
            <div className="p-10 text-center text-sm text-slate-500">
              Loading attendance records...
            </div>
          ) : records.length === 0 ? (
            <div className="p-10 text-center text-sm text-slate-500">
              No attendance records found.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                  <tr>
                    <th className="px-6 py-4 font-semibold">Employee</th>
                    <th className="px-6 py-4 font-semibold">Employee ID</th>
                    <th className="px-6 py-4 font-semibold">Clock in</th>
                    <th className="px-6 py-4 font-semibold">Clock out</th>
                    <th className="px-6 py-4 font-semibold">Status</th>
                  </tr>
                </thead>

                <tbody className="divide-y divide-slate-100">
                  {records.map((record) => (
                    <tr key={record.id} className="hover:bg-slate-50">
                      <td className="px-6 py-4">
                        <p className="font-semibold text-slate-900">
                          {record.employee.name}
                        </p>
                        <p className="mt-1 text-xs text-slate-500">
                          {record.employee.email}
                        </p>
                      </td>

                      <td className="px-6 py-4 text-slate-600">
                        #{record.employee.id}
                      </td>

                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatDateTime(record.clock_in)}
                      </td>

                      <td className="whitespace-nowrap px-6 py-4 text-slate-600">
                        {formatDateTime(record.clock_out)}
                      </td>

                      <td className="px-6 py-4">
                        <span
                          className={`rounded-full px-3 py-1 text-xs font-semibold ${
                            record.clock_out
                              ? 'bg-emerald-50 text-emerald-700'
                              : 'bg-amber-50 text-amber-700'
                          }`}
                        >
                          {record.clock_out ? 'Completed' : 'Active'}
                        </span>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          <div className="flex items-center justify-between border-t border-slate-200 px-6 py-4">
            <p className="text-sm text-slate-500">
              Page {page} · {total} matching records
            </p>

            <div className="flex gap-2">
              <button
                onClick={() => setPage((current) => current - 1)}
                disabled={!hasPrevious || loading}
                className="rounded-lg border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-40"
              >
                Previous
              </button>

              <button
                onClick={() => setPage((current) => current + 1)}
                disabled={!hasNext || loading}
                className="rounded-lg border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-40"
              >
                Next
              </button>
            </div>
          </div>
        </section>
      </div>
    </main>
  )
}

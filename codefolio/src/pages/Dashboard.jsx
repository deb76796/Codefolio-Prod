import { useEffect, useMemo, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import ActivityFeed from '../components/ActivityFeed'
import BookingCard from '../components/BookingCard'
import CheckInPass from '../components/CheckInPass'
import ProjectModal from '../components/ProjectModal'
import * as api from '../services/api'
import FillingFast from '../components/FillingFast'
import { LiveIndicator, LiveNumber } from '../components/LiveBits'
import NextUpCard from '../components/NextUpCard'
import { ConfirmDialog } from '../components/Modal'
import Icon from '../components/Icon'
import { Button, EmptyState, ErrorState, Segmented } from '../components/ui'
import { useAuth } from '../context/AuthContext'
import { useData } from '../context/DataContext'
import { useToast } from '../context/ToastContext'
import { isPast } from '../utils/format'

export default function Dashboard() {
  const { user } = useAuth()
  const { bookings, events, localStatus, loadLocal, cancelBooking, subscribe } = useData()
  const toast = useToast()
  const [tab, setTab] = useState('upcoming')
  const [target, setTarget] = useState(null)
  const [busy, setBusy] = useState(false)
  const [qrFor, setQrFor] = useState(null)
  const [projects, setProjects] = useState([])
  const [projectFor, setProjectFor] = useState(null)
  const [params, setParams] = useSearchParams()
  const [unread, setUnread] = useState(0)

  // Unread hackathon announcements (kept current by the realtime stream).
  useEffect(() => {
    const load = () => api.unreadAnnouncements().then((r) => setUnread(r.total), () => {})
    load()
    return subscribe((type) => (type === 'announcement.published' || type === 'announcement.updated') && load())
  }, [subscribe])

  // Back from GitHub's OAuth screen (?github=connected|error).
  useEffect(() => {
    const g = params.get('github')
    if (!g) return
    toast(
      g === 'connected'
        ? { title: 'GitHub connected', message: 'You can now pick your repositories from your project.' }
        : { title: 'GitHub not connected', message: params.get('reason') === 'expired' ? 'The link expired. Please try again.' : 'GitHub didn’t complete the connection. Please try again.', tone: 'error' },
    )
    setParams({}, { replace: true })
  }, [params, setParams, toast])

  const mine = useMemo(() => bookings.filter((b) => b.userId === user.id), [bookings, user.id])
  const eventById = useMemo(() => Object.fromEntries(events.map((e) => [e.id, e])), [events])

  // Hackathon projects the member is part of (only fetched if they have an approved hackathon ticket).
  const hasHackathon = mine.some((b) => b.event?.category === 'hackathon' && ['Confirmed', 'Attended'].includes(b.status))
  useEffect(() => {
    if (!hasHackathon) return
    api.myProjects().then(setProjects, () => setProjects([]))
  }, [hasHackathon])
  const projectOf = (b) => projects.find((p) => p.eventId === b.eventId)

  const groups = useMemo(() => {
    const upcoming = []
    const past = []
    const cancelled = []
    for (const b of mine) {
      if (['Cancelled', 'Rejected', 'Removed'].includes(b.status)) cancelled.push(b)
      else if (isPast(b.event.date) || b.status === 'Attended') past.push(b)
      else upcoming.push(b)
    }
    upcoming.sort((a, b) => (a.event.date + a.event.time).localeCompare(b.event.date + b.event.time))
    return { upcoming, past, cancelled }
  }, [mine])

  const stats = useMemo(() => {
    const active = mine.filter((b) => b.status === 'Confirmed' || b.status === 'Attended')
    return [
      { label: 'Upcoming', value: groups.upcoming.length, icon: 'calendar', tone: 'indigo' },
      { label: 'Total Booked', value: active.length, icon: 'ticket', tone: 'saffron' },
      { label: 'Cities', value: new Set(active.map((b) => b.event.city)).size, icon: 'pin', tone: 'coral' },
      { label: 'Hackathons Attended', value: groups.past.filter((b) => b.event.category === 'hackathon' && b.status !== 'Pending').length, icon: 'trophy', tone: 'green' },
    ]
  }, [mine, groups])

  async function confirmCancel() {
    setBusy(true)
    try {
      const wasPending = target.status === 'Pending'
      const b = await cancelBooking(target.id)
      toast(
        wasPending
          ? { title: 'Request withdrawn', message: `${b.bookingId}: the organizer won't review it now.`, tone: 'info' }
          : { title: 'Booking cancelled', message: `${b.bookingId}: your ${b.seats > 1 ? 'seats have' : 'seat has'} been released.`, tone: 'info' },
      )
      setTarget(null)
    } catch (e) {
      toast({ title: "Couldn't cancel", message: e.message, tone: 'error' })
    } finally {
      setBusy(false)
    }
  }

  const list = groups[tab]
  // The next event that's still going ahead (organizer hasn't cancelled it).
  const next = groups.upcoming.find((b) => b.status === 'Confirmed' && eventById[b.eventId]?.status !== 'Cancelled')

  return (
    <div className="container page-pad">
      <header className="dash-head">
        <div>
          <p className="eyebrow">{user.role === 'JUDGE' ? 'Judge & Participant dashboard' : user.role === 'HOST' ? 'Host & Participant dashboard' : 'Participant dashboard'}</p>
          <h1>Welcome back, {user.name.split(' ')[0]}!</h1>
          <p className="muted">Here are your upcoming developer events.</p>
        </div>
        <div className="dash-head__actions">
          <LiveIndicator />
          {(user.isHost || user.role === 'HOST') && (
            <Button to="/admin" variant="secondary" icon="grid">
              Host Panel
            </Button>
          )}
          {(user.isAdmin || user.role === 'ADMIN') && (
            <Button to="/admin" variant="secondary" icon="shield">
              Admin Panel
            </Button>
          )}
          {(user.isJudge || user.role === 'JUDGE') && (
            <Button to="/judge/dashboard" variant="secondary" icon="bar">
              Judge Dashboard
            </Button>
          )}
          <Button to="/hackathons/communication" variant="secondary" icon="radio">
            Updates{unread ? ` (${unread})` : ''}
          </Button>
          <Button to="/hackathons/chat" variant="secondary" icon="users">
            Participant chat
          </Button>
          <Button to="/team-matcher" variant="secondary" icon="users">
            Team Matcher
          </Button>
          <Button to="/events" icon="search">
            Find events
          </Button>
        </div>
      </header>

      <div className="kpis">
        {stats.map((s) => (
          <div key={s.label} className={`kpi kpi--${s.tone}`}>
            <span className="kpi__icon" aria-hidden="true">
              <Icon name={s.icon} size={20} />
            </span>
            <strong className="kpi__value">{localStatus.loading ? '–' : <LiveNumber value={s.value} />}</strong>
            <span className="kpi__label">{s.label}</span>
          </div>
        ))}
      </div>

      <div className="dash-grid">
        <div className="dash-main">
          {next && <NextUpCard booking={next} liveEvent={eventById[next.eventId]} />}

          <section aria-labelledby="bookings-h" className="dash-section">
            <div className="section-head section-head--tight">
              <h2 id="bookings-h">My Bookings</h2>
              <Segmented
                label="Booking filter"
                value={tab}
                onChange={setTab}
                options={[
                  { value: 'upcoming', label: 'Upcoming', count: groups.upcoming.length },
                  { value: 'past', label: 'Past', count: groups.past.length },
                  { value: 'cancelled', label: 'Closed', count: groups.cancelled.length },
                ]}
              />
            </div>

            {localStatus.error ? (
              <ErrorState message={localStatus.error} onRetry={loadLocal} />
            ) : localStatus.loading ? (
              <div className="booking-list">
                {[0, 1].map((i) => (
                  <div key={i} className="skeleton" style={{ height: 150, borderRadius: 20 }} />
                ))}
              </div>
            ) : list.length ? (
              <div className="booking-list">
                {list.map((b) => (
                  <BookingCard
                    key={b.id}
                    booking={b}
                    liveEvent={eventById[b.eventId]}
                    onCancel={setTarget}
                    onShowQr={setQrFor}
                    project={projectOf(b)}
                    onProject={setProjectFor}
                  />
                ))}
              </div>
            ) : tab === 'upcoming' ? (
              <EmptyState
                icon="ticket"
                title="No bookings yet"
                message="Your next developer event is waiting for you."
                action={
                  <Button to="/events" iconRight="arrowRight">
                    Explore Events
                  </Button>
                }
              />
            ) : (
              <EmptyState icon="calendar" title={`No ${tab === 'cancelled' ? 'closed' : tab} bookings`} message="Nothing to show here yet." />
            )}
          </section>
        </div>

        <aside className="dash-aside" aria-label="Live updates">
          <ActivityFeed />
          <FillingFast />
        </aside>
      </div>

      <ConfirmDialog
        open={Boolean(target)}
        onClose={() => setTarget(null)}
        onConfirm={confirmCancel}
        busy={busy}
        title={target?.status === 'Pending' ? 'Withdraw this request?' : 'Cancel this booking?'}
        confirmLabel={target?.status === 'Pending' ? 'Withdraw Request' : 'Cancel Booking'}
        message={
          target &&
          (target.status === 'Pending' ? (
            <>
              <p>
                You&apos;re about to withdraw your application to <strong>{target.event.title}</strong> ({target.bookingId}).
              </p>
              <p className="muted">The organizer won&apos;t see it anymore. You can apply again later.</p>
            </>
          ) : (
            <>
              <p>
                You&apos;re about to cancel <strong>{target.event.title}</strong> ({target.bookingId}).
              </p>
              <p className="muted">
                Your {target.seats > 1 ? `${target.seats} seats` : 'seat'} will be released to other attendees. You can book again later if seats
                are still available.
              </p>
            </>
          ))
        }
      />
      <CheckInPass booking={qrFor} open={Boolean(qrFor)} onClose={() => setQrFor(null)} />
      {projectFor && (
        <ProjectModal
          booking={projectFor}
          project={projectOf(projectFor)}
          onClose={() => setProjectFor(null)}
          onSaved={(p) => {
            setProjects((list) => [p, ...list.filter((x) => x.id !== p.id)])
            setProjectFor(null)
          }}
        />
      )}
    </div>
  )
}

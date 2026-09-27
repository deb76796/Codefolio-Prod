import { Navigate, useLocation } from 'react-router-dom'
import { useAuth } from '../context/AuthContext'
import { rememberNext } from '../services/supabase'
import { EmptyState, Button } from './ui'

export function PageSpinner() {
  return (
    <div className="page-loading" aria-busy="true">
      <span className="spinner spinner--lg" aria-hidden="true" />
    </div>
  )
}

// role: 'organizer' / 'host' = approved hosts (and platform admins); 'admin' = platform admins; 'judge' = approved judges.
const allowed = (user, role) => {
  if (!role) return true
  const r = String(role).toUpperCase()
  if (r === 'ADMIN') return Boolean(user.isAdmin || user.role === 'ADMIN')
  if (r === 'JUDGE') return Boolean(user.isJudge || user.role === 'JUDGE')
  if (r === 'ORGANIZER' || r === 'HOST') return Boolean(user.isHost || user.role === 'HOST' || user.isAdmin || user.role === 'ADMIN' || user.hasApprovedHost)
  if (r === 'PARTICIPANT' || r === 'ATTENDEE') return true
  return user.role === role
}

// Signed in + onboarded (+ optional role). The database enforces access with RLS;
// this decides which screen to show and remembers where the visitor was going.
export default function ProtectedRoute({ role, children }) {
  const { user, ready } = useAuth()
  const location = useLocation()
  const here = location.pathname + location.search

  if (!ready) return <PageSpinner />
  if (!user) {
    rememberNext(here)
    return <Navigate to="/login" replace state={{ from: here }} />
  }
  if (!user.onboarded) {
    rememberNext(here)
    return <Navigate to="/onboarding" replace />
  }
  if (!allowed(user, role) && (role === 'judge' || String(role).toUpperCase() === 'JUDGE')) {
    return (
      <div className="container page-pad">
        <EmptyState
          icon="lock"
          title="Judges only"
          message="The Judge Dashboard is for approved judges. Apply to become a judge in your Profile and an administrator will review your application."
          action={
            <Button to="/judge/apply" iconRight="arrowRight">
              Judge application
            </Button>
          }
        />
      </div>
    )
  }
  if (!allowed(user, role)) {
    const isHostReq = role === 'organizer' || role === 'host' || String(role).toUpperCase() === 'HOST'
    const isAdminReq = role === 'admin' || String(role).toUpperCase() === 'ADMIN'
    return (
      <div className="container page-pad">
        <EmptyState
          icon="lock"
          title={isHostReq ? 'Hosts only' : isAdminReq ? 'Platform admins only' : 'Unauthorized'}
          message={
            isHostReq
              ? 'The Host Panel is for approved event hosts. Apply to host an event from your Profile.'
              : isAdminReq
                ? 'Only Codefolio platform admins can review platform requests.'
                : 'You do not have permission to access this page.'
          }
          action={
            <Button to={isHostReq ? '/host' : '/dashboard'} iconRight="arrowRight">
              {isHostReq ? 'Request host access' : 'Go to Dashboard'}
            </Button>
          }
        />
      </div>
    )
  }
  return children
}

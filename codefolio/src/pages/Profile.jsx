import { Link } from 'react-router-dom'
import Icon from '../components/Icon'
import ProfileForm, { AvatarImage } from '../components/ProfileForm'
import { Badge } from '../components/ui'
import { useAuth } from '../context/AuthContext'
import { useToast } from '../context/ToastContext'
import { formatDateTime } from '../utils/format'

export default function Profile({ embedded }) {
  const { user } = useAuth()
  const toast = useToast()

  return (
    <div className={embedded ? '' : 'container page-pad'}>
      <div className="profile">
        <aside className="profile__card">
          <AvatarImage src={user.avatarUrl} name={user.name} className="avatar--xl" />
          <h1 className="profile__name">{user.name}</h1>
          {user.username && <p className="muted mono-handle">@{user.username}</p>}
          <p className="muted">{user.email}</p>
          {(() => {
            const role = (user.role || '').toUpperCase()
            const isAdm = user.isAdmin || user.platformRole === 'admin' || role === 'ADMIN'
            const isHst = user.isHost || role === 'HOST'
            const isJdg = user.isJudge || role === 'JUDGE'
            const badge = isAdm
              ? { tone: 'saffron', icon: 'shield', label: 'Admin' }
              : isHst
                ? { tone: 'amber', icon: 'grid', label: 'Host' }
                : isJdg
                  ? { tone: 'violet', icon: 'trophy', label: 'Judge' }
                  : { tone: 'indigo', icon: 'ticket', label: 'Participant' }
            return (
              <Badge tone={badge.tone} icon={badge.icon}>
                {badge.label}
              </Badge>
            )
          })()}
          <p className="small muted">Member since {formatDateTime(user.createdAt).split(',')[0]}</p>
          {user.username && (
            <Link to={`/profile/${user.username}`} className="link link--arrow">
              View public profile <Icon name="arrowRight" size={14} />
            </Link>
          )}
          {!user.isAdmin && (
            <Link to={user.isHost ? '/admin' : '/host'} className="link link--arrow">
              {user.isHost ? 'Host Panel' : 'Host events on Codefolio'} <Icon name="arrowRight" size={14} />
            </Link>
          )}
          {!user.isAdmin && (
            <Link to={user.isJudge ? '/judge/dashboard' : '/judge/apply'} className="link link--arrow">
              {user.isJudge ? 'Judge Dashboard' : 'Apply to become a judge'} <Icon name="arrowRight" size={14} />
            </Link>
          )}
          {user.isAdmin && (
            <Link to="/admin" className="link link--arrow">
              Admin Panel <Icon name="arrowRight" size={14} />
            </Link>
          )}
        </aside>
        <div>
          <ProfileForm mode="edit" onSaved={() => toast({ title: 'Profile updated' })} />
        </div>
      </div>
    </div>
  )
}

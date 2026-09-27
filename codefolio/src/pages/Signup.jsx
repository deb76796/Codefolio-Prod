import { useState } from 'react'
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom'
import AuthShell from '../components/AuthShell'
import Icon from '../components/Icon'
import { Button, Input } from '../components/ui'
import { useAuth } from '../context/AuthContext'
import { useToast } from '../context/ToastContext'
import { rememberNext } from '../services/supabase'

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default function Signup() {
  const { signup, user } = useAuth()
  const toast = useToast()
  const navigate = useNavigate()
  const location = useLocation()
  const [form, setForm] = useState({ name: '', email: '', password: '', confirm: '' })
  const [errors, setErrors] = useState({})
  const [formError, setFormError] = useState('')
  const [busy, setBusy] = useState(false)

  if (user && !busy) {
    const dest = !user.onboarded
      ? '/onboarding'
      : user.role === 'ADMIN' || user.role === 'HOST'
        ? '/admin'
        : user.role === 'JUDGE'
          ? '/judge/dashboard'
          : '/dashboard'
    return <Navigate to={dest} replace />
  }

  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value })

  const validate = () => {
    const e = {}
    if (form.name.trim().length < 2) e.name = 'Enter your full name.'
    if (!EMAIL_RE.test(form.email)) e.email = 'Enter a valid email address.'
    if (form.password.length < 8) e.password = 'Use at least 8 characters.'
    if (form.confirm !== form.password) e.confirm = "Passwords don't match."
    setErrors(e)
    return !Object.keys(e).length
  }

  async function submit(ev) {
    ev.preventDefault()
    setFormError('')
    if (!validate()) {
      document.querySelector('[aria-invalid="true"]')?.focus()
      return
    }
    setBusy(true)
    try {
      const u = await signup({ name: form.name.trim(), email: form.email.trim(), password: form.password })
      toast({
        title: 'Welcome to Codefolio! 🎉',
        message: 'Your participant account is ready. Discover events and hackathons.',
      })
      rememberNext(location.state?.from || '/events')
      navigate(u.onboarded ? location.state?.from || '/events' : '/onboarding', { replace: true })
    } catch (e) {
      if (e.fields) {
        setErrors((x) => ({ ...x, ...e.fields }))
      }
      setFormError(e.message)
      setBusy(false)
    }
  }

  return (
    <AuthShell>
      <h1>Join Codefolio</h1>
      <p className="muted">Create your participant account in under a minute.</p>

      <form onSubmit={submit} noValidate className="form-stack">
        {formError && (
          <p className="form-error" role="alert">
            <Icon name="alert" size={16} /> {formError}
          </p>
        )}
        <Input label="Full Name" autoComplete="name" value={form.name} onChange={set('name')} error={errors.name} required />
        <Input label="Email" type="email" autoComplete="email" value={form.email} onChange={set('email')} error={errors.email} required />
        <div className="grid-2">
          <Input label="Password" type="password" autoComplete="new-password" value={form.password} onChange={set('password')} error={errors.password} hint="At least 8 characters" required />
          <Input label="Confirm Password" type="password" autoComplete="new-password" value={form.confirm} onChange={set('confirm')} error={errors.confirm} required />
        </div>

        <Button type="submit" size="lg" className="btn--block" loading={busy}>
          Create Account
        </Button>
      </form>
      <p className="auth-switch">
        Already have an account? <Link to="/login">Login</Link>
      </p>
    </AuthShell>
  )
}

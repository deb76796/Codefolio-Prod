import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'

// All data comes from the Codefolio API (../server, Express + Supabase).
// In dev/preview, /api is proxied to it so the browser stays same-origin.
// In production, either deploy behind the same origin or set VITE_API_URL.
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '')
  Object.assign(process.env, env)

  const supabaseUrl =
    env.VITE_SUPABASE_URL ||
    env.NEXT_PUBLIC_SUPABASE_URL ||
    env.SUPABASE_URL ||
    ''
  const supabaseAnonKey =
    env.VITE_SUPABASE_ANON_KEY ||
    env.NEXT_PUBLIC_SUPABASE_ANON_KEY ||
    env.SUPABASE_ANON_KEY ||
    env.SUPABASE_PUBLISHABLE_KEY ||
    ''

  const proxyTarget = env.API_PROXY_TARGET
  const proxy = proxyTarget
    ? { '/api': { target: proxyTarget, changeOrigin: true } }
    : undefined

  return {
    define: {
      'import.meta.env.VITE_SUPABASE_URL': JSON.stringify(supabaseUrl),
      'import.meta.env.VITE_SUPABASE_ANON_KEY': JSON.stringify(supabaseAnonKey),
    },
    plugins: [
      react(),
      {
        name: 'codefolio-api-dev-server',
        async configureServer(server) {
          if (proxyTarget) return
          try {
            const { createApp } = await import('./api/_src/app.js')
            const apiApp = createApp()
            server.middlewares.use((req, res, next) => {
              if (req.url && (req.url === '/api' || req.url.startsWith('/api/'))) {
                return apiApp(req, res, next)
              }
              next()
            })
          } catch (err) {
            console.warn('[vite] Failed to mount internal API server:', err)
          }
        },
      },
    ],
    server: proxy ? { proxy } : {},
    preview: proxy ? { proxy } : {},
  }
})

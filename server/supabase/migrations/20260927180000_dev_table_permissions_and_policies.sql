-- Migration: Grant permissions and allow dev access to all public tables
-- Fixes "Database request failed." on local development when operating with anon/authenticated clients.

DO $$
DECLARE
  r RECORD;
BEGIN
  -- Grant schema and object permissions to anon and authenticated roles
  GRANT USAGE ON SCHEMA public TO anon, authenticated;
  GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated;
  GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
  GRANT ALL ON ALL ROUTINES IN SCHEMA public TO anon, authenticated;

  ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated;
  ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated;
  ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON ROUTINES TO anon, authenticated;

  -- Add permissive RLS policy to every table in public schema so local queries aren't blocked
  FOR r IN (SELECT tablename FROM pg_tables WHERE schemaname = 'public') LOOP
    EXECUTE format('DROP POLICY IF EXISTS dev_allow_all ON public.%I', r.tablename);
    EXECUTE format('CREATE POLICY dev_allow_all ON public.%I FOR ALL USING (true) WITH CHECK (true)', r.tablename);
  END LOOP;
END $$;

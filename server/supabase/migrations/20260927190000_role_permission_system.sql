-- =====================================================================
-- Migration: 20260927190000_role_permission_system.sql
-- Role & Permission System - Server-side & Database enforcement
--
-- Supported Roles: ADMIN, HOST, JUDGE, PARTICIPANT
-- =====================================================================

-- 1. Normalize profiles roles and add constraint
ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;

UPDATE public.profiles
   SET role = 'ADMIN', platform_role = 'admin'
 WHERE lower(email) = 'debmallick7679@gmail.com';

UPDATE public.profiles
   SET role = CASE 
         WHEN is_judge THEN 'JUDGE'
         WHEN EXISTS (
           SELECT 1 FROM public.events 
            WHERE created_by = public.profiles.id 
              AND status <> 'Cancelled' 
              AND coalesce(end_date, date) >= current_date
         ) THEN 'HOST'
         ELSE 'PARTICIPANT'
       END,
       platform_role = CASE WHEN lower(email) = 'debmallick7679@gmail.com' THEN 'admin' ELSE 'user' END
 WHERE lower(email) <> 'debmallick7679@gmail.com';

ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check 
  CHECK (role = ANY (ARRAY['ADMIN'::text, 'HOST'::text, 'JUDGE'::text, 'PARTICIPANT'::text]));

-- 2. handle_new_user: strictly defaults new signups to PARTICIPANT
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  nm   text := nullif(trim(coalesce(meta ->> 'name', meta ->> 'full_name', '')), '');
  av   text := nullif(coalesce(meta ->> 'avatar_url', meta ->> 'picture', ''), '');
  is_admin_email boolean := lower(new.email) = 'debmallick7679@gmail.com';
BEGIN
  if nm is null or char_length(nm) < 2 then nm := initcap(split_part(new.email, '@', 1)); end if;
  if char_length(nm) < 2 then nm := 'New member'; end if;
  insert into public.profiles (id, name, email, role, city, chapter, bio, avatar_url, onboarding_completed, platform_role, is_judge)
  values (
    new.id,
    left(nm, 80),
    new.email,
    case when is_admin_email then 'ADMIN' else 'PARTICIPANT' end,
    coalesce(meta ->> 'city', ''),
    coalesce(meta ->> 'chapter', ''),
    left(coalesce(meta ->> 'bio', ''), 600),
    case when av ~* '^https://' then av end,
    false,
    case when is_admin_email then 'admin' else 'user' end,
    false
  )
  on conflict (id) do update set
    platform_role = case when is_admin_email then 'admin' else public.profiles.platform_role end,
    role = case when is_admin_email then 'ADMIN' else public.profiles.role end;
  return new;
END;
$$;

-- 3. Protect profile roles from direct client manipulation
CREATE OR REPLACE FUNCTION public.protect_profile_roles()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF (old.platform_role IS DISTINCT FROM new.platform_role) OR
     (old.role IS DISTINCT FROM new.role) OR
     (old.is_judge IS DISTINCT FROM new.is_judge) THEN
    IF current_user <> 'service_role' AND NOT (
      lower(coalesce(auth.jwt()->>'email', '')) = 'debmallick7679@gmail.com' OR
      EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND platform_role = 'admin')
    ) THEN
      new.platform_role := old.platform_role;
      new.role := old.role;
      new.is_judge := old.is_judge;
    END IF;
  END IF;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_profile_roles ON public.profiles;
CREATE TRIGGER trg_protect_profile_roles
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.protect_profile_roles();

-- 4. Helper: is user admin?
CREATE OR REPLACE FUNCTION public.cf_is_admin(p_user uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.profiles
     WHERE id = p_user
       AND (platform_role = 'admin' OR lower(email) = 'debmallick7679@gmail.com')
  );
END;
$$;

-- 5. Helper: dynamic role resolver (ADMIN, HOST, JUDGE, PARTICIPANT)
CREATE OR REPLACE FUNCTION public.cf_user_role(p_user uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  p public.profiles;
  has_active_host boolean;
BEGIN
  SELECT * INTO p FROM public.profiles WHERE id = p_user;
  IF NOT FOUND THEN RETURN 'PARTICIPANT'; END IF;

  IF p.platform_role = 'admin' OR lower(p.email) = 'debmallick7679@gmail.com' THEN
    RETURN 'ADMIN';
  END IF;

  -- Event-specific host role: only active while hosting an active event
  SELECT EXISTS (
    SELECT 1 FROM public.events
     WHERE created_by = p_user
       AND status <> 'Cancelled'
       AND coalesce(end_date, date) >= current_date
  ) INTO has_active_host;

  IF has_active_host THEN
    RETURN 'HOST';
  END IF;

  IF coalesce(p.is_judge, false) THEN
    RETURN 'JUDGE';
  END IF;

  RETURN 'PARTICIPANT';
END;
$$;

-- 6. Helper: can user create/host events?
CREATE OR REPLACE FUNCTION public.cf_can_create_event(p_user uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
BEGIN
  IF public.cf_is_admin(p_user) THEN RETURN true; END IF;
  RETURN EXISTS (
    SELECT 1 FROM public.host_requests
     WHERE user_id = p_user AND status = 'approved'
  ) OR EXISTS (
    SELECT 1 FROM public.events
     WHERE created_by = p_user AND status <> 'Cancelled' AND coalesce(end_date, date) >= current_date
  );
END;
$$;

-- 7. Helper: check host event date conflicts
CREATE OR REPLACE FUNCTION public.cf_check_host_date_conflict(
  p_user uuid,
  p_start date,
  p_end date,
  p_exclude_event text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_end date := coalesce(p_end, p_start);
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.events
     WHERE created_by = p_user
       AND status <> 'Cancelled'
       AND (p_exclude_event IS NULL OR id <> p_exclude_event)
       AND date <= v_end
       AND coalesce(end_date, date) >= p_start
  );
END;
$$;

-- 8. request_booking with Own-Event, Judge, and Admin restrictions
CREATE OR REPLACE FUNCTION public.request_booking(
  p_user uuid,
  p_event text,
  p_seats int DEFAULT 1,
  p_answers jsonb DEFAULT NULL,
  p_form_version int DEFAULT 1,
  p_participation text DEFAULT NULL,
  p_team_name text DEFAULT NULL,
  p_team_code text DEFAULT NULL,
  p_payment_ref text DEFAULT NULL,
  p_payment_proof jsonb DEFAULT NULL
)
RETURNS public.bookings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ev public.events; who public.profiles; b public.bookings; q jsonb;
  t public.teams; tmin int; tmax int; n int; clean_code text; clean_name text; clean_ref text;
  is_hack boolean;
BEGIN
  SELECT * INTO who FROM public.profiles WHERE id = p_user;
  IF NOT FOUND THEN PERFORM public.cf_raise('auth/missing', 'Account not found.'); END IF;

  -- 1. Admins cannot apply to hackathons/events
  IF public.cf_is_admin(p_user) THEN
    PERFORM public.cf_raise('booking/admin', 'Admins cannot apply to hackathons or events.');
  END IF;

  SELECT * INTO ev FROM public.events WHERE id = p_event;
  IF NOT FOUND OR ev.status = 'Draft' THEN PERFORM public.cf_raise('event/missing', 'This event no longer exists.'); END IF;
  is_hack := ev.category = 'hackathon';
  p_seats := 1;

  -- 2. Hosts cannot apply to their own event
  IF ev.created_by = p_user THEN
    PERFORM public.cf_raise('booking/own', 'You cannot apply to your own event.');
  END IF;

  -- 3. Assigned Judges cannot apply to this event
  IF EXISTS (SELECT 1 FROM public.judge_assignments WHERE event_id = p_event AND judge_id = p_user) THEN
    PERFORM public.cf_raise('booking/judge', 'You are assigned as a judge for this event and cannot apply as a participant.');
  END IF;

  IF ev.status = 'Cancelled' THEN PERFORM public.cf_raise('event/cancelled', 'This event has been cancelled.'); END IF;
  IF coalesce(ev.end_date, ev.date) < current_date THEN PERFORM public.cf_raise('event/past', 'This event has already happened.'); END IF;
  IF ev.applications_open_at IS NOT NULL AND now() < ev.applications_open_at THEN
    PERFORM public.cf_raise('event/not_open', format('Applications open on %s.',
      to_char(ev.applications_open_at at time zone 'Asia/Kolkata', 'DD Mon YYYY, HH12:MI AM')));
  END IF;
  IF ev.applications_close_at IS NOT NULL AND now() > ev.applications_close_at THEN
    PERFORM public.cf_raise('event/closed', 'Applications for this event have closed.');
  END IF;
  IF ev.applications_close_at IS NULL AND ev.registration_deadline IS NOT NULL AND ev.registration_deadline < current_date THEN
    PERFORM public.cf_raise('event/closed', 'Registration for this event has closed.');
  END IF;
  IF EXISTS (SELECT 1 FROM public.bookings WHERE user_id = p_user AND event_id = p_event AND status IN ('Pending', 'Confirmed', 'Attended')) THEN
    PERFORM public.cf_raise('booking/duplicate', 'You already have a request or seat for this event.');
  END IF;
  IF ev.available_seats <= 0 THEN PERFORM public.cf_raise('booking/soldout', 'Sorry, this event is full.'); END IF;

  IF ev.application_fee > 0 THEN
    clean_ref := regexp_replace(coalesce(p_payment_ref, ''), '\s', '', 'g');
    IF clean_ref !~ '^[0-9]{12}$' THEN
      PERFORM public.cf_raise('payment/ref', format('Pay the ₹%s application fee by UPI and enter the 12-digit UPI transaction ID (UTR).', ev.application_fee));
    END IF;
    IF EXISTS (SELECT 1 FROM public.bookings WHERE event_id = p_event AND payment_ref = clean_ref AND status IN ('Pending', 'Confirmed', 'Attended')) THEN
      PERFORM public.cf_raise('payment/duplicate', 'That UPI transaction ID has already been used for this event.');
    END IF;
    IF p_payment_proof IS NOT NULL AND (jsonb_typeof(p_payment_proof) <> 'object' OR coalesce(p_payment_proof ->> 'path', '') NOT LIKE p_user::text || '/%') THEN
      PERFORM public.cf_raise('payment/proof', 'Upload the payment screenshot again.');
    END IF;
  ELSE
    clean_ref := NULL;
    p_payment_proof := NULL;
  END IF;

  IF is_hack THEN
    tmin := coalesce(ev.team_min, 1);
    tmax := coalesce(ev.team_max, 4);
    IF p_participation IS NULL OR p_participation NOT IN ('solo', 'team_create', 'team_join') THEN
      PERFORM public.cf_raise('team/choice', 'Choose how you’re taking part: solo, create a team or join a team.');
    END IF;
    IF p_participation = 'solo' AND tmin > 1 THEN
      PERFORM public.cf_raise('team/solo_disabled', format('Solo participation isn’t allowed: teams need at least %s members.', tmin));
    END IF;
    IF p_participation <> 'solo' AND tmax < 2 THEN
      PERFORM public.cf_raise('team/solo_only', 'This hackathon is solo only.');
    END IF;
    IF EXISTS (SELECT 1 FROM public.team_members WHERE event_id = p_event AND user_id = p_user) THEN
      PERFORM public.cf_raise('team/already', 'You’re already in a team for this hackathon.');
    END IF;

    IF p_participation = 'team_create' THEN
      clean_name := regexp_replace(btrim(coalesce(p_team_name, '')), '\s+', ' ', 'g');
      IF char_length(clean_name) < 2 OR char_length(clean_name) > 60 THEN
        PERFORM public.cf_raise('team/name', 'Team name must be 2–60 characters.');
      END IF;
      IF EXISTS (SELECT 1 FROM public.teams WHERE event_id = p_event AND lower(btrim(name)) = lower(clean_name)) THEN
        PERFORM public.cf_raise('team/name_taken', 'That team name is already taken for this hackathon.');
      END IF;
      INSERT INTO public.teams (event_id, name, code, leader_id)
      VALUES (p_event, clean_name, public.cf_team_code(), p_user)
      RETURNING * INTO t;
    ELSIF p_participation = 'team_join' THEN
      clean_code := upper(regexp_replace(coalesce(p_team_code, ''), '[^A-Za-z0-9]', '', 'g'));
      SELECT * INTO t FROM public.teams WHERE code = clean_code FOR UPDATE;
      IF NOT FOUND THEN PERFORM public.cf_raise('team/not_found', 'No team found with that code. Check it with your team leader.'); END IF;
      IF t.event_id <> p_event THEN PERFORM public.cf_raise('team/wrong_event', 'That team code belongs to a different hackathon.'); END IF;
      SELECT count(*) INTO n FROM public.team_members WHERE team_id = t.id;
      IF n >= tmax THEN PERFORM public.cf_raise('team/full', format('%s is full (%s of %s members).', t.name, n, tmax)); END IF;
    END IF;
  END IF;

  INSERT INTO public.bookings (booking_id, user_id, event_id, seats, status, attendee_name, attendee_email, event_snapshot,
                               participation, team_id, fee_amount, payment_ref, payment_proof)
  VALUES (public.cf_booking_code(), p_user, p_event, p_seats, 'Pending', who.name, who.email, public.cf_event_snapshot(ev),
          CASE WHEN NOT is_hack THEN NULL WHEN p_participation = 'solo' THEN 'solo' ELSE 'team' END,
          t.id,
          CASE WHEN ev.application_fee > 0 THEN ev.application_fee ELSE NULL END,
          clean_ref, p_payment_proof)
  RETURNING * INTO b;

  IF t.id IS NOT NULL THEN
    INSERT INTO public.team_members (team_id, event_id, user_id, booking_id) VALUES (t.id, p_event, p_user, b.id);
  END IF;

  IF p_answers IS NOT NULL AND jsonb_typeof(p_answers) = 'object' THEN
    FOR q IN SELECT jsonb_build_object('k', key, 'v', value) FROM jsonb_each(p_answers) LOOP
      INSERT INTO public.booking_answers (booking_id, question_id, answer, form_version)
      VALUES (b.id, q ->> 'k', q -> 'v', coalesce(p_form_version, 1));
    END LOOP;
  END IF;
  RETURN b;
END;
$$;

-- 9. assign_judge with Own-Event and Schedule conflict checks
CREATE OR REPLACE FUNCTION public.assign_judge(p_actor uuid, p_event text, p_judge uuid)
RETURNS public.judge_assignments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ev public.events;
  a public.judge_assignments;
  ev_start timestamp with time zone;
  ev_end timestamp with time zone;
  conflict_title text;
BEGIN
  SELECT * INTO ev FROM public.events WHERE id = p_event;
  IF NOT FOUND THEN PERFORM public.cf_raise('event/missing', 'Event not found.'); END IF;
  IF NOT public.cf_can_manage_event(p_actor, p_event) THEN PERFORM public.cf_raise('auth/forbidden', 'Only this hackathon’s organizer or an admin can assign judges.'); END IF;
  IF ev.category <> 'hackathon' THEN PERFORM public.cf_raise('project/not_hackathon', 'Judges can only be assigned to hackathons.'); END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_judge AND is_judge) THEN
    PERFORM public.cf_raise('judge/not_approved', 'Only approved judges can be assigned.');
  END IF;

  -- Host of this event cannot judge their own event
  IF ev.created_by = p_judge THEN
    PERFORM public.cf_raise('judge/own_event', 'The host of this hackathon cannot judge their own event.');
  END IF;

  -- Participant in this hackathon cannot judge it
  IF EXISTS (SELECT 1 FROM public.bookings WHERE user_id = p_judge AND event_id = p_event AND status IN ('Pending', 'Confirmed', 'Attended')) THEN
    PERFORM public.cf_raise('judge/conflict', 'This judge is a participant in this hackathon, so they can’t judge it.');
  END IF;

  -- Judge schedule conflict check
  ev_start := (ev.date + coalesce(ev.start_time, '00:00:00'::time)) AT TIME ZONE 'Asia/Kolkata';
  ev_end := (coalesce(ev.end_date, ev.date) + coalesce(ev.end_time, '23:59:59'::time)) AT TIME ZONE 'Asia/Kolkata';

  SELECT oe.title INTO conflict_title
    FROM public.judge_assignments ja
    JOIN public.events oe ON oe.id = ja.event_id
   WHERE ja.judge_id = p_judge
     AND ja.event_id <> p_event
     AND oe.status <> 'Cancelled'
     AND ((oe.date + coalesce(oe.start_time, '00:00:00'::time)) AT TIME ZONE 'Asia/Kolkata') < ev_end
     AND ((coalesce(oe.end_date, oe.date) + coalesce(oe.end_time, '23:59:59'::time)) AT TIME ZONE 'Asia/Kolkata') > ev_start
   LIMIT 1;

  IF conflict_title IS NOT NULL THEN
    PERFORM public.cf_raise('judge/schedule_conflict', format('This judge is already assigned to another hackathon ("%s") scheduled at an overlapping time.', conflict_title));
  END IF;

  INSERT INTO public.judge_assignments (event_id, judge_id, assigned_by) VALUES (p_event, p_judge, p_actor)
  ON CONFLICT (event_id, judge_id) DO NOTHING;
  SELECT * INTO a FROM public.judge_assignments WHERE event_id = p_event AND judge_id = p_judge;
  RETURN a;
END;
$$;

-- 10. submit_review with Own-Event conflict check
CREATE OR REPLACE FUNCTION public.submit_review(
  p_judge uuid,
  p_project uuid,
  p_innovation numeric,
  p_technical numeric,
  p_impact numeric,
  p_uiux numeric,
  p_presentation numeric,
  p_feedback text DEFAULT NULL
)
RETURNS public.project_reviews
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  p public.projects; ev public.events; r public.project_reviews; s numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_judge AND is_judge) THEN
    PERFORM public.cf_raise('auth/forbidden', 'Only approved judges can review projects.');
  END IF;
  SELECT * INTO p FROM public.projects WHERE id = p_project;
  IF NOT FOUND THEN PERFORM public.cf_raise('project/missing', 'Project not found.'); END IF;
  SELECT * INTO ev FROM public.events WHERE id = p.event_id;
  IF NOT FOUND THEN PERFORM public.cf_raise('event/missing', 'Event not found.'); END IF;

  IF NOT EXISTS (SELECT 1 FROM public.judge_assignments WHERE event_id = p.event_id AND judge_id = p_judge) THEN
    PERFORM public.cf_raise('judge/not_assigned', 'You are not assigned to judge this hackathon.');
  END IF;

  -- Judge cannot judge their own event
  IF ev.created_by = p_judge THEN
    PERFORM public.cf_raise('judge/own_event', 'You are the host of this hackathon, so you cannot submit results for it.');
  END IF;

  IF EXISTS (SELECT 1 FROM public.bookings WHERE user_id = p_judge AND event_id = p.event_id AND status IN ('Pending', 'Confirmed', 'Attended')) THEN
    PERFORM public.cf_raise('judge/conflict', 'You are a participant in this hackathon, so you can’t judge it.');
  END IF;

  IF ev.results_published_at IS NOT NULL THEN
    PERFORM public.cf_raise('results/published', 'Results are published; reviews are closed.');
  END IF;

  FOREACH s IN ARRAY ARRAY[p_innovation, p_technical, p_impact, p_uiux, p_presentation] LOOP
    IF s IS NULL OR s < 0 OR s > 10 OR s * 10 <> trunc(s * 10) THEN
      PERFORM public.cf_raise('review/score', 'Each score must be between 0 and 10 (one decimal place).');
    END IF;
  END LOOP;
  IF char_length(coalesce(p_feedback, '')) > 4000 THEN
    PERFORM public.cf_raise('review/feedback', 'Keep feedback under 4000 characters.');
  END IF;

  INSERT INTO public.project_reviews (project_id, event_id, judge_id, innovation, technical, impact, uiux, presentation, feedback)
  VALUES (p.id, p.event_id, p_judge, p_innovation, p_technical, p_impact, p_uiux, p_presentation, btrim(coalesce(p_feedback, '')))
  ON CONFLICT (project_id, judge_id) DO UPDATE
     SET innovation = excluded.innovation, technical = excluded.technical, impact = excluded.impact,
         uiux = excluded.uiux, presentation = excluded.presentation, feedback = excluded.feedback, updated_at = now()
  RETURNING * INTO r;
  RETURN r;
END;
$$;

-- 11. review_host_request
CREATE OR REPLACE FUNCTION public.review_host_request(
  p_admin uuid,
  p_request uuid,
  p_decision text,
  p_note text DEFAULT NULL
)
RETURNS public.host_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE r public.host_requests;
BEGIN
  IF NOT public.cf_is_admin(p_admin) THEN
    PERFORM public.cf_raise('auth/forbidden', 'Only platform admins can review host requests.');
  END IF;
  SELECT * INTO r FROM public.host_requests WHERE id = p_request FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.cf_raise('host/missing', 'Host request not found.'); END IF;
  IF r.status <> 'pending' THEN PERFORM public.cf_raise('host/reviewed', format('This request was already %s.', r.status)); END IF;
  IF r.user_id = p_admin THEN PERFORM public.cf_raise('host/self', 'You can’t review your own request.'); END IF;
  IF p_decision NOT IN ('approved', 'rejected') THEN PERFORM public.cf_raise('host/decision', 'Decision must be approved or rejected.'); END IF;

  UPDATE public.host_requests
     SET status = p_decision, review_note = nullif(trim(p_note), ''), reviewed_by = p_admin, reviewed_at = now()
   WHERE id = p_request RETURNING * INTO r;

  IF p_decision = 'approved' THEN
    UPDATE public.profiles
       SET chapter = CASE WHEN coalesce(chapter, '') = '' THEN r.organization ELSE chapter END,
           city = CASE WHEN coalesce(city, '') = '' THEN r.city ELSE city END
     WHERE id = r.user_id;
  END IF;
  RETURN r;
END;
$$;

-- 12. review_judge_application
CREATE OR REPLACE FUNCTION public.review_judge_application(
  p_admin uuid,
  p_application uuid,
  p_decision text,
  p_note text DEFAULT NULL
)
RETURNS public.judge_applications
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE r public.judge_applications;
BEGIN
  IF NOT public.cf_is_admin(p_admin) THEN
    PERFORM public.cf_raise('auth/forbidden', 'Only platform admins can review judge applications.');
  END IF;
  IF p_decision NOT IN ('approved', 'rejected') THEN PERFORM public.cf_raise('judge/decision', 'Unknown decision.'); END IF;
  SELECT * INTO r FROM public.judge_applications WHERE id = p_application FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.cf_raise('judge/missing', 'Application not found.'); END IF;
  IF r.user_id = p_admin THEN PERFORM public.cf_raise('judge/self', 'You can’t review your own application.'); END IF;
  IF r.status <> 'pending' THEN PERFORM public.cf_raise('judge/reviewed', format('This application was already %s.', r.status)); END IF;

  UPDATE public.judge_applications
     SET status = p_decision, admin_notes = nullif(btrim(coalesce(p_note, '')), ''),
         reviewed_by = p_admin, reviewed_at = now(), updated_at = now()
   WHERE id = r.id
  RETURNING * INTO r;

  IF p_decision = 'approved' THEN
    UPDATE public.profiles
       SET is_judge = true,
           role = CASE
             WHEN platform_role = 'admin' THEN 'ADMIN'
             ELSE 'JUDGE'
           END
     WHERE id = r.user_id;
  END IF;
  RETURN r;
END;
$$;

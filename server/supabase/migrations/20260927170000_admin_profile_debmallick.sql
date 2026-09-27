-- Default admin configuration: debmallick7679@gmail.com is granted platform admin and organizer roles.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  app  jsonb := coalesce(new.raw_app_meta_data, '{}'::jsonb);
  nm   text := nullif(trim(coalesce(meta ->> 'name', meta ->> 'full_name', '')), '');
  av   text := nullif(coalesce(meta ->> 'avatar_url', meta ->> 'picture', ''), '');
  is_admin_email boolean := lower(new.email) = 'debmallick7679@gmail.com';
begin
  if nm is null or char_length(nm) < 2 then nm := initcap(split_part(new.email, '@', 1)); end if;
  if char_length(nm) < 2 then nm := 'New member'; end if;
  insert into public.profiles (id, name, email, role, city, chapter, bio, avatar_url, onboarding_completed, platform_role)
  values (
    new.id,
    left(nm, 80),
    new.email,
    case when is_admin_email or app ->> 'cf_role' = 'organizer' then 'organizer' else 'attendee' end,
    coalesce(meta ->> 'city', ''),
    coalesce(meta ->> 'chapter', ''),
    left(coalesce(meta ->> 'bio', ''), 600),
    case when av ~* '^https://' then av end,
    false,
    case when is_admin_email then 'admin' else 'user' end
  )
  on conflict (id) do update set
    platform_role = case when is_admin_email then 'admin' else public.profiles.platform_role end,
    role = case when is_admin_email then 'organizer' else public.profiles.role end;
  return new;
end;
$function$;

UPDATE public.profiles
SET platform_role = CASE WHEN lower(email) = 'debmallick7679@gmail.com' THEN 'admin' ELSE 'user' END,
    role = CASE WHEN lower(email) = 'debmallick7679@gmail.com' THEN 'organizer' ELSE role END;

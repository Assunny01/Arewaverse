-- Keep public-facing views read-only for anonymous and authenticated clients.
revoke all privileges on table public.feed_activities from anon, authenticated;
grant select on table public.feed_activities to anon, authenticated;
revoke all privileges on table public.public_profiles from anon, authenticated;
grant select on table public.public_profiles to anon, authenticated;

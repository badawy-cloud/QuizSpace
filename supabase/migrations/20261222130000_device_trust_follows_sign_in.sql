-- A trusted device stays trusted for the sign-in that trusted it.
--
-- Youssef, 22 Dec 12:30: two-factor is for signing in to the account, not for
-- every time the app opens. The gate decided trust from the presented device
-- token alone, so a 2FA device that had never been handed one - or whose token
-- had been rotated - was challenged on every open.
--
-- qs_device_sessions.trusted_sign_in records which sign-in granted the trust:
-- the Supabase session id on the web, and `fb:<auth_time>` from the Firebase
-- token in the app. The gate compares it with the sign-in the request carries:
-- the same one is trusted silently, a new one (a fresh sign-in) is challenged,
-- and a new, untrusted or revoked device is challenged as before.
alter table public.qs_device_sessions
  add column if not exists trusted_sign_in text;

comment on column public.qs_device_sessions.trusted_sign_in is
  'The sign-in that trusted this device: a Supabase session id, or fb:<auth_time> for a Firebase session. NULL on rows trusted before this column existed, which are challenged once and then stamped.';

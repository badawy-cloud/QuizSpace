-- Push debugging, run in the Supabase SQL editor, in order. Replace YOUR_EMAIL.

-- 1) Config row present? (dispatch_url must be https://<ref>.supabase.co/functions/v1/dispatch-notification-push, secret_len > 0)
select id, dispatch_url, length(dispatch_secret) as secret_len from public.app_push_config;

-- 2) Triggers exist? Expect trg_push_dispatch_on_notification (notifications) and trg_notify_premium_request.
select tgname, tgrelid::regclass from pg_trigger where not tgisinternal and (tgname like 'trg_%notif%' or tgname like 'trg_push%');

-- 3) Is pg_net installed?
select extname from pg_extension where extname = 'pg_net';

-- 4) Your user is an admin? (admin alerts go only to is_admin = true users)
select uid, email, is_admin from public.users where email = 'YOUR_EMAIL';
select count(*) as admin_count from public.users where is_admin = true;

-- 5) Notification rows created for you recently (after you submit a request)
select id, user_id, type, title, created_at from public.notifications order by created_at desc limit 10;

-- 6) Did the trigger fire the HTTP call, and what did the function answer? (status_code 200 is good, 401 = secret mismatch)
select id, status_code, content::text, error_msg, created from net._http_response order by created desc limit 5;

-- 7) Do you have a saved browser subscription? 0 rows = the browser never subscribed.
select ps.user_id, left(ps.endpoint, 60) as endpoint, ps.user_agent, ps.updated_at
from public.push_subscriptions ps join public.users u on u.uid = ps.user_id where u.email = 'YOUR_EMAIL';

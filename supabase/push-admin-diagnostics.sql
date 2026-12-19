-- Admin alert diagnostics (read-only). Run in the SQL editor, one block at a time.

-- A) Which accounts are admins? These are the only recipients of "new request" alerts.
select uid, email, is_admin from public.users where is_admin = true;

-- B) Did the trigger create admin alerts for the latest request?
select n.created_at, u.email as recipient, n.type, n.title
from public.notifications n join public.users u on u.uid = n.user_id
where n.type = 'admin_alert' order by n.created_at desc limit 10;

-- C) Does each admin have a push subscription? No row = nothing can be pushed to that admin.
select u.email, count(ps.id) as subscriptions, max(ps.updated_at) as last_saved, max(left(ps.user_agent, 60)) as device
from public.users u left join public.push_subscriptions ps on ps.user_id = u.uid
where u.is_admin = true group by u.email;

-- D) Is the same device shared between accounts? An endpoint belongs to one account only.
select left(endpoint, 50) as endpoint, user_id, updated_at from public.push_subscriptions order by updated_at desc limit 10;

-- E) Function answers for the latest dispatches (200 + "sent":1 = delivered to the push service)
select created, status_code, content::text from net._http_response order by created desc limit 5;

-- F) After an approval: was the user notified? (replace the email)
select n.created_at, n.type, n.title from public.notifications n join public.users u on u.uid=n.user_id
where u.email = 'USER_EMAIL_HERE' order by n.created_at desc limit 5;
-- G) Are the triggers installed?
select tgname, tgrelid::regclass from pg_trigger where tgname in ('trg_notify_premium_request','trg_notify_user_activation','trg_push_dispatch_on_notification');

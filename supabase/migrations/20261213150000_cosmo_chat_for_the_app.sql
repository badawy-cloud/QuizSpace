-- Cosmo chat that outlives the screen, for the app.
--
-- The site has kept every Cosmo conversation server-side since
-- 20261014104629/20261015003000: cosmo_conversations + cosmo_messages, one
-- member per row, read and written by the browser under RLS. The app cannot use
-- that door. Its Supabase calls carry the member's Firebase token, not a
-- Supabase session, so the policies that compare auth.uid() with user_id never
-- match the app uid the member's rows are filed under.
--
-- These two functions are the app's way into the same rows: the session function
-- calls them with the service role and the uid it has already resolved from the
-- verified token. Same tables, same member, so a conversation begun in the app is
-- the conversation the site shows and the other way round, and nothing is kept in
-- a second place.
--
-- Both take the member as an argument, so neither may be reachable by a browser
-- or an anon key: execute is granted to service_role alone.

-- The member's newest conversation that has messages, with its messages in the
-- order they were said. The site's own limit is 200; the app asks for the same.
create or replace function public.cosmo_history_for(p_actor_uid text, p_limit integer default 200)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_conversation text;
  v_limit integer := greatest(1, least(coalesce(p_limit, 200), 500));
  v_messages jsonb;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;

  select c.id
  into v_conversation
  from public.cosmo_conversations c
  where c.user_id = p_actor_uid
    and c.deleted_at is null
    and exists (
      select 1 from public.cosmo_messages m where m.conversation_id = c.id
    )
  order by c.updated_at desc
  limit 1;

  if v_conversation is null then
    return jsonb_build_object('conversation_id', null, 'messages', '[]'::jsonb);
  end if;

  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'role', recent.role,
               'text', recent.text,
               'created_at', recent.created_at,
               'had_image', recent.had_image
             )
             order by recent.created_at, recent.id
           ),
           '[]'::jsonb
         )
  into v_messages
  from (
    select m.id, m.role, m.text, m.created_at, m.had_image
    from public.cosmo_messages m
    where m.user_id = p_actor_uid
      and m.conversation_id = v_conversation
    order by m.created_at desc, m.id desc
    limit v_limit
  ) recent;

  return jsonb_build_object('conversation_id', v_conversation, 'messages', v_messages);
end;
$$;

-- Appends what was just said. The conversation is the one handed in when it
-- belongs to this member; otherwise one is started, so a stale or foreign id can
-- never be written into. The conversation's own trigger keeps last_message_at,
-- updated_at and revision.
create or replace function public.cosmo_append_for(
  p_actor_uid text,
  p_conversation_id text,
  p_messages jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_conversation text := nullif(trim(coalesce(p_conversation_id, '')), '');
  v_message jsonb;
  v_role text;
  v_text text;
  v_appended integer := 0;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_messages is null
     or jsonb_typeof(p_messages) <> 'array'
     or jsonb_array_length(p_messages) = 0 then
    raise exception 'Invalid messages';
  end if;
  if jsonb_array_length(p_messages) > 10 then
    raise exception 'Too many messages';
  end if;

  if v_conversation is not null then
    perform 1
    from public.cosmo_conversations c
    where c.id = v_conversation
      and c.user_id = p_actor_uid
      and c.deleted_at is null;
    if not found then
      -- Not this member's conversation, or one they deleted: nothing is written
      -- into it, and a fresh conversation starts instead.
      v_conversation := null;
    end if;
  end if;

  if v_conversation is null then
    v_conversation := 'conv-' || replace(gen_random_uuid()::text, '-', '');
    insert into public.cosmo_conversations (id, user_id, title)
    values (v_conversation, p_actor_uid, 'محادثة جديدة');
  end if;

  for v_message in select * from jsonb_array_elements(p_messages) loop
    v_role := v_message->>'role';
    v_text := v_message->>'text';
    if v_role is null or v_role not in ('user', 'cosmo') then
      raise exception 'Invalid role';
    end if;
    if v_text is null or length(v_text) = 0 or length(v_text) > 100000 then
      raise exception 'Invalid text';
    end if;
    insert into public.cosmo_messages (user_id, conversation_id, role, text, had_image)
    values (
      p_actor_uid,
      v_conversation,
      v_role,
      v_text,
      coalesce((v_message->>'had_image')::boolean, false)
    );
    v_appended := v_appended + 1;
  end loop;

  return jsonb_build_object('conversation_id', v_conversation, 'appended', v_appended);
end;
$$;

revoke all on function public.cosmo_history_for(text, integer) from public, anon, authenticated;
revoke all on function public.cosmo_append_for(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.cosmo_history_for(text, integer) to service_role;
grant execute on function public.cosmo_append_for(text, text, jsonb) to service_role;

notify pgrst, 'reload schema';

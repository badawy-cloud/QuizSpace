-- THE COSMO FILE CARD STAYS WITH THE MESSAGE.
--
-- A Cosmo file card is drawn from the reply's cosmoFile action, which lived only in the client that
-- received it: leaving the Cosmo screen or reloading lost the card, and the file could not be
-- downloaded again from anywhere. He asked «أنا ك مستخدم اجيبه منين» and the answer was nowhere.
--
-- cosmo_messages.metadata already exists and the web already writes { "cosmoFile": { ... } } into it.
-- What was missing was the app's door: cosmo_append_for dropped everything but role/text/had_image,
-- and cosmo_history_for never returned metadata. Both now carry it. Nothing else changes - no new
-- table, no new column, no data migration, and a message with no metadata still lands as {}.
--
-- Metadata is accepted only as a JSON object and capped at 48 KB per message, so one oversized card
-- cannot bloat a conversation; an old client that sends none behaves exactly as before.
--
-- Layer 2 of this change is the session function (mobile-firebase-session-v2): until it passes
-- metadata through, the app still saves without it.
--
-- Applied to production on 26 Dec 2026; this file is the exact pair of functions that are live.

CREATE OR REPLACE FUNCTION public.cosmo_append_for(p_actor_uid text, p_conversation_id text, p_messages jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_conversation text := nullif(trim(coalesce(p_conversation_id, '')), '');
  v_message jsonb;
  v_role text;
  v_text text;
  v_appended integer := 0;
  v_meta jsonb;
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
    v_meta := v_message->'metadata';
    if v_meta is not null and jsonb_typeof(v_meta) <> 'object' then
      raise exception 'Invalid metadata';
    end if;
    if v_meta is not null and length(v_meta::text) > 48000 then
      raise exception 'Metadata too large';
    end if;
    insert into public.cosmo_messages (user_id, conversation_id, role, text, had_image, metadata)
    values (
      p_actor_uid,
      v_conversation,
      v_role,
      v_text,
      coalesce((v_message->>'had_image')::boolean, false),
      coalesce(v_meta, '{}'::jsonb)
    );
    v_appended := v_appended + 1;
  end loop;

  return jsonb_build_object('conversation_id', v_conversation, 'appended', v_appended);
end;
$function$;

CREATE OR REPLACE FUNCTION public.cosmo_history_for(p_actor_uid text, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
               'had_image', recent.had_image,
               'metadata', coalesce(recent.metadata, '{}'::jsonb)
             )
             order by recent.created_at, recent.id
           ),
           '[]'::jsonb
         )
  into v_messages
  from (
    select m.id, m.role, m.text, m.created_at, m.had_image, m.metadata
    from public.cosmo_messages m
    where m.user_id = p_actor_uid
      and m.conversation_id = v_conversation
    order by m.created_at desc, m.id desc
    limit v_limit
  ) recent;

  return jsonb_build_object('conversation_id', v_conversation, 'messages', v_messages);
end;
$function$;

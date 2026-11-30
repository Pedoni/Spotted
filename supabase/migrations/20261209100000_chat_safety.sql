-- Sicurezza delle chat: segnalare i messaggi e uscire dalla chat (#68).
--
-- ## Segnalare un messaggio
-- Chi partecipa a una chat può segnalare un messaggio di testo **scritto
-- dall'altra persona** (non i propri e non i messaggi di sistema). Le
-- segnalazioni le vede solo l'admin; vede il testo del messaggio e il canale,
-- mai chi l'ha scritto né chi ha segnalato (la chat resta anonima come prima).
--
--   report_message(p_message_id, p_reason, p_details)
--     vale per i messaggi di tutti e due i tipi di chat. `true` se creata,
--     `false` se il messaggio non esiste o l'utente non partecipa alla chat
--     (non si scopre l'esistenza di messaggi altrui); `42501` per un
--     messaggio proprio; `23505` se già segnalato; `23514` per motivo o
--     dettagli non validi.
--
-- `admin_reports_page` restituisce anche `kind` = `message` (titolo vuoto,
-- `content` è il testo del messaggio, il canale è quello della chat) e in
-- `admin_act_on_report` un messaggio non si nasconde (`hide` dà `23514`):
-- `remove` lo **elimina** (definitivo, con le sue segnalazioni).
--
-- ## Uscire dalla chat
-- `leave_chat(p_chat_id)`:
--   * chat tra persone (nata da uno spot): chi esce non la vede più e **l'altra
--     persona non può più scriverci** (`closed` nelle funzioni di lettura: la
--     chat resta visibile con i vecchi messaggi). L'autore che preme di nuovo
--     "Chatta" sul commento la riapre per sé (`start_chat`); chi ha scritto il
--     commento non può riaprirla;
--   * chat con un canale: esce solo l'utente, e la chat sparisce per tutti e
--     due (cascata sui messaggi). Il proprietario non esce: per fermare un
--     utente c'è il blocco. Gli spot in attesa restano in coda.
-- `true` se è cambiato qualcosa, `false` se la chat non esiste, non è
-- dell'utente o è già stata lasciata; `42501` al proprietario di un canale.
--
-- Cambiano i tipi restituiti da `visible_chats`, `my_chats_page` e
-- `chat_detail` (nuova colonna `closed`): vengono ricreate.
-- Va applicata dopo `20261208100000_report_news_events.sql`.

-- ============================================================
-- Tabelle
-- ============================================================

alter table public.chats
  add column author_left boolean not null default false,
  add column commenter_left boolean not null default false;

alter table public.reports
  add column message_id uuid
    references public.messages (id) on delete cascade,
  add column channel_message_id uuid
    references public.channel_chat_messages (id) on delete cascade;

alter table public.reports drop constraint reports_check;
alter table public.reports
  add constraint reports_check check (
    num_nonnulls(
      spot_id, comment_id, news_id, event_id, message_id, channel_message_id
    ) = 1
  );

create unique index reports_reporter_message_key
  on public.reports (reporter_id, message_id) where message_id is not null;
create unique index reports_reporter_channel_message_key
  on public.reports (reporter_id, channel_message_id)
  where channel_message_id is not null;

-- ============================================================
-- Partecipanti: chi è uscito non è più un partecipante
-- ============================================================

create or replace function public.is_chat_participant(p_chat_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.chats c
    where c.id = p_chat_id
      and (
        (c.author_id = (select auth.uid()) and not c.author_left)
        or (
          c.commenter_id = (select auth.uid())
          and not c.commenter_left
          and exists (select 1 from public.messages m where m.chat_id = c.id)
        )
      )
  );
$$;

-- ============================================================
-- Letture (ricreate con `closed`)
-- ============================================================

drop function public.my_chats_page(int, int);
drop function public.chat_detail(uuid);
drop function public.visible_chats();

create function public.visible_chats()
returns table (
  id uuid,
  spot_id uuid,
  spot_title text,
  channel_name text,
  channel_slug text,
  i_am_author boolean,
  other_username text,
  identity_revealed boolean,
  created_at timestamptz,
  last_message text,
  last_message_at timestamptz,
  last_message_is_mine boolean,
  kind text,
  last_message_kind text,
  unread boolean,
  closed boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    c.id,
    c.spot_id,
    s.title,
    ch.name,
    ch.slug,
    c.author_id = (select auth.uid()),
    case
      when c.author_id = (select auth.uid()) then pc.username
      when c.identity_revealed then pa.username
      else null
    end,
    c.identity_revealed,
    c.created_at,
    lm.content,
    lm.created_at,
    lm.sender_id = (select auth.uid()),
    'spot'::text,
    case when lm.created_at is null then null else 'text' end,
    exists (
      select 1 from public.messages m
      where m.chat_id = c.id
        and m.sender_id <> (select auth.uid())
        and m.created_at > coalesce(
          case when c.author_id = (select auth.uid())
            then c.author_read_at else c.commenter_read_at end,
          '-infinity'
        )
    ),
    -- Chiusa: l'altra persona è uscita.
    case when c.author_id = (select auth.uid())
      then c.commenter_left else c.author_left end
  from public.chats c
  join public.spots s on s.id = c.spot_id
  join public.channels ch on ch.id = s.channel_id
  join public.profiles pa on pa.id = c.author_id
  join public.profiles pc on pc.id = c.commenter_id
  left join lateral (
    select m.content, m.created_at, m.sender_id
    from public.messages m
    where m.chat_id = c.id
    order by m.created_at desc, m.id desc
    limit 1
  ) lm on true
  where (c.author_id = (select auth.uid()) and not c.author_left)
    or (
      c.commenter_id = (select auth.uid())
      and not c.commenter_left
      and lm.created_at is not null
    )

  union all

  select
    cc.id,
    null::uuid,
    null::text,
    ch.name,
    ch.slug,
    ch.owner_id = (select auth.uid()),
    case when ch.owner_id = (select auth.uid()) then pu.username else null end,
    true,
    cc.created_at,
    lm.content,
    lm.created_at,
    case
      when cc.user_id = (select auth.uid()) then not lm.from_channel
      else lm.from_channel
    end,
    'channel'::text,
    lm.kind,
    exists (
      select 1 from public.channel_chat_messages m
      where m.chat_id = cc.id
        and m.from_channel = (cc.user_id = (select auth.uid()))
        and m.created_at > coalesce(
          case when cc.user_id = (select auth.uid())
            then cc.user_read_at else cc.owner_read_at end,
          '-infinity'
        )
    ),
    false
  from public.channel_chats cc
  join public.channels ch on ch.id = cc.channel_id
  join public.profiles pu on pu.id = cc.user_id
  left join lateral (
    select m.content, m.created_at, m.from_channel, m.kind
    from public.channel_chat_messages m
    where m.chat_id = cc.id
    order by m.created_at desc, m.id desc
    limit 1
  ) lm on true
  where cc.user_id = (select auth.uid())
    or (
      ch.owner_id = (select auth.uid())
      and exists (
        select 1 from public.channel_chat_messages m
        where m.chat_id = cc.id and not m.from_channel
      )
    );
$$;

create function public.my_chats_page(p_limit int, p_offset int)
returns table (
  id uuid,
  spot_id uuid,
  spot_title text,
  channel_name text,
  channel_slug text,
  i_am_author boolean,
  other_username text,
  identity_revealed boolean,
  created_at timestamptz,
  last_message text,
  last_message_at timestamptz,
  last_message_is_mine boolean,
  kind text,
  last_message_kind text,
  unread boolean,
  closed boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select v.*
  from public.visible_chats() v
  order by coalesce(v.last_message_at, v.created_at) desc, v.id
  limit least(greatest(p_limit, 1), 100)
  offset greatest(p_offset, 0);
$$;

create function public.chat_detail(p_chat_id uuid)
returns table (
  id uuid,
  spot_id uuid,
  spot_title text,
  channel_name text,
  channel_slug text,
  i_am_author boolean,
  other_username text,
  identity_revealed boolean,
  created_at timestamptz,
  last_message text,
  last_message_at timestamptz,
  last_message_is_mine boolean,
  kind text,
  last_message_kind text,
  unread boolean,
  closed boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select v.* from public.visible_chats() v where v.id = p_chat_id;
$$;

-- ============================================================
-- Scrivere: niente messaggi in una chat chiusa
-- ============================================================

-- Come prima; nelle chat tra persone scrive solo se nessuno dei due è uscito.
create or replace function public.send_message(p_chat_id uuid, p_content text)
returns table (
  id uuid,
  content text,
  created_at timestamptz,
  is_mine boolean,
  kind text,
  spot_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_channel_id uuid;
  v_owner boolean;
  v_unanswered bigint;
begin
  if exists (select 1 from public.chats c where c.id = p_chat_id) then
    return query
      with new_message as (
        insert into public.messages (chat_id, sender_id, content)
        select c.id, (select auth.uid()), btrim(p_content)
        from public.chats c
        join public.spots s on s.id = c.spot_id
        where c.id = p_chat_id
          and s.status <> 'removed'
          and not c.author_left
          and not c.commenter_left
          and (select auth.uid()) is not null
          and public.is_chat_participant(c.id)
        returning messages.id, messages.content, messages.created_at
      )
      select nm.id, nm.content, nm.created_at, true, 'text'::text, null::uuid
      from new_message nm;
    return;
  end if;

  select c.channel_id into v_channel_id
  from public.channel_chats c where c.id = p_chat_id;
  if v_channel_id is null
     or (select auth.uid()) is null
     or not public.is_channel_chat_participant(p_chat_id) then
    return;
  end if;

  v_owner := public.is_channel_owner(v_channel_id);
  if not v_owner then
    if public.is_blocked_from_channel(v_channel_id, (select auth.uid())) then
      raise exception 'not allowed to write to this channel'
        using errcode = '42501';
    end if;

    select count(*) into v_unanswered
    from public.channel_chat_messages m
    where m.chat_id = p_chat_id
      and m.kind = 'text'
      and not m.from_channel
      and m.created_at > coalesce(
        (select max(r.created_at)
         from public.channel_chat_messages r
         where r.chat_id = p_chat_id and r.from_channel),
        '-infinity'
      );
    if v_unanswered >= 5 then
      raise exception 'too many unanswered messages' using errcode = 'SP001';
    end if;
  end if;

  return query
    with new_message as (
      insert into public.channel_chat_messages (chat_id, from_channel, content)
      values (p_chat_id, v_owner, btrim(p_content))
      returning
        channel_chat_messages.id,
        channel_chat_messages.content,
        channel_chat_messages.created_at
    )
    select nm.id, nm.content, nm.created_at, true, 'text'::text, null::uuid
    from new_message nm;
end;
$$;

-- L'autore che preme di nuovo "Chatta" riapre per sé la chat che aveva
-- lasciato. Per il resto come prima.
create or replace function public.start_chat(p_comment_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_spot_id uuid;
  v_author_id uuid;
  v_commenter_id uuid;
  v_chat_id uuid;
begin
  select c.spot_id, s.author_id, c.author_id
  into v_spot_id, v_author_id, v_commenter_id
  from public.comments c
  join public.spots s on s.id = c.spot_id
  where c.id = p_comment_id
    and c.status = 'published'
    and s.status <> 'removed';

  if v_spot_id is null then
    return null;
  end if;
  if v_author_id is distinct from (select auth.uid()) then
    raise exception 'only the spot author can start a chat'
      using errcode = '42501';
  end if;
  if v_commenter_id = v_author_id then
    raise exception 'cannot chat with yourself' using errcode = '23514';
  end if;

  insert into public.chats (spot_id, author_id, commenter_id)
  values (v_spot_id, v_author_id, v_commenter_id)
  on conflict (spot_id, commenter_id) do nothing;

  select c.id into v_chat_id
  from public.chats c
  where c.spot_id = v_spot_id and c.commenter_id = v_commenter_id;

  update public.chats set author_left = false
  where id = v_chat_id and author_left;
  return v_chat_id;
end;
$$;

-- ============================================================
-- Uscire dalla chat
-- ============================================================

create function public.leave_chat(p_chat_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_user_id uuid;
  v_channel_id uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  -- Chat tra persone.
  if exists (select 1 from public.chats c where c.id = p_chat_id) then
    if not public.is_chat_participant(p_chat_id) then
      return false;
    end if;
    update public.chats c
    set author_left = c.author_left or c.author_id = v_uid,
        commenter_left = c.commenter_left or c.commenter_id = v_uid
    where c.id = p_chat_id;
    return true;
  end if;

  -- Chat con un canale: esce solo l'utente.
  select c.user_id, c.channel_id into v_user_id, v_channel_id
  from public.channel_chats c where c.id = p_chat_id;
  if not found then
    return false;
  end if;
  if public.is_channel_owner(v_channel_id) then
    raise exception 'the channel owner cannot leave' using errcode = '42501';
  end if;
  if v_user_id <> v_uid then
    return false;
  end if;
  delete from public.channel_chats where id = p_chat_id;
  return true;
end;
$$;

-- ============================================================
-- Segnalare un messaggio
-- ============================================================

create function public.report_message(
  p_message_id uuid,
  p_reason text,
  p_details text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_chat_id uuid;
  v_sender uuid;
  v_from_channel boolean;
  v_user_id uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  -- Messaggio di una chat tra persone.
  select m.chat_id, m.sender_id into v_chat_id, v_sender
  from public.messages m where m.id = p_message_id;
  if found then
    if not public.is_chat_participant(v_chat_id) then
      return false;
    end if;
    if v_sender = v_uid then
      raise exception 'cannot report own content' using errcode = '42501';
    end if;
    insert into public.reports (reporter_id, message_id, reason, details)
    values (v_uid, p_message_id, p_reason, nullif(btrim(p_details), ''));
    return true;
  end if;

  -- Messaggio di testo di una chat con un canale.
  select m.chat_id, m.from_channel, c.user_id
  into v_chat_id, v_from_channel, v_user_id
  from public.channel_chat_messages m
  join public.channel_chats c on c.id = m.chat_id
  where m.id = p_message_id and m.kind = 'text';
  if not found or not public.is_channel_chat_participant(v_chat_id) then
    return false;
  end if;
  -- L'utente scrive come "non canale", il proprietario come "canale": si
  -- segnala solo il messaggio dell'altro lato.
  if v_from_channel = (v_user_id <> v_uid) then
    raise exception 'cannot report own content' using errcode = '42501';
  end if;
  insert into public.reports (reporter_id, channel_message_id, reason, details)
  values (v_uid, p_message_id, p_reason, nullif(btrim(p_details), ''));
  return true;
end;
$$;

-- ============================================================
-- Admin
-- ============================================================

create or replace function public.admin_reports_page(p_limit int, p_offset int)
returns table (
  id uuid,
  kind text,
  spot_id uuid,
  spot_title text,
  content text,
  reason text,
  details text,
  created_at timestamptz,
  channel_name text,
  channel_slug text,
  content_status text,
  report_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not an admin' using errcode = '42501';
  end if;

  return query
    select
      r.id,
      case
        when r.spot_id is not null then 'spot'
        when r.comment_id is not null then 'comment'
        when r.news_id is not null then 'news'
        when r.event_id is not null then 'event'
        else 'message'
      end,
      s.id,
      coalesce(s.title, n.title, e.title, ''),
      coalesce(
        c.content, s.content, n.body, e.description, pm.content, cm.content
      ),
      r.reason,
      r.details,
      r.created_at,
      ch.name,
      ch.slug,
      coalesce(c.status, s.status),
      count(*) over (
        partition by coalesce(
          r.spot_id, r.comment_id, r.news_id, r.event_id,
          r.message_id, r.channel_message_id
        )
      )
    from public.reports r
    left join public.comments c on c.id = r.comment_id
    left join public.spots s on s.id = coalesce(r.spot_id, c.spot_id)
    left join public.channel_news n on n.id = r.news_id
    left join public.channel_events e on e.id = r.event_id
    left join public.messages pm on pm.id = r.message_id
    left join public.chats pc on pc.id = pm.chat_id
    left join public.spots ps on ps.id = pc.spot_id
    left join public.channel_chat_messages cm on cm.id = r.channel_message_id
    left join public.channel_chats cc on cc.id = cm.chat_id
    join public.channels ch
      on ch.id = coalesce(
        s.channel_id, n.channel_id, e.channel_id, ps.channel_id, cc.channel_id
      )
    where r.status = 'open'
      and (s.id is null or s.status <> 'removed')
    order by r.created_at desc, r.id
    limit least(greatest(p_limit, 1), 100)
    offset greatest(p_offset, 0);
end;
$$;

create or replace function public.admin_act_on_report(
  p_report_id uuid,
  p_action text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_spot_id uuid;
  v_comment_id uuid;
  v_news_id uuid;
  v_event_id uuid;
  v_message_id uuid;
  v_channel_message_id uuid;
  v_status text;
begin
  if not public.is_admin() then
    raise exception 'not an admin' using errcode = '42501';
  end if;
  if p_action is null
     or p_action <> all (array['dismiss', 'resolve', 'hide', 'remove']) then
    raise exception 'invalid action' using errcode = '23514';
  end if;

  select r.spot_id, r.comment_id, r.news_id, r.event_id, r.message_id,
         r.channel_message_id, r.status
  into v_spot_id, v_comment_id, v_news_id, v_event_id, v_message_id,
       v_channel_message_id, v_status
  from public.reports r where r.id = p_report_id;

  if not found or v_status <> 'open' then
    return false;
  end if;

  if p_action = 'dismiss' then
    update public.reports set status = 'dismissed' where id = p_report_id;
    return true;
  end if;
  if p_action = 'resolve' then
    update public.reports set status = 'resolved' where id = p_report_id;
    return true;
  end if;

  -- News, eventi e messaggi non hanno uno stato: non si nascondono, si
  -- eliminano. Le segnalazioni sul contenuto spariscono con lui (cascata).
  if v_news_id is not null or v_event_id is not null
     or v_message_id is not null or v_channel_message_id is not null then
    if p_action = 'hide' then
      raise exception 'this content cannot be hidden' using errcode = '23514';
    end if;
    if v_news_id is not null then
      delete from public.channel_news where id = v_news_id;
    elsif v_event_id is not null then
      delete from public.channel_events where id = v_event_id;
    elsif v_message_id is not null then
      delete from public.messages where id = v_message_id;
    else
      delete from public.channel_chat_messages where id = v_channel_message_id;
    end if;
    return true;
  end if;

  -- Nascondere o rimuovere il contenuto, poi chiudere tutte le segnalazioni
  -- aperte su di esso.
  if v_spot_id is not null then
    update public.spots
    set status = case when p_action = 'remove' then 'removed' else 'hidden' end
    where id = v_spot_id and status in ('published', 'hidden');
  else
    -- I commenti si nascondono ma non si rimuovono.
    if p_action = 'remove' then
      raise exception 'comments cannot be removed' using errcode = '23514';
    end if;
    update public.comments set status = 'hidden'
    where id = v_comment_id and status = 'published';
  end if;

  update public.reports
  set status = 'resolved'
  where status = 'open'
    and (spot_id = v_spot_id or comment_id = v_comment_id);
  return true;
end;
$$;

-- ============================================================
-- Permessi
-- ============================================================

revoke execute on function public.visible_chats()
  from public, anon, authenticated;
revoke execute on function public.my_chats_page(int, int) from public, anon;
revoke execute on function public.chat_detail(uuid) from public, anon;
revoke execute on function public.leave_chat(uuid) from public, anon;
revoke execute on function public.report_message(uuid, text, text)
  from public, anon;
grant execute on function public.my_chats_page(int, int) to authenticated;
grant execute on function public.chat_detail(uuid) to authenticated;
grant execute on function public.leave_chat(uuid) to authenticated;
grant execute on function public.report_message(uuid, text, text)
  to authenticated;

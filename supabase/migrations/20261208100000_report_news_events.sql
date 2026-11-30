-- Segnalare news ed eventi (#69).
--
-- Le news e gli eventi li scrive il proprietario del canale, quindi non può
-- moderarli da solo: le segnalazioni su di essi le vede **solo l'admin**
-- (`admin_reports_page`), mai il proprietario (`channel_reports_page` e
-- `resolve_report` non cambiano e le ignorano, perché passano dagli spot).
--
-- `reports` ha due colonne in più, `news_id` e `event_id`, con la cascata:
-- se la news o l'evento sparisce (rimosso dall'admin, eliminato dal
-- proprietario o con il canale) spariscono anche le sue segnalazioni. Ogni
-- segnalazione punta a **un solo** contenuto.
--
-- Funzioni nuove (security definer, solo `authenticated`):
--   report_news(p_news_id, p_reason, p_details)
--   report_event(p_event_id, p_reason, p_details)
--                       `true` se creata, `false` se il contenuto non esiste;
--                       `42501` per il proprietario del canale (non segnala il
--                       proprio contenuto) e per chi non ha sessione; `23505`
--                       se l'utente l'ha già segnalato; `23514` per motivo o
--                       dettagli non validi.
--
-- Funzioni dell'admin ricreate: `admin_reports_page` restituisce anche le
-- segnalazioni di news ed eventi (`kind` = `news` o `event`, `spot_id` nullo,
-- `spot_title` e `content` sono titolo e testo, `content_status` nullo); in
-- `admin_act_on_report` news ed eventi non si nascondono (non hanno uno stato):
-- `hide` dà `23514`, `remove` **elimina** il contenuto (definitivo) e con esso
-- le sue segnalazioni, `dismiss` e `resolve` valgono come per gli spot.

alter table public.reports
  add column news_id uuid
    references public.channel_news (id) on delete cascade,
  add column event_id uuid
    references public.channel_events (id) on delete cascade;

-- Un solo contenuto per segnalazione.
alter table public.reports drop constraint reports_check;
alter table public.reports
  add constraint reports_check check (
    num_nonnulls(spot_id, comment_id, news_id, event_id) = 1
  );

create unique index reports_reporter_news_key
  on public.reports (reporter_id, news_id) where news_id is not null;
create unique index reports_reporter_event_key
  on public.reports (reporter_id, event_id) where event_id is not null;

-- ============================================================
-- Segnalare
-- ============================================================

create function public.report_news(
  p_news_id uuid,
  p_reason text,
  p_details text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_channel_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  select n.channel_id into v_channel_id
  from public.channel_news n where n.id = p_news_id;
  if not found then
    return false;
  end if;
  if public.is_channel_owner(v_channel_id) then
    raise exception 'cannot report own content' using errcode = '42501';
  end if;

  insert into public.reports (reporter_id, news_id, reason, details)
  values (
    (select auth.uid()), p_news_id, p_reason, nullif(btrim(p_details), '')
  );
  return true;
end;
$$;

create function public.report_event(
  p_event_id uuid,
  p_reason text,
  p_details text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_channel_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  select e.channel_id into v_channel_id
  from public.channel_events e where e.id = p_event_id;
  if not found then
    return false;
  end if;
  if public.is_channel_owner(v_channel_id) then
    raise exception 'cannot report own content' using errcode = '42501';
  end if;

  insert into public.reports (reporter_id, event_id, reason, details)
  values (
    (select auth.uid()), p_event_id, p_reason, nullif(btrim(p_details), '')
  );
  return true;
end;
$$;

revoke execute on function public.report_news(uuid, text, text)
  from public, anon;
revoke execute on function public.report_event(uuid, text, text)
  from public, anon;
grant execute on function public.report_news(uuid, text, text)
  to authenticated;
grant execute on function public.report_event(uuid, text, text)
  to authenticated;

-- ============================================================
-- Admin
-- ============================================================

-- Stessa firma di prima: si può sostituire senza eliminarla.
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
        else 'event'
      end,
      s.id,
      coalesce(s.title, n.title, e.title),
      coalesce(c.content, s.content, n.body, e.description),
      r.reason,
      r.details,
      r.created_at,
      ch.name,
      ch.slug,
      coalesce(c.status, s.status),
      count(*) over (
        partition by coalesce(r.spot_id, r.comment_id, r.news_id, r.event_id)
      )
    from public.reports r
    left join public.comments c on c.id = r.comment_id
    left join public.spots s on s.id = coalesce(r.spot_id, c.spot_id)
    left join public.channel_news n on n.id = r.news_id
    left join public.channel_events e on e.id = r.event_id
    join public.channels ch
      on ch.id = coalesce(s.channel_id, n.channel_id, e.channel_id)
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
  v_status text;
begin
  if not public.is_admin() then
    raise exception 'not an admin' using errcode = '42501';
  end if;
  if p_action is null
     or p_action <> all (array['dismiss', 'resolve', 'hide', 'remove']) then
    raise exception 'invalid action' using errcode = '23514';
  end if;

  select r.spot_id, r.comment_id, r.news_id, r.event_id, r.status
  into v_spot_id, v_comment_id, v_news_id, v_event_id, v_status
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

  -- News ed eventi non hanno uno stato: non si nascondono, si eliminano. Le
  -- segnalazioni sul contenuto spariscono con lui (cascata).
  if v_news_id is not null or v_event_id is not null then
    if p_action = 'hide' then
      raise exception 'news and events cannot be hidden'
        using errcode = '23514';
    end if;
    if v_news_id is not null then
      delete from public.channel_news where id = v_news_id;
    else
      delete from public.channel_events where id = v_event_id;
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

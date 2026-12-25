-- =====================================================================
-- KINGS OF THE COURT — 1900 LIVE BROADCAST (YouTube / OBS / vMix)
--  * broadcasts     one per edition: what is on air, clock, look, YouTube
--  * sponsors       brands shown in rotation, L-screen and commercial break
--  * polls / votes  audience voting (site link / QR code and YouTube chat)
-- The graphics page (OBS) has no login: it reads everything through
-- get_broadcast(key), where the key is a secret that can be replaced.
-- =====================================================================

create table public.broadcasts (
  id               uuid primary key default gen_random_uuid(),
  tournament_id    uuid not null unique references public.tournaments(id) on delete cascade,
  output_key       uuid not null unique default gen_random_uuid(),
  match_id         uuid references public.matches(id) on delete set null,
  poll_id          uuid,                                    -- FK added after polls
  state            jsonb not null default '{"board": true, "sponsor_bug": true}'::jsonb,
  style            jsonb not null default '{}'::jsonb,
  -- clock: elapsed = clock_base_ms + (now - clock_started_at when running)
  clock_base_ms    bigint not null default 0 check (clock_base_ms >= 0),
  clock_started_at timestamptz,
  youtube_video_id text check (youtube_video_id ~ '^[A-Za-z0-9_-]{11}$'),
  youtube_chat_id  text,
  youtube_stats    jsonb not null default '{}'::jsonb,
  likes_goal       integer check (likes_goal > 0),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create table public.sponsors (
  id             uuid primary key default gen_random_uuid(),
  tournament_id  uuid not null references public.tournaments(id) on delete cascade,
  name           text not null check (length(trim(name)) between 2 and 60),
  tagline        text check (length(tagline) <= 120),
  phone          text check (length(phone) <= 40),
  link           text check (link is null or link ~* '^https?://'),
  logo_url       text,
  art_url        text,                                      -- full-screen 1920x1080 artwork
  color          text not null default '#FFFFFF' check (color ~ '^#[0-9A-Fa-f]{6}$'),
  script         text check (length(script) <= 2000),       -- what the commentator reads
  seconds        integer not null default 10 check (seconds between 3 and 120),
  is_active      boolean not null default true,
  sort_order     integer not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index sponsors_tournament_idx on public.sponsors (tournament_id, sort_order);

create table public.polls (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  question      text not null check (length(trim(question)) between 3 and 120),
  -- [{"label": "...", "sub": "...", "photo": "..."}]
  options       jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) between 2 and 8),
  status        text not null default 'draft' check (status in ('draft', 'open', 'closed')),
  chat_votes    boolean not null default true,
  opened_at     timestamptz,
  closes_at     timestamptz,
  created_at    timestamptz not null default now()
);
create unique index polls_one_open_uidx on public.polls (tournament_id) where status = 'open';
create index polls_tournament_idx on public.polls (tournament_id, created_at desc);

create table public.poll_votes (
  poll_id      uuid not null references public.polls(id) on delete cascade,
  voter        text not null,                -- random browser id (web) or hashed channel id (youtube)
  option_index integer not null check (option_index between 0 and 7),
  source       text not null check (source in ('web', 'youtube')),
  origin       text,                         -- salted hash of the network address (abuse limit)
  created_at   timestamptz not null default now(),
  primary key (poll_id, voter)
);
create index poll_votes_origin_idx on public.poll_votes (poll_id, origin);

alter table public.broadcasts add constraint broadcasts_poll_fk
  foreign key (poll_id) references public.polls(id) on delete set null;

-- Operators run the broadcast by default (an admin can switch it off per person).
create or replace function private.has_permission(p_permission text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when p.role = 'admin' then true
    when p.role = 'operator' then coalesce(
      (p.permissions ->> p_permission)::boolean,
      p_permission in ('match_status', 'match_score', 'match_events', 'match_finalize',
                       'view_teams', 'view_players', 'request_reopen', 'broadcast'))
    else false
  end
  from public.profiles p where p.id = auth.uid() and p.is_active
$$;

-- ---------------------------------------------------------------------
-- RLS: only the broadcast crew. The audience goes through RPCs.
-- ---------------------------------------------------------------------
alter table public.broadcasts enable row level security;
alter table public.sponsors   enable row level security;
alter table public.polls      enable row level security;
alter table public.poll_votes enable row level security;

create policy broadcasts_read on public.broadcasts for select to authenticated using (private.has_permission('broadcast'));
create policy sponsors_crew on public.sponsors for all to authenticated
  using (private.has_permission('broadcast')) with check (private.has_permission('broadcast'));
create policy polls_read on public.polls for select to authenticated using (private.has_permission('broadcast'));
create policy polls_insert on public.polls for insert to authenticated
  with check (private.has_permission('broadcast') and status = 'draft');
create policy polls_delete on public.polls for delete to authenticated using (private.has_permission('broadcast'));

revoke all on public.broadcasts, public.sponsors, public.polls, public.poll_votes from anon;
revoke insert, update, delete, truncate on public.broadcasts from authenticated;
revoke update, truncate on public.polls from authenticated;
revoke all on public.poll_votes from authenticated;

create trigger broadcasts_touch before update on public.broadcasts for each row execute function private.touch_updated_at();
create trigger sponsors_touch before update on public.sponsors for each row execute function private.touch_updated_at();

-- ---------------------------------------------------------------------
-- STORAGE: sponsor artwork — broadcast-media/{tournament_id}/file
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('broadcast-media', 'broadcast-media', true, 5242880, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create policy kotc_broadcast_media_read on storage.objects for select using (bucket_id = 'broadcast-media');
create policy kotc_broadcast_media_write on storage.objects for insert to authenticated
  with check (bucket_id = 'broadcast-media' and private.has_permission('broadcast')
              and exists (select 1 from public.tournaments t
                          where t.id = private.try_uuid((storage.foldername(objects.name))[1])));
create policy kotc_broadcast_media_update on storage.objects for update to authenticated
  using (bucket_id = 'broadcast-media' and private.has_permission('broadcast'));
create policy kotc_broadcast_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'broadcast-media' and private.has_permission('broadcast'));

-- ---------------------------------------------------------------------
-- CREW OPERATIONS
-- ---------------------------------------------------------------------
create or replace function public.ensure_broadcast(p_tournament_id uuid)
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  insert into public.broadcasts (tournament_id) values (p_tournament_id) on conflict (tournament_id) do nothing;
  select * into v_b from public.broadcasts where tournament_id = p_tournament_id;
  return v_b;
end $$;

create or replace function public.rotate_broadcast_key(p_tournament_id uuid)
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  update public.broadcasts set output_key = gen_random_uuid() where tournament_id = p_tournament_id returning * into v_b;
  return v_b;
end $$;

-- Merges keys (two operators can work together without erasing each other).
-- An item sent with "ttl" (seconds) receives "until", computed on the server.
create or replace function public.broadcast_patch(p_tournament_id uuid, p_state jsonb default '{}', p_style jsonb default '{}')
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts; v_state jsonb := '{}'; k text; v jsonb;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  if jsonb_typeof(p_state) <> 'object' or jsonb_typeof(p_style) <> 'object'
     or length(p_state::text) + length(p_style::text) > 20000 then
    raise exception 'Invalid broadcast data';
  end if;
  for k, v in select * from jsonb_each(p_state) loop
    if jsonb_typeof(v) = 'object' and jsonb_typeof(v -> 'ttl') = 'number' then
      v := (v - 'ttl') || jsonb_build_object('until', now() + make_interval(secs => least((v ->> 'ttl')::numeric, 86400)::double precision));
    end if;
    v_state := v_state || jsonb_build_object(k, v);
  end loop;
  update public.broadcasts set state = state || v_state, style = style || p_style
   where tournament_id = p_tournament_id returning * into v_b;
  if not found then raise exception 'Broadcast not found'; end if;
  return v_b;
end $$;

create or replace function public.broadcast_select_match(p_tournament_id uuid, p_match_id uuid)
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  if p_match_id is not null and not exists (select 1 from public.matches where id = p_match_id and tournament_id = p_tournament_id) then
    raise exception 'Match not found';
  end if;
  update public.broadcasts
     set match_id = p_match_id, clock_base_ms = 0, clock_started_at = null,
         state = (state - array['lower', 'comment', 'shootout', 'fouls', 'added', 'side', 'scene'])
                 || '{"period": "1T"}'::jsonb
   where tournament_id = p_tournament_id returning * into v_b;
  return v_b;
end $$;

create or replace function public.broadcast_clock(p_tournament_id uuid, p_action text, p_ms bigint default null)
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts; v_elapsed bigint;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  select * into v_b from public.broadcasts where tournament_id = p_tournament_id for update;
  if not found then raise exception 'Broadcast not found'; end if;
  v_elapsed := v_b.clock_base_ms + case when v_b.clock_started_at is null then 0
    else (extract(epoch from (clock_timestamp() - v_b.clock_started_at)) * 1000)::bigint end;
  if p_action = 'start' then
    if v_b.clock_started_at is null then v_b.clock_started_at := clock_timestamp(); end if;
  elsif p_action = 'pause' then
    v_b.clock_base_ms := v_elapsed; v_b.clock_started_at := null;
  elsif p_action = 'set' then
    v_b.clock_base_ms := greatest(0, coalesce(p_ms, 0));
    if v_b.clock_started_at is not null then v_b.clock_started_at := clock_timestamp(); end if;
  elsif p_action = 'adjust' then
    v_b.clock_base_ms := greatest(0, v_elapsed + coalesce(p_ms, 0));
    if v_b.clock_started_at is not null then v_b.clock_started_at := clock_timestamp(); end if;
  else
    raise exception 'Invalid clock action';
  end if;
  update public.broadcasts set clock_base_ms = v_b.clock_base_ms, clock_started_at = v_b.clock_started_at
   where id = v_b.id returning * into v_b;
  return v_b;
end $$;

create or replace function public.set_broadcast_youtube(p_tournament_id uuid, p_video_id text, p_likes_goal int default null)
returns public.broadcasts language plpgsql security definer set search_path = '' as $$
declare v_b public.broadcasts; v_id text := nullif(trim(p_video_id), '');
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  update public.broadcasts
     set youtube_chat_id = case when youtube_video_id is distinct from v_id then null else youtube_chat_id end,
         youtube_stats   = case when youtube_video_id is distinct from v_id then '{}'::jsonb else youtube_stats end,
         youtube_video_id = v_id, likes_goal = p_likes_goal
   where tournament_id = p_tournament_id returning * into v_b;
  return v_b;
end $$;

-- ---------------------------------------------------------------------
-- POLLS
-- ---------------------------------------------------------------------
create or replace function private.poll_json(p_poll_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'question', p.question, 'chat_votes', p.chat_votes, 'closes_at', p.closes_at,
    'status', case when p.status = 'open' and p.closes_at <= now() then 'closed' else p.status end,
    'total', (select count(*) from public.poll_votes v where v.poll_id = p.id),
    'options', (select jsonb_agg(o.value || jsonb_build_object('votes',
                  (select count(*) from public.poll_votes v where v.poll_id = p.id and v.option_index = o.ordinality - 1))
                  order by o.ordinality)
                from jsonb_array_elements(p.options) with ordinality o))
  from public.polls p where p.id = p_poll_id
$$;

create or replace function public.open_poll(p_poll_id uuid, p_minutes int default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_p public.polls;
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  select * into v_p from public.polls where id = p_poll_id for update;
  if not found then raise exception 'Poll not found'; end if;
  update public.polls set status = 'closed' where tournament_id = v_p.tournament_id and status = 'open' and id <> p_poll_id;
  update public.polls set status = 'open', opened_at = coalesce(opened_at, now()),
         closes_at = case when p_minutes > 0 then now() + make_interval(mins => p_minutes) end
   where id = p_poll_id;
  insert into public.broadcasts (tournament_id) values (v_p.tournament_id) on conflict (tournament_id) do nothing;
  update public.broadcasts set poll_id = p_poll_id where tournament_id = v_p.tournament_id;
  return private.poll_json(p_poll_id);
end $$;

create or replace function public.close_poll(p_poll_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  update public.polls set status = 'closed' where id = p_poll_id;
  return private.poll_json(p_poll_id);
end $$;

create or replace function public.get_poll_results(p_tournament_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require(private.has_permission('broadcast'), 'You are not allowed to run the broadcast');
  return coalesce((select jsonb_agg(private.poll_json(p.id) order by p.created_at desc)
                   from public.polls p where p.tournament_id = p_tournament_id), '[]'::jsonb);
end $$;

-- Audience vote (no login). One per browser, and a ceiling per network so a
-- single connection cannot flood the poll (a gym sharing Wi-Fi still fits).
create or replace function public.vote_poll(p_poll_id uuid, p_option int, p_voter uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_p public.polls; v_headers jsonb; v_ip text; v_origin text; v_new int;
begin
  select * into v_p from public.polls where id = p_poll_id;
  if not found or v_p.status <> 'open' or v_p.closes_at <= now() then raise exception 'Poll is closed'; end if;
  if p_voter is null or p_option is null or p_option < 0 or p_option >= jsonb_array_length(v_p.options) then
    raise exception 'Invalid vote';
  end if;
  v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  v_ip := coalesce(v_headers ->> 'cf-connecting-ip', split_part(v_headers ->> 'x-forwarded-for', ',', 1));
  if v_ip <> '' then
    v_origin := md5(p_poll_id::text || v_ip);
    if (select count(*) from public.poll_votes where poll_id = p_poll_id and origin = v_origin) >= 60 then
      raise exception 'Too many votes from this network';
    end if;
  end if;
  insert into public.poll_votes (poll_id, voter, option_index, source, origin)
  values (p_poll_id, p_voter::text, p_option, 'web', v_origin) on conflict do nothing;
  get diagnostics v_new = row_count;
  return private.poll_json(p_poll_id) || jsonb_build_object('accepted', v_new = 1);
end $$;

-- Called only by the youtube-live Edge Function: [{"channel": "...", "option": 0}]
create or replace function public.record_chat_votes(p_poll_id uuid, p_votes jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare v_p public.polls; v_new int;
begin
  select * into v_p from public.polls where id = p_poll_id;
  if not found or v_p.status <> 'open' or not v_p.chat_votes or v_p.closes_at <= now() then return 0; end if;
  insert into public.poll_votes (poll_id, voter, option_index, source)
  select p_poll_id, 'yt:' || md5(p_poll_id::text || (x ->> 'channel')), (x ->> 'option')::int, 'youtube'
  from jsonb_array_elements(p_votes) x
  where (x ->> 'option')::int between 0 and jsonb_array_length(v_p.options) - 1
  on conflict do nothing;
  get diagnostics v_new = row_count;
  return v_new;
end $$;

-- ---------------------------------------------------------------------
-- READ MODELS
-- ---------------------------------------------------------------------
create or replace function private.match_json(p_match_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', m.id, 'status', m.status, 'number', m.match_number, 'round', m.round_name, 'group', m.group_name,
    'venue', m.venue, 'scheduled_at', m.scheduled_at,
    'home_penalties', m.home_penalties, 'away_penalties', m.away_penalties, 'winner_team_id', m.winner_team_id,
    'home', jsonb_build_object('id', m.home_team_id, 'name', coalesce(m.home_team_name, m.home_source), 'short', m.home_team_short,
                               'logo', m.home_team_logo, 'score', coalesce(m.home_score, 0)),
    'away', jsonb_build_object('id', m.away_team_id, 'name', coalesce(m.away_team_name, m.away_source), 'short', m.away_team_short,
                               'logo', m.away_team_logo, 'score', coalesce(m.away_score, 0)))
  from public.v_matches m where m.id = p_match_id
$$;

create or replace function private.team_lineup(p_team_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', pl.id, 'name', pl.full_name, 'number', r.jersey_number,
                                               'position', r.position, 'photo', pl.photo_url)
                            order by (r.position = 'goalkeeper') desc nulls last, r.jersey_number nulls last, pl.full_name), '[]'::jsonb)
  from public.team_rosters r join public.players pl on pl.id = r.player_id
  where r.team_id = p_team_id and r.status = 'active'
$$;

-- Everything the graphics page needs, in one call. The key is the password.
create or replace function public.get_broadcast(p_key uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_b public.broadcasts; v_m public.matches;
begin
  select * into v_b from public.broadcasts where output_key = p_key;
  if not found then return null; end if;
  select * into v_m from public.matches where id = v_b.match_id;
  return jsonb_build_object(
    'now', clock_timestamp(),
    'state', v_b.state, 'style', v_b.style,
    'clock', jsonb_build_object('base_ms', v_b.clock_base_ms, 'started_at', v_b.clock_started_at),
    'youtube', v_b.youtube_stats || jsonb_build_object('likes_goal', v_b.likes_goal),
    'tournament', (select jsonb_build_object('name', t.name, 'edition', t.edition, 'slug', t.slug, 'logo', t.logo_url,
                     'timezone', t.settings ->> 'timezone') from public.tournaments t where t.id = v_b.tournament_id),
    'match', private.match_json(v_b.match_id),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'type', e.event_type, 'team_id', e.team_id, 'minute', e.minute,
                          'player', e.player_name, 'number', e.jersey_number, 'photo', e.player_photo, 'assist', e.assist_player_name)
                          order by e.created_at)
                        from public.v_match_events e where e.match_id = v_b.match_id), '[]'::jsonb),
    'lineups', jsonb_build_object('home', private.team_lineup(v_m.home_team_id), 'away', private.team_lineup(v_m.away_team_id)),
    'standings', coalesce((select jsonb_agg(jsonb_build_object('team', s.team_name, 'logo', s.team_logo, 'group', s.group_name,
                          'position', s.position, 'played', s.played, 'wins', s.wins, 'draws', s.draws, 'losses', s.losses,
                          'gd', s.goal_difference, 'points', s.points) order by s.group_name nulls first, s.position)
                        from public.v_standings s where s.tournament_id = v_b.tournament_id), '[]'::jsonb),
    'scorers', coalesce((select jsonb_agg(to_jsonb(x)) from (
                          select s.player_name as player, s.player_photo as photo, s.team_name as team, s.team_logo as logo, s.goals
                          from public.v_top_scorers s where s.tournament_id = v_b.tournament_id
                          order by s.goals desc, s.player_name limit 6) x), '[]'::jsonb),
    'schedule', coalesce((select jsonb_agg(private.match_json(x.id) order by x.scheduled_at nulls last, x.match_number) from (
                          select m.id, m.scheduled_at, m.match_number from public.matches m
                          where m.tournament_id = v_b.tournament_id and m.id is distinct from v_b.match_id
                            and m.status in ('scheduled', 'live', 'paused')
                          order by m.scheduled_at nulls last, m.match_number limit 6) x), '[]'::jsonb),
    'sponsors', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tagline', s.tagline, 'phone', s.phone,
                          'link', s.link, 'logo', s.logo_url, 'art', s.art_url, 'color', s.color, 'seconds', s.seconds)
                          order by s.sort_order, s.created_at)
                        from public.sponsors s where s.tournament_id = v_b.tournament_id and s.is_active), '[]'::jsonb),
    'poll', private.poll_json(v_b.poll_id));
end $$;

-- Public "Ao vivo" page: video, score, open poll and sponsors.
create or replace function public.get_live_page(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_t public.tournaments; v_b public.broadcasts; v_show boolean;
begin
  select * into v_t from public.tournaments where slug = lower(p_slug) and is_published;
  if not found then return null; end if;
  select * into v_b from public.broadcasts where tournament_id = v_t.id;
  v_show := private.teams_revealed(v_t.id)
            and exists (select 1 from public.matches m where m.id = v_b.match_id and m.is_published);
  return jsonb_build_object(
    'tournament', jsonb_build_object('name', v_t.name, 'edition', v_t.edition, 'slug', v_t.slug),
    'youtube_video_id', v_b.youtube_video_id,
    'match', case when v_show then private.match_json(v_b.match_id) end,
    'poll', case when exists (select 1 from public.polls p where p.id = v_b.poll_id and p.status <> 'draft')
                 then private.poll_json(v_b.poll_id) end,
    'sponsors', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'link', s.link, 'logo', s.logo_url, 'color', s.color)
                          order by s.sort_order, s.created_at)
                        from public.sponsors s where s.tournament_id = v_t.id and s.is_active), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- GRANTS
-- ---------------------------------------------------------------------
revoke execute on function
  public.ensure_broadcast(uuid), public.rotate_broadcast_key(uuid), public.broadcast_patch(uuid, jsonb, jsonb),
  public.broadcast_select_match(uuid, uuid), public.broadcast_clock(uuid, text, bigint),
  public.set_broadcast_youtube(uuid, text, int), public.open_poll(uuid, int), public.close_poll(uuid),
  public.get_poll_results(uuid) from public, anon;
grant execute on function
  public.ensure_broadcast(uuid), public.rotate_broadcast_key(uuid), public.broadcast_patch(uuid, jsonb, jsonb),
  public.broadcast_select_match(uuid, uuid), public.broadcast_clock(uuid, text, bigint),
  public.set_broadcast_youtube(uuid, text, int), public.open_poll(uuid, int), public.close_poll(uuid),
  public.get_poll_results(uuid) to authenticated, service_role;
revoke execute on function public.record_chat_votes(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.record_chat_votes(uuid, jsonb) to service_role;
revoke execute on function private.poll_json(uuid), private.match_json(uuid), private.team_lineup(uuid) from public, anon, authenticated;
grant execute on function public.get_broadcast(uuid), public.get_live_page(text), public.vote_poll(uuid, int, uuid)
  to anon, authenticated, service_role;

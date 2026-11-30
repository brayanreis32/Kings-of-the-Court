-- =====================================================================
-- KINGS OF THE COURT — 0100 CORE SCHEMA
-- Tables, constraints, foreign keys and indexes.
-- Text + CHECK constraints are used instead of enums so new values can be
-- added later with a simple constraint change (and FlutterFlow reads them
-- as plain strings).
-- =====================================================================

-- Private schema: helpers and internal routines. It is NOT exposed through
-- the Data API, so nothing inside it is callable directly by clients.
create schema if not exists private;

-- ---------------------------------------------------------------------
-- PROFILES (1:1 with auth.users)
-- role = the user's global, highest role (used for routing in the app).
-- Team-scoped powers (captain of team X, player of team Y) come from
-- team_captains / team_rosters, never from this column alone.
-- ---------------------------------------------------------------------
create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  full_name   text not null default '',
  email       text,
  phone       text,
  avatar_url  text,
  role        text not null default 'player'
              check (role in ('admin', 'operator', 'captain', 'player')),
  permissions jsonb not null default '{}'::jsonb,   -- fine-grained operator flags
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index profiles_role_idx on public.profiles (role);
create unique index profiles_email_uidx on public.profiles (lower(email)) where email is not null;

-- ---------------------------------------------------------------------
-- GLOBAL APP SETTINGS (Configurações)
-- ---------------------------------------------------------------------
create table public.app_settings (
  key         text primary key,
  value       jsonb not null default '{}'::jsonb,
  is_public   boolean not null default false,
  updated_by  uuid references public.profiles(id) on delete set null,
  updated_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- TOURNAMENTS (one row per edition)
-- ---------------------------------------------------------------------
create table public.tournaments (
  id               uuid primary key default gen_random_uuid(),
  name             text not null check (length(trim(name)) between 3 and 120),
  slug             text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  edition          integer not null check (edition > 0),
  description      text,
  logo_url         text,
  banner_url       text,
  venue            text,
  start_date       date,
  end_date         date,
  registration_fee numeric(10, 2) check (registration_fee is null or registration_fee >= 0),
  max_teams        integer not null default 10 check (max_teams between 2 and 256),
  format           text not null default 'knockout'
                   check (format in ('knockout', 'league', 'groups', 'groups_knockout')),
  status           text not null default 'draft'
                   check (status in ('draft', 'registration', 'ready', 'live', 'completed', 'archived')),
  is_published     boolean not null default false,
  rules            jsonb not null default '{}'::jsonb,  -- {"content": "<markdown>", "document_path": "..."}
  settings         jsonb not null default '{
      "match_duration_minutes": 20,
      "halves": 2,
      "half_time_minutes": 5,
      "break_between_matches_minutes": 10,
      "min_rest_minutes": 30,
      "courts": 1,
      "court_names": ["Quadra 1"],
      "daily_start_time": "09:00",
      "daily_end_time": "22:00",
      "timezone": "America/Sao_Paulo",
      "points": {"win": 3, "draw": 1, "loss": 0},
      "tiebreakers": ["points", "wins", "goal_difference", "goals_for", "head_to_head", "fair_play", "draw_lot"],
      "fair_play": {"yellow": 1, "red": 3},
      "cards": {"yellow_suspension_threshold": 2, "red_suspension_matches": 1},
      "walkover": {"score_for": 3, "score_against": 0},
      "knockout": {"draw_resolution": "penalties", "third_place_match": false},
      "groups": {"count": 2, "qualifiers_per_group": 2, "double_round": false},
      "league": {"double_round": false},
      "max_players_per_team": 12,
      "min_players_per_team": 5,
      "captains_can_add_players": true,
      "captain_additions_require_approval": false,
      "strict_goal_events": false,
      "auto_score_from_events": true
    }'::jsonb,
  champion_team_id uuid,              -- FK added after teams
  created_by       uuid references public.profiles(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint tournaments_dates_chk check (end_date is null or start_date is null or end_date >= start_date)
);
create index tournaments_status_idx on public.tournaments (status);
create index tournaments_published_idx on public.tournaments (is_published) where is_published;
create index tournaments_edition_idx on public.tournaments (edition);

-- ---------------------------------------------------------------------
-- CLUBS — optional identity that links a team across editions, so the
-- historical profile (titles, finals, goals...) can be aggregated.
-- ---------------------------------------------------------------------
create table public.clubs (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique,
  short_name text,
  logo_url   text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- TEAMS (per tournament)
-- ---------------------------------------------------------------------
create table public.teams (
  id                 uuid primary key default gen_random_uuid(),
  tournament_id      uuid not null references public.tournaments(id) on delete cascade,
  club_id            uuid references public.clubs(id) on delete set null,
  name               text not null check (length(trim(name)) between 2 and 60),
  short_name         text not null check (short_name ~ '^[A-Z0-9]{2,5}$'),
  logo_url           text,
  captain_profile_id uuid references public.profiles(id) on delete set null,
  status             text not null default 'registered'
                     check (status in ('pending', 'registered', 'confirmed', 'withdrawn', 'disqualified')),
  seed               integer check (seed is null or seed > 0),
  group_name         text,
  registered_at      timestamptz not null default now(),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  unique (tournament_id, name),
  unique (tournament_id, short_name),
  unique (id, tournament_id)          -- target for composite FKs (integrity across editions)
);
create index teams_tournament_idx on public.teams (tournament_id);
create index teams_club_idx on public.teams (club_id);
create index teams_captain_idx on public.teams (captain_profile_id);

alter table public.tournaments
  add constraint tournaments_champion_fk
  foreign key (champion_team_id, id) references public.teams(id, tournament_id) on delete set null (champion_team_id);

-- Private contact data, separated so that public team reads never leak it.
create table public.team_private (
  team_id       uuid primary key references public.teams(id) on delete cascade,
  contact_email text,
  contact_phone text,
  notes         text,
  updated_at    timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- PLAYERS (person, independent of editions)
-- ---------------------------------------------------------------------
create table public.players (
  id                 uuid primary key default gen_random_uuid(),
  profile_id         uuid unique references public.profiles(id) on delete set null,
  full_name          text not null check (length(trim(full_name)) between 2 and 120),
  photo_url          text,
  preferred_position text check (preferred_position in ('goalkeeper', 'defender', 'midfielder', 'forward')),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index players_name_idx on public.players (lower(full_name));

-- Personal data (e-mail, phone, birth date) is private.
create table public.player_private (
  player_id     uuid primary key references public.players(id) on delete cascade,
  email         text check (email is null or email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  phone         text,
  date_of_birth date,
  updated_at    timestamptz not null default now()
);
create unique index player_private_email_uidx on public.player_private (lower(email)) where email is not null;

-- ---------------------------------------------------------------------
-- TEAM ROSTERS (participation of a player in a team for one edition)
-- ---------------------------------------------------------------------
create table public.team_rosters (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  team_id       uuid not null,
  player_id     uuid not null references public.players(id) on delete cascade,
  jersey_number integer check (jersey_number between 0 and 99),
  position      text check (position in ('goalkeeper', 'defender', 'midfielder', 'forward')),
  status        text not null default 'active'
                check (status in ('pending', 'active', 'inactive', 'suspended', 'removed')),
  joined_at     timestamptz not null default now(),
  left_at       timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
-- A player belongs to at most one team per edition; numbers are unique per team.
create unique index team_rosters_player_per_tournament_uidx
  on public.team_rosters (tournament_id, player_id) where status <> 'removed';
create unique index team_rosters_jersey_uidx
  on public.team_rosters (team_id, jersey_number) where status <> 'removed' and jersey_number is not null;
create index team_rosters_team_idx on public.team_rosters (team_id);
create index team_rosters_player_idx on public.team_rosters (player_id);

-- ---------------------------------------------------------------------
-- TEAM CAPTAINS
-- ---------------------------------------------------------------------
create table public.team_captains (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  is_primary boolean not null default true,
  created_at timestamptz not null default now(),
  unique (team_id, profile_id)
);
create unique index team_captains_primary_uidx on public.team_captains (team_id) where is_primary;
create index team_captains_profile_idx on public.team_captains (profile_id);

-- ---------------------------------------------------------------------
-- ROUNDS / PHASES
-- ---------------------------------------------------------------------
create table public.tournament_rounds (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  name          text not null,
  stage_type    text not null check (stage_type in (
                  'league', 'group', 'preliminary', 'round_of_64', 'round_of_32', 'round_of_16',
                  'quarterfinal', 'semifinal', 'third_place', 'final', 'knockout')),
  round_order   integer not null check (round_order > 0),
  status        text not null default 'pending' check (status in ('pending', 'in_progress', 'completed')),
  created_at    timestamptz not null default now(),
  unique (tournament_id, round_order),
  unique (id, tournament_id)
);

-- ---------------------------------------------------------------------
-- DRAWS (sorteios) — immutable once confirmed
-- ---------------------------------------------------------------------
create table public.draws (
  id                  uuid primary key default gen_random_uuid(),
  tournament_id       uuid not null references public.tournaments(id) on delete cascade,
  draw_type           text not null check (draw_type in ('knockout', 'groups', 'league')),
  draw_data           jsonb not null,
  status              text not null default 'pending'
                      check (status in ('pending', 'confirmed', 'published', 'cancelled')),
  performed_by        uuid references public.profiles(id) on delete set null,
  performed_at        timestamptz not null default now(),
  confirmed_by        uuid references public.profiles(id) on delete set null,
  confirmed_at        timestamptz,
  published_at        timestamptz,
  cancelled_by        uuid references public.profiles(id) on delete set null,
  cancelled_at        timestamptz,
  cancellation_reason text,
  constraint draws_cancel_reason_chk check (status <> 'cancelled' or length(trim(coalesce(cancellation_reason, ''))) >= 5)
);
create unique index draws_one_active_uidx on public.draws (tournament_id, draw_type) where status <> 'cancelled';
create index draws_tournament_idx on public.draws (tournament_id, performed_at desc);

-- ---------------------------------------------------------------------
-- MATCHES
-- ---------------------------------------------------------------------
create table public.matches (
  id                   uuid primary key default gen_random_uuid(),
  tournament_id        uuid not null references public.tournaments(id) on delete cascade,
  round_id             uuid,
  draw_id              uuid references public.draws(id) on delete set null,
  match_number         integer check (match_number > 0),
  stage                text not null default 'knockout' check (stage in ('league', 'group', 'knockout')),
  group_name           text,
  bracket_position     integer,
  home_team_id         uuid,
  away_team_id         uuid,
  home_source          text,      -- label shown while the slot is TBD ("Vencedor Jogo 3")
  away_source          text,
  scheduled_at         timestamptz,
  venue                text,      -- court
  status               text not null default 'scheduled'
                       check (status in ('scheduled', 'live', 'paused', 'completed', 'postponed', 'cancelled')),
  home_score           integer check (home_score >= 0),
  away_score           integer check (away_score >= 0),
  home_penalties       integer check (home_penalties >= 0),
  away_penalties       integer check (away_penalties >= 0),
  decided_by           text check (decided_by in ('regular', 'penalties', 'walkover', 'draw_lot')),
  winner_team_id       uuid,
  next_match_id        uuid references public.matches(id) on delete set null,
  next_match_slot      text check (next_match_slot in ('home', 'away')),
  loser_next_match_id  uuid references public.matches(id) on delete set null,
  loser_next_match_slot text check (loser_next_match_slot in ('home', 'away')),
  is_published         boolean not null default true,
  notes                text,
  started_at           timestamptz,
  finalized_at         timestamptz,
  finalized_by         uuid references public.profiles(id) on delete set null,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  unique (tournament_id, match_number),
  unique (id, tournament_id),
  foreign key (round_id, tournament_id) references public.tournament_rounds(id, tournament_id) on delete set null (round_id),
  foreign key (home_team_id, tournament_id) references public.teams(id, tournament_id) on delete set null (home_team_id),
  foreign key (away_team_id, tournament_id) references public.teams(id, tournament_id) on delete set null (away_team_id),
  foreign key (winner_team_id, tournament_id) references public.teams(id, tournament_id) on delete set null (winner_team_id),
  constraint matches_distinct_teams_chk check (home_team_id <> away_team_id),
  constraint matches_winner_chk check (winner_team_id is null or winner_team_id in (home_team_id, away_team_id)),
  constraint matches_next_slot_chk check ((next_match_id is null) = (next_match_slot is null)),
  constraint matches_loser_slot_chk check ((loser_next_match_id is null) = (loser_next_match_slot is null)),
  constraint matches_completed_chk check (
    status <> 'completed' or (home_score is not null and away_score is not null
                              and home_team_id is not null and away_team_id is not null and finalized_at is not null))
);
create index matches_tournament_idx on public.matches (tournament_id, scheduled_at);
create index matches_round_idx on public.matches (round_id);
create index matches_status_idx on public.matches (tournament_id, status);
create index matches_home_idx on public.matches (home_team_id);
create index matches_away_idx on public.matches (away_team_id);
create index matches_next_idx on public.matches (next_match_id);
create index matches_loser_next_idx on public.matches (loser_next_match_id);

-- ---------------------------------------------------------------------
-- MATCH EVENTS (goals, cards...)
-- penalty_goal / penalty_miss = penalties DURING the match.
-- A penalty shoot-out is stored on matches.home_penalties/away_penalties.
-- ---------------------------------------------------------------------
create table public.match_events (
  id            uuid primary key default gen_random_uuid(),
  match_id      uuid not null,
  tournament_id uuid not null,
  team_id       uuid not null,
  player_id     uuid references public.players(id) on delete set null,
  event_type    text not null check (event_type in
                  ('goal', 'yellow_card', 'red_card', 'penalty_goal', 'penalty_miss', 'own_goal', 'other')),
  minute        integer check (minute between 0 and 200),
  description   text,
  created_by    uuid references public.profiles(id) on delete set null,
  created_at    timestamptz not null default now(),
  foreign key (match_id, tournament_id) references public.matches(id, tournament_id) on delete cascade,
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
create index match_events_match_idx on public.match_events (match_id, minute);
create index match_events_player_idx on public.match_events (player_id, event_type);
create index match_events_tournament_idx on public.match_events (tournament_id, event_type);

-- ---------------------------------------------------------------------
-- STANDINGS (materialised; recalculated by private.recalculate_standings)
-- ---------------------------------------------------------------------
create table public.standings (
  id               uuid primary key default gen_random_uuid(),
  tournament_id    uuid not null references public.tournaments(id) on delete cascade,
  team_id          uuid not null,
  group_name       text,
  position         integer,
  played           integer not null default 0,
  wins             integer not null default 0,
  draws            integer not null default 0,
  losses           integer not null default 0,
  goals_for        integer not null default 0,
  goals_against    integer not null default 0,
  goal_difference  integer not null default 0,
  points           integer not null default 0,
  yellow_cards     integer not null default 0,
  red_cards        integer not null default 0,
  fair_play_points integer not null default 0,
  lot_order        integer,           -- manual draw-lot result for unresolved ties
  form             text[] not null default '{}',
  sort_key         numeric[] not null default '{}',
  updated_at       timestamptz not null default now(),
  unique (tournament_id, team_id),
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
create index standings_rank_idx on public.standings (tournament_id, group_name, position);

-- ---------------------------------------------------------------------
-- ANNOUNCEMENTS
-- ---------------------------------------------------------------------
create table public.announcements (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid references public.tournaments(id) on delete cascade,
  title         text not null check (length(trim(title)) between 3 and 160),
  content       text not null,
  category      text not null default 'general'
                check (category in ('general', 'team', 'schedule_change', 'match', 'rules', 'final')),
  audience      text not null default 'public'
                check (audience in ('public', 'participants', 'captains', 'team', 'staff')),
  team_id       uuid references public.teams(id) on delete cascade,
  match_id      uuid references public.matches(id) on delete set null,
  pinned        boolean not null default false,
  published     boolean not null default false,
  published_at  timestamptz,
  created_by    uuid references public.profiles(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint announcements_team_chk check (audience <> 'team' or team_id is not null)
);
create index announcements_feed_idx on public.announcements (tournament_id, published, published_at desc);
create index announcements_team_idx on public.announcements (team_id);

-- ---------------------------------------------------------------------
-- AWARDS (champion, runner-up, top scorer, best player, best goalkeeper)
-- ---------------------------------------------------------------------
create table public.tournament_awards (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  award_type    text not null check (award_type in
                  ('champion', 'runner_up', 'third_place', 'top_scorer', 'best_player', 'best_goalkeeper', 'fair_play')),
  team_id       uuid references public.teams(id) on delete cascade,
  player_id     uuid references public.players(id) on delete cascade,
  value         numeric,
  notes         text,
  created_at    timestamptz not null default now(),
  unique (tournament_id, award_type),
  constraint awards_subject_chk check (team_id is not null or player_id is not null)
);

-- ---------------------------------------------------------------------
-- INVITATIONS (individual access for each participant)
-- ---------------------------------------------------------------------
create table public.invitations (
  id                  uuid primary key default gen_random_uuid(),
  tournament_id       uuid references public.tournaments(id) on delete cascade,
  team_id             uuid references public.teams(id) on delete cascade,
  player_id           uuid references public.players(id) on delete cascade,
  email               text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  invite_role         text not null default 'player' check (invite_role in ('player', 'captain', 'operator', 'admin')),
  status              text not null default 'pending'
                      check (status in ('pending', 'sent', 'accepted', 'revoked', 'expired')),
  token               uuid not null default gen_random_uuid() unique,
  invited_by          uuid references public.profiles(id) on delete set null,
  sent_at             timestamptz,
  accepted_at         timestamptz,
  accepted_profile_id uuid references public.profiles(id) on delete set null,
  expires_at          timestamptz not null default now() + interval '30 days',
  created_at          timestamptz not null default now()
);
create index invitations_email_idx on public.invitations (lower(email), status);
create index invitations_team_idx on public.invitations (team_id);

-- ---------------------------------------------------------------------
-- REQUESTS (captain roster changes, operator reopen requests)
-- ---------------------------------------------------------------------
create table public.roster_change_requests (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  team_id       uuid not null,
  player_id     uuid references public.players(id) on delete cascade,
  request_type  text not null check (request_type in ('add_player', 'remove_player', 'update_player', 'change_jersey')),
  payload       jsonb not null default '{}'::jsonb,
  notes         text,
  status        text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by  uuid references public.profiles(id) on delete set null,
  reviewed_by   uuid references public.profiles(id) on delete set null,
  reviewed_at   timestamptz,
  review_notes  text,
  created_at    timestamptz not null default now(),
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
create index roster_change_requests_team_idx on public.roster_change_requests (team_id, status);

create table public.match_reopen_requests (
  id            uuid primary key default gen_random_uuid(),
  match_id      uuid not null,
  tournament_id uuid not null,
  reason        text not null check (length(trim(reason)) >= 5),
  status        text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  requested_by  uuid references public.profiles(id) on delete set null,
  reviewed_by   uuid references public.profiles(id) on delete set null,
  reviewed_at   timestamptz,
  review_notes  text,
  created_at    timestamptz not null default now(),
  foreign key (match_id, tournament_id) references public.matches(id, tournament_id) on delete cascade
);
create index match_reopen_requests_status_idx on public.match_reopen_requests (status, created_at);

-- ---------------------------------------------------------------------
-- AUDIT LOGS (append-only)
-- ---------------------------------------------------------------------
create table public.audit_logs (
  id            uuid primary key default gen_random_uuid(),
  actor_id      uuid references public.profiles(id) on delete set null,
  actor_role    text,
  tournament_id uuid references public.tournaments(id) on delete set null,
  action        text not null,
  entity_type   text not null,
  entity_id     uuid,
  old_data      jsonb,
  new_data      jsonb,
  reason        text,
  created_at    timestamptz not null default now()
);
create index audit_logs_tournament_idx on public.audit_logs (tournament_id, created_at desc);
create index audit_logs_entity_idx on public.audit_logs (entity_type, entity_id);
create index audit_logs_actor_idx on public.audit_logs (actor_id, created_at desc);

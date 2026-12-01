-- =====================================================================
-- KINGS OF THE COURT — 0900 PUBLIC TEAM REGISTRATION + PAYMENTS
-- A captain opens the registration link, creates his own account (via the
-- register-team Edge Function), registers the team and roster, then sends
-- the payment receipt (Zelle). The admin reviews receipts; once the minimum
-- deposit is confirmed the team becomes "registered" and enters the draw.
--
-- settings.registration = {"open": true, "zelle": "...", "zelle_name": "...",
--                          "min_deposit_percent": 25, "instructions": "..."}
-- =====================================================================

-- ---------------------------------------------------------------------
-- PAYMENTS
-- ---------------------------------------------------------------------
create table public.team_payments (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  team_id       uuid not null,
  amount        numeric(10, 2) not null check (amount > 0),
  method        text not null default 'zelle' check (method in ('zelle', 'cash', 'card', 'other')),
  receipt_path  text,
  note          text,
  status        text not null default 'pending' check (status in ('pending', 'confirmed', 'rejected')),
  submitted_by  uuid references public.profiles(id) on delete set null,
  reviewed_by   uuid references public.profiles(id) on delete set null,
  reviewed_at   timestamptz,
  review_note   text,
  created_at    timestamptz not null default now(),
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
create index team_payments_team_idx on public.team_payments (team_id, status);
alter table public.team_payments enable row level security;
create policy team_payments_select on public.team_payments for select to authenticated
  using (private.is_admin() or private.is_team_captain(team_id));
revoke insert, update, delete, truncate on public.team_payments from anon, authenticated;
create trigger team_payments_audit after insert or update or delete on public.team_payments
  for each row execute function private.audit_row_change('payment');

-- Pending registrations are not shown on the public portal.
drop policy if exists teams_select on public.teams;
create policy teams_select on public.teams for select
  using ((status <> 'pending' and private.can_view_tournament(tournament_id))
         or private.is_staff() or private.is_team_member(id));

-- ---------------------------------------------------------------------
-- Public info for the registration page (works without login)
-- ---------------------------------------------------------------------
create or replace function public.get_registration_info(p_slug text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tournament_id', t.id, 'name', t.name, 'edition', t.edition, 'slug', t.slug, 'venue', t.venue,
    'start_date', t.start_date, 'end_date', t.end_date, 'logo_url', t.logo_url, 'format', t.format,
    'modality', t.settings ->> 'modality',
    'registration_fee', t.registration_fee,
    'prize_amount', t.settings -> 'prize_amount',
    'open', coalesce((t.settings #>> '{registration,open}')::boolean, false) and t.status in ('draft', 'registration', 'ready'),
    'zelle', t.settings #>> '{registration,zelle}',
    'zelle_name', t.settings #>> '{registration,zelle_name}',
    'min_deposit_percent', coalesce((t.settings #>> '{registration,min_deposit_percent}')::numeric, 25),
    'instructions', t.settings #>> '{registration,instructions}',
    'max_players', coalesce((t.settings ->> 'max_players_per_team')::int, 12),
    'min_players', coalesce((t.settings ->> 'min_players_per_team')::int, 1),
    'max_teams', t.max_teams,
    'teams_registered', (select count(*) from public.teams x where x.tournament_id = t.id and x.status <> 'withdrawn' and x.status <> 'disqualified'))
  from public.tournaments t where t.slug = lower(p_slug)
$$;

-- ---------------------------------------------------------------------
-- Registration (called ONLY by the register-team Edge Function with the
-- service role, right after it created the captain's auth user).
-- Atomic: team + contact + captain + roster.
-- payload: {slug, team_name, short_name, captain_name, phone, email,
--           captain_plays, captain_jersey, players: [{name, jersey, email, position}]}
-- ---------------------------------------------------------------------
create or replace function public.register_team_service(p_user_id uuid, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_team uuid;
  v_player uuid;
  v_p jsonb;
  v_count int;
  v_max int;
  v_name text := trim(coalesce(p_payload ->> 'team_name', ''));
  v_short text := upper(regexp_replace(coalesce(p_payload ->> 'short_name', ''), '[^A-Za-z0-9]', '', 'g'));
  v_email text := lower(trim(coalesce(p_payload ->> 'email', '')));
  v_cap_name text := trim(coalesce(p_payload ->> 'captain_name', ''));
  v_jerseys int[] := '{}';
  v_j int;
begin
  select * into v_t from public.tournaments where slug = lower(p_payload ->> 'slug') for update;
  if not found then raise exception 'Campeonato não encontrado'; end if;
  if not coalesce((v_t.settings #>> '{registration,open}')::boolean, false) or v_t.status not in ('draft', 'registration', 'ready') then
    raise exception 'As inscrições deste campeonato estão fechadas';
  end if;
  select count(*) into v_count from public.teams where tournament_id = v_t.id and status not in ('withdrawn', 'disqualified');
  if v_count >= v_t.max_teams then raise exception 'Todas as vagas já foram preenchidas'; end if;
  if length(v_name) < 2 then raise exception 'Informe o nome do time'; end if;
  if v_short = '' then v_short := upper(left(regexp_replace(v_name, '[^A-Za-z0-9]', '', 'g'), 3)); end if;
  v_short := left(v_short, 5);
  if length(v_short) < 2 then v_short := 'T' || (v_count + 1); end if;
  if exists (select 1 from public.teams where tournament_id = v_t.id and lower(name) = lower(v_name)) then
    raise exception 'Já existe um time com esse nome neste campeonato';
  end if;
  if exists (select 1 from public.teams where tournament_id = v_t.id and short_name = v_short) then
    v_short := left(v_short, 4) || (v_count + 1) % 10;
  end if;
  if length(v_cap_name) < 2 then raise exception 'Informe o nome do capitão'; end if;
  v_max := coalesce((v_t.settings ->> 'max_players_per_team')::int, 99);
  v_count := jsonb_array_length(coalesce(p_payload -> 'players', '[]'))
             + (case when coalesce((p_payload ->> 'captain_plays')::boolean, false) then 1 else 0 end);
  if v_count > v_max then
    raise exception 'O elenco passa do limite de % jogadores', v_max;
  end if;

  perform private.begin_trusted('team registration');
  update public.profiles set full_name = v_cap_name, phone = nullif(trim(coalesce(p_payload ->> 'phone', '')), ''),
                             role = case when role = 'player' then 'captain' else role end
   where id = p_user_id;

  insert into public.teams (tournament_id, name, short_name, status) values (v_t.id, v_name, v_short, 'pending')
  returning id into v_team;
  insert into public.team_private (team_id, contact_email, contact_phone)
  values (v_team, v_email, nullif(trim(coalesce(p_payload ->> 'phone', '')), ''));
  insert into public.team_captains (team_id, profile_id, is_primary) values (v_team, p_user_id, true);

  -- captain as a player
  if coalesce((p_payload ->> 'captain_plays')::boolean, false) then
    select id into v_player from public.players where profile_id = p_user_id;
    if v_player is null then
      insert into public.players (full_name, profile_id) values (v_cap_name, p_user_id) returning id into v_player;
      insert into public.player_private (player_id, email, phone)
      values (v_player, v_email, nullif(trim(coalesce(p_payload ->> 'phone', '')), ''))
      on conflict (player_id) do nothing;
    end if;
    v_j := nullif(p_payload ->> 'captain_jersey', '')::int;
    if v_j is not null then v_jerseys := v_jerseys || v_j; end if;
    insert into public.team_rosters (tournament_id, team_id, player_id, jersey_number, status)
    values (v_t.id, v_team, v_player, v_j, 'active');
  end if;

  for v_p in select * from jsonb_array_elements(coalesce(p_payload -> 'players', '[]')) loop
    if length(trim(coalesce(v_p ->> 'name', ''))) < 2 then continue; end if;
    v_j := nullif(v_p ->> 'jersey', '')::int;
    if v_j is not null and v_j = any (v_jerseys) then
      raise exception 'O número % está repetido no elenco', v_j;
    end if;
    if v_j is not null then v_jerseys := v_jerseys || v_j; end if;
    v_player := null;
    if nullif(trim(coalesce(v_p ->> 'email', '')), '') is not null then
      select player_id into v_player from public.player_private where lower(email) = lower(trim(v_p ->> 'email'));
    end if;
    if v_player is null then
      insert into public.players (full_name, preferred_position) values (trim(v_p ->> 'name'), nullif(v_p ->> 'position', ''))
      returning id into v_player;
      insert into public.player_private (player_id, email, phone)
      values (v_player, nullif(lower(trim(coalesce(v_p ->> 'email', ''))), ''), nullif(trim(coalesce(v_p ->> 'phone', '')), ''));
    end if;
    insert into public.team_rosters (tournament_id, team_id, player_id, jersey_number, position, status)
    values (v_t.id, v_team, v_player, v_j, nullif(v_p ->> 'position', ''), 'active');
  end loop;

  if v_t.status = 'draft' then update public.tournaments set status = 'registration' where id = v_t.id; end if;
  perform private.log_audit('team.registered', 'team', v_team, v_t.id, null,
                            jsonb_build_object('team', v_name, 'captain', v_cap_name, 'email', v_email,
                                               'players', jsonb_array_length(coalesce(p_payload -> 'players', '[]'))));
  perform private.end_trusted();
  return jsonb_build_object('team_id', v_team, 'tournament_id', v_t.id, 'short_name', v_short);
end $$;

-- ---------------------------------------------------------------------
-- Captain: crest / name while pending, payments
-- ---------------------------------------------------------------------
create or replace function public.update_my_team(p_team_id uuid, p_name text default null, p_short_name text default null,
                                                 p_logo_url text default null, p_remove_logo boolean default false)
returns public.teams language plpgsql security definer set search_path = '' as $$
declare v_team public.teams;
begin
  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'Time não encontrado'; end if;
  perform private.require(private.is_admin() or private.is_team_captain(p_team_id), 'Somente o capitão do time');
  if (p_name is not null or p_short_name is not null) and v_team.status <> 'pending' and not private.is_admin() then
    raise exception 'O nome do time só pode ser alterado pela organização depois da confirmação';
  end if;
  perform private.begin_trusted('team updated by captain');
  update public.teams set
    name = coalesce(nullif(trim(p_name), ''), name),
    short_name = coalesce(nullif(upper(regexp_replace(coalesce(p_short_name, ''), '[^A-Za-z0-9]', '', 'g')), ''), short_name),
    logo_url = case when p_remove_logo then null else coalesce(p_logo_url, logo_url) end
  where id = p_team_id returning * into v_team;
  perform private.end_trusted();
  return v_team;
end $$;

create or replace function public.submit_payment(p_team_id uuid, p_amount numeric, p_receipt_path text default null,
                                                 p_method text default 'zelle', p_note text default null)
returns public.team_payments language plpgsql security definer set search_path = '' as $$
declare v_team public.teams; v_pay public.team_payments;
begin
  select * into v_team from public.teams where id = p_team_id;
  if not found then raise exception 'Time não encontrado'; end if;
  perform private.require(private.is_admin() or private.is_team_captain(p_team_id), 'Somente o capitão do time');
  if p_amount is null or p_amount <= 0 then raise exception 'Informe o valor pago'; end if;
  if p_receipt_path is null and not private.is_admin() then raise exception 'Envie o comprovante de pagamento'; end if;
  if p_receipt_path is not null and split_part(p_receipt_path, '/', 1) <> p_team_id::text then
    raise exception 'Comprovante inválido';
  end if;
  insert into public.team_payments (tournament_id, team_id, amount, method, receipt_path, note, submitted_by,
                                    status, reviewed_by, reviewed_at)
  values (v_team.tournament_id, p_team_id, round(p_amount, 2), coalesce(p_method, 'zelle'), p_receipt_path, p_note, auth.uid(),
          case when private.is_admin() then 'confirmed' else 'pending' end,
          case when private.is_admin() then auth.uid() end, case when private.is_admin() then now() end)
  returning * into v_pay;
  if private.is_admin() then perform private.refresh_team_registration(p_team_id); end if;
  return v_pay;
end $$;

-- Pending team becomes "registered" once the confirmed total reaches the minimum deposit.
create or replace function private.refresh_team_registration(p_team_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_team public.teams; v_t public.tournaments; v_paid numeric; v_min numeric;
begin
  select * into v_team from public.teams where id = p_team_id;
  select * into v_t from public.tournaments where id = v_team.tournament_id;
  select coalesce(sum(amount), 0) into v_paid from public.team_payments where team_id = p_team_id and status = 'confirmed';
  v_min := coalesce(v_t.registration_fee, 0) * coalesce((v_t.settings #>> '{registration,min_deposit_percent}')::numeric, 25) / 100;
  perform private.begin_trusted('payment confirmed');
  if v_team.status = 'pending' and v_paid >= v_min and v_paid > 0 then
    update public.teams set status = 'registered' where id = p_team_id;
  end if;
  if v_t.registration_fee is not null and v_paid >= v_t.registration_fee and v_team.status in ('pending', 'registered') then
    update public.teams set status = 'confirmed' where id = p_team_id;
  end if;
  perform private.end_trusted();
end $$;

create or replace function public.review_payment(p_payment_id uuid, p_approve boolean, p_note text default null)
returns public.team_payments language plpgsql security definer set search_path = '' as $$
declare v_pay public.team_payments;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  update public.team_payments set status = case when p_approve then 'confirmed' else 'rejected' end,
         reviewed_by = auth.uid(), reviewed_at = now(), review_note = p_note
   where id = p_payment_id and status = 'pending' returning * into v_pay;
  if not found then raise exception 'Pagamento não encontrado ou já revisado'; end if;
  perform private.refresh_team_registration(v_pay.team_id);
  return v_pay;
end $$;

create or replace function public.get_team_payment_summary(p_team_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_team public.teams; v_t public.tournaments; v_conf numeric; v_pend numeric;
begin
  perform private.require(private.is_staff() or private.is_team_captain(p_team_id), 'Sem permissão');
  select * into v_team from public.teams where id = p_team_id;
  select * into v_t from public.tournaments where id = v_team.tournament_id;
  select coalesce(sum(amount) filter (where status = 'confirmed'), 0), coalesce(sum(amount) filter (where status = 'pending'), 0)
    into v_conf, v_pend from public.team_payments where team_id = p_team_id;
  return jsonb_build_object(
    'team_status', v_team.status, 'fee', v_t.registration_fee,
    'min_deposit', round(coalesce(v_t.registration_fee, 0) * coalesce((v_t.settings #>> '{registration,min_deposit_percent}')::numeric, 25) / 100, 2),
    'min_deposit_percent', coalesce((v_t.settings #>> '{registration,min_deposit_percent}')::numeric, 25),
    'confirmed', v_conf, 'pending', v_pend, 'balance', greatest(coalesce(v_t.registration_fee, 0) - v_conf, 0),
    'zelle', v_t.settings #>> '{registration,zelle}', 'zelle_name', v_t.settings #>> '{registration,zelle_name}');
end $$;

-- ---------------------------------------------------------------------
-- STORAGE: captains upload their crest; receipts in a private bucket
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('payment-receipts', 'payment-receipts', false, 10485760,
   array['image/png', 'image/jpeg', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists kotc_team_logo_write on storage.objects;
drop policy if exists kotc_team_logo_update on storage.objects;
create policy kotc_team_logo_write on storage.objects for insert to authenticated
  with check (bucket_id = 'team-logos'
              and exists (select 1 from public.teams t where t.id = private.try_uuid((storage.foldername(name))[1]))
              and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))));
create policy kotc_team_logo_update on storage.objects for update to authenticated
  using (bucket_id = 'team-logos'
         and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))));

create policy kotc_receipts_read on storage.objects for select to authenticated
  using (bucket_id = 'payment-receipts'
         and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))));
create policy kotc_receipts_write on storage.objects for insert to authenticated
  with check (bucket_id = 'payment-receipts'
              and exists (select 1 from public.teams t where t.id = private.try_uuid((storage.foldername(name))[1]))
              and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))));

-- Realtime: admin sees registrations and receipts arrive live
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'team_payments') then
    alter publication supabase_realtime add table public.team_payments;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------
revoke execute on function private.refresh_team_registration(uuid) from public, anon, authenticated;
revoke execute on function public.get_registration_info(text), public.register_team_service(uuid, jsonb),
  public.update_my_team(uuid, text, text, text, boolean), public.submit_payment(uuid, numeric, text, text, text),
  public.review_payment(uuid, boolean, text), public.get_team_payment_summary(uuid) from public, anon, authenticated;
grant execute on function public.get_registration_info(text) to anon, authenticated, service_role;
grant execute on function public.register_team_service(uuid, jsonb) to service_role;
grant execute on function public.update_my_team(uuid, text, text, text, boolean), public.submit_payment(uuid, numeric, text, text, text),
  public.review_payment(uuid, boolean, text), public.get_team_payment_summary(uuid) to authenticated, service_role;

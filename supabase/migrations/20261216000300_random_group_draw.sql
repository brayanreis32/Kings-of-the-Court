-- Group draws: the destination group of each ball is now random too.
-- Before, teams were shuffled but groups were filled in a fixed rotation
-- (A, B, C, D, A, B, ...). Now the balanced list of group letters is shuffled
-- with gen_random_uuid() as well, so neither the team nor the group of the
-- next ball can be predicted. Seeded teams still get one distinct group each.

create or replace function private.shuffle_texts(p_items text[])
returns text[] language sql volatile as $$
  select coalesce(array_agg(x order by gen_random_uuid()), '{}') from unnest(p_items) as x
$$;

-- Removes one occurrence of each element of p_remove from p_items.
create or replace function private.remove_once(p_items text[], p_remove text[])
returns text[] language plpgsql immutable as $$
declare r text; i int; v text[] := p_items;
begin
  foreach r in array coalesce(p_remove, '{}') loop
    i := array_position(v, r);
    if i is not null then v := v[1:i - 1] || v[i + 1:]; end if;
  end loop;
  return v;
end $$;

create or replace function public.perform_draw(
  p_tournament_id uuid, p_team_ids uuid[] default null, p_options jsonb default '{}'::jsonb)
returns public.draws language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_type text;
  v_teams uuid[];
  v_n int;
  v_order uuid[];
  v_direct uuid[];
  v_rest uuid[];
  v_data jsonb;
  v_size int;
  v_pos int[];
  v_groups int;
  v_seeded uuid[];
  v_group_of jsonb := '{}';
  v_seq jsonb := '[]';
  v_pairs jsonb := '[]';
  v_entries jsonb := '[]';
  i int; k int;
  v_letter text;
  v_letters text[];
  v_manual jsonb;
  v_used text[];
  v_draw public.draws;
begin
  perform private.require(private.is_admin(), 'Only administrators can perform a draw');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Tournament not found'; end if;
  if v_t.status not in ('draft', 'registration', 'ready') then
    raise exception 'Draws are only allowed before the tournament starts (status: %)', v_t.status;
  end if;

  v_type := case v_t.format when 'knockout' then 'knockout' when 'league' then 'league' else 'groups' end;
  if exists (select 1 from public.draws where tournament_id = p_tournament_id and draw_type = v_type and status <> 'cancelled') then
    raise exception 'There is already an active % draw. Cancel it (with a reason) before drawing again.', v_type;
  end if;
  if exists (select 1 from public.matches where tournament_id = p_tournament_id
             and (v_type <> 'groups' or stage = 'group')) then
    raise exception 'Matches already exist for this stage. Remove them before drawing.';
  end if;

  if p_team_ids is null then
    select array_agg(id) into v_teams from public.teams
    where tournament_id = p_tournament_id and status in ('registered', 'confirmed');
  else
    select array_agg(distinct x) into v_teams from unnest(p_team_ids) x;
    if array_length(v_teams, 1) <> array_length(p_team_ids, 1) then raise exception 'Duplicate teams in the draw'; end if;
    if exists (select 1 from unnest(v_teams) x where not exists (
                 select 1 from public.teams t where t.id = x and t.tournament_id = p_tournament_id
                 and t.status in ('registered', 'confirmed'))) then
      raise exception 'Every team must belong to this tournament and be registered/confirmed';
    end if;
  end if;
  v_n := coalesce(array_length(v_teams, 1), 0);
  if v_n < 2 then raise exception 'At least 2 teams are required'; end if;
  if v_n > v_t.max_teams then raise exception 'Too many teams (% > max %)', v_n, v_t.max_teams; end if;

  if v_type = 'knockout' then
    -- Optional direct entries (byes) go to the top of the seed list, drawn among themselves.
    select coalesce(array_agg(x::uuid), '{}') into v_direct
      from jsonb_array_elements_text(coalesce(p_options -> 'bye_team_ids', '[]')) x
      where x::uuid = any (v_teams);
    select coalesce(array_agg(x), '{}') into v_rest from unnest(v_teams) x where not (x = any (v_direct));
    v_order := private.shuffle_uuids(v_direct) || private.shuffle_uuids(v_rest);
    v_size := 1; while v_size < v_n loop v_size := v_size * 2; end loop;
    v_pos := private.seed_positions(v_size);
    for i in 1..v_n loop
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'seed', i,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    for k in 1..(v_size / 2) loop
      if v_pos[2 * k - 1] <= v_n and v_pos[2 * k] <= v_n then
        v_pairs := v_pairs || jsonb_build_object('slot', k, 'home_team_id', v_order[v_pos[2 * k - 1]],
                                                 'away_team_id', v_order[v_pos[2 * k]]);
      else
        v_entries := v_entries || to_jsonb(v_order[least(v_pos[2 * k - 1], v_pos[2 * k])]);
      end if;
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'bracket_size', v_size,
                                 'byes', v_size - v_n, 'seed_order', to_jsonb(v_order), 'sequence', v_seq,
                                 'first_round', v_pairs, 'direct_entries', v_entries, 'options', p_options);

  elsif v_type = 'groups' then
    v_groups := coalesce((p_options ->> 'group_count')::int, private.setting_int(v_t.settings, '{groups,count}', 2));
    if v_groups < 1 or v_groups > v_n / 2 then raise exception 'Invalid number of groups: %', v_groups; end if;
    v_manual := p_options -> 'manual_groups';
    if v_manual is not null and jsonb_typeof(v_manual) = 'object' and v_manual <> '{}'::jsonb then
      -- Manual draw: the draw was done outside the system (on paper, live on
      -- stage...) and the admin only records which group each team went to.
      if exists (select 1 from unnest(v_teams) x where not (v_manual ? x::text)) then
        raise exception 'Every team must be assigned to a group';
      end if;
      if exists (select 1 from jsonb_each_text(v_manual) m
                 where not (m.key::uuid = any (v_teams))
                    or m.value !~ '^[A-Z]$' or ascii(m.value) - 64 > v_groups) then
        raise exception 'Invalid manual groups: use teams of this draw and letters A-%', chr(64 + v_groups);
      end if;
      if exists (select 1 from generate_series(1, v_groups) gx(n)
                 where (select count(*) from jsonb_each_text(v_manual) m where m.value = chr(64 + gx.n)) < 2) then
        raise exception 'Each group needs at least 2 teams';
      end if;
      select array_agg(key::uuid order by value, (select name from public.teams where id = key::uuid)),
             array_agg(value order by value, (select name from public.teams where id = key::uuid))
        into v_order, v_letters
        from jsonb_each_text(v_manual);
    else
      -- Seeded teams (heads of group) are spread first, one per group.
      select coalesce(array_agg(x), '{}') into v_seeded
        from (select (jsonb_array_elements_text(coalesce(p_options -> 'seeded_team_ids', '[]')))::uuid x) s
        where x = any (v_teams);
      if array_length(v_seeded, 1) > v_groups then raise exception 'More seeded teams than groups'; end if;
      select coalesce(array_agg(x), '{}') into v_rest from unnest(v_teams) x where not (x = any (v_seeded));
      v_order := private.shuffle_uuids(v_seeded) || private.shuffle_uuids(v_rest);
      -- Balanced multiset of group letters (sizes differ by at most one).
      select array_agg(chr(65 + ((gs.n - 1) % v_groups)) order by gs.n) into v_letters from generate_series(1, v_n) gs(n);
      -- Seeded teams: distinct random groups.
      k := coalesce(array_length(v_seeded, 1), 0);
      v_used := (private.shuffle_texts((select array_agg(chr(64 + gg.n)) from generate_series(1, v_groups) gg(n))))[1:k];
      -- Remaining letters (one copy of each used letter removed), in random order.
      v_letters := coalesce(v_used, '{}') || private.shuffle_texts(private.remove_once(v_letters, coalesce(v_used, '{}')));
    end if;
    for i in 1..v_n loop
      v_letter := v_letters[i];
      v_group_of := v_group_of || jsonb_build_object(v_order[i]::text, v_letter);
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'group', v_letter,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'group_count', v_groups,
                                 'groups', (select jsonb_object_agg(g, ids) from (
                                              select value as g, jsonb_agg(key::uuid order by key) as ids
                                              from jsonb_each_text(v_group_of) group by value) z),
                                 'sequence', v_seq, 'options', p_options,
                                 'manual', v_manual is not null and v_manual <> '{}'::jsonb);
  else
    v_order := private.shuffle_uuids(v_teams);
    for i in 1..v_n loop
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'position', i,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'fixture_order', to_jsonb(v_order),
                                 'sequence', v_seq, 'options', p_options);
  end if;

  insert into public.draws (tournament_id, draw_type, draw_data, status, performed_by, performed_at)
  values (p_tournament_id, v_type, v_data, 'pending', auth.uid(), now())
  returning * into v_draw;
  perform private.log_audit('draw.performed', 'draw', v_draw.id, p_tournament_id, null, to_jsonb(v_draw));
  return v_draw;
end $$;

revoke execute on function private.shuffle_texts(text[]) from public, anon, authenticated;
revoke execute on function private.remove_once(text[], text[]) from public, anon, authenticated;

-- Tie-break criteria "fewer red cards" and "fewer yellow cards"
-- (official Edition 1 order: points, wins, goal difference, goals for,
--  fewer red cards, fewer yellow cards, draw lot).

create or replace function private.tiebreak_label(p_key text)
returns text language sql immutable as $$
  select case p_key
    when 'points' then 'Pontos' when 'wins' then 'Número de vitórias' when 'goal_difference' then 'Saldo de gols'
    when 'goals_for' then 'Gols marcados' when 'goals_against' then 'Menos gols sofridos'
    when 'head_to_head' then 'Confronto direto (entre os times empatados)'
    when 'head_to_head_goal_difference' then 'Saldo de gols no confronto direto'
    when 'fair_play' then 'Disciplina: menos cartões (amarelo = 1 ponto, vermelho = 3)'
    when 'red_cards' then 'Menor número de cartões vermelhos'
    when 'yellow_cards' then 'Menor número de cartões amarelos'
    when 'draw_lot' then 'Sorteio' else p_key end
$$;
revoke execute on function private.tiebreak_label(text) from public, anon, authenticated;

create or replace function private.recalculate_standings(p_tournament uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_win int; v_draw int; v_loss int; v_y int; v_r int;
  v_all_stages boolean;
  v_crit text;
  v_tb text[];
begin
  select * into v_t from public.tournaments where id = p_tournament for update;
  if not found then raise exception 'Tournament not found'; end if;
  v_win := private.setting_int(v_t.settings, '{points,win}', 3);
  v_draw := private.setting_int(v_t.settings, '{points,draw}', 1);
  v_loss := private.setting_int(v_t.settings, '{points,loss}', 0);
  v_y := private.setting_int(v_t.settings, '{fair_play,yellow}', 1);
  v_r := private.setting_int(v_t.settings, '{fair_play,red}', 3);
  v_all_stages := v_t.format = 'knockout';  -- knockout-only: general table over every match
  select coalesce(array_agg(x), array['points', 'wins', 'goal_difference', 'goals_for', 'head_to_head', 'fair_play', 'draw_lot'])
    into v_tb from jsonb_array_elements_text(v_t.settings -> 'tiebreakers') x;

  perform private.begin_trusted();

  delete from public.standings s where s.tournament_id = p_tournament
    and not exists (select 1 from public.teams t where t.id = s.team_id and t.status <> 'withdrawn');

  with scope as (
    select m.* from public.matches m
    where m.tournament_id = p_tournament and m.status = 'completed'
      and (v_all_stages or m.stage in ('league', 'group'))),
  per_team as (
    select s.id as match_id, s.home_team_id as team_id, s.home_score as gf, s.away_score as ga,
           coalesce(s.finalized_at, s.scheduled_at) as at from scope s
    union all
    select s.id, s.away_team_id, s.away_score, s.home_score, coalesce(s.finalized_at, s.scheduled_at) from scope s),
  agg as (
    select team_id, count(*) as played,
           count(*) filter (where gf > ga) as wins,
           count(*) filter (where gf = ga) as draws,
           count(*) filter (where gf < ga) as losses,
           sum(gf) as gf, sum(ga) as ga,
           (array_agg(case when gf > ga then 'W' when gf = ga then 'D' else 'L' end order by at desc))[1:5] as form
    from per_team group by team_id),
  cards as (
    select e.team_id,
           count(*) filter (where e.event_type = 'yellow_card') as y,
           count(*) filter (where e.event_type = 'red_card') as r
    from public.match_events e join scope s on s.id = e.match_id
    group by e.team_id)
  insert into public.standings as st (tournament_id, team_id, group_name, played, wins, draws, losses,
                                      goals_for, goals_against, goal_difference, points,
                                      yellow_cards, red_cards, fair_play_points, form, sort_key, updated_at)
  select p_tournament, t.id, t.group_name,
         coalesce(a.played, 0), coalesce(a.wins, 0), coalesce(a.draws, 0), coalesce(a.losses, 0),
         coalesce(a.gf, 0), coalesce(a.ga, 0), coalesce(a.gf, 0) - coalesce(a.ga, 0),
         coalesce(a.wins, 0) * v_win + coalesce(a.draws, 0) * v_draw + coalesce(a.losses, 0) * v_loss,
         coalesce(c.y, 0), coalesce(c.r, 0), coalesce(c.y, 0) * v_y + coalesce(c.r, 0) * v_r,
         coalesce(a.form, '{}'), '{}', now()
  from public.teams t
  left join agg a on a.team_id = t.id
  left join cards c on c.team_id = t.id
  where t.tournament_id = p_tournament and t.status <> 'withdrawn'
  on conflict (tournament_id, team_id) do update set
    group_name = excluded.group_name, played = excluded.played, wins = excluded.wins, draws = excluded.draws,
    losses = excluded.losses, goals_for = excluded.goals_for, goals_against = excluded.goals_against,
    goal_difference = excluded.goal_difference, points = excluded.points, yellow_cards = excluded.yellow_cards,
    red_cards = excluded.red_cards, fair_play_points = excluded.fair_play_points, form = excluded.form,
    sort_key = '{}', updated_at = now();

  -- Build the lexicographic sort key, criterion by criterion. Head-to-head
  -- only compares teams that are STILL tied on every previous criterion.
  foreach v_crit in array v_tb loop
    if v_crit = 'points' then
      update public.standings set sort_key = sort_key || points::numeric where tournament_id = p_tournament;
    elsif v_crit = 'wins' then
      update public.standings set sort_key = sort_key || wins::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goal_difference' then
      update public.standings set sort_key = sort_key || goal_difference::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goals_for' then
      update public.standings set sort_key = sort_key || goals_for::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goals_against' then
      update public.standings set sort_key = sort_key || (-goals_against)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'red_cards' then
      update public.standings set sort_key = sort_key || (-red_cards)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'yellow_cards' then
      update public.standings set sort_key = sort_key || (-yellow_cards)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'fair_play' then
      update public.standings set sort_key = sort_key || (-fair_play_points)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'draw_lot' then
      update public.standings set sort_key = sort_key || (-coalesce(lot_order, 999))::numeric where tournament_id = p_tournament;
    elsif v_crit in ('head_to_head', 'head_to_head_goal_difference') then
      update public.standings s set sort_key = s.sort_key || coalesce((
        select sum(case
                 when v_crit = 'head_to_head_goal_difference' then
                   case when m.home_team_id = s.team_id then m.home_score - m.away_score else m.away_score - m.home_score end
                 when (m.home_team_id = s.team_id and m.home_score > m.away_score)
                   or (m.away_team_id = s.team_id and m.away_score > m.home_score) then v_win
                 when m.home_score = m.away_score then v_draw
                 else v_loss end)
        from public.matches m
        join public.standings o on o.tournament_id = s.tournament_id and o.team_id <> s.team_id
                               and o.group_name is not distinct from s.group_name and o.sort_key = s.sort_key
        where m.tournament_id = s.tournament_id and m.status = 'completed'
          and (v_all_stages or m.stage in ('league', 'group'))
          and ((m.home_team_id = s.team_id and m.away_team_id = o.team_id)
            or (m.away_team_id = s.team_id and m.home_team_id = o.team_id))), 0)::numeric
      where s.tournament_id = p_tournament;
    end if;
  end loop;

  with ranked as (
    select s.id, row_number() over (partition by s.group_name order by s.sort_key desc, t.name) as pos
    from public.standings s join public.teams t on t.id = s.team_id
    where s.tournament_id = p_tournament)
  update public.standings s set position = r.pos from ranked r where s.id = r.id;

  perform private.end_trusted();
end $$;


revoke execute on function private.recalculate_standings(uuid) from public, anon, authenticated;

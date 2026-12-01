import { Link } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad, useTournamentRealtime } from "../../lib/hooks";
import { useTournament } from "../../lib/tournament";
import { useAuth } from "../../lib/auth";
import { Async, MatchCard, StandingsTable, StatCard } from "../../components/ui";
import { PageHead } from "../../components/layouts";
import { AnnouncementCard, loadMatches, loadScorers, loadStandings, ScorerList } from "../public";
import { TOURNAMENT_STATUS } from "../../lib/format";
import type { Announcement } from "../../lib/types";

export function AdminDashboard() {
  const { current } = useTournament();
  const { ctx } = useAuth();
  const tid = current?.id;
  const st = useLoad(async () => {
    const dash = await q<any>(supabase.from("v_admin_dashboard").select("*").single());
    if (!tid) return { dash, matches: [], standings: [], scorers: [], ann: [] as Announcement[] };
    const [matches, standings, scorers, ann] = await Promise.all([
      loadMatches(tid), loadStandings(tid), loadScorers(tid, 5),
      q<Announcement[]>(supabase.from("announcements").select("*").eq("tournament_id", tid).order("created_at", { ascending: false }).limit(3)),
    ]);
    return { dash, matches, standings, scorers, ann };
  }, [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  return (
    <>
      <PageHead over={`Olá, ${ctx?.profile.full_name?.split(" ")[0] ?? ""}`} title="Dashboard" />
      <Async state={st}>{(d) => {
        const upcoming = d.matches.filter((m) => ["scheduled", "live", "paused", "postponed"].includes(m.status)).slice(0, 4);
        const last = [...d.matches].filter((m) => m.status === "completed").sort((a, b) => (b.finalized_at ?? "").localeCompare(a.finalized_at ?? "")).slice(0, 4);
        return (
          <div className="stack lg">
            <div className="grid g4">
              <StatCard label="Campeonatos" value={d.dash.total_tournaments} />
              <StatCard label="Campeonato ativo" value={<span style={{ fontSize: 18 }}>{d.dash.active_tournament_name ?? "Nenhum"}</span>} hl={!!d.dash.active_tournament_id} />
              <StatCard label="Times" value={d.dash.total_teams} />
              <StatCard label="Jogadores" value={d.dash.total_players} />
              <StatCard label="Jogos programados" value={d.dash.scheduled_matches} />
              <StatCard label="Jogos finalizados" value={d.dash.completed_matches} />
              <StatCard label="Jogos pendentes" value={d.dash.pending_matches} />
              <StatCard label="Total de gols" value={d.dash.total_goals} />
            </div>
            {(d.dash.pending_reopen_requests > 0 || d.dash.pending_roster_requests > 0) && (
              <Link to="/admin/solicitacoes" className="notice" style={{ color: "inherit" }}>
                Solicitações aguardando você: {d.dash.pending_reopen_requests} reabertura(s) de jogo, {d.dash.pending_roster_requests} alteração(ões) de elenco. Revisar →
              </Link>
            )}
            {current && (
              <div className="main-side">
                <div className="stack lg">
                  <div className="row"><span className="over">Edição {current.edition}</span><span className="badge gold">{TOURNAMENT_STATUS[current.status]}</span>{!current.is_published && <span className="badge">não publicado</span>}</div>
                  <div className="section"><div className="card-head"><h2>Próximos jogos</h2><Link to="/admin/jogos">Gerenciar</Link></div>
                    {upcoming.length ? <div className="grid g2">{upcoming.map((m) => <MatchCard key={m.id} m={m} to={`/admin/jogo/${m.id}`} />)}</div> : <p className="muted">Nada agendado.</p>}</div>
                  <div className="section"><div className="card-head"><h2>Últimos resultados</h2></div>
                    {last.length ? <div className="grid g2">{last.map((m) => <MatchCard key={m.id} m={m} to={`/admin/jogo/${m.id}`} />)}</div> : <p className="muted">Nenhum jogo finalizado.</p>}</div>
                </div>
                <div className="stack lg">
                  <div className="section"><div className="card-head"><h2>Classificação</h2><Link to="/admin/classificacao">Abrir</Link></div><StandingsTable rows={d.standings.slice(0, 8)} compact /></div>
                  <div className="section"><h2>Artilharia</h2><ScorerList rows={d.scorers} /></div>
                  {d.ann.length > 0 && <div className="section"><div className="card-head"><h2>Avisos</h2><Link to="/admin/avisos">Gerenciar</Link></div>{d.ann.map((a) => <AnnouncementCard key={a.id} a={a} />)}</div>}
                </div>
              </div>
            )}
          </div>
        );
      }}</Async>
    </>
  );
}

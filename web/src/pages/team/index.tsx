import { FormEvent, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad, useTournamentRealtime } from "../../lib/hooks";
import { friendlyError } from "../../lib/rpc";
import { uploadFile } from "../../lib/upload";
import { useAuth } from "../../lib/auth";
import type { Announcement, VMatch, VPlayerStats } from "../../lib/types";
import { POSITION_LABEL } from "../../lib/format";
import { Async, Empty, MatchCard, StatCard, TeamLogo, useToast } from "../../components/ui";
import { PageHead } from "../../components/layouts";
import { AnnouncementCard, MatchesPage, RosterTable } from "../public";
import { TeamParticipants } from "../admin/Teams";
import { PaymentStep } from "../public/Registration";
import { Terms, TermsView } from "../../components/Terms";
import { rpc } from "../../lib/rpc";

/** The team the logged-in captain/player belongs to in the most recent edition. */
export function useMyTeam() {
  const { ctx } = useAuth();
  const cap = ctx?.captain_of?.[0];
  const part = ctx?.participations?.[0];
  const teamId = cap?.team_id ?? part?.team_id ?? null;
  const tournamentId = cap?.tournament_id ?? part?.tournament_id ?? null;
  const isCaptain = !!ctx?.captain_of?.some((c) => c.team_id === teamId);
  return { teamId, tournamentId, isCaptain, participation: ctx?.participations?.find((p) => p.team_id === teamId) ?? part ?? null };
}

function NoTeam() {
  return <Empty title="Você ainda não está em um time" message="Quando a organização ou o capitão vincular sua conta a um elenco, seu time aparece aqui." action={<Link className="btn secondary" to="/">Ver portal</Link>} />;
}

export function TeamDashboard() {
  const { ctx } = useAuth();
  const { teamId, tournamentId, isCaptain, participation } = useMyTeam();
  const st = useLoad(async () => {
    if (!teamId) return null;
    const [team, stats, matches, me, ann, draw, acc] = await Promise.all([
      q<any>(supabase.from("teams").select("*, tournaments!teams_tournament_id_fkey(name, edition)").eq("id", teamId).single()),
      q<any>(supabase.from("v_team_stats").select("*").eq("team_id", teamId).maybeSingle()),
      q<VMatch[]>(supabase.from("v_matches").select("*").or(`home_team_id.eq.${teamId},away_team_id.eq.${teamId}`).order("scheduled_at", { nullsFirst: false })),
      ctx?.player ? q<VPlayerStats | null>(supabase.from("v_player_stats").select("*").eq("player_id", ctx.player.id).eq("team_id", teamId).maybeSingle()) : Promise.resolve(null),
      q<Announcement[]>(supabase.from("v_my_announcements").select("*").or(`tournament_id.eq.${tournamentId},tournament_id.is.null`).order("pinned", { ascending: false }).order("published_at", { ascending: false }).limit(6)),
      q<any>(supabase.from("draws").select("id, published_at").eq("tournament_id", tournamentId!).eq("status", "published").limit(1).maybeSingle()),
      q<any[]>(supabase.from("rule_acceptances").select("id, accepted_at, accepted_name").eq("team_id", teamId).order("accepted_at", { ascending: false }).limit(1)),
    ]);
    return { team, stats, matches, me, ann, draw, acc };
  }, [teamId]);
  useTournamentRealtime(tournamentId, () => st.reload(true));
  if (!teamId) return <NoTeam />;
  return (
    <Async state={st}>{(d) => {
      if (!d) return null;
      const next = d.matches.find((m) => ["scheduled", "live", "paused", "postponed"].includes(m.status) && (m.home_team_id === teamId || m.away_team_id === teamId));
      const last = [...d.matches].filter((m) => m.status === "completed").pop();
      return (
        <div className="stack lg">
          <div className="hero">
            {ctx?.player?.photo_url ? <img src={ctx.player.photo_url} alt="" style={{ width: 96, height: 96, borderRadius: "50%", objectFit: "cover", border: "2px solid var(--gold)" }} />
              : <TeamLogo url={d.team.logo_url} name={d.team.name} size={96} ring />}
            <div className="stack" style={{ gap: 6 }}>
              <span className="over">{d.team.tournaments?.name}</span>
              <h1>{ctx?.profile.full_name}</h1>
              <div className="row" style={{ gap: 8 }}>
                <TeamLogo url={d.team.logo_url} name={d.team.name} size={26} /><b>{d.team.name}</b>
                {participation?.jersey_number != null && <span className="badge gold">Camisa {participation.jersey_number}</span>}
                {isCaptain && <span className="badge gold">Capitão</span>}
                {participation?.position && <span className="badge">{POSITION_LABEL[participation.position]}</span>}
              </div>
            </div>
          </div>
          {isCaptain && d.acc.length === 0 && <AcceptTerms teamId={teamId} onDone={() => st.reload(true)} />}
          {isCaptain && <CrestCard teamId={teamId} name={d.team.name} logo={d.team.logo_url} onDone={() => st.reload(true)} />}
          {d.draw ? (
            <Link to="/sorteio" className="notice row between" style={{ color: "inherit" }}><span><b>O sorteio dos grupos foi realizado.</b> {d.team.group_name ? `Seu time está no Grupo ${d.team.group_name}.` : ""}</span><span className="gold">Ver sorteio →</span></Link>
          ) : (
            <Link to="/sorteio" className="notice row between" style={{ color: "inherit" }}><span>O sorteio dos grupos será feito ao vivo pelo sistema. Abra a página Sorteio na hora para acompanhar.</span><span className="gold">Abrir →</span></Link>
          )}
          {isCaptain && (d.team.status === "pending" || d.team.status === "registered") && (
            <div className="section">
              <h2>{d.team.status === "pending" ? "Inscrição aguardando pagamento" : "Pagamento da inscrição"}</h2>
              {d.team.status === "pending" && <div className="notice">Seu time só entra no sorteio depois que a organização confirmar o pagamento mínimo.</div>}
              <PaymentStep teamId={teamId} compact />
            </div>
          )}
          <div className="grid g4">
            <StatCard label="Jogos do time" value={d.stats?.played ?? 0} />
            <StatCard label="Vitórias" value={d.stats?.wins ?? 0} />
            <StatCard label="Pontos" value={d.stats?.points ?? 0} />
            <StatCard label="Gols do time" value={d.stats?.goals_for ?? 0} />
            {d.me && <><StatCard label="Meus gols" value={d.me.goals} hl /><StatCard label="Meus jogos" value={d.me.matches_played} /><StatCard label="Amarelos" value={d.me.yellow_cards} /><StatCard label="Vermelhos" value={d.me.red_cards} /></>}
          </div>
          <div className="main-side">
            <div className="stack lg">
              <div className="section"><div className="card-head"><h2>Próximo jogo</h2><Link to="/area/jogos">Todos</Link></div>{next ? <MatchCard m={next} to={`/jogo/${next.id}`} /> : <p className="muted">Nenhum jogo agendado.</p>}</div>
              <div className="section"><h2>Último resultado</h2>{last ? <MatchCard m={last} to={`/jogo/${last.id}`} /> : <p className="muted">Ainda sem resultados.</p>}</div>
            </div>
            <div className="section"><h2>Avisos</h2>{d.ann.length ? d.ann.map((a) => <AnnouncementCard key={a.id} a={a} />) : <p className="muted">Nenhum aviso.</p>}</div>
          </div>
        </div>
      );
    }}</Async>
  );
}

export function MyRoster() {
  const { teamId } = useMyTeam();
  const st = useLoad(async () => teamId ? q<VPlayerStats[]>(supabase.from("v_player_stats").select("*").eq("team_id", teamId).order("jersey_number", { nullsFirst: false })) : [], [teamId]);
  if (!teamId) return <NoTeam />;
  return <><PageHead over="Meu time" title="Elenco" /><Async state={st}>{(rows) => <RosterTable rows={rows} />}</Async></>;
}

export function MyParticipants() {
  const { teamId, isCaptain } = useMyTeam();
  if (!teamId) return <NoTeam />;
  if (!isCaptain) return <Empty title="Área do capitão" message="Somente o capitão gerencia os participantes do time." />;
  return <><PageHead over="Capitão" title="Participantes e acessos" /><TeamParticipants teamId={teamId} /></>;
}

export function MyMatches() {
  const { teamId } = useMyTeam();
  if (!teamId) return <NoTeam />;
  return <MatchesPage teamId={teamId} />;
}

export function MyAnnouncements() {
  const { tournamentId } = useMyTeam();
  const st = useLoad(() => q<Announcement[]>(supabase.from("v_my_announcements").select("*").order("pinned", { ascending: false }).order("published_at", { ascending: false }).limit(50)), [tournamentId]);
  useTournamentRealtime(tournamentId, () => st.reload(true));
  return <><PageHead over="Comunicados" title="Avisos" /><Async state={st} empty={<Empty title="Nenhum aviso" />}>{(rows) => <div className="stack">{rows.map((a) => <AnnouncementCard key={a.id} a={a} />)}</div>}</Async></>;
}

export function MyProfile() {
  const { ctx, refresh } = useAuth();
  const toast = useToast();
  const [name, setName] = useState(ctx?.profile.full_name ?? "");
  const [phone, setPhone] = useState(ctx?.profile.phone ?? "");
  const [busy, setBusy] = useState(false);
  const hist = useLoad(async () => ctx?.player ? q<any>(supabase.from("v_player_history").select("*").eq("player_id", ctx.player.id).maybeSingle()) : null, [ctx?.player?.id]);
  if (!ctx) return null;
  const save = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const r = await supabase.from("profiles").update({ full_name: name.trim(), phone: phone || null }).eq("id", ctx.profile.id);
    if (ctx.player) await supabase.from("player_private").update({ phone: phone || null }).eq("player_id", ctx.player.id);
    setBusy(false);
    if (r.error) return toast(friendlyError(r.error.message), "error");
    toast("Perfil atualizado."); refresh();
  };
  const photo = async (f?: File) => {
    if (!f || !ctx.player) return;
    const up = await uploadFile("player-photos", ctx.player.id, "photo", f);
    if (!up.ok) return toast(up.error, "error");
    const r = await supabase.from("players").update({ photo_url: up.url }).eq("id", ctx.player.id);
    if (r.error) return toast(friendlyError(r.error.message), "error");
    toast("Foto atualizada."); refresh();
  };
  return (
    <>
      <PageHead over="Conta" title="Meu perfil" />
      <div className="main-side">
        <form className="card stack lg" onSubmit={save}>
          <div className="row">
            {ctx.player?.photo_url ? <img src={ctx.player.photo_url} alt="Sua foto" style={{ width: 88, height: 88, borderRadius: "50%", objectFit: "cover" }} /> : <TeamLogo name={ctx.profile.full_name} size={88} />}
            {ctx.player && <div className="field"><span className="label">Foto</span><input type="file" accept="image/*" onChange={(e) => photo(e.target.files?.[0])} /></div>}
          </div>
          <div className="field"><label htmlFor="pn">Nome</label><input id="pn" className="input" value={name} onChange={(e) => setName(e.target.value)} /></div>
          <div className="field"><label htmlFor="pe">E-mail</label><input id="pe" className="input" value={ctx.profile.email} disabled /></div>
          <div className="field"><label htmlFor="pp">Telefone</label><input id="pp" className="input" value={phone} onChange={(e) => setPhone(e.target.value)} /></div>
          <button className="btn" disabled={busy}>Salvar</button>
          <p className="hint">O nome exibido no elenco é alterado pela organização ou pelo capitão.</p>
        </form>
        <div className="card stack">
          <h2>Minha história</h2>
          <Async state={hist}>{(h) => h ? <div className="grid g2">
            <StatCard label="Edições" value={h.editions} /><StatCard label="Jogos" value={h.matches} /><StatCard label="Gols" value={h.goals} hl /><StatCard label="Títulos" value={h.titles} />
            <p className="muted" style={{ gridColumn: "1 / -1" }}>Times: {(h.teams ?? []).join(", ")}</p></div> : <p className="muted">Seu histórico aparece aqui após a primeira participação.</p>}</Async>
          <h3 style={{ marginTop: 12 }}>Participações</h3>
          {ctx.participations.length ? ctx.participations.map((p) => <div key={p.roster_id} className="row"><TeamLogo url={p.team_logo_url} name={p.team_name} size={26} /><span>{p.team_name} · Edição {p.edition}{p.jersey_number != null ? ` · #${p.jersey_number}` : ""}</span></div>) : <p className="muted">Nenhuma.</p>}
        </div>
      </div>
    </>
  );
}

function AcceptTerms({ teamId, onDone }: { teamId: string; onDone: () => void }) {
  const toast = useToast();
  const { current } = useTournamentForTeam(teamId);
  const [terms, setTerms] = useState<Terms | null>(null);
  const [ok, setOk] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => { if (current) rpc<Terms>("get_terms", { p_slug: current }).then((r) => r.ok && setTerms(r.data)); }, [current]);
  return (
    <div className="card hl stack lg">
      <h2>Aceite do regulamento pendente</h2>
      <p className="muted">Leia o regulamento, os critérios de desempate e o código de conduta e confirme em nome do seu time. O aceite fica registrado com data e hora.</p>
      <div style={{ maxHeight: 420, overflowY: "auto", border: "1px solid var(--line)", borderRadius: 10, padding: 20, background: "var(--input)" }}>
        {terms ? <TermsView t={terms} /> : <p className="muted">Carregando…</p>}
      </div>
      <label className="check" style={{ alignItems: "flex-start" }}><input type="checkbox" checked={ok} onChange={(e) => setOk(e.target.checked)} style={{ marginTop: 3 }} />
        <span>Li e aceito o regulamento, os critérios de desempate, a regra de W.O., o código de conduta, o termo de responsabilidade e uso de imagem e as regras de pagamento, em nome do meu time.</span></label>
      <div><button className="btn" disabled={!ok || busy || !terms} onClick={async () => {
        setBusy(true); const r = await rpc("accept_terms", { p_team_id: teamId, p_user_agent: navigator.userAgent.slice(0, 400) }); setBusy(false);
        toast(r.ok ? "Aceite registrado. Obrigado!" : r.error, r.ok ? "ok" : "error"); if (r.ok) onDone();
      }}>{busy ? "Registrando…" : "Aceitar e registrar"}</button></div>
    </div>
  );
}

function useTournamentForTeam(teamId: string) {
  const [slug, setSlug] = useState<string | null>(null);
  useEffect(() => {
    supabase.from("teams").select("tournaments!teams_tournament_id_fkey(slug)").eq("id", teamId).single()
      .then(({ data }) => setSlug((data as any)?.tournaments?.slug ?? null));
  }, [teamId]);
  return { current: slug };
}

function CrestCard({ teamId, name, logo, onDone }: { teamId: string; name: string; logo: string | null; onDone: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const send = async (f?: File) => {
    if (!f) return;
    setBusy(true);
    const up = await uploadFile("team-logos", teamId, "crest", f);
    if (!up.ok) { setBusy(false); return toast(up.error, "error"); }
    const r = await rpc("update_my_team", { p_team_id: teamId, p_logo_url: up.url });
    setBusy(false);
    toast(r.ok ? "Escudo atualizado." : r.error, r.ok ? "ok" : "error");
    if (r.ok) onDone();
  };
  return (
    <div className={`card row${logo ? "" : " hl"}`} style={{ gap: 20 }}>
      <TeamLogo url={logo} name={name} size={72} ring />
      <div className="stack grow" style={{ gap: 6 }}>
        <h3>{logo ? "Escudo do time" : "Envie o escudo do seu time"}</h3>
        <span className="muted small">{logo ? "Para trocar, envie outra imagem." : "Ele aparece na tabela, nos jogos e no chaveamento."} Qualquer foto ou imagem serve: o sistema ajusta o tamanho.</span>
        <label className="btn secondary sm" style={{ alignSelf: "flex-start", cursor: busy ? "wait" : "pointer" }}>
          {busy ? "Enviando…" : logo ? "Trocar escudo" : "Escolher imagem"}
          <input type="file" accept="image/*" hidden disabled={busy} onChange={(e) => send(e.target.files?.[0])} />
        </label>
      </div>
    </div>
  );
}

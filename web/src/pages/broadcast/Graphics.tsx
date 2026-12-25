import { ReactNode, useEffect, useMemo, useRef, useState } from "react";
import qrcode from "qrcode-generator";
import { active, BData, BEvent, BPlayer, BSide, BSponsor, BStyle, clockText, ink, liveUrl, rotate, useTick } from "../../lib/broadcast";

/* =====================================================================
   GRAPHICS — everything the audience sees, drawn on a 1920x1080 stage with a
   transparent background. No commands here: it only draws the current state.
   ===================================================================== */

const GOLD = "#C9A227";
export const teamColor = (style: BStyle, t: BSide | undefined, home: boolean) => (t?.id && style.colors?.[t.id]) || (home ? GOLD : "#D5DAE1");

/** Keeps the last content while the exit animation runs. */
function Show({ on, id, className, children, out = 380 }: { on: boolean; id?: string; className: string; children: () => ReactNode; out?: number }) {
  const last = useRef<{ node: ReactNode; id?: string } | null>(null);
  const [gone, setGone] = useState(!on);
  useEffect(() => {
    if (on) { setGone(false); return; }
    const t = window.setTimeout(() => setGone(true), out);
    return () => window.clearTimeout(t);
  }, [on, out]);
  if (on) last.current = { node: children(), id };
  if (!on && gone) { last.current = null; return null; }
  if (!last.current) return null;
  return <div key={last.current.id} className={`${className} ${on ? "g-in" : "g-out"}`}>{last.current.node}</div>;
}

export function Crest({ t, size, className = "" }: { t: { name: string | null; logo: string | null }; size: number; className?: string }) {
  const [bad, setBad] = useState<string | null>(null);
  const initials = (t.name ?? "?").split(/\s+/).map((w) => w[0]).join("").slice(0, 2).toUpperCase();
  return <span className={`g-crest ${className}`} style={{ width: size, height: size, fontSize: size * 0.4 }}>
    {t.logo && bad !== t.logo ? <img src={t.logo} alt="" onError={() => setBad(t.logo)} /> : <b>{initials}</b>}</span>;
}

export function QR({ text, size }: { text: string; size: number }) {
  const { n, d } = useMemo(() => {
    const q = qrcode(0, "M"); q.addData(text); q.make();
    const n = q.getModuleCount();
    let d = "";
    for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) d += `M${c} ${r}h1v1h-1z`;
    return { n, d };
  }, [text]);
  return <svg className="g-qr" width={size} height={size} viewBox={`-3 -3 ${n + 6} ${n + 6}`} shapeRendering="crispEdges" role="img" aria-label="QR code"><rect x="-3" y="-3" width={n + 6} height={n + 6} fill="#fff" /><path d={d} fill="#0B0B0D" /></svg>;
}

function Brand({ s, big }: { s: BSponsor; big?: boolean }) {
  return s.logo ? <img className="g-brand" src={s.logo} alt={s.name} /> : <b className={`g-brand-text${big ? " big" : ""}`} style={{ color: ink(s.color) }}>{s.name}</b>;
}

/* ---------------------------- scoreboard ---------------------------- */
function Scoreboard({ d, clock }: { d: BData; clock: string }) {
  const m = d.match!;
  const kind = d.style.board ?? "coroa";
  const reds = (t: BSide) => d.events.filter((e) => e.type === "red_card" && e.team_id === t.id).length;
  const c1 = teamColor(d.style, m.home, true), c2 = teamColor(d.style, m.away, false);
  const long = kind === "faixa" || kind === "empilhado";
  const team = (t: BSide, c: string, side: string) => (
    <div className={`sb-team ${side}`} style={{ ["--c" as any]: c, ["--ink" as any]: ink(c) }}>
      <i className="sb-bar" />
      {kind !== "minimal" && <Crest t={t} size={kind === "central" ? 50 : 42} />}
      <span className="sb-name">{long ? t.name : t.short ?? t.name}</span>
      {reds(t) > 0 && <span className="sb-reds">{Array.from({ length: Math.min(4, reds(t)) }, (_, i) => <i key={i} />)}</span>}
    </div>);
  const score = (n: number, side: string) => <span key={`${side}${n}`} className={`sb-num ${side}`}>{n}</span>;
  const so = d.state.shootout;
  return (
    <div className={`sb sb-${kind}`}>
      <div className="sb-main">
        {team(m.home, c1, "home")}
        <div className="sb-score">{score(m.home.score, "home")}<i />{score(m.away.score, "away")}</div>
        {team(m.away, c2, "away")}
        <div className="sb-clock"><b>{clock}</b><span>{d.state.period ?? "1T"}</span></div>
        {d.state.added ? <div className="sb-added">+{d.state.added}</div> : null}
      </div>
      {d.style.show_fouls && <div className="sb-sub"><span>FALTAS</span><b>{d.state.fouls?.home ?? 0}</b><i /><b>{d.state.fouls?.away ?? 0}</b></div>}
      {so && <div className="sb-pens">{([["home", m.home], ["away", m.away]] as const).map(([k, t]) => {
        const kicks = so[k] ?? [];
        const extra = Math.max(5, kicks.length);
        return <div key={k}><span>{t.short}</span>{Array.from({ length: extra }, (_, i) => <i key={i} className={kicks[i] === 1 ? "ok" : kicks[i] === 0 ? "no" : ""} />)}<b>{kicks.filter(Boolean).length}</b></div>;
      })}</div>}
    </div>
  );
}

/* -------------------- goals and cards (automatic) -------------------- */
const FX_MS: Record<string, number> = { goal: 7000, penalty_goal: 7000, own_goal: 7000, yellow_card: 5500, red_card: 5500 };

/** New events enter a queue; what already existed when the page opened never replays. */
function useEffects(d: BData) {
  const seen = useRef<{ match: string | null; ids: Set<string> } | null>(null);
  const [queue, setQueue] = useState<BEvent[]>([]);
  const mid = d.match?.id ?? null;
  useEffect(() => {
    if (!seen.current || seen.current.match !== mid) { seen.current = { match: mid, ids: new Set(d.events.map((e) => e.id)) }; setQueue([]); return; }
    const fresh = d.events.filter((e) => !seen.current!.ids.has(e.id) && FX_MS[e.type]);
    d.events.forEach((e) => seen.current!.ids.add(e.id));
    const alive = new Set(d.events.map((e) => e.id));        // undone by the operator → leaves the screen
    setQueue((q) => (fresh.length || q.some((e) => !alive.has(e.id)) ? [...q.filter((e) => alive.has(e.id)), ...fresh] : q));
  }, [d.events, mid]);
  const cur = queue[0];
  useEffect(() => {
    if (!cur) return;
    const t = window.setTimeout(() => setQueue((q) => q.filter((e) => e.id !== cur.id)), FX_MS[cur.type]);
    return () => window.clearTimeout(t);
  }, [cur?.id]);
  return cur ?? null;
}

function GoalFx({ d, e }: { d: BData; e: BEvent }) {
  const m = d.match!;
  // an own goal counts for the opponent
  const scorerHome = e.team_id === m.home.id;
  const home = e.type === "own_goal" ? !scorerHome : scorerHome;
  const t = home ? m.home : m.away, c = teamColor(d.style, t, home);
  const css = { ["--c" as any]: c, ["--ink" as any]: ink(c) };
  const who = e.type === "own_goal" ? `Gol contra${e.player ? ` · ${e.player}` : ""}` : e.player ?? t.name;
  const line = [e.type === "penalty_goal" ? "de pênalti" : null, e.minute != null ? `${e.minute}'` : null, e.assist ? `Assistência: ${e.assist}` : null].filter(Boolean).join("  ·  ");
  if (d.style.goal === "bar") return (
    <div className="fx-goalbar" style={css}><Crest t={t} size={104} /><div className="w"><b>GOL!</b></div><div className="p"><strong>{who}</strong><span>{line || t.name}</span></div>
      <div className="s">{m.home.score}<i>x</i>{m.away.score}</div></div>);
  return (
    <div className="fx-goal" style={css}>
      <div className="sweep a" /><div className="sweep b" /><div className="panel" />
      <div className="word" aria-label="Gol">{["G", "O", "O", "O", "L"].map((x, i) => <span key={i} style={{ animationDelay: `${0.35 + i * 0.07}s` }}>{x}</span>)}</div>
      <div className="info"><Crest t={t} size={190} /><div><strong>{e.number != null && e.type !== "own_goal" ? <em>{e.number}</em> : null}{who}</strong><span>{line || t.name}</span></div></div>
      <div className="res"><Crest t={m.home} size={72} /><b>{m.home.score}</b><i>x</i><b>{m.away.score}</b><Crest t={m.away} size={72} /></div>
    </div>);
}
function CardFx({ d, e }: { d: BData; e: BEvent }) {
  const home = e.team_id === d.match!.home.id, t = home ? d.match!.home : d.match!.away;
  return <div className="g-lower"><i className={`cardicon ${e.type === "red_card" ? "red" : ""}`} /><div className="tx"><strong>{e.player ?? t.name}</strong>
    <span>{e.type === "red_card" ? "Cartão vermelho" : "Cartão amarelo"}{e.player ? ` · ${t.name}` : ""}{e.minute != null ? ` · ${e.minute}'` : ""}</span></div><Crest t={t} size={72} /></div>;
}

/* ---------------------------- full screens --------------------------- */
function Head({ d, over, title }: { d: BData; over: string; title: string }) {
  return <header className="sc-head"><img src={d.tournament.logo ?? "./logo-512.png"} alt="" /><div><span>{over}</span><h1 style={{ fontSize: title.length > 26 ? 50 : 76, whiteSpace: title.length > 26 ? "normal" : "nowrap" }}>{title}</h1></div></header>;
}
function SponsorStrip({ d, now }: { d: BData; now: number }) {
  const r = rotate(d.sponsors, now);
  if (!r) return null;
  return <footer className="sc-spons"><span>Oferecimento</span><div key={r.item.id + r.index} className="tile" style={{ background: r.item.color }}><Brand s={r.item} /></div></footer>;
}
function BigScore({ d, label }: { d: BData; label: string }) {
  const m = d.match!;
  const goals = (home: boolean) => d.events.filter((e) => ["goal", "penalty_goal", "own_goal"].includes(e.type) && ((e.team_id === m.home.id) !== (e.type === "own_goal")) === home).slice(-7);
  const col = (home: boolean) => <ul className={home ? "l" : "r"}>{goals(home).map((e) => <li key={e.id}>{e.player ?? "Gol"}{e.type === "own_goal" ? " (contra)" : e.type === "penalty_goal" ? " (pên.)" : ""}{e.minute != null ? <b> {e.minute}'</b> : null}</li>)}</ul>;
  return <div className="bigscore"><div className="lab">{label}</div>
    <div className="line"><div className="t"><Crest t={m.home} size={230} /><b>{m.home.name}</b></div><div className="n">{m.home.score}<i />{m.away.score}
      {m.home_penalties != null && <small>Pênaltis {m.home_penalties} x {m.away_penalties}</small>}</div><div className="t"><Crest t={m.away} size={230} /><b>{m.away.name}</b></div></div>
    <div className="scorers">{col(true)}{col(false)}</div></div>;
}
const POS: Record<string, string> = { goalkeeper: "Goleiro", defender: "Defesa", midfielder: "Meio", forward: "Ataque" };
function Lineup({ t, players, color }: { t: BSide; players: BPlayer[]; color: string }) {
  const list = players.slice(0, 16);
  return <div className="lineup" style={{ ["--c" as any]: color, ["--ink" as any]: ink(color) }}><div className="crest"><Crest t={t} size={400} /></div>
    <ol className={list.length > 8 ? "two" : ""}>{list.map((p, i) => <li key={p.id} style={{ animationDelay: `${0.25 + i * 0.05}s` }}><b>{p.number ?? "–"}</b><span>{p.name}</span><em>{POS[p.position ?? ""] ?? ""}</em></li>)}
      {!list.length && <li><span>Elenco não informado</span></li>}</ol></div>;
}
const when = (iso: string | null, tz: string | null, o: Intl.DateTimeFormatOptions) => {
  if (!iso) return "";
  try { return new Intl.DateTimeFormat("pt-BR", { ...o, timeZone: tz ?? undefined }).format(new Date(iso)); } catch { return new Intl.DateTimeFormat("pt-BR", o).format(new Date(iso)); }
};
export function PollBars({ poll, limit = 8 }: { poll: NonNullable<BData["poll"]>; limit?: number }) {
  const top = Math.max(...poll.options.map((o) => o.votes));
  return <ol className="pollbars">{poll.options.slice(0, limit).map((o, i) => {
    const pct = poll.total ? Math.round((o.votes * 100) / poll.total) : 0;
    return <li key={i} className={top > 0 && o.votes === top ? "lead" : ""}><b>{i + 1}</b><div><span>{o.label}{o.sub ? <small>{o.sub}</small> : null}</span><i><u style={{ width: `${pct}%` }} /></i></div><strong>{pct}%</strong></li>;
  })}</ol>;
}
const chatOn = (d: BData, now: number) => Boolean(d.poll?.chat_votes && d.youtube.chat_at && now - Date.parse(d.youtube.chat_at) < 180000);

function SponsorFull({ s, over }: { s: BSponsor; over: string }) {
  if (s.art) return <div className="sp-art"><img src={s.art} alt={s.name} /></div>;
  const c = ink(s.color);
  return <div className="sp-full" style={{ background: s.color, color: c }}><span className="ov">{over}</span><div className="mk"><Brand s={s} big /></div>
    {s.tagline && <p>{s.tagline}</p>}
    <div className="ct">{s.link && <QR text={s.link} size={220} />}<div>{s.link && <span>Aponte a câmera</span>}{s.phone && <b>{s.phone}</b>}</div></div></div>;
}

function SceneView({ d, now }: { d: BData; now: number }) {
  const { scene } = d.state, m = d.match, over = `${d.tournament.name}`;
  const since = now - Date.parse(d.state.scene_at ?? d.now);
  if (scene === "break") {
    // Like TV: score, then each sponsor for the time it bought, and again.
    const items: { seconds: number; s?: BSponsor }[] = [{ seconds: 8 }, ...d.sponsors.map((s) => ({ seconds: s.seconds, s }))];
    const r = rotate(items, since)!;
    if (r.item.s) return <div className="scene plain" key={r.item.s.id}><SponsorFull s={r.item.s} over="Oferecimento" /></div>;
    return <div className="scene" key="score"><Head d={d} over={over} title="Intervalo" />{m && <BigScore d={d} label={m.round ?? "Placar"} />}<SponsorStrip d={d} now={now} /></div>;
  }
  let body: ReactNode = null, title = "";
  if (scene === "starting") {
    const left = d.state.countdown_to ? Date.parse(d.state.countdown_to) - now : 0;
    title = "Já vai começar";
    body = <div className="starting">{m && <div className="vs"><div><Crest t={m.home} size={260} /><b>{m.home.name}</b></div><i>x</i><div><Crest t={m.away} size={260} /><b>{m.away.name}</b></div></div>}
      {left > 0 ? <div className="count">{clockText({ clock: { base_ms: Math.ceil(left / 1000) * 1000, started_at: null }, state: {}, style: {} }, now)}</div> : <div className="count soon">Em instantes</div>}</div>;
  } else if (scene === "brb") { title = "Voltamos já"; body = m && <BigScore d={d} label={d.state.period ?? ""} />; }
  else if (scene === "fulltime") { title = "Fim de jogo"; body = m && <BigScore d={d} label={m.round ?? "Resultado final"} />; }
  else if (scene === "lineup_home" && m) { title = m.home.name ?? ""; body = <Lineup t={m.home} players={d.lineups.home} color={teamColor(d.style, m.home, true)} />; }
  else if (scene === "lineup_away" && m) { title = m.away.name ?? ""; body = <Lineup t={m.away} players={d.lineups.away} color={teamColor(d.style, m.away, false)} />; }
  else if (scene === "standings") {
    title = "Classificação";
    const groups = [...new Set(d.standings.map((s) => s.group ?? ""))];
    // up to 4 groups per page, changing by itself
    const pages = Math.max(1, Math.ceil(groups.length / 4)), pg = Math.floor(Math.max(0, since) / 10000) % pages;
    const shown = groups.slice(pg * 4, pg * 4 + 4);
    body = <div key={pg} className={`tables n${shown.length}`}>{shown.map((g) => <table key={g}><thead><tr><th colSpan={2}>{g ? `Grupo ${g}` : "Time"}</th><th>J</th><th>V</th><th>E</th><th>D</th><th>SG</th><th>PTS</th></tr></thead>
      <tbody>{d.standings.filter((s) => (s.group ?? "") === g).slice(0, shown.length > 2 ? 5 : 10).map((s) => <tr key={s.team}><td>{s.position}</td><td><div><Crest t={{ name: s.team, logo: s.logo }} size={38} /><span>{s.team}</span></div></td><td>{s.played}</td><td>{s.wins}</td><td>{s.draws}</td><td>{s.losses}</td><td>{s.gd > 0 ? `+${s.gd}` : s.gd}</td><td><b>{s.points}</b></td></tr>)}</tbody></table>)}</div>;
  } else if (scene === "scorers") {
    title = "Artilharia";
    body = <ol className="ranking">{d.scorers.map((s, i) => <li key={i} style={{ animationDelay: `${0.2 + i * 0.07}s` }}><b>{i + 1}</b><Crest t={{ name: s.player, logo: s.photo }} size={84} className="round" /><div><strong>{s.player}</strong><span>{s.team}</span></div><Crest t={{ name: s.team, logo: s.logo }} size={62} /><em>{s.goals}</em></li>)}{!d.scorers.length && <li><div><strong>Ainda sem gols</strong></div></li>}</ol>;
  } else if (scene === "schedule") {
    title = "Próximos jogos";
    body = <ol className="games">{d.schedule.map((x) => <li key={x.id}><time>{when(x.scheduled_at, d.tournament.timezone, { hour: "2-digit", minute: "2-digit" }) || "A definir"}<small>{when(x.scheduled_at, d.tournament.timezone, { weekday: "short", day: "2-digit", month: "2-digit" })}</small></time>
      <span className="r">{x.home.name ?? "A definir"}</span><Crest t={x.home} size={58} /><i>x</i><Crest t={x.away} size={58} /><span>{x.away.name ?? "A definir"}</span><small>{x.round ?? ""}</small></li>)}{!d.schedule.length && <li className="none">Não há mais jogos marcados</li>}</ol>;
  } else if (scene === "poll" && d.poll) {
    const open = d.poll.status === "open";
    title = d.poll.question;
    body = <div className="pollscene"><PollBars poll={d.poll} /><aside>{open ? <><QR text={liveUrl(d.tournament.slug)} size={340} /><b>Vote agora</b><span>Aponte a câmera do celular</span>{chatOn(d, now) && <span>ou mande o número no chat</span>}</> : <b>Votação encerrada</b>}<em>{d.poll.total} {d.poll.total === 1 ? "voto" : "votos"}</em></aside></div>;
  } else return null;
  return <div className="scene" key={scene}><Head d={d} over={over} title={title} />{body}<SponsorStrip d={d} now={now} /></div>;
}

/* ------------------------------- stage ------------------------------- */
export function Graphics({ d, serverNow }: { d: BData; serverNow: () => number }) {
  useTick(200);
  const now = serverNow();
  const st = d.state, m = d.match;
  const fx = useEffects(d);
  const isGoal = Boolean(fx && FX_MS[fx.type] === 7000);
  const spotOn = active(st.spot, now);
  const spot = spotOn ? d.sponsors.find((s) => s.id === st.spot!.id) ?? null : null;
  const scene = st.scene && (st.scene !== "poll" || d.poll) ? st.scene : null;
  const full = Boolean(scene) || (spot && st.spot!.mode === "full");
  const L = Boolean(spot && st.spot!.mode === "L" && !scene);
  const bug = rotate(d.sponsors, now);
  const lowerOn = !full && !(fx && !isGoal) && !isGoal && active(st.lower, now);
  const commentOn = !full && !lowerOn && !fx && active(st.comment, now);
  const barOn = Boolean(!full && !lowerOn && !fx && !commentOn && spot && st.spot!.mode === "bar");
  const pos = d.style.position ?? "tl";
  const bottom = pos.startsWith("b");
  const css = { ["--accent" as any]: d.style.accent ?? GOLD, ["--accent-ink" as any]: ink(d.style.accent ?? GOLD), ["--bg" as any]: d.style.bg ?? "#0B0B0D", ["--bg-ink" as any]: ink(d.style.bg ?? "#0B0B0D") };
  const tick = [st.ticker_text, ...d.sponsors.map((s) => [s.name, s.tagline, s.phone].filter(Boolean).join(" · ")),
    ...d.schedule.slice(0, 4).filter((x) => x.home.name && x.away.name).map((x) => `${when(x.scheduled_at, d.tournament.timezone, { hour: "2-digit", minute: "2-digit" })} ${x.home.name} x ${x.away.name}`.trim())].filter(Boolean) as string[];
  const tickOn = Boolean(st.ticker && tick.length && !full && !L);
  const { likes, likes_goal } = d.youtube;

  return (
    <div className={`g-stage pos-${pos}${tickOn ? " has-tick" : ""}`} style={css}>
      <Show on={L} className="g-L" out={600}>{() => spot && <>
        <div className="col" style={{ background: spot.color, color: ink(spot.color) }}><span className="ov">Oferecimento</span><Brand s={spot} big />{spot.link && <QR text={spot.link} size={230} />}</div>
        <div className="row" style={{ background: spot.color, color: ink(spot.color) }}><b>{spot.tagline ?? spot.name}</b>{spot.phone && <span>{spot.phone}</span>}</div></>}</Show>

      <div className={`g-game${L ? " shrink" : ""}`}>
        <Show on={Boolean(m && st.board !== false && !full && !isGoalFull(d, isGoal))} className={`g-board at-${pos}`}>{() => <Scoreboard d={d} clock={clockText(d, now)} />}</Show>
        <Show on={st.live_tag !== false && !full} className={`g-live ${pos === "tr" ? "left" : ""}`}>{() => <span><i />AO VIVO</span>}</Show>
        <Show on={Boolean(st.sponsor_bug !== false && bug && !full && !L && !isGoalFull(d, isGoal))} className={`g-bug ${pos === "br" ? "left" : ""}`}>{() => bug && <><span>Oferecimento</span><div key={bug.item.id} className="tile" style={{ background: bug.item.color }}><Brand s={bug.item} /></div></>}</Show>
        <Show on={Boolean(st.likes && likes != null && !full)} className={`g-likes ${pos === "tr" ? "left" : ""}`}>{() => { const goal = likes_goal ?? 0, hit = goal > 0 && likes! >= goal; return <>
          <b>{hit ? "Meta batida!" : "Deixe seu like"}</b><span>{likes}{goal ? ` / ${goal}` : ""}</span>{goal > 0 && <i><u style={{ width: `${Math.min(100, (likes! * 100) / goal)}%` }} /></i>}</>; }}</Show>
        <Show on={Boolean(st.poll_bar && d.poll && !full && !isGoal)} className={`g-poll ${pos === "tr" ? "left" : ""}`}>{() => d.poll && <><h3>{d.poll.question}</h3><PollBars poll={d.poll} limit={5} />
          {d.poll.status === "open" ? <div className="how"><QR text={liveUrl(d.tournament.slug)} size={120} /><p>Vote pelo celular{chatOn(d, now) ? " ou mande o número no chat" : ""}</p></div> : <p className="end">Votação encerrada</p>}</>}</Show>
        <Show on={Boolean(m && fx && !isGoal && !full)} id={fx?.id} className={`g-low ${bottom ? "up" : ""}`}>{() => fx && <CardFx d={d} e={fx} />}</Show>
        <Show on={lowerOn} id={st.lower ? `${st.lower.title}${st.lower.until}` : ""} className={`g-low ${bottom ? "up" : ""}`}>{() => st.lower && (st.lower.kind === "sub"
          ? <div className="g-lower sub"><div className="tx"><strong><i className="in">▲</i>{st.lower.title}</strong><strong className="off"><i className="outp">▼</i>{st.lower.subtitle}</strong></div><span className="tag">Substituição</span></div>
          : <div className="g-lower"><div className="tx"><strong>{st.lower.title}</strong>{st.lower.subtitle && <span>{st.lower.subtitle}</span>}</div></div>)}</Show>
        <Show on={commentOn} id={st.comment ? `${st.comment.author}${st.comment.until}` : ""} className={`g-low ${bottom ? "up" : ""}`}>{() => st.comment && <div className="g-comment"><Crest t={{ name: st.comment.author, logo: st.comment.photo ?? null }} size={92} className="round" /><div><strong>{st.comment.author}</strong><p>{st.comment.text}</p></div></div>}</Show>
        <Show on={barOn} id={spot?.id} className={`g-low ${bottom ? "up" : ""}`}>{() => spot && <div className="g-spbar" style={{ background: spot.color, color: ink(spot.color) }}><div className="lg"><Brand s={spot} /></div><div><b>{spot.tagline ?? spot.name}</b>{spot.phone && <span>{spot.phone}</span>}</div>{spot.link && <QR text={spot.link} size={132} />}</div>}</Show>
      </div>

      <Show on={tickOn} className="g-tick">{() => { const row = tick.map((t, i) => <span key={i}>{t}</span>); const dur = Math.max(18, tick.join("").length * 0.22); return <div style={{ animationDuration: `${dur}s` }}><p>{row}{row}{row}</p><p aria-hidden="true">{row}{row}{row}</p></div>; }}</Show>
      <Show on={Boolean(m && isGoal && !full)} id={fx?.id} className="g-fx">{() => fx && <GoalFx d={d} e={fx} />}</Show>
      <Show on={Boolean(spot && st.spot!.mode === "full" && !scene)} id={spot?.id} className="g-full">{() => spot && <SponsorFull s={spot} over="Oferecimento" />}</Show>
      <Show on={Boolean(scene)} id={scene ?? ""} className="g-full">{() => <SceneView d={d} now={now} />}</Show>
    </div>
  );
}
const isGoalFull = (d: BData, isGoal: boolean) => isGoal && d.style.goal !== "bar";

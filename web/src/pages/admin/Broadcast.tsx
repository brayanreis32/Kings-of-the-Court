import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { rpc } from "../../lib/rpc";
import { q, useLoad } from "../../lib/hooks";
import { useTournament } from "../../lib/tournament";
import { uploadFile } from "../../lib/upload";
import { fmtDateTime } from "../../lib/format";
import type { VMatch } from "../../lib/types";
import { active, BData, BPlayer, BPoll, BroadcastRow, BState, BStyle, clockText, elapsedMs, liveUrl, outputUrl, parseYouTubeId, periodStartMs, Scene, useBroadcast, useTick } from "../../lib/broadcast";
import { teamColor } from "../broadcast/Graphics";
import { PageHead } from "../../components/layouts";
import { Async, ConfirmDialog, Empty, Modal, StatusBadge, useToast } from "../../components/ui";

interface Sponsor { id: string; tournament_id: string; name: string; tagline: string | null; phone: string | null; link: string | null; logo_url: string | null; art_url: string | null;
  color: string; script: string | null; seconds: number; is_active: boolean; sort_order: number }
interface ChatMsg { id: string; author: string; photo: string | null; text: string; at: string }

export function BroadcastAdmin() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [b, matches, sponsors] = await Promise.all([
      rpc<BroadcastRow>("ensure_broadcast", { p_tournament_id: tid }),
      q<VMatch[]>(supabase.from("v_matches").select("*").eq("tournament_id", tid).order("scheduled_at", { nullsFirst: false }).order("match_number")),
      q<Sponsor[]>(supabase.from("sponsors").select("*").eq("tournament_id", tid).order("sort_order").order("created_at")),
    ]);
    if (!b.ok) throw new Error(b.error);
    return { b: b.data, matches, sponsors };
  }, [tid]);
  if (!current) return <Empty title="Crie um campeonato primeiro" />;
  return <><PageHead over={`Edição ${current.edition}`} title="Transmissão ao vivo" />
    <Async state={st}>{(x) => x && <Panel key={x.b.id} tournament={current} first={x.b} matches={x.matches} sponsors={x.sponsors} reload={() => st.reload(true)} />}</Async></>;
}

const TABS = [["jogo", "Jogo"], ["telas", "Telas"], ["patrocinio", "Patrocinadores"], ["enquete", "Enquete"], ["chat", "Chat"], ["visual", "Visual"], ["conectar", "Conectar"]] as const;
const SCENES: [Scene, string][] = [["break", "Intervalo comercial"], ["starting", "Já vai começar"], ["brb", "Voltamos já"], ["fulltime", "Fim de jogo"], ["lineup_home", "Escalação casa"], ["lineup_away", "Escalação visitante"], ["standings", "Classificação"], ["scorers", "Artilharia"], ["schedule", "Próximos jogos"], ["poll", "Enquete"]];

function Panel({ tournament, first, matches, sponsors, reload }: { tournament: any; first: BroadcastRow; matches: VMatch[]; sponsors: Sponsor[]; reload: () => void }) {
  const toast = useToast();
  const tid = tournament.id as string;
  const [row, setRow] = useState(first);
  const { data: d, online, ping, serverNow } = useBroadcast(row.output_key);
  const [tab, setTab] = useState<string>("jogo");
  const [goal, setGoal] = useState<{ home: boolean; type: string } | null>(null);
  const [sub, setSub] = useState<boolean | null>(null);
  const [busy, setBusy] = useState(false);
  const chat = useChat(tid, row.youtube_video_id);

  // What other operators changed also arrives through the live data.
  const state: BState = d?.state ?? row.state, style: BStyle = d?.style ?? row.style;
  const settings = tournament.settings ?? {};
  const half = style.half_minutes ?? Math.max(1, Math.round((settings.match_duration_minutes ?? 20) / (settings.halves ?? 2)));
  const m = d?.match ?? null;

  const run = useCallback(async (fn: string, params: Record<string, unknown>, ok?: string) => {
    const r = await rpc<any>(fn, params);
    if (!r.ok) { toast(r.error, "error"); return null; }
    if (r.data?.output_key) setRow(r.data);
    if (ok) toast(ok);
    await ping();
    return r.data ?? true;
  }, [ping, toast]);
  const patch = (s: Partial<Record<keyof BState, unknown>>, sty: BStyle = {}) => run("broadcast_patch", { p_tournament_id: tid, p_state: s, p_style: sty });
  const clock = (action: string, ms?: number) => run("broadcast_clock", { p_tournament_id: tid, p_action: action, p_ms: ms ?? null });
  const scene = (s: Scene | null) => patch({ scene: s, scene_at: new Date(serverNow()).toISOString(), ...(s ? { spot: null, lower: null } : {}) });

  /** One tap for each moment of the match: status, clock and screen together. */
  const flow = async (step: "1T" | "INT" | "2T" | "FIM") => {
    if (!m) return;
    setBusy(true);
    try {
      if (step === "1T" || step === "2T") {
        if (m.status !== "live" && !(await run("set_match_status", { p_match_id: m.id, p_status: "live" }))) return;
        if (!(await clock("set", step === "2T" ? half * 60000 : 0))) return;
        await patch({ period: step, scene: null, spot: null, added: null, board: true, fouls: null });
        await clock("start");
      } else {
        await clock("pause");
        if (m.status === "live") await run("set_match_status", { p_match_id: m.id, p_status: "paused" });
        await patch({ period: step, added: null, spot: null, lower: null, scene: step === "INT" ? "break" : "fulltime", scene_at: new Date(serverNow()).toISOString() });
      }
    } finally { setBusy(false); }
  };
  const minute = () => (d ? Math.floor(elapsedMs(d.clock, serverNow()) / 60000) + 1 : null);
  const event = async (home: boolean, type: string, player: BPlayer | null, assist: string | null = null) => {
    if (!m) return;
    const team = home ? m.home : m.away;
    const ok = await run("add_match_event", { p_match_id: m.id, p_team_id: team.id, p_event_type: type, p_player_id: player?.id ?? null, p_minute: minute(), p_description: null, p_assist_player_id: assist });
    if (ok) setGoal(null);
  };
  const playing = m && (m.status === "live" || m.status === "paused");
  const lastEvent = d?.events[d.events.length - 1];
  const undo = () => lastEvent && run("remove_match_event", { p_event_id: lastEvent.id, p_reason: "Desfeito no painel da transmissão" }, "Último lance desfeito.");
  const clear = () => patch({ scene: null, spot: null, lower: null, comment: null, poll_bar: false });
  const running = Boolean(d?.clock.started_at);

  const keys = useRef<(e: KeyboardEvent) => void>(() => {});
  keys.current = (e) => {
    const t = e.target as HTMLElement;
    if (e.repeat || e.ctrlKey || e.metaKey || e.altKey || /INPUT|TEXTAREA|SELECT/.test(t.tagName) || document.querySelector(".modal-bg")) return;
    const k = e.key.toLowerCase();
    if (k === " ") { e.preventDefault(); (t as HTMLButtonElement).blur?.(); clock(running ? "pause" : "start"); }
    else if (k === "q" && playing) setGoal({ home: true, type: "goal" });
    else if (k === "w" && playing) setGoal({ home: false, type: "goal" });
    else if (k === "p") patch({ board: state.board === false });
    else if (k === "i") scene(state.scene === "break" ? null : "break");
    else if (k === "escape") clear();
  };
  useEffect(() => { const h = (e: KeyboardEvent) => keys.current(e); window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h); }, []);

  if (!d) return <Empty title={online ? "Abrindo o painel…" : "Sem conexão. Tentando de novo…"} />;
  const toggle = (label: string, on: boolean, s: Partial<Record<keyof BState, unknown>>) => <button className={`btn ${on ? "on" : "secondary"}`} aria-pressed={on} onClick={() => patch(s)}>{label}</button>;
  return (
    <div className="bc">
      <div className="bc-air stack">
        {!online && <div className="notice bad">Sem conexão. O que está no ar continua na tela; os comandos voltam quando a internet voltar.</div>}
        <div className="bc-prev"><iframe title="Prévia do que está no ar" src={`#/saida/${row.output_key}?previa`} key={row.output_key} tabIndex={-1} /></div>
        <div className="card stack">
          <div className="row between"><div><ClockFace d={d} serverNow={serverNow} half={half} /><span className="muted small">{state.period ?? "1T"}{m ? ` · ${m.home.short ?? "?"} ${m.home.score} x ${m.away.score} ${m.away.short ?? "?"}` : ""}</span></div>
            <div className="row">
              <button className="btn secondary sm" onClick={() => clock("adjust", -10000)}>−10s</button><button className={`btn sm ${running ? "danger" : ""}`} onClick={() => clock(running ? "pause" : "start")}>{running ? "Parar relógio" : "Soltar relógio"}</button><button className="btn secondary sm" onClick={() => clock("adjust", 10000)}>+10s</button></div></div>
          {playing && <><div className="bc-two">{[true, false].map((h) => <button key={String(h)} className="btn bc-goal" onClick={() => setGoal({ home: h, type: "goal" })}>Gol {(h ? m.home : m.away).short}</button>)}</div>
            <div className="bc-keys">{[true, false].map((h) => <button key={String(h)} className="btn secondary" onClick={() => setGoal({ home: h, type: "yellow_card" })}>Cartão {(h ? m.home : m.away).short}</button>)}
              {[true, false].map((h) => <button key={String(h)} className="btn secondary" onClick={() => setSub(h)}>Troca {(h ? m.home : m.away).short}</button>)}
              <button className="btn ghost" disabled={!lastEvent} onClick={undo}>Desfazer último lance</button></div></>}
          <button className="btn secondary block" onClick={clear}>Tirar tudo do ar (Esc)</button>
        </div>
      </div>

      <div className="stack">
        <div className="tabs">{TABS.map(([k, l]) => <button key={k} className={tab === k ? "active" : ""} onClick={() => setTab(k)}>{l}</button>)}</div>

        {tab === "jogo" && <>
          <div className="card stack"><div className="field"><label htmlFor="bm">Jogo no ar</label>
            <select id="bm" className="input" value={row.match_id ?? ""} onChange={(e) => run("broadcast_select_match", { p_tournament_id: tid, p_match_id: e.target.value || null }, "Jogo trocado. O relógio voltou para zero.")}><option value="">Nenhum</option>
              {matches.filter((x) => x.status !== "cancelled").map((x) => <option key={x.id} value={x.id}>{x.match_number ? `${x.match_number}. ` : ""}{x.home_team_name ?? x.home_source ?? "?"} x {x.away_team_name ?? x.away_source ?? "?"} · {fmtDateTime(x.scheduled_at)}</option>)}</select></div>
            {m && <div className="row between"><StatusBadge status={m.status} /><Link className="small" to={`/admin/jogo/${m.id}`}>Abrir súmula do jogo</Link></div>}</div>
          {m && m.status !== "completed" && <div className="card stack"><h3>Andamento</h3>
            <div className="bc-keys">{([["1T", "Começar 1º tempo"], ["INT", "Intervalo"], ["2T", "Começar 2º tempo"], ["FIM", "Fim de jogo"]] as const).map(([k, l]) => <button key={k} className={`btn ${state.period === k && playing ? "on" : "secondary"}`} disabled={busy || (k !== "1T" && !playing)} onClick={() => flow(k)}>{l}</button>)}</div>
            <p className="hint">Cada botão muda o jogo, o relógio e a tela de uma vez. No intervalo entram o placar e os patrocinadores. Depois do fim, confirme o resultado na súmula.</p></div>}
          {m && <ClockTools d={d} half={half} onClock={clock} onPatch={patch} serverNow={serverNow} />}
          {m && <div className="card stack"><h3>Pênaltis e faltas</h3>
            {(["home", "away"] as const).map((k) => { const so = state.shootout ?? { home: [], away: [] }, f = state.fouls ?? { home: 0, away: 0 }; const set = (v: number[]) => patch({ shootout: { ...so, [k]: v } });
              return <div key={k} className="row"><b style={{ width: 54 }}>{m[k].short}</b><button className="btn sm" onClick={() => set([...so[k], 1])}>Converteu</button><button className="btn sm danger" onClick={() => set([...so[k], 0])}>Perdeu</button><button className="btn sm ghost" disabled={!so[k].length} onClick={() => set(so[k].slice(0, -1))}>Voltar</button>
                {style.show_fouls && <><span className="muted small">Faltas {f[k]}</span><button className="btn sm secondary" onClick={() => patch({ fouls: { ...f, [k]: Math.max(0, f[k] - 1) } })}>−</button><button className="btn sm secondary" onClick={() => patch({ fouls: { ...f, [k]: f[k] + 1 } })}>+</button></>}</div>; })}
            {state.shootout && <button className="btn sm secondary" onClick={() => patch({ shootout: null })}>Tirar os pênaltis da tela</button>}</div>}
        </>}

        {tab === "telas" && <>
          <div className="card stack"><h3>Tela cheia</h3><div className="bc-keys">{SCENES.map(([k, l]) => <button key={k} className={`btn ${state.scene === k ? "on" : "secondary"}`} disabled={(k.startsWith("lineup") && !m) || (k === "poll" && !d.poll)} onClick={() => scene(state.scene === k ? null : k)}>{l}</button>)}</div>
            <div className="row"><span className="muted small">Contagem para começar:</span>{[5, 10, 15, 30].map((n) => <button key={n} className="btn sm secondary" onClick={() => patch({ countdown_to: new Date(serverNow() + n * 60000).toISOString(), scene: "starting", scene_at: new Date(serverNow()).toISOString(), spot: null })}>{n} min</button>)}</div></div>
          <div className="card stack"><h3>Por cima do jogo</h3><div className="bc-keys">
            {toggle("Placar", state.board !== false, { board: state.board === false })}{toggle("Selo ao vivo", state.live_tag !== false, { live_tag: state.live_tag === false })}{toggle("Marcas passando", state.sponsor_bug !== false, { sponsor_bug: state.sponsor_bug === false })}
            {toggle("Letreiro", !!state.ticker, { ticker: !state.ticker })}{toggle("Enquete no canto", !!state.poll_bar, { poll_bar: !state.poll_bar })}{toggle("Meta de likes", !!state.likes, { likes: !state.likes })}</div>
            <TickerForm text={state.ticker_text ?? ""} onSave={(t) => patch({ ticker_text: t, ticker: true })} /></div>
          <LowerForm onShow={(title, subtitle, ttl) => patch({ lower: { kind: "name", title, subtitle, ttl }, comment: null })} on={active(state.lower, serverNow())} onHide={() => patch({ lower: null })} tid={tid} />
        </>}

        {tab === "patrocinio" && <Sponsors tid={tid} list={sponsors} spot={active(state.spot, serverNow()) ? state.spot! : null} onSpot={(spot) => patch({ spot, ...(spot ? { scene: null } : {}) })} onChange={() => { reload(); ping(); }} />}
        {tab === "enquete" && <Polls tid={tid} slug={tournament.slug} d={d} state={state} onRun={run} onPatch={patch} onScene={scene} />}
        {tab === "chat" && <Chat chat={chat} videoId={row.youtube_video_id} on={active(state.comment, serverNow())} onShow={(c) => patch({ comment: { author: c.author, text: c.text, photo: c.photo, ttl: 12 }, lower: null })} onHide={() => patch({ comment: null })} onConnect={() => setTab("conectar")} />}
        {tab === "visual" && <Look d={d} half={half} onSave={(s) => patch({}, s)} />}
        {tab === "conectar" && <Connect row={row} slug={tournament.slug} chat={chat} onRun={run} tid={tid} />}
      </div>

      {goal && m && <EventPicker team={goal.home ? m.home.name ?? "" : m.away.name ?? ""} first={goal.type} players={goal.home ? d.lineups.home : d.lineups.away} onClose={() => setGoal(null)} onPick={(type, p, a) => event(goal.home, type, p, a)} />}
      {sub != null && m && <SubPicker team={(sub ? m.home.name : m.away.name) ?? ""} players={sub ? d.lineups.home : d.lineups.away} onClose={() => setSub(null)} onPick={async (i, o) => { if (await patch({ lower: { kind: "sub", title: i, subtitle: o, ttl: 9 }, comment: null })) setSub(null); }} />}
    </div>
  );
}

function ClockFace({ d, serverNow, half }: { d: BData; serverNow: () => number; half: number }) {
  useTick(250);
  return <div className="bc-clock">{clockText(d, serverNow(), half)}</div>;
}
function ClockTools({ d, half, onClock, onPatch, serverNow }: { d: BData; half: number; onClock: (a: string, ms?: number) => void; onPatch: (s: any) => void; serverNow: () => number }) {
  const [v, setV] = useState("");
  const set = (e: FormEvent) => {
    e.preventDefault();
    const x = /^(\d{1,3})(?::([0-5]?\d))?$/.exec(v.trim()); if (!x) return;
    const ms = (Number(x[1]) * 60 + Number(x[2] ?? 0)) * 1000;
    // in countdown mode the number typed is the time LEFT
    onClock("set", d.style.clock_down ? Math.max(0, periodStartMs(d.state.period, half) + half * 60000 - ms) : ms); setV("");
  };
  void serverNow;
  return <div className="card stack"><h3>Relógio</h3><form className="row" onSubmit={set}><input className="input" style={{ width: 120 }} aria-label="Acertar o relógio" placeholder="12:30" value={v} onChange={(e) => setV(e.target.value)} /><button className="btn secondary">Acertar</button></form>
    <div className="row"><span className="muted small">Acréscimos:</span>{[0, 1, 2, 3, 4, 5].map((n) => <button key={n} className={`btn sm ${(d.state.added ?? 0) === n && n > 0 ? "on" : "secondary"}`} onClick={() => onPatch({ added: n || null })}>{n ? `+${n}` : "Tirar"}</button>)}</div></div>;
}

function EventPicker({ team, first, players, onPick, onClose }: { team: string; first: string; players: BPlayer[]; onPick: (type: string, p: BPlayer | null, assist: string | null) => Promise<void>; onClose: () => void }) {
  const [type, setType] = useState(first);
  const [assist, setAssist] = useState("");
  const [busy, setBusy] = useState(false);
  const pick = async (p: BPlayer | null) => { setBusy(true); await onPick(type, p, assist && assist !== p?.id && type !== "own_goal" && !type.endsWith("card") ? assist : null); setBusy(false); };
  const types: [string, string][] = first.endsWith("card") ? [["yellow_card", "Amarelo"], ["red_card", "Vermelho"]] : [["goal", "Gol"], ["penalty_goal", "De pênalti"], ["own_goal", "Contra"]];
  return <Modal title={team} onClose={onClose} wide><div className="tabs">{types.map(([k, l]) => <button key={k} className={type === k ? "active" : ""} onClick={() => setType(k)}>{l}</button>)}</div>
    {type === "own_goal" && <p className="hint">Escolha o jogador deste time que marcou contra. O gol vai para o adversário.</p>}
    {type === "goal" && players.length > 0 && <div className="field"><label htmlFor="as">Assistência (opcional, escolha antes)</label><select id="as" className="input" value={assist} onChange={(e) => setAssist(e.target.value)}><option value="">Sem assistência</option>{players.map((p) => <option key={p.id} value={p.id}>{p.number != null ? `#${p.number} ` : ""}{p.name}</option>)}</select></div>}
    <p className="muted small">Toque no jogador para pôr no ar:</p>
    <div className="bc-keys">{players.map((p) => <button key={p.id} className="btn secondary" disabled={busy} onClick={() => pick(p)}>{p.number != null ? `${p.number} · ` : ""}{p.name}</button>)}<button className="btn" disabled={busy} onClick={() => pick(null)}>Sem informar jogador</button></div></Modal>;
}
function SubPicker({ team, players, onPick, onClose }: { team: string; players: BPlayer[]; onPick: (i: string, o: string) => void; onClose: () => void }) {
  const [i, setI] = useState(""), [o, setO] = useState("");
  const sel = (id: string, label: string, v: string, set: (x: string) => void) => <div className="field"><label htmlFor={id}>{label}</label><select id={id} className="input" value={v} onChange={(e) => set(e.target.value)}><option value="">Selecione…</option>{players.map((p) => <option key={p.id} value={p.name}>{p.number != null ? `#${p.number} ` : ""}{p.name}</option>)}</select></div>;
  return <Modal title={`Substituição · ${team}`} onClose={onClose}>{sel("in", "Entra", i, setI)}{sel("out", "Sai", o, setO)}<button className="btn" disabled={!i || !o || i === o} onClick={() => onPick(i, o)}>Mostrar na tela</button></Modal>;
}
function TickerForm({ text, onSave }: { text: string; onSave: (t: string) => void }) {
  const [v, setV] = useState(text);
  return <form className="row nowrap" onSubmit={(e) => { e.preventDefault(); onSave(v.trim()); }}><input className="input grow" maxLength={300} aria-label="Texto do letreiro" placeholder="Texto do letreiro" value={v} onChange={(e) => setV(e.target.value)} /><button className="btn secondary">Pôr no ar</button></form>;
}
function LowerForm({ onShow, onHide, on, tid }: { onShow: (t: string, s: string, ttl: number) => void; onHide: () => void; on: boolean; tid: string }) {
  const KEY = `kotc_names_${tid}`;
  const [saved, setSaved] = useState<[string, string][]>(() => { try { return JSON.parse(localStorage.getItem(KEY) ?? "[]"); } catch { return []; } });
  const [n, setN] = useState(""), [r, setR] = useState("Narração");
  const store = (x: [string, string][]) => { setSaved(x); try { localStorage.setItem(KEY, JSON.stringify(x)); } catch { /* only a shortcut */ } };
  return <div className="card stack"><h3>Nomes na tela</h3><form className="stack" onSubmit={(e) => { e.preventDefault(); if (!n.trim()) return; onShow(n.trim(), r.trim(), 8); if (!saved.some(([a, b]) => a === n.trim() && b === r.trim())) store([...saved, [n.trim(), r.trim()] as [string, string]].slice(-12)); }}>
    <div className="form-grid"><input className="input" maxLength={60} aria-label="Nome" placeholder="Nome" value={n} onChange={(e) => setN(e.target.value)} /><input className="input" maxLength={80} aria-label="Função" placeholder="Narração, comentários…" value={r} onChange={(e) => setR(e.target.value)} /></div>
    <div className="row"><button className="btn" disabled={!n.trim()}>Mostrar por 8 s</button>{on && <button type="button" className="btn danger" onClick={onHide}>Tirar</button>}</div></form>
    {saved.map(([a, b], i) => <div key={i} className="row nowrap"><button className="btn secondary sm grow" onClick={() => onShow(a, b, 8)}>{a} · {b}</button><button className="btn ghost sm" aria-label={`Apagar ${a}`} onClick={() => store(saved.filter((_, k) => k !== i))}>✕</button></div>)}</div>;
}

/* ============================ SPONSORS ============================ */
function Sponsors({ tid, list, spot, onSpot, onChange }: { tid: string; list: Sponsor[]; spot: { id: string; mode: string } | null; onSpot: (s: any) => void; onChange: () => void }) {
  const toast = useToast();
  const [edit, setEdit] = useState<Partial<Sponsor> | null>(null);
  const [del, setDel] = useState<Sponsor | null>(null);
  const air = spot && list.find((s) => s.id === spot.id);
  const move = async (i: number, by: number) => {
    const x = [...list]; const j = i + by; if (j < 0 || j >= x.length) return; [x[i], x[j]] = [x[j], x[i]];
    for (const [k, s] of x.entries()) if (s.sort_order !== k) { const { error } = await supabase.from("sponsors").update({ sort_order: k }).eq("id", s.id); if (error) { toast(error.message, "error"); break; } }
    onChange();
  };
  return <>
    {air && <div className="card hl stack"><div className="row between"><h3>No ar: {air.name}</h3><button className="btn danger sm" onClick={() => onSpot(null)}>Tirar do ar</button></div>
      <p className="bc-script">{air.script || "Sem texto cadastrado. Edite o patrocinador para deixar aqui o que o narrador vai falar."}</p></div>}
    <div className="card stack"><div className="row between"><h3>Patrocinadores</h3><button className="btn sm" onClick={() => setEdit({ color: "#FFFFFF", seconds: 10, is_active: true, sort_order: list.length })}>Novo patrocinador</button></div>
      <p className="hint">Os ativos passam sozinhos no canto da tela e no intervalo comercial, cada um pelo seu tempo. Para falar de um deles, use os botões abaixo do nome.</p>
      {list.map((s, i) => { const btn = (mode: string, l: string, ttl?: number) => { const on = spot?.id === s.id && spot.mode === mode; return <button className={`btn sm ${on ? "on" : "secondary"}`} disabled={!s.is_active} onClick={() => onSpot(on ? null : { id: s.id, mode, ...(ttl ? { ttl } : {}) })}>{l}</button>; };
        return <div key={s.id} className="card flat stack" style={{ opacity: s.is_active ? 1 : 0.55 }}><div className="row nowrap"><span className="sp-thumb" style={{ background: s.color }}>{s.logo_url ? <img src={s.logo_url} alt="" /> : s.name}</span><div className="grow"><b>{s.name}</b><div className="muted small">{s.seconds} s por vez{s.is_active ? "" : " · desligado"}</div></div>
          <button className="btn ghost sm" aria-label="Subir" disabled={!i} onClick={() => move(i, -1)}>↑</button><button className="btn ghost sm" aria-label="Descer" disabled={i === list.length - 1} onClick={() => move(i, 1)}>↓</button><button className="btn ghost sm" onClick={() => setEdit(s)}>Editar</button></div>
          <div className="row">{btn("full", "Tela cheia")}{btn("L", "Tela em L")}{btn("bar", "Barra 15 s", 15)}<button className="btn ghost sm" onClick={() => setDel(s)}>Excluir</button></div></div>; })}
      {!list.length && <Empty title="Nenhum patrocinador" message="Cadastre a marca, a logo e o texto que o narrador vai falar." />}</div>
    {edit && <SponsorForm tid={tid} s={edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); onChange(); }} />}
    {del && <ConfirmDialog title={`Excluir ${del.name}`} message="A marca sai da transmissão e o cadastro é apagado." destructive confirmLabel="Excluir" onClose={() => setDel(null)} onConfirm={async () => { const { error } = await supabase.from("sponsors").delete().eq("id", del.id); if (error) toast(error.message, "error"); setDel(null); onChange(); }} />}
  </>;
}
function SponsorForm({ tid, s, onClose, onDone }: { tid: string; s: Partial<Sponsor>; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [f, setF] = useState(s);
  const [busy, setBusy] = useState(false);
  const up = async (k: "logo_url" | "art_url", file?: File) => { if (!file) return; setBusy(true); const r = await uploadFile("broadcast-media", tid, k === "logo_url" ? "logo" : "arte", file); setBusy(false); if (!r.ok) return toast(r.error, "error"); setF((x) => ({ ...x, [k]: r.url })); };
  const save = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    let link = f.link?.trim() || null; if (link && !/^https?:\/\//i.test(link)) link = `https://${link}`;
    const v = { tournament_id: tid, name: f.name!.trim(), tagline: f.tagline?.trim() || null, phone: f.phone?.trim() || null, link, logo_url: f.logo_url ?? null, art_url: f.art_url ?? null, color: f.color, script: f.script?.trim() || null, seconds: f.seconds, is_active: f.is_active, sort_order: f.sort_order ?? 0 };
    const { error } = f.id ? await supabase.from("sponsors").update(v).eq("id", f.id) : await supabase.from("sponsors").insert(v);
    setBusy(false); if (error) return toast(error.message, "error"); toast("Patrocinador salvo."); onDone();
  };
  const t = (k: "name" | "tagline" | "phone" | "link", l: string, max: number, ph = "") => <div className="field"><label htmlFor={`s-${k}`}>{l}</label><input id={`s-${k}`} className="input" required={k === "name"} minLength={k === "name" ? 2 : undefined} maxLength={max} placeholder={ph} value={f[k] ?? ""} onChange={(e) => setF({ ...f, [k]: e.target.value })} /></div>;
  const img = (k: "logo_url" | "art_url", l: string, hint: string) => <div className="field"><label htmlFor={`s-${k}`}>{l}</label>{f[k] && <div className="row"><span className="sp-thumb" style={{ background: f.color }}><img src={f[k]!} alt="" /></span><button type="button" className="btn ghost sm" onClick={() => setF({ ...f, [k]: null })}>Remover</button></div>}<input id={`s-${k}`} type="file" accept="image/png,image/jpeg,image/webp" onChange={(e) => up(k, e.target.files?.[0])} /><p className="hint">{hint}</p></div>;
  return <Modal title={f.id ? "Editar patrocinador" : "Novo patrocinador"} onClose={onClose} wide><form className="stack" onSubmit={save}>
    <div className="form-grid">{t("name", "Nome", 60)}{t("tagline", "Frase de efeito", 120, "O melhor pão da cidade")}{t("phone", "Telefone / WhatsApp", 40)}{t("link", "Link do QR code", 300, "instagram.com/suamarca")}
      <div className="field"><label htmlFor="s-sec">Segundos por vez</label><input id="s-sec" className="input" type="number" min={3} max={120} required value={f.seconds} onChange={(e) => setF({ ...f, seconds: Number(e.target.value) })} /></div>
      <div className="field"><label htmlFor="s-col">Cor de fundo da marca</label><input id="s-col" className="swatch" type="color" value={f.color} onChange={(e) => setF({ ...f, color: e.target.value })} /></div></div>
    {img("logo_url", "Logo", "PNG com fundo transparente fica melhor.")}{img("art_url", "Arte de tela cheia (opcional)", "Imagem 1920 × 1080. Se tiver, ela aparece no lugar da tela montada.")}
    <div className="field"><label htmlFor="s-scr">O que o narrador fala</label><textarea id="s-scr" className="input" style={{ minHeight: 110 }} maxLength={2000} value={f.script ?? ""} onChange={(e) => setF({ ...f, script: e.target.value })} /></div>
    <label className="check"><input type="checkbox" checked={!!f.is_active} onChange={(e) => setF({ ...f, is_active: e.target.checked })} />Aparece na transmissão</label>
    <button className="btn" disabled={busy}>{busy ? "Aguarde…" : "Salvar"}</button></form></Modal>;
}

/* ============================== POLLS ============================== */
function Polls({ tid, slug, d, state, onRun, onPatch, onScene }: { tid: string; slug: string; d: BData; state: BState; onRun: (fn: string, p: any, ok?: string) => Promise<any>; onPatch: (s: any) => void; onScene: (s: Scene | null) => void }) {
  const toast = useToast();
  const st = useLoad(async () => { const r = await rpc<BPoll[]>("get_poll_results", { p_tournament_id: tid }); if (!r.ok) throw new Error(r.error); return r.data; }, [tid]);
  useEffect(() => { const t = window.setInterval(() => st.reload(true), 5000); return () => window.clearInterval(t); }, [st.reload]);
  const [creating, setCreating] = useState(false);
  const [del, setDel] = useState<BPoll | null>(null);
  const [mins, setMins] = useState(0);
  return <><div className="card stack"><div className="row between"><h3>Enquetes</h3><button className="btn sm" onClick={() => setCreating(true)}>Nova enquete</button></div>
    <p className="hint">O público vota pelo QR code da tela, na <a href={liveUrl(slug)} target="_blank" rel="noopener noreferrer">página ao vivo</a>, ou mandando o número no chat do YouTube (com o chat conectado). Vale um voto por aparelho ou canal.</p>
    <div className="row"><label className="muted small" htmlFor="pm">Tempo de votação:</label><select id="pm" className="input" style={{ width: "auto" }} value={mins} onChange={(e) => setMins(Number(e.target.value))}><option value={0}>Até eu encerrar</option>{[3, 5, 10, 20].map((n) => <option key={n} value={n}>{n} minutos</option>)}</select></div>
    <Async state={st} empty={<Empty title="Nenhuma enquete" message="Crie uma para o craque do jogo ou o melhor goleiro." />}>{(list) => <>{list.map((p) => { const mine = d.poll?.id === p.id; const act = async (fn: string, params: any, ok: string) => { await onRun(fn, params, ok); st.reload(true); };
      return <div key={p.id} className={`card flat stack${p.status === "open" ? " hl" : ""}`}><div className="row between nowrap"><b>{p.question}</b><span className={`badge ${p.status === "open" ? "live" : ""}`}>{p.status === "open" ? "Aberta" : p.status === "closed" ? "Encerrada" : "Pronta"}</span></div>
        {p.options.map((o, i) => <div key={i} className="row between nowrap small"><span className="ellipsis">{i + 1}. {o.label}</span><b className="num">{o.votes}{p.total ? ` · ${Math.round((o.votes * 100) / p.total)}%` : ""}</b></div>)}
        <div className="row">{p.status === "open" ? <button className="btn sm danger" onClick={() => act("close_poll", { p_poll_id: p.id }, "Votação encerrada.")}>Encerrar votação</button> : <button className="btn sm" onClick={() => act("open_poll", { p_poll_id: p.id, p_minutes: mins || null }, "Votação aberta.")}>{p.status === "closed" ? "Reabrir votação" : "Abrir votação"}</button>}
          {mine && <><button className={`btn sm ${state.scene === "poll" ? "on" : "secondary"}`} onClick={() => onScene(state.scene === "poll" ? null : "poll")}>Tela cheia</button><button className={`btn sm ${state.poll_bar ? "on" : "secondary"}`} onClick={() => onPatch({ poll_bar: !state.poll_bar })}>No canto</button></>}
          <button className="btn ghost sm" onClick={() => setDel(p)}>Excluir</button></div></div>; })}</>}</Async></div>
    {creating && <PollForm tid={tid} d={d} onClose={() => setCreating(false)} onDone={() => { setCreating(false); st.reload(true); }} />}
    {del && <ConfirmDialog title="Excluir enquete" message={`"${del.question}" e os ${del.total} votos serão apagados.`} destructive confirmLabel="Excluir" onClose={() => setDel(null)} onConfirm={async () => { const { error } = await supabase.from("polls").delete().eq("id", del.id); if (error) toast(error.message, "error"); setDel(null); st.reload(true); }} />}</>;
}
type Opt = { label: string; sub?: string };
function PollForm({ tid, d, onClose, onDone }: { tid: string; d: BData; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [question, setQ] = useState("");
  const [opts, setOpts] = useState<Opt[]>([{ label: "" }, { label: "" }]);
  const [pool, setPool] = useState<Opt[]>([]);
  const [chatVotes, setChat] = useState(true);
  const [busy, setBusy] = useState(false);
  const m = d.match;
  const side = (k: "home" | "away") => d.lineups[k].map((p) => ({ label: p.name, sub: m?.[k].short ?? undefined }));
  const model = async (k: string) => {
    setPool([]);
    if (k === "craque") { setQ("Quem foi o craque do jogo?"); setOpts([]); setPool([...side("home"), ...side("away")]); }
    if (k === "goleiro") { setQ("Quem é o melhor goleiro?"); setOpts([]);
      const { data } = await supabase.from("v_player_stats").select("player_name, team_short").eq("tournament_id", tid).eq("position", "goalkeeper").eq("roster_status", "active").order("team_short"); setPool((data ?? []).map((p: any) => ({ label: p.player_name, sub: p.team_short }))); }
    if (k === "vence" && m) { setQ("Quem vence?"); setOpts([{ label: m.home.name ?? "Casa" }, { label: "Empate" }, { label: m.away.name ?? "Visitante" }]); }
  };
  const has = (o: Opt) => opts.some((x) => x.label === o.label && x.sub === o.sub);
  const clean = opts.map((o) => ({ ...o, label: o.label.trim() })).filter((o) => o.label);
  const save = async (e: FormEvent) => { e.preventDefault(); setBusy(true); const { error } = await supabase.from("polls").insert({ tournament_id: tid, question: question.trim(), options: clean, chat_votes: chatVotes }); setBusy(false); if (error) return toast(error.message, "error"); toast("Enquete pronta. Abra a votação quando quiser."); onDone(); };
  return <Modal title="Nova enquete" onClose={onClose} wide><form className="stack" onSubmit={save}>
    <div className="row"><button type="button" className="btn secondary sm" disabled={!m} onClick={() => model("craque")}>Craque do jogo</button><button type="button" className="btn secondary sm" onClick={() => model("goleiro")}>Melhor goleiro</button><button type="button" className="btn secondary sm" disabled={!m} onClick={() => model("vence")}>Quem vence</button></div>
    <div className="field"><label htmlFor="pq">Pergunta</label><input id="pq" className="input" required minLength={3} maxLength={120} value={question} onChange={(e) => setQ(e.target.value)} /></div>
    {pool.length > 0 && <><p className="hint">Escolha de 2 a 8 jogadores ({clean.length} escolhidos).</p><div className="bc-keys">{pool.map((o, i) => <button type="button" key={i} className={`btn ${has(o) ? "" : "secondary"}`} disabled={!has(o) && opts.length >= 8} onClick={() => setOpts(has(o) ? opts.filter((x) => !(x.label === o.label && x.sub === o.sub)) : [...opts, o])}>{o.label} · {o.sub}</button>)}</div></>}
    {opts.map((o, i) => <div key={i} className="row nowrap"><b className="gold">{i + 1}</b><input className="input grow" maxLength={60} aria-label={`Opção ${i + 1}`} value={o.label} onChange={(e) => setOpts(opts.map((x, k) => (k === i ? { ...x, label: e.target.value } : x)))} /><button type="button" className="btn ghost sm" aria-label="Remover opção" onClick={() => setOpts(opts.filter((_, k) => k !== i))}>✕</button></div>)}
    {opts.length < 8 && <button type="button" className="btn ghost sm" onClick={() => setOpts([...opts, { label: "" }])}>Adicionar opção</button>}
    <label className="check"><input type="checkbox" checked={chatVotes} onChange={(e) => setChat(e.target.checked)} />Contar também os votos pelo chat do YouTube</label>
    <button className="btn" disabled={busy || clean.length < 2 || clean.length > 8}>Salvar enquete</button></form></Modal>;
}

/* ========================== YOUTUBE CHAT =========================== */
/** Reads the chat while connected, in any tab of the panel. */
function useChat(tid: string, videoId: string | null) {
  const [on, setOn] = useState(false);
  const [every, setEvery] = useState(15);
  const [msgs, setMsgs] = useState<ChatMsg[]>([]);
  const [info, setInfo] = useState<{ error?: string; code?: string; votes: number; last?: number }>({ votes: 0 });
  useEffect(() => { setMsgs([]); setInfo({ votes: 0 }); if (!videoId) setOn(false); }, [videoId]);
  useEffect(() => {
    if (!on || !videoId) return;
    let dead = false, timer = 0, token: string | null = null;
    const run = async () => {
      let wait = every * 1000;
      const { data, error } = await supabase.functions.invoke("youtube-live", { body: { tournament_id: tid, page_token: token } });
      if (dead) return;
      if (error || data?.error) {
        const code = data?.code as string | undefined;
        token = null; wait = code === "no_chat" ? 60000 : 30000;
        setInfo((x) => ({ ...x, code, error: data?.error ?? "Não foi possível ler o chat. Tentando de novo." }));
        if (code && ["no_key", "no_video", "not_found", "quotaExceeded", "liveChatDisabled", "liveChatEnded", "keyInvalid", "accessNotConfigured"].includes(code)) { setOn(false); return; }
      } else {
        token = data.next_page_token; wait = Math.max(wait, data.interval_ms ?? 0);
        setMsgs((old) => { const ids = new Set(old.map((x) => x.id)); return [...old, ...(data.messages as ChatMsg[]).filter((x) => !ids.has(x.id))].slice(-300); });
        setInfo((x) => ({ votes: x.votes + (data.votes ?? 0), last: Date.now() }));
      }
      timer = window.setTimeout(run, wait);
    };
    run();
    return () => { dead = true; window.clearTimeout(timer); };
  }, [on, every, tid, videoId]);
  return { on, setOn, every, setEvery, msgs, info };
}
type ChatState = ReturnType<typeof useChat>;
function ChatSwitch({ chat, videoId }: { chat: ChatState; videoId: string | null }) {
  return <><div className="row"><button className={`btn sm ${chat.on ? "danger" : ""}`} disabled={!videoId} onClick={() => chat.setOn(!chat.on)}>{chat.on ? "Desligar o chat" : "Ligar o chat do YouTube"}</button>
    <select className="input" style={{ width: "auto", height: 34 }} aria-label="Ritmo de leitura do chat" value={chat.every} onChange={(e) => chat.setEvery(Number(e.target.value))}><option value={8}>Rápido (até 3 h por dia)</option><option value={15}>Normal (até 6 h por dia)</option><option value={30}>Econômico (dia inteiro)</option></select></div>
    {chat.info.error && <div className="notice bad">{chat.info.error}{chat.info.code === "no_key" ? " Veja o passo 3 na aba Conectar." : ""}</div>}
    {chat.on && !chat.info.error && <p className="hint">Chat ligado. Deixe ligado em um só aparelho, para não gastar a cota à toa.{chat.info.votes ? ` ${chat.info.votes} votos pelo chat.` : ""}</p>}</>;
}
function Chat({ chat, videoId, on, onShow, onHide, onConnect }: { chat: ChatState; videoId: string | null; on: boolean; onShow: (c: { author: string; text: string; photo?: string | null }) => void; onHide: () => void; onConnect: () => void }) {
  const [a, setA] = useState(""), [t, setT] = useState("");
  return <><div className="card stack"><div className="row between"><h3>Comentários da live</h3>{on && <button className="btn sm danger" onClick={onHide}>Tirar comentário</button>}</div>
    {!videoId ? <Empty title="Falta o link da live" action={<button className="btn" onClick={onConnect}>Colar o link</button>} /> : <><ChatSwitch chat={chat} videoId={videoId} />
      {chat.msgs.length > 0 ? <div className="bc-chat">{[...chat.msgs].reverse().map((x) => <div key={x.id} className="msg"><div className="grow"><b className="small gold">{x.author}</b><p>{x.text}</p></div><button className="btn sm secondary" onClick={() => onShow(x)}>Na tela</button></div>)}</div>
        : <iframe title="Chat do YouTube" style={{ width: "100%", height: 420, border: 0, borderRadius: 8 }} src={`https://www.youtube.com/live_chat?v=${videoId}&embed_domain=${window.location.hostname}&dark_theme=1`} />}</>}</div>
    <form className="card stack" onSubmit={(e) => { e.preventDefault(); onShow({ author: a.trim(), text: t.trim() }); }}><h3>Escrever um comentário na tela</h3><input className="input" required maxLength={60} aria-label="Quem comentou" placeholder="Quem comentou" value={a} onChange={(e) => setA(e.target.value)} /><input className="input" required maxLength={200} aria-label="Comentário" placeholder="Comentário" value={t} onChange={(e) => setT(e.target.value)} /><button className="btn secondary">Mostrar por 12 s</button></form></>;
}

/* =============================== LOOK =============================== */
function Look({ d, half, onSave }: { d: BData; half: number; onSave: (s: BStyle) => void }) {
  const s = d.style;
  const pick = (k: keyof BStyle, cur: string, xs: [string, string][]) => <div className="bc-keys">{xs.map(([v, l]) => <button key={v} className={`btn ${cur === v ? "" : "secondary"}`} aria-pressed={cur === v} onClick={() => onSave({ [k]: v })}>{l}</button>)}</div>;
  // colour inputs fire on every drag: send only when the person stops
  const timer = useRef(0);
  const color = (label: string, value: string, set: (v: string) => BStyle) => <label className="row nowrap"><input key={value} className="swatch" type="color" defaultValue={value} onChange={(e) => { const v = e.target.value; window.clearTimeout(timer.current); timer.current = window.setTimeout(() => onSave(set(v)), 350); }} />{label}</label>;
  const m = d.match;
  return <><div className="card stack"><h3>Modelo do placar</h3>{pick("board", s.board ?? "coroa", [["coroa", "Coroa"], ["bloco", "Bloco"], ["faixa", "Faixa"], ["central", "Central"], ["minimal", "Minimalista"], ["empilhado", "Empilhado"]])}
    <h3>Posição</h3>{pick("position", s.position ?? "tl", [["tl", "Alto, esquerda"], ["tc", "Alto, centro"], ["tr", "Alto, direita"], ["bl", "Baixo, esquerda"], ["bc", "Baixo, centro"], ["br", "Baixo, direita"]])}
    <h3>Gol</h3>{pick("goal", s.goal ?? "full", [["full", "Tela cheia"], ["bar", "Só embaixo"]])}</div>
    <div className="card stack"><h3>Cores</h3>{color("Destaque", s.accent ?? "#C9A227", (v) => ({ accent: v }))}{color("Fundo", s.bg ?? "#0B0B0D", (v) => ({ bg: v }))}
      {m && ([["home", m.home], ["away", m.away]] as const).map(([k, t]) => t.id && <div key={t.id}>{color(t.name ?? "", teamColor(s, t, k === "home"), (v) => ({ colors: { ...s.colors, [t.id!]: v } }))}</div>)}</div>
    <div className="card stack"><h3>Relógio</h3><div className="row"><label htmlFor="hm">Minutos por tempo</label><input id="hm" key={half} className="input" style={{ width: 90 }} type="number" min={1} max={60} defaultValue={half} onBlur={(e) => { const n = Number(e.target.value); if (n >= 1 && n <= 60 && n !== s.half_minutes) onSave({ half_minutes: n }); }} /></div>
      <label className="check"><input type="checkbox" checked={!!s.clock_down} onChange={(e) => onSave({ clock_down: e.target.checked, half_minutes: half })} />Contar para trás</label><label className="check"><input type="checkbox" checked={!!s.show_fouls} onChange={(e) => onSave({ show_fouls: e.target.checked })} />Mostrar faltas dos times</label></div></>;
}

/* ============================= CONNECT ============================== */
function Connect({ row, slug, chat, onRun, tid }: { row: BroadcastRow; slug: string; chat: ChatState; tid: string; onRun: (fn: string, p: any, ok?: string) => Promise<any> }) {
  const toast = useToast();
  const [yt, setYt] = useState(row.youtube_video_id ? `https://youtu.be/${row.youtube_video_id}` : "");
  const [goal, setGoal] = useState(row.likes_goal ? String(row.likes_goal) : "");
  const [rot, setRot] = useState(false);
  const url = outputUrl(row.output_key);
  const copy = async (t: string) => { try { await navigator.clipboard.writeText(t); toast("Link copiado."); } catch { toast("Selecione o link e copie manualmente.", "error"); } };
  const save = (e: FormEvent) => { e.preventDefault(); const id = yt.trim() ? parseYouTubeId(yt) : null; if (yt.trim() && !id) return toast("Não reconheci este link do YouTube.", "error"); onRun("set_broadcast_youtube", { p_tournament_id: tid, p_video_id: id, p_likes_goal: Number(goal) || null }, "Live salva."); };
  return <><div className="card stack"><h3>1. Grafismo no OBS</h3><div className="row nowrap"><input className="input grow" readOnly aria-label="Link do grafismo" value={url} onFocus={(e) => e.target.select()} /><button className="btn" onClick={() => copy(url)}>Copiar</button></div>
    <ol className="muted" style={{ margin: 0, paddingLeft: 20 }}><li>No OBS, em Fontes, clique em + e escolha Navegador.</li><li>Cole o link. Largura 1920, altura 1080.</li><li>Deixe desmarcado "Desligar a fonte quando não estiver visível".</li><li>Arraste a fonte para cima da câmera na lista.</li></ol>
    <p className="hint">No vMix: Add Input, Web Browser, mesmo link e tamanho. Este link é como uma senha: quem tem ele vê o seu grafismo.</p><button className="btn ghost sm" onClick={() => setRot(true)}>Trocar o link</button></div>
    <form className="card stack" onSubmit={save}><h3>2. Live do YouTube</h3><div className="field"><label htmlFor="yl">Link da live</label><input id="yl" className="input" placeholder="https://youtube.com/live/…" value={yt} onChange={(e) => setYt(e.target.value)} /></div><div className="field"><label htmlFor="yg">Meta de likes (opcional)</label><input id="yg" className="input" type="number" min={1} value={goal} onChange={(e) => setGoal(e.target.value)} /></div><button className="btn">Salvar</button>
      <p className="hint">Com o link salvo, o vídeo aparece na <a href={liveUrl(slug)} target="_blank" rel="noopener noreferrer">página ao vivo</a> do site.</p></form>
    <div className="card stack"><h3>3. Chat do YouTube na tela</h3><p className="muted">Precisa de uma chave gratuita do Google (YouTube Data API v3), cadastrada uma vez no GitHub como <b>YOUTUBE_API_KEY</b>. O passo a passo está em docs/TRANSMISSAO.md. Sem ela, o resto funciona e o chat aparece aqui só para leitura.</p><ChatSwitch chat={chat} videoId={row.youtube_video_id} /></div>
    <div className="card stack"><h3>Atalhos do teclado</h3><p className="muted">Q e W: gol da casa e do visitante. Espaço: relógio. P: placar. I: intervalo comercial. Esc: tirar tudo do ar.</p></div>
    {rot && <ConfirmDialog title="Trocar o link" message="O link atual para de funcionar na hora. Você vai precisar colar o novo no OBS." destructive confirmLabel="Trocar" onClose={() => setRot(false)} onConfirm={async () => { await onRun("rotate_broadcast_key", { p_tournament_id: tid }, "Link novo criado."); setRot(false); }} />}</>;
}

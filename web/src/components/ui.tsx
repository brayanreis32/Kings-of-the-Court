import { createContext, ReactNode, useCallback, useContext, useState } from "react";
import { Link } from "react-router-dom";
import type { VMatch, VStanding } from "../lib/types";
import { fmtDateTime, STATUS_LABEL } from "../lib/format";

/* ---------- TeamLogo ---------- */
export function TeamLogo({ url, name, size = 28, ring = false }: { url?: string | null; name?: string | null; size?: number; ring?: boolean }) {
  const [failed, setFailed] = useState(false);
  const label = name ?? "?";
  const parts = label.trim().split(/\s+/).filter(Boolean);
  const initials = parts.length === 0 ? "?" : parts.length === 1 ? parts[0].slice(0, 2).toUpperCase() : (parts[0][0] + parts[1][0]).toUpperCase();
  return (
    <span className={`tl${ring ? " ring" : ""}`} style={{ width: size, height: size }} title={label}>
      {url && !failed
        ? <img src={url} alt={`Escudo ${label}`} onError={() => setFailed(true)} loading="lazy" />
        : <span style={{ fontSize: Math.max(8, size * 0.34) }} aria-label={`Escudo ${label}`}>{initials}</span>}
    </span>
  );
}

/* ---------- MatchStatusBadge ---------- */
export function StatusBadge({ status }: { status: string }) {
  const cls = status === "live" ? "live" : status === "paused" ? "paused" : status === "completed" ? "ok" : status === "cancelled" ? "bad" : "";
  return <span className={`badge ${cls}`}>{status === "live" ? "Ao vivo" : STATUS_LABEL[status] ?? status}</span>;
}

/* ---------- MatchCard ---------- */
export function MatchCard({ m, to }: { m: VMatch; to?: string }) {
  const done = m.status === "completed";
  const side = (id: string | null, name: string | null, logo: string | null, src: string | null, score: number | null, pens: number | null) => {
    const cls = done && m.winner_team_id ? (m.winner_team_id === id ? "w" : "l") : "";
    return (
      <div className={`mside ${cls}`}>
        <TeamLogo url={logo} name={name ?? src} size={26} ring={cls === "w"} />
        <span className={`nm ellipsis ${id ? "" : "tbd"}`}>{name ?? src ?? "A definir"}{pens != null && <span className="muted small"> ({pens} pên.)</span>}</span>
        <span className="sc num">{score ?? "–"}</span>
      </div>
    );
  };
  const body = (
    <>
      <div className="meta">
        <span className="ellipsis">{[m.round_name, m.group_name && `Grupo ${m.group_name}`, m.match_number && `Jogo ${m.match_number}`].filter(Boolean).join(" · ")}</span>
        <StatusBadge status={m.status} />
      </div>
      {side(m.home_team_id, m.home_team_name, m.home_team_logo, m.home_source, m.home_score, m.home_penalties)}
      {side(m.away_team_id, m.away_team_name, m.away_team_logo, m.away_source, m.away_score, m.away_penalties)}
      <div className="meta"><span>{fmtDateTime(m.scheduled_at)}</span><span>{m.venue ?? ""}</span></div>
    </>
  );
  const cls = `match${m.status === "live" ? " live" : ""}`;
  return to ? <Link className={cls} to={to}>{body}</Link> : <div className={cls}>{body}</div>;
}

/* ---------- StandingsTable ---------- */
export function StandingsTable({ rows, qualify = 0, compact = false, teamLink }: { rows: VStanding[]; qualify?: number; compact?: boolean; teamLink?: (id: string) => string }) {
  if (!rows.length) return <Empty title="Classificação vazia" message="A tabela aparece depois do sorteio." />;
  return (
    <div className="table-wrap">
      <table>
        <thead>
          <tr>
            <th className="c">#</th><th>Time</th><th className="c">J</th>
            {!compact && <><th className="c">V</th><th className="c">E</th><th className="c">D</th><th className="c">GP</th><th className="c">GC</th></>}
            <th className="c">SG</th><th className="c">Pts</th>
            {!compact && <th className="c">Últimos</th>}
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.id} className={`${r.position <= qualify ? "qualify" : ""} ${r.position === 1 ? "leader" : ""}`}>
              <td className="c">{r.position}</td>
              <td>
                <div className="row nowrap" style={{ gap: 8 }}>
                  <TeamLogo url={r.team_logo} name={r.team_name} size={24} />
                  {teamLink ? <Link className="ellipsis" to={teamLink(r.team_id)} style={{ color: "inherit" }}>{r.team_name}</Link> : <span className="ellipsis">{r.team_name}</span>}
                </div>
              </td>
              <td className="c">{r.played}</td>
              {!compact && <><td className="c">{r.wins}</td><td className="c">{r.draws}</td><td className="c">{r.losses}</td><td className="c">{r.goals_for}</td><td className="c">{r.goals_against}</td></>}
              <td className="c">{r.goal_difference > 0 ? `+${r.goal_difference}` : r.goal_difference}</td>
              <td className="c pts">{r.points}</td>
              {!compact && <td className="c"><FormDots form={r.form} /></td>}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
export function FormDots({ form }: { form: string[] }) {
  const map: Record<string, string> = { W: "V", D: "E", L: "D" };
  return <span className="form-dots">{[...form].reverse().map((f, i) => <i key={i} className={f}>{map[f]}</i>)}</span>;
}

/* ---------- Bracket ---------- */
export function Bracket({ matches, linkTo }: { matches: VMatch[]; linkTo: (id: string) => string }) {
  const third = matches.filter((m) => m.stage_type === "third_place");
  const main = matches.filter((m) => m.stage_type !== "third_place");
  if (!main.length) return <Empty title="Chaveamento ainda não gerado" message="Ele aparece aqui assim que o sorteio for confirmado." />;
  const orders = [...new Set(main.map((m) => m.round_order ?? 0))].sort((a, b) => a - b);
  const W = 210, H = 66, GAP = 52, UNIT = 86, HEAD = 30;
  const first = 2 ** (orders.length - 1);
  const height = HEAD + first * UNIT + (third.length ? H + 70 : 0);
  const width = orders.length * (W + GAP) - GAP;
  const pos = (r: number, slot: number) => ({ x: r * (W + GAP), y: HEAD + (slot - 0.5) * 2 ** r * UNIT - H / 2 });
  const paths: string[] = [];
  const nodes: JSX.Element[] = [];
  const heads: JSX.Element[] = [];
  orders.forEach((o, r) => {
    const list = main.filter((m) => (m.round_order ?? 0) === o);
    heads.push(<div key={`h${o}`} className="bhead" style={{ left: r * (W + GAP) }}>{list[0]?.round_name}</div>);
    list.forEach((m) => {
      const slot = m.bracket_position ?? 1;
      const p = pos(r, slot);
      nodes.push(<BNode key={m.id} m={m} x={p.x} y={p.y} to={linkTo(m.id)} />);
      if (r < orders.length - 1) {
        const n = pos(r + 1, Math.ceil(slot / 2));
        const x1 = p.x + W, y1 = p.y + H / 2, x2 = n.x, y2 = n.y + H / 2, mx = (x1 + x2) / 2;
        paths.push(`M${x1} ${y1} H${mx} V${y2} H${x2}`);
      }
    });
  });
  if (third.length) {
    const r = orders.length - 1, y = HEAD + first * UNIT + 50;
    heads.push(<div key="h3" className="bhead" style={{ left: r * (W + GAP), top: y - 24, color: "var(--silver)" }}>{third[0].round_name}</div>);
    nodes.push(<BNode key={third[0].id} m={third[0]} x={r * (W + GAP)} y={y} to={linkTo(third[0].id)} />);
  }
  return (
    <div className="bracket-wrap">
      <div className="bracket" style={{ width, height }}>
        <svg width={width} height={height} style={{ position: "absolute", inset: 0 }} aria-hidden="true">
          {paths.map((d, i) => <path key={i} d={d} />)}
        </svg>
        {heads}{nodes}
      </div>
    </div>
  );
}
function BNode({ m, x, y, to }: { m: VMatch; x: number; y: number; to: string }) {
  const row = (id: string | null, name: string | null, src: string | null, logo: string | null, s: number | null, p: number | null) => {
    const cls = m.winner_team_id ? (m.winner_team_id === id ? "w" : "l") : "";
    return (
      <div className={`r ${cls}`}>
        <TeamLogo url={logo} name={name ?? "?"} size={20} />
        <span className={`ellipsis ${id ? "" : "tbd"}`}>{name ?? src ?? "A definir"}</span>
        <span className="num">{p != null ? <span className="muted small">({p}) </span> : null}<b>{s ?? "–"}</b></span>
      </div>
    );
  };
  return (
    <Link to={to} className={`bnode${m.status === "live" ? " live" : ""}`} style={{ left: x, top: y }}>
      {row(m.home_team_id, m.home_team_name, m.home_source, m.home_team_logo, m.home_score, m.home_penalties)}
      {row(m.away_team_id, m.away_team_name, m.away_source, m.away_team_logo, m.away_score, m.away_penalties)}
    </Link>
  );
}

/* ---------- States ---------- */
export function Empty({ title, message, action }: { title: string; message?: string; action?: ReactNode }) {
  return <div className="state"><div className="ico">♛</div><h3>{title}</h3>{message && <p>{message}</p>}{action}</div>;
}
export function Loading({ lines = 3 }: { lines?: number }) {
  return <div className="stack" aria-busy="true" aria-label="Carregando">{Array.from({ length: lines }).map((_, i) => <div key={i} className="skeleton" style={{ height: 56, opacity: 1 - i * 0.2 }} />)}</div>;
}
export function ErrorState({ message, onRetry }: { message: string; onRetry?: () => void }) {
  return <div className="state"><div className="ico" style={{ color: "var(--bad)" }}>!</div><h3>Não foi possível carregar</h3><p>{message}</p>{onRetry && <button className="btn secondary" onClick={onRetry}>Tentar novamente</button>}</div>;
}
export function Async<T>({ state, children, empty }: { state: { data: T | null; loading: boolean; error: string | null; reload: () => void }; children: (d: T) => ReactNode; empty?: ReactNode }) {
  if (state.loading && state.data == null) return <Loading />;
  if (state.error) return <ErrorState message={state.error} onRetry={state.reload} />;
  if (state.data == null || (Array.isArray(state.data) && state.data.length === 0 && empty)) return <>{empty}</>;
  return <>{children(state.data)}</>;
}

export function StatCard({ label, value, hl }: { label: string; value: ReactNode; hl?: boolean }) {
  return <div className={`card stat${hl ? " hl" : ""}`}><span className="muted small">{label}</span><b className="num">{value}</b></div>;
}

/* ---------- Modal / Confirm ---------- */
export function Modal({ title, children, onClose, wide }: { title: string; children: ReactNode; onClose: () => void; wide?: boolean }) {
  return (
    <div className="modal-bg" onMouseDown={(e) => e.target === e.currentTarget && onClose()} role="dialog" aria-modal="true" aria-label={title}>
      <div className={`modal${wide ? " wide" : ""}`}>
        <div className="row between nowrap"><h2>{title}</h2><button className="btn ghost sm" onClick={onClose} aria-label="Fechar">✕</button></div>
        {children}
      </div>
    </div>
  );
}

export function ConfirmDialog({ title, message, confirmLabel = "Confirmar", destructive, requireReason, onConfirm, onClose }: {
  title: string; message: ReactNode; confirmLabel?: string; destructive?: boolean; requireReason?: boolean;
  onConfirm: (reason: string) => Promise<void> | void; onClose: () => void;
}) {
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const invalid = requireReason && reason.trim().length < 5;
  return (
    <Modal title={title} onClose={onClose}>
      <div className="muted">{message}</div>
      {requireReason && (
        <div className="field">
          <label htmlFor="confirm-reason">Motivo (obrigatório)</label>
          <textarea id="confirm-reason" className="input" style={{ minHeight: 80 }} value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Explique o motivo. Fica registrado na auditoria." />
        </div>
      )}
      <div className="row" style={{ justifyContent: "flex-end" }}>
        <button className="btn ghost" onClick={onClose}>Voltar</button>
        <button className={`btn${destructive ? " danger" : ""}`} disabled={invalid || busy}
          onClick={async () => { setBusy(true); try { await onConfirm(reason.trim()); } finally { setBusy(false); } }}>
          {busy ? "Aguarde…" : confirmLabel}
        </button>
      </div>
    </Modal>
  );
}

/* ---------- Toasts ---------- */
type Toast = { id: number; text: string; kind: "ok" | "error" };
const ToastCtx = createContext<(text: string, kind?: "ok" | "error") => void>(() => {});
export function ToastProvider({ children }: { children: ReactNode }) {
  const [items, setItems] = useState<Toast[]>([]);
  const push = useCallback((text: string, kind: "ok" | "error" = "ok") => {
    const id = Date.now() + Math.random();
    setItems((s) => [...s, { id, text, kind }]);
    setTimeout(() => setItems((s) => s.filter((t) => t.id !== id)), kind === "error" ? 6000 : 3500);
  }, []);
  return (
    <ToastCtx.Provider value={push}>
      {children}
      <div className="toasts" role="status" aria-live="polite">{items.map((t) => <div key={t.id} className={`toast ${t.kind === "error" ? "error" : ""}`}>{t.text}</div>)}</div>
    </ToastCtx.Provider>
  );
}
export const useToast = () => useContext(ToastCtx);

/* ---------- Markdown (small, safe subset: headings, lists, bold, paragraphs) ---------- */
export function Markdown({ text }: { text: string }) {
  const blocks: JSX.Element[] = [];
  let list: string[] = [];
  const inline = (s: string) => s.split(/(\*\*[^*]+\*\*)/g).map((p, i) => p.startsWith("**") ? <b key={i}>{p.slice(2, -2)}</b> : <span key={i}>{p}</span>);
  const flush = () => { if (list.length) { blocks.push(<ul key={blocks.length}>{list.map((l, i) => <li key={i}>{inline(l)}</li>)}</ul>); list = []; } };
  for (const raw of text.split("\n")) {
    const line = raw.trimEnd();
    if (/^[-*] /.test(line)) { list.push(line.slice(2)); continue; }
    flush();
    if (!line.trim()) continue;
    if (line.startsWith("### ")) blocks.push(<h3 key={blocks.length}>{line.slice(4)}</h3>);
    else if (line.startsWith("## ")) blocks.push(<h2 key={blocks.length}>{line.slice(3)}</h2>);
    else if (line.startsWith("# ")) blocks.push(<h2 key={blocks.length}>{line.slice(2)}</h2>);
    else blocks.push(<p key={blocks.length}>{inline(line)}</p>);
  }
  flush();
  return <div className="md">{blocks}</div>;
}

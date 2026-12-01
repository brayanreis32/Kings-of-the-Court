import { useEffect, useRef, useState } from "react";
import type { Team } from "../lib/types";
import { TeamLogo } from "./ui";

/**
 * Replays the draw exactly as recorded by the server (draw_data.sequence).
 * It never randomizes anything itself.
 */
export function DrawReveal({ drawData, teams, autoplay = true, stepMs = 1400 }: { drawData: any; teams: Team[]; autoplay?: boolean; stepMs?: number }) {
  const seq: any[] = drawData?.sequence ?? [];
  const [shown, setShown] = useState(autoplay ? 0 : seq.length);
  const timer = useRef<number>();
  const byId = new Map(teams.map((t) => [t.id, t]));

  const play = () => {
    window.clearInterval(timer.current);
    setShown(0);
    timer.current = window.setInterval(() => setShown((n) => { if (n >= seq.length) { window.clearInterval(timer.current); return n; } return n + 1; }), stepMs);
  };
  useEffect(() => { if (autoplay) play(); return () => window.clearInterval(timer.current); // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [drawData]);

  const chip = (id: string, hl = false, caption?: string) => {
    const t = byId.get(id);
    return <span className={`chip${hl ? " hl" : ""}`}><TeamLogo url={t?.logo_url} name={t?.name} size={26} /><span className="ellipsis">{t?.name ?? "—"}</span>{caption && <span className="muted small">{caption}</span>}</span>;
  };
  const step = shown > 0 ? seq[shown - 1] : null;
  const dest = (s: any) => s.group ? `Grupo ${s.group}` : s.seed ? `Posição ${s.seed}` : `Ordem ${s.position ?? s.step}`;
  const boards = new Map<string, any[]>();
  seq.slice(0, shown).forEach((s) => { const k = s.group ? `Grupo ${s.group}` : "Ordem do sorteio"; boards.set(k, [...(boards.get(k) ?? []), s]); });
  const done = shown >= seq.length && seq.length > 0;

  return (
    <div className="card stack lg">
      <div className="draw-stage" aria-live="polite">
        {step ? (
          <div key={shown} className="draw-pop stack" style={{ alignItems: "center", gap: 10 }}>
            <span className="over">Bolinha {step.step} de {seq.length}</span>
            {chip(step.team_id, true)}
            <b className="gold" style={{ fontFamily: "var(--display)", letterSpacing: ".1em", textTransform: "uppercase" }}>{dest(step)}</b>
          </div>
        ) : <span className="muted" style={{ letterSpacing: ".2em", textTransform: "uppercase" }}>O sorteio vai começar</span>}
      </div>
      <div className="row" style={{ justifyContent: "flex-end" }}>
        <button className="btn ghost sm" onClick={play}>Repetir animação</button>
        {!done && <button className="btn secondary sm" onClick={() => { window.clearInterval(timer.current); setShown(seq.length); }}>Revelar tudo</button>}
      </div>
      <div className="grid g3">
        {[...boards.entries()].map(([k, list]) => (
          <div key={k} className="stack" style={{ gap: 8 }}>
            <span className="over">{k}</span>
            {list.map((s) => <div key={s.step}>{chip(s.team_id, false, s.seed ? `#${s.seed}` : undefined)}</div>)}
          </div>
        ))}
      </div>
      {done && (drawData.first_round?.length > 0 || drawData.direct_entries?.length > 0) && (
        <div className="stack">
          <span className="over">Confrontos da primeira fase</span>
          {drawData.first_round.map((p: any) => <div key={p.slot} className="row">{chip(p.home_team_id)}<span className="muted">x</span>{chip(p.away_team_id)}</div>)}
          {drawData.direct_entries?.length > 0 && <>
            <span className="over" style={{ color: "var(--silver)", marginTop: 8 }}>Entrada direta na fase seguinte</span>
            <div className="row">{drawData.direct_entries.map((id: string) => <span key={id}>{chip(id)}</span>)}</div>
          </>}
        </div>
      )}
    </div>
  );
}

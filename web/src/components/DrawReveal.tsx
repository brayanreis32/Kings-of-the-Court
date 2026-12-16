import { useEffect, useMemo, useRef, useState } from "react";
import type { Team } from "../lib/types";
import { TeamLogo } from "./ui";

/**
 * Live draw show. It replays the draw exactly as recorded by the server
 * (draw_data.sequence) and never randomizes anything itself: the pot, the
 * balls and the suspense are only the presentation of a result that is
 * already stored.
 *
 * Each team goes through: shake the pot -> a ball rises -> it glows -> it
 * opens (crest, name, destination, confetti) -> it flies to its slot.
 */

type Phase = "idle" | "countdown" | "shake" | "rise" | "hold" | "open" | "place" | "done";

// Normal pace: about 10 s per team, so 12 teams take about 2 minutes.
const TIMING: Record<"shake" | "rise" | "hold" | "open" | "place", number> = {
  shake: 3000, rise: 1400, hold: 1600, open: 3200, place: 1100,
};
const FAST = 0.28;

/* ---------- Sound (WebAudio, no files) ---------- */
let audioCtx: AudioContext | null = null;
let noiseBuf: AudioBuffer | null = null;
function ctx() {
  if (!audioCtx) {
    const AC = window.AudioContext || (window as any).webkitAudioContext;
    audioCtx = new AC();
  }
  if (audioCtx.state === "suspended") audioCtx.resume();
  if (!noiseBuf) {
    noiseBuf = audioCtx.createBuffer(1, audioCtx.sampleRate * 0.25, audioCtx.sampleRate);
    const d = noiseBuf.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  }
  return audioCtx;
}
function noiseHit(c: AudioContext, out: AudioNode, t: number, vol: number, freq = 190, len = 0.09, type: BiquadFilterType = "bandpass") {
  const src = c.createBufferSource(); src.buffer = noiseBuf;
  const f = c.createBiquadFilter(); f.type = type; f.frequency.value = freq; f.Q.value = 0.9;
  const g = c.createGain();
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(vol, t + 0.005);
  g.gain.exponentialRampToValueAtTime(0.0001, t + len);
  src.connect(f).connect(g).connect(out);
  src.start(t); src.stop(t + len + 0.02);
}
/** Drumroll that speeds up and gets louder; returns a stop function. */
function drumroll(seconds: number) {
  const c = ctx();
  const master = c.createGain(); master.gain.value = 1; master.connect(c.destination);
  const start = c.currentTime + 0.02;
  let t = start;
  while (t < start + seconds) {
    const p = (t - start) / seconds;
    noiseHit(c, master, t, 0.12 + 0.35 * p, 170 + 60 * p);
    t += 0.11 - 0.07 * p;
  }
  return () => {
    try {
      master.gain.cancelScheduledValues(c.currentTime);
      master.gain.setValueAtTime(master.gain.value, c.currentTime);
      master.gain.linearRampToValueAtTime(0, c.currentTime + 0.05);
      window.setTimeout(() => master.disconnect(), 200);
    } catch { /* ignore */ }
  };
}
function chime() {
  const c = ctx();
  const now = c.currentTime;
  noiseHit(c, c.destination, now, 0.35, 6000, 1.1, "highpass"); // cymbal
  [523.25, 659.25, 783.99, 1046.5].forEach((f, i) => {
    const o = c.createOscillator(); o.type = "triangle"; o.frequency.value = f;
    const g = c.createGain(); const t = now + i * 0.09;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(0.18, t + 0.02);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.9);
    o.connect(g).connect(c.destination); o.start(t); o.stop(t + 1);
  });
}
function beep(freq: number, len = 0.18) {
  const c = ctx();
  const o = c.createOscillator(); o.type = "square"; o.frequency.value = freq;
  const g = c.createGain(); const t = c.currentTime;
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(0.08, t + 0.01);
  g.gain.exponentialRampToValueAtTime(0.0001, t + len);
  o.connect(g).connect(c.destination); o.start(t); o.stop(t + len + 0.02);
}
function tick() {
  try { beep(1400, 0.03); } catch { /* ignore */ }
}
function whoosh() {
  const c = ctx();
  noiseHit(c, c.destination, c.currentTime, 0.18, 900, 0.45, "lowpass");
}

/* ---------- Helpers ---------- */
function rand(seed: number) {
  // Small deterministic PRNG, used only for decoration (ball positions, confetti).
  let s = seed % 2147483647; if (s <= 0) s += 2147483646;
  return () => (s = (s * 16807) % 2147483647) / 2147483647;
}
const dest = (s: any) => s.group ? `Grupo ${s.group}` : s.seed ? `Posição ${s.seed}` : `Ordem ${s.position ?? s.step}`;
const prefersReducedMotion = () => typeof window !== "undefined" && !!window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

/** Spins through the possible destinations, then lands on the real one. */
function DestRoller({ final, options, delayMs, rollMs, onTick }: { final: string; options: string[]; delayMs: number; rollMs: number; onTick?: () => void }) {
  const [label, setLabel] = useState<string | null>(null);
  const [landed, setLanded] = useState(options.length <= 1);
  useEffect(() => {
    if (options.length <= 1) { setLabel(final); setLanded(true); return; }
    let i = Math.floor(Math.random() * options.length);
    let iv = 0;
    const t0 = window.setTimeout(() => {
      iv = window.setInterval(() => { i = (i + 1) % options.length; setLabel(options[i]); onTick?.(); }, 110);
    }, delayMs);
    const t1 = window.setTimeout(() => { window.clearInterval(iv); setLabel(final); setLanded(true); }, delayMs + rollMs);
    return () => { window.clearTimeout(t0); window.clearTimeout(t1); window.clearInterval(iv); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [final]);
  if (label === null) return <div className="draw-dest rolling" style={{ opacity: 0 }}>…</div>;
  return <div key={landed ? "l" : "r"} className={`draw-dest ${landed ? "landed" : "rolling"}`}>{label}</div>;
}

export function DrawReveal({ drawData, teams, autoplay = true }: { drawData: any; teams: Team[]; autoplay?: boolean; stepMs?: number }) {
  const seq: any[] = drawData?.sequence ?? [];
  const byId = useMemo(() => new Map(teams.map((t) => [t.id, t])), [teams]);

  const [phase, setPhase] = useState<Phase>(autoplay && seq.length ? "countdown" : seq.length ? "done" : "idle");
  const [count, setCount] = useState(3);
  const [idx, setIdx] = useState(0);              // team currently being drawn
  const [placed, setPlaced] = useState(autoplay ? 0 : seq.length); // teams already on the board
  const [fast, setFast] = useState(prefersReducedMotion());
  const [sound, setSound] = useState(false);
  const [announce, setAnnounce] = useState("");
  const showRef = useRef<HTMLDivElement>(null);
  const stopRoll = useRef<(() => void) | null>(null);

  const running = phase !== "idle" && phase !== "done";
  const k = fast ? FAST : 1;

  const start = () => {
    stopRoll.current?.(); stopRoll.current = null;
    setIdx(0); setPlaced(0); setCount(3); setAnnounce("");
    setPhase(seq.length ? "countdown" : "idle");
  };
  const revealAll = () => {
    stopRoll.current?.(); stopRoll.current = null;
    setPlaced(seq.length); setIdx(Math.max(0, seq.length - 1)); setPhase("done");
    setAnnounce("Sorteio completo.");
  };

  // Restart whenever a new draw arrives.
  useEffect(() => {
    if (autoplay && seq.length) start();
    else { setPlaced(seq.length); setPhase(seq.length ? "done" : "idle"); }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [drawData]);

  // Phase machine.
  useEffect(() => {
    if (!running) return;
    let ms = 0; let next: () => void;
    switch (phase) {
      case "countdown":
        ms = fast ? 500 : 1000;
        next = count > 1 ? () => setCount((n) => n - 1) : () => setPhase("shake");
        break;
      case "shake": ms = TIMING.shake * k; next = () => setPhase("rise"); break;
      case "rise": ms = TIMING.rise * k; next = () => setPhase("hold"); break;
      case "hold": ms = TIMING.hold * k; next = () => setPhase("open"); break;
      case "open": ms = TIMING.open * k; next = () => { setPlaced(idx + 1); setPhase("place"); }; break;
      case "place":
        ms = TIMING.place * k;
        next = () => {
          if (idx + 1 >= seq.length) { setPhase("done"); setAnnounce("Sorteio completo."); }
          else { setIdx(idx + 1); setPhase("shake"); }
        };
        break;
      default: return;
    }
    const t = window.setTimeout(next, ms);
    return () => window.clearTimeout(t);
  }, [phase, count, idx, fast, running, k, seq.length]);

  // Sound and announcements per phase.
  useEffect(() => {
    const s = seq[idx];
    if (phase === "open" && s) setAnnounce(`${byId.get(s.team_id)?.name ?? s.team_name ?? "Time"}: ${dest(s)}.`);
    if (!sound) return;
    try {
      if (phase === "countdown") beep(count === 1 ? 880 : 660);
      if (phase === "shake") { stopRoll.current?.(); stopRoll.current = drumroll(((TIMING.shake + TIMING.rise + TIMING.hold) * k) / 1000); }
      if (phase === "open") { stopRoll.current?.(); stopRoll.current = null; chime(); }
      if (phase === "place") whoosh();
      if (phase === "done") { stopRoll.current?.(); stopRoll.current = null; }
    } catch { /* audio not available */ }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [phase, count, idx]);

  useEffect(() => () => { stopRoll.current?.(); }, []);

  const toggleSound = () => {
    if (!sound) { try { ctx(); beep(990, 0.08); } catch { /* ignore */ } }
    else { stopRoll.current?.(); stopRoll.current = null; }
    setSound(!sound);
  };
  const toggleFullscreen = () => {
    const el = showRef.current; if (!el) return;
    if (document.fullscreenElement) document.exitFullscreen?.();
    else el.requestFullscreen?.().catch(() => { /* not allowed */ });
  };

  /* ----- derived view data ----- */
  const inFlight = phase === "rise" || phase === "hold" || phase === "open";
  const remaining = phase === "idle" || phase === "countdown" ? seq.length : Math.max(0, seq.length - idx - (inFlight || phase === "place" ? 1 : 0));
  const potBalls = useMemo(() => {
    const r = rand(seq.length * 97 + 13);
    return Array.from({ length: Math.min(seq.length, 16) }, (_, i) => ({
      left: 14 + r() * 62, bottom: 8 + (i % 4) * 12 + r() * 8, delay: r() * 0.4, gold: i % 3 !== 1,
    }));
  }, [seq.length]);
  const shownBalls = potBalls.slice(0, Math.min(potBalls.length, remaining));
  const confetti = useMemo(() => {
    const r = rand(idx * 31 + 7);
    return Array.from({ length: 34 }, () => ({
      x: r() * 100, d: r() * 0.6, rot: r() * 720 - 360, dur: 1.6 + r() * 1.2, w: 5 + r() * 6, c: r() > 0.3 ? "var(--gold2)" : r() > 0.5 ? "var(--gold)" : "#fff",
    }));
  }, [idx]);

  const cur = seq[idx];
  const curTeam = cur ? byId.get(cur.team_id) : undefined;
  const curName = curTeam?.name ?? cur?.team_name ?? "—";

  const groups = useMemo(() => {
    const m = new Map<string, number[]>(); // label -> indices into seq
    seq.forEach((s, i) => {
      const key = s.group ? `Grupo ${s.group}` : "Ordem do sorteio";
      m.set(key, [...(m.get(key) ?? []), i]);
    });
    return [...m.entries()].sort((a, b) => a[0].localeCompare(b[0]));
  }, [seq]);

  // Destinations that still had a free slot when this ball was drawn (for the roulette).
  const destOptions = useMemo(() => {
    if (!cur?.group) return [dest(cur ?? {})];
    const free = new Map<string, number>();
    seq.forEach((s, i) => { if (i >= idx && s.group) free.set(s.group, (free.get(s.group) ?? 0) + 1); });
    return [...free.keys()].sort().map((g) => `Grupo ${g}`);
  }, [seq, idx, cur]);

  const status =
    phase === "countdown" ? "O sorteio vai começar" :
    phase === "shake" ? "Agitando o pote" :
    phase === "rise" ? "Saiu uma bolinha" :
    phase === "hold" ? "Quem será?" :
    phase === "open" || phase === "place" ? "Sorteado" :
    phase === "done" ? "Sorteio completo" : "Pronto para começar";

  const done = phase === "done";

  return (
    <div ref={showRef} className="card stack lg draw-show">
      <div className="row" style={{ justifyContent: "space-between", alignItems: "center" }}>
        <span className="over">{running && phase !== "countdown" ? `Bolinha ${idx + 1} de ${seq.length}` : `${seq.length} times no pote`}</span>
        <div className="row" style={{ gap: 6 }}>
          <button className="btn ghost sm" onClick={toggleSound} aria-pressed={sound}>{sound ? "Som ligado" : "Ativar som"}</button>
          <button className="btn ghost sm" onClick={() => setFast(!fast)} aria-pressed={fast}>{fast ? "Velocidade normal" : "Rápido"}</button>
          <button className="btn ghost sm" onClick={toggleFullscreen}>Tela cheia</button>
        </div>
      </div>

      <div className={`draw-arena ph-${phase}`}>
        <div className="draw-spot">
          {phase === "countdown" && <div key={count} className="draw-count">{count}</div>}
          {(phase === "rise" || phase === "hold") && (
            <div className={`draw-ball ${phase}`} style={phase === "rise" ? { animationDuration: `${TIMING.rise * k}ms` } : undefined}><span>?</span></div>
          )}
          {(phase === "open" || phase === "place") && cur && (
            <div key={idx} className={`draw-reveal${phase === "place" ? " leaving" : ""}`} style={phase === "place" ? { animationDuration: `${TIMING.place * k}ms` } : undefined}>
              <div className="draw-halves"><i /><i /></div>
              <div className="draw-burst" />
              <div className="draw-crest"><TeamLogo url={curTeam?.logo_url} name={curName} size={120} ring /></div>
              <div className="draw-name">{curName}</div>
              {phase === "open"
                ? <DestRoller final={dest(cur)} options={destOptions} delayMs={1000 * k} rollMs={1400 * k} onTick={sound ? tick : undefined} />
                : <div className="draw-dest landed">{dest(cur)}</div>}
              {phase === "open" && (
                <div className="draw-confetti" aria-hidden="true">
                  {confetti.map((p, i) => (
                    <i key={i} style={{ left: `${p.x}%`, width: p.w, height: p.w * 1.6, background: p.c, animationDelay: `${0.45 + p.d}s`, animationDuration: `${p.dur}s`, ["--rot" as any]: `${p.rot}deg` }} />
                  ))}
                </div>
              )}
            </div>
          )}
          {(phase === "idle" || phase === "done" || phase === "shake") && (
            <div className="draw-status">{status}</div>
          )}
        </div>

        <div className={`draw-pot${phase === "shake" ? " shaking" : ""}`} aria-hidden="true">
          <div className="pot-glass">
            {shownBalls.map((b, i) => (
              <span key={i} className={`pball${b.gold ? " g" : ""}`} style={{ left: `${b.left}%`, bottom: `${b.bottom}%`, animationDelay: `${b.delay}s` }} />
            ))}
          </div>
          <div className="pot-base" />
          <div className="pot-label">{remaining} {remaining === 1 ? "bolinha" : "bolinhas"}</div>
        </div>
      </div>

      <div className="sr-only" aria-live="polite">{announce}</div>

      <div className="row" style={{ justifyContent: "center" }}>
        {phase === "idle" || done
          ? <button className="btn sm" onClick={start} disabled={!seq.length}>{done ? "Assistir de novo" : "Começar sorteio"}</button>
          : <button className="btn ghost sm" onClick={start}>Recomeçar</button>}
        {!done && seq.length > 0 && <button className="btn secondary sm" onClick={revealAll}>Revelar tudo</button>}
      </div>

      <div className="draw-board">
        {groups.map(([label, list]) => (
          <div key={label} className="draw-group">
            <span className="over">{label}</span>
            {list.map((i) => {
              const s = seq[i];
              const filled = i < placed;
              const fresh = filled && i === placed - 1 && phase === "place";
              const t = byId.get(s.team_id);
              return (
                <div key={i} className={`draw-slot${filled ? " on" : ""}${fresh ? " fresh" : ""}`}>
                  {filled
                    ? <><TeamLogo url={t?.logo_url} name={t?.name ?? s.team_name} size={26} /><span className="ellipsis">{t?.name ?? s.team_name ?? "—"}</span>{s.seed && !s.group ? <span className="muted small">#{s.seed}</span> : null}</>
                    : <span className="muted">?</span>}
                </div>
              );
            })}
          </div>
        ))}
      </div>

      {done && (drawData.first_round?.length > 0 || drawData.direct_entries?.length > 0) && (
        <div className="stack">
          <span className="over">Confrontos da primeira fase</span>
          {(drawData.first_round ?? []).map((p: any) => (
            <div key={p.slot} className="row">
              <span className="chip"><TeamLogo url={byId.get(p.home_team_id)?.logo_url} name={byId.get(p.home_team_id)?.name} size={26} /><span className="ellipsis">{byId.get(p.home_team_id)?.name ?? "—"}</span></span>
              <span className="muted">x</span>
              <span className="chip"><TeamLogo url={byId.get(p.away_team_id)?.logo_url} name={byId.get(p.away_team_id)?.name} size={26} /><span className="ellipsis">{byId.get(p.away_team_id)?.name ?? "—"}</span></span>
            </div>
          ))}
          {drawData.direct_entries?.length > 0 && <>
            <span className="over" style={{ color: "var(--silver)", marginTop: 8 }}>Entrada direta na fase seguinte</span>
            <div className="row">{drawData.direct_entries.map((id: string) => (
              <span key={id} className="chip"><TeamLogo url={byId.get(id)?.logo_url} name={byId.get(id)?.name} size={26} /><span className="ellipsis">{byId.get(id)?.name ?? "—"}</span></span>
            ))}</div>
          </>}
        </div>
      )}
    </div>
  );
}

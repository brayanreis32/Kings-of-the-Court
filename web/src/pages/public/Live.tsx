import { useEffect, useRef, useState } from "react";
import { useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { rpc } from "../../lib/rpc";
import { useTournament } from "../../lib/tournament";
import { Empty, Loading, StatusBadge, TeamLogo, useToast } from "../../components/ui";
import type { BMatch, BPoll } from "../../lib/broadcast";

interface LiveData { tournament: { name: string; edition: number; slug: string }; youtube_video_id: string | null; match: BMatch | null; poll: BPoll | null;
  sponsors: { id: string; name: string; link: string | null; logo: string | null; color: string }[] }

let memory: string | null = null;
function voterId(): string {
  try {
    let v = localStorage.getItem("kotc_voter");
    if (!v) { v = crypto.randomUUID(); localStorage.setItem("kotc_voter", v); }
    return v;
  } catch { return (memory ??= crypto.randomUUID()); }
}
const voted = (id: string): number | null => { try { const v = localStorage.getItem(`kotc_vote_${id}`); return v == null ? null : Number(v); } catch { return null; } };

/** Public page of the live: video, score, poll and YouTube chat. The QR code on screen opens it. */
export function LivePage() {
  const { slug: param } = useParams();
  const { current, loading } = useTournament();
  const slug = param ?? current?.slug;
  const [d, setD] = useState<LiveData | null>(null);
  const [ready, setReady] = useState(false);
  const seq = useRef(0);
  useEffect(() => {
    if (!slug) { if (!loading) setReady(true); return; }
    let dead = false, timer = 0;
    const run = async () => {
      const n = ++seq.current;
      const { data, error } = await supabase.rpc("get_live_page", { p_slug: slug });
      if (dead) return;
      if (!error && n === seq.current) setD(data as LiveData | null);
      setReady(true);
      timer = window.setTimeout(run, 8000 + Math.random() * 4000);     // spread, so a big audience does not hit all at once
    };
    run();
    return () => { dead = true; window.clearTimeout(timer); };
  }, [slug, loading]);

  if (!ready) return <Loading />;
  if (!d) return <Empty title="Transmissão não encontrada" />;
  const m = d.match, vid = d.youtube_video_id;
  return (
    <div className="stack lg">
      <div className="stack" style={{ gap: 6 }}><span className="over">{d.tournament.name}</span><h1>Ao vivo</h1></div>
      {d.poll?.status === "open" && <Vote key={d.poll.id} poll={d.poll} onPoll={(poll) => { seq.current++; setD({ ...d, poll }); }} />}
      <div className="live-grid">
        <div className="stack">
          {vid ? <div className="video"><iframe src={`https://www.youtube-nocookie.com/embed/${vid}?rel=0`} title="Transmissão ao vivo" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowFullScreen referrerPolicy="strict-origin-when-cross-origin" /></div>
            : <Empty title="A live ainda não começou" message="O vídeo aparece aqui assim que a transmissão entrar no ar." />}
          {m && <div className="scoreboard"><div className="row between" style={{ marginBottom: 10 }}><span className="over">{m.round ?? "Jogo"}</span><StatusBadge status={m.status} /></div>
            <div className="teams"><div className="tm"><TeamLogo url={m.home.logo} name={m.home.name} size={56} ring />{m.home.name}</div><div className="big num">{m.home.score}–{m.away.score}</div><div className="tm"><TeamLogo url={m.away.logo} name={m.away.name} size={56} ring />{m.away.name}</div></div></div>}
          {vid && <a className="btn block" href={`https://www.youtube.com/watch?v=${vid}`} target="_blank" rel="noopener noreferrer">Comentar no YouTube</a>}
        </div>
        {vid && <iframe className="chat" title="Chat ao vivo" src={`https://www.youtube.com/live_chat?v=${vid}&embed_domain=${window.location.hostname}&dark_theme=1`} />}
      </div>
      {d.poll?.status === "closed" && <Vote key={d.poll.id} poll={d.poll} onPoll={() => undefined} />}
      {d.sponsors.length > 0 && <section className="section"><h2>Patrocinadores</h2><div className="sponsor-row">{d.sponsors.map((s) => {
        const body = s.logo ? <img src={s.logo} alt={s.name} /> : <b>{s.name}</b>;
        return s.link ? <a key={s.id} href={s.link} target="_blank" rel="noopener noreferrer" style={{ background: s.color }}>{body}</a> : <span key={s.id} style={{ background: s.color }}>{body}</span>;
      })}</div></section>}
    </div>
  );
}

function Vote({ poll, onPoll }: { poll: BPoll; onPoll: (p: BPoll) => void }) {
  const toast = useToast();
  const [mine, setMine] = useState<number | null>(voted(poll.id));
  const [busy, setBusy] = useState(false);
  const open = poll.status === "open";
  const vote = async (i: number) => {
    setBusy(true);
    const r = await rpc<BPoll & { accepted: boolean }>("vote_poll", { p_poll_id: poll.id, p_option: i, p_voter: voterId() });
    setBusy(false);
    if (!r.ok) return toast(r.error, "error");
    toast(r.data.accepted ? "Voto registrado!" : "Você já votou nesta enquete.");
    setMine(i); try { localStorage.setItem(`kotc_vote_${poll.id}`, String(i)); } catch { /* the server also blocks a repeated vote */ }
    onPoll(r.data);
  };
  return (
    <section className="card hl stack"><div className="card-head" style={{ marginBottom: 0 }}><h2>{poll.question}</h2><span className="muted small">{poll.total} {poll.total === 1 ? "voto" : "votos"}</span></div>
      {open && mine == null
        ? <div className="grid g2">{poll.options.map((o, i) => <button key={i} className="btn secondary lg vote" disabled={busy} onClick={() => vote(i)}><b className="gold">{i + 1}</b><span className="ellipsis">{o.label}{o.sub && <small className="muted"> {o.sub}</small>}</span></button>)}</div>
        : <div className="stack">{poll.options.map((o, i) => { const pct = poll.total ? Math.round((o.votes * 100) / poll.total) : 0; return <div key={i} className="result"><div className="row between nowrap"><span className="ellipsis">{o.label}{mine === i && <span className="gold small"> · seu voto</span>}</span><b className="num">{pct}%</b></div><i><u style={{ width: `${pct}%` }} /></i></div>; })}
          {!open && <p className="muted small">Votação encerrada.</p>}</div>}
    </section>);
}

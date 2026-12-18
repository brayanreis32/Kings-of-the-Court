import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad } from "../../lib/hooks";
import { rpc, friendlyError } from "../../lib/rpc";
import { uploadFile } from "../../lib/upload";
import { useTournament } from "../../lib/tournament";
import type { Tournament, VPlayerStats } from "../../lib/types";
import { fmtDate, FORMAT_LABEL, slugify, TIMEZONES, TOURNAMENT_STATUS } from "../../lib/format";
import { Async, ConfirmDialog, Empty, TeamLogo, useToast } from "../../components/ui";
import { RULES_TEMPLATE } from "../../components/Terms";
import { PageHead } from "../../components/layouts";

export function TournamentsList() {
  const st = useLoad(() => q<Tournament[]>(supabase.from("tournaments").select("*").order("edition", { ascending: false })), []);
  return (
    <>
      <PageHead over="Edições" title="Campeonatos" actions={<Link className="btn" to="/admin/campeonato/novo">Nova edição</Link>} />
      <Async state={st} empty={<Empty title="Nenhum campeonato" message="Crie a primeira edição do Kings of the Court." action={<Link className="btn" to="/admin/campeonato/novo">Criar Edição 1</Link>} />}>
        {(rows) => (
          <div className="table-wrap"><table>
            <thead><tr><th>Edição</th><th>Nome</th><th>Formato</th><th>Datas</th><th>Status</th><th>Portal</th></tr></thead>
            <tbody>{rows.map((t) => (
              <tr key={t.id} className="click" onClick={() => (window.location.hash = `#/admin/campeonato/${t.id}`)}>
                <td className="gold" style={{ fontFamily: "var(--display)", fontSize: 18 }}>{t.edition}</td>
                <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={t.logo_url} name={t.name} size={26} />{t.name}</div></td>
                <td className="muted">{FORMAT_LABEL[t.format]}</td>
                <td className="muted">{t.start_date ? `${fmtDate(t.start_date)} – ${fmtDate(t.end_date)}` : "—"}</td>
                <td><span className="badge">{TOURNAMENT_STATUS[t.status]}</span></td>
                <td>{t.is_published ? <span className="badge ok">Publicado</span> : <span className="badge">Privado</span>}</td>
              </tr>))}</tbody>
          </table></div>
        )}
      </Async>
    </>
  );
}

const DEFAULT_SETTINGS = {
  match_duration_minutes: 20, halves: 2, half_time_minutes: 5, break_between_matches_minutes: 10, min_rest_minutes: 30,
  courts: 1, court_names: ["Quadra 1"], daily_start_time: "09:00", daily_end_time: "22:00", timezone: "America/New_York",
  points: { win: 3, draw: 1, loss: 0 },
  tiebreakers: ["points", "wins", "goal_difference", "goals_for", "head_to_head", "fair_play", "draw_lot"],
  fair_play: { yellow: 1, red: 3 }, cards: { yellow_suspension_threshold: 2, red_suspension_matches: 1 },
  walkover: { score_for: 3, score_against: 0, tolerance_minutes: 5 }, knockout: { draw_resolution: "penalties", third_place_match: false },
  groups: { count: 2, qualifiers_per_group: 2, double_round: false }, league: { double_round: false },
  min_players_per_team: 5, captains_can_add_players: true, captain_additions_require_approval: false,
  strict_goal_events: false, auto_score_from_events: true,
};
const STAGES: [string, string][] = [["group", "Fase de grupos"], ["league", "Pontos corridos"], ["preliminary", "Preliminar"], ["round_of_16", "Oitavas"],
  ["quarterfinal", "Quartas de final"], ["semifinal", "Semifinais"], ["third_place", "Disputa de 3º"], ["final", "Final"]];

/** Kings of the Court — Edition 1 (official schedule). */
const EDITION1: any = {
  name: "Kings of the Court — Edition 1", slug: "kotc-edition-1", edition: 1, format: "groups_knockout", max_teams: 12,
  venue: "10 Roxanna St, Framingham, MA 01702", start_date: "2026-12-20", end_date: "2026-12-20", registration_fee: 1000,
  rules: { content: RULES_TEMPLATE },
  settings: {
    timezone: "America/New_York", courts: 1, court_names: ["Quadra 1"], daily_start_time: "09:00", daily_end_time: "22:00",
    match_duration_minutes: 20, halves: 2, half_time_minutes: 3, break_between_matches_minutes: 7, min_rest_minutes: 10,
    tiebreakers: ["points", "wins", "goal_difference", "goals_for", "red_cards", "yellow_cards", "draw_lot"],
    prize_amount: 5000, min_players_per_team: 5,
    walkover: { score_for: 3, score_against: 0, tolerance_minutes: 5 },
    registration: { open: true, min_deposit_percent: 25,
      instructions: "Envie o comprovante de pagamento no ato da inscrição. É obrigatório pagar pelo menos 25% do valor da inscrição para garantir a vaga." },
    groups: { count: 4, qualifiers_per_group: 2, double_round: false },
    knockout: { draw_resolution: "penalties", third_place_match: false,
      pairings: [{ code: "QF1", home: "1A", away: "2B" }, { code: "QF2", home: "1B", away: "2A" }, { code: "QF3", home: "1C", away: "2D" }, { code: "QF4", home: "1D", away: "2C" }],
      next_round: [["QF1", "QF3"], ["QF2", "QF4"]] },
    stage_timing: {
      // official schedule: groups 2x10 + 3 (23 min) every 30 min from 9:10 AM;
      // knockout 2x15 + 3 (33 min) every 40 min: QF 3:30 PM, SF 6:20 PM, final 7:50 PM
      group: { slot_minutes: 23, gap_minutes: 7 },
      quarterfinal: { slot_minutes: 33, gap_minutes: 7, gap_before_minutes: 27 },
      semifinal: { slot_minutes: 33, gap_minutes: 7, gap_before_minutes: 17 },
      final: { slot_minutes: 33, gap_minutes: 7, gap_before_minutes: 17 },
    },
  },
};

function PairingsEditor({ S, setS }: { S: any; setS: (path: string, v: any) => void }) {
  const groups = Number(S.groups?.count ?? 2);
  const q = Number(S.groups?.qualifiers_per_group ?? 2);
  const positions: string[] = [];
  for (let p = 1; p <= q; p++) for (let g = 0; g < groups; g++) positions.push(`${p}${String.fromCharCode(65 + g)}`);
  const label = (c: string) => `${c[0]}º Grupo ${c.slice(1)}`;
  const pairs: { code: string; home: string; away: string }[] = S.knockout?.pairings ?? [];
  const next: string[][] = S.knockout?.next_round ?? [];
  const n = positions.length / 2;
  const valid = Number.isInteger(n) && n >= 1 && (n & (n - 1)) === 0;
  const setPairs = (p: typeof pairs) => setS("knockout.pairings", p);
  const used = pairs.flatMap((p) => [p.home, p.away]);
  const dup = used.filter((x, i) => x && used.indexOf(x) !== i);
  return (
    <div className="card stack lg">
      <p className="muted">Defina quem enfrenta quem na primeira fase do mata-mata depois dos grupos, na ordem em que os jogos acontecem, e quais vencedores se cruzam depois. Se ficar vazio, o sistema cruza automaticamente (1º de um grupo contra 2º de outro).</p>
      {!valid && <div className="notice bad">Com {groups} grupos e {q} classificados por grupo são {positions.length} times — o mata-mata precisa de 2, 4, 8 ou 16 times.</div>}
      <div className="row">
        <button className="btn secondary sm" disabled={!valid} onClick={() => {
          const p = Array.from({ length: n }, (_, i) => ({ code: n === 4 ? `QF${i + 1}` : n === 2 ? `SF${i + 1}` : `J${i + 1}`, home: "", away: "" }));
          setPairs(p); setS("knockout.next_round", n >= 2 ? Array.from({ length: n / 2 }, (_, i) => [p[2 * i].code, p[2 * i + 1].code]) : []);
        }}>Montar {n} confrontos</button>
        {pairs.length > 0 && <button className="btn ghost sm" onClick={() => { setS("knockout.pairings", []); setS("knockout.next_round", []); }}>Usar cruzamento automático</button>}
      </div>
      {pairs.length > 0 && <>
        <div className="table-wrap"><table>
          <thead><tr><th>Jogo</th><th>Mandante</th><th /><th>Visitante</th></tr></thead>
          <tbody>{pairs.map((p, i) => (
            <tr key={i}>
              <td><input className="input" style={{ height: 36, maxWidth: 90 }} aria-label="Código" value={p.code} onChange={(e) => setPairs(pairs.map((x, j) => j === i ? { ...x, code: e.target.value.toUpperCase() } : x))} /></td>
              {(["home", "away"] as const).map((side, si) => (
                <td key={side} colSpan={si === 0 ? 2 : 1}>
                  <select className="input" style={{ height: 36 }} aria-label={side} value={p[side]} onChange={(e) => setPairs(pairs.map((x, j) => j === i ? { ...x, [side]: e.target.value } : x))}>
                    <option value="">Selecione…</option>{positions.map((c) => <option key={c} value={c}>{label(c)}</option>)}
                  </select></td>))}
            </tr>))}</tbody>
        </table></div>
        {dup.length > 0 && <div className="notice bad">Posição repetida: {[...new Set(dup)].map(label).join(", ")}.</div>}
        {next.length > 0 && <div className="stack">
          <span className="label">Próxima fase (quem se cruza)</span>
          {next.map((pair, i) => (
            <div key={i} className="row">
              <b style={{ width: 60 }}>{pairs.length === 4 ? `SF${i + 1}` : `Jogo ${i + 1}`}</b>
              {[0, 1].map((k) => (
                <select key={k} className="input" style={{ height: 36, width: 140 }} aria-label={`Lado ${k + 1}`} value={pair[k] ?? ""}
                  onChange={(e) => setS("knockout.next_round", next.map((x, j) => j === i ? (k === 0 ? [e.target.value, x[1]] : [x[0], e.target.value]) : x))}>
                  {pairs.map((p) => <option key={p.code} value={p.code}>Vencedor {p.code}</option>)}
                </select>))}
            </div>))}
        </div>}
      </>}
    </div>
  );
}

const TB_ALL: [string, string][] = [["points", "Pontos"], ["wins", "Vitórias"], ["goal_difference", "Saldo de gols"], ["goals_for", "Gols marcados"],
  ["goals_against", "Menos gols sofridos"], ["head_to_head", "Confronto direto"], ["head_to_head_goal_difference", "Saldo no confronto direto"],
  ["fair_play", "Disciplina (cartões)"], ["red_cards", "Menos cartões vermelhos"], ["yellow_cards", "Menos cartões amarelos"], ["draw_lot", "Sorteio"]];

export function TournamentEditor() {
  const { id } = useParams();
  const isNew = id === "novo";
  const nav = useNavigate();
  const toast = useToast();
  const { reload: reloadList, setCurrentId } = useTournament();
  const [t, setT] = useState<any>(null);
  const [tab, setTab] = useState("geral");
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState<null | "delete" | "archive" | "reset">(null);

  useEffect(() => {
    if (isNew) {
      supabase.from("tournaments").select("edition").order("edition", { ascending: false }).limit(1).then(({ data }) => {
        const ed = (data?.[0]?.edition ?? 0) + 1;
        setT({ name: `Kings of the Court — Edition ${ed}`, slug: `kotc-edition-${ed}`, edition: ed, format: "knockout", status: "draft", max_teams: 10,
          is_published: false, venue: "", description: "", start_date: "", end_date: "", registration_fee: null, rules: { content: "" }, settings: DEFAULT_SETTINGS });
      });
    } else {
      supabase.from("tournaments").select("*").eq("id", id!).single().then(({ data }) => data && setT({ ...data, settings: { ...DEFAULT_SETTINGS, ...data.settings } }));
    }
  }, [id, isNew]);
  if (!t) return <p className="muted">Carregando…</p>;

  const set = (k: string, v: any) => setT((s: any) => ({ ...s, [k]: v }));
  const setS = (path: string, v: any) => setT((s: any) => {
    const settings = structuredClone(s.settings);
    const keys = path.split("."); let o = settings;
    keys.slice(0, -1).forEach((k) => { o[k] = o[k] ?? {}; o = o[k]; });
    o[keys[keys.length - 1]] = v;
    return { ...s, settings };
  });
  const S = t.settings;

  const save = async () => {
    setBusy(true);
    const row = { name: t.name, slug: t.slug, edition: Number(t.edition), description: t.description || null, venue: t.venue || null,
      start_date: t.start_date || null, end_date: t.end_date || null, registration_fee: t.registration_fee === "" || t.registration_fee == null ? null : Number(t.registration_fee),
      max_teams: Number(t.max_teams), format: t.format, status: t.status, is_published: t.is_published, rules: t.rules, settings: t.settings,
      logo_url: t.logo_url ?? null, banner_url: t.banner_url ?? null };
    const res = isNew ? await supabase.from("tournaments").insert(row).select().single() : await supabase.from("tournaments").update(row).eq("id", id!).select().single();
    setBusy(false);
    if (res.error) return toast(friendlyError(res.error.message, res.error.code), "error");
    toast("Campeonato salvo.");
    await reloadList();
    if (isNew) { setCurrentId(res.data.id); nav(`/admin/campeonato/${res.data.id}`, { replace: true }); }
  };

  const upload = async (bucket: string, kind: string, field: string, file?: File) => {
    if (!file || isNew) return;
    const r = await uploadFile(bucket, id!, kind, file);
    if (!r.ok) return toast(r.error, "error");
    if (field === "rules") { set("rules", { ...t.rules, document_path: r.path }); toast("PDF enviado. Salve para publicar."); }
    else { set(field, r.url); toast("Imagem enviada. Salve para aplicar."); }
  };

  const moveTb = (i: number, d: number) => { const a = [...S.tiebreakers]; const j = i + d; if (j < 0 || j >= a.length) return; [a[i], a[j]] = [a[j], a[i]]; setS("tiebreakers", a); };
  const num = (path: string, label: string, hint?: string) => {
    const val = path.split(".").reduce((o: any, k) => o?.[k], S);
    return <div className="field"><label htmlFor={path}>{label}</label><input id={path} className="input" type="number" min={0} value={val ?? ""} onChange={(e) => setS(path, e.target.value === "" ? null : Number(e.target.value))} />{hint && <span className="hint">{hint}</span>}</div>;
  };
  const bool = (path: string, label: string) => {
    const val = path.split(".").reduce((o: any, k) => o?.[k], S);
    return <label className="check"><input type="checkbox" checked={!!val} onChange={(e) => setS(path, e.target.checked)} />{label}</label>;
  };

  return (
    <>
      <PageHead over={isNew ? "Nova edição" : `Edição ${t.edition}`} title={t.name}
        actions={<>
          {!isNew && <Link className="btn secondary" to="/admin/times">Times</Link>}
          {!isNew && t.status === "completed" && <button className="btn ghost" onClick={() => setConfirm("archive")}>Arquivar</button>}
          {!isNew && <button className="btn ghost" onClick={() => setConfirm("reset")}>Zerar jogos e sorteio</button>}
          {!isNew && <button className="btn ghost" onClick={() => setConfirm("delete")}>Excluir campeonato</button>}
          <button className="btn secondary" onClick={() => { setT((s: any) => ({ ...s, ...EDITION1, settings: { ...s.settings, ...EDITION1.settings } })); toast("Formato da Edição 1 preenchido. Revise e clique em Salvar."); }}>Preencher com o formato da Edição 1</button>
          <button className="btn" onClick={save} disabled={busy}>{busy ? "Salvando…" : "Salvar"}</button>
        </>} />
      <div className="tabs">{[["geral", "Geral"], ["partidas", "Partidas e calendário"], ["pontuacao", "Pontuação e desempate"], ["matamata", "Mata-mata"], ["regras", "Cartões, W.O. e elenco"], ["regulamento", "Regulamento"], ...(isNew ? [] : [["premios", "Premiações"]])].map(([k, l]) =>
        <button key={k} className={tab === k ? "active" : ""} onClick={() => setTab(k)}>{l}</button>)}</div>

      {tab === "geral" && <div className="card stack lg">
        <div className="form-grid">
          <div className="field"><label htmlFor="name">Nome</label><input id="name" className="input" value={t.name} onChange={(e) => { set("name", e.target.value); if (isNew) set("slug", slugify(e.target.value)); }} /></div>
          <div className="field"><label htmlFor="ed">Número da edição</label><input id="ed" className="input" type="number" min={1} value={t.edition} onChange={(e) => set("edition", e.target.value)} /></div>
          <div className="field"><label htmlFor="slug">Identificador (URL)</label><input id="slug" className="input" value={t.slug} onChange={(e) => set("slug", slugify(e.target.value))} /></div>
          <div className="field"><label htmlFor="fmt">Formato</label><select id="fmt" className="input" value={t.format} onChange={(e) => set("format", e.target.value)}>{Object.entries(FORMAT_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
          <div className="field"><label htmlFor="max">Máximo de times</label><input id="max" className="input" type="number" min={2} max={256} value={t.max_teams} onChange={(e) => set("max_teams", e.target.value)} /></div>
          <div className="field"><label htmlFor="status">Status</label><select id="status" className="input" value={t.status} onChange={(e) => set("status", e.target.value)}>{Object.entries(TOURNAMENT_STATUS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
          <div className="field"><label htmlFor="venue">Local</label><input id="venue" className="input" value={t.venue ?? ""} onChange={(e) => set("venue", e.target.value)} /></div>
          <div className="field"><label htmlFor="sd">Data inicial</label><input id="sd" className="input" type="date" value={t.start_date ?? ""} onChange={(e) => set("start_date", e.target.value)} /></div>
          <div className="field"><label htmlFor="ed2">Data final</label><input id="ed2" className="input" type="date" value={t.end_date ?? ""} onChange={(e) => set("end_date", e.target.value)} /></div>
          <div className="field"><label htmlFor="fee">Inscrição por equipe (US$)</label><input id="fee" className="input" type="number" min={0} step="0.01" value={t.registration_fee ?? ""} onChange={(e) => set("registration_fee", e.target.value)} /></div>
          <div className="field"><label htmlFor="prize">Premiação (US$)</label><input id="prize" className="input" type="number" min={0} value={S.prize_amount ?? ""} onChange={(e) => setS("prize_amount", e.target.value === "" ? null : Number(e.target.value))} /></div>
          <div className="field"><label htmlFor="mod">Modalidade</label><input id="mod" className="input" placeholder="ex.: 7x7" value={S.modality ?? ""} onChange={(e) => setS("modality", e.target.value)} /></div>
        </div>
        <div className="field"><label htmlFor="desc">Descrição</label><textarea id="desc" className="input" value={t.description ?? ""} onChange={(e) => set("description", e.target.value)} /></div>
        <label className="check"><input type="checkbox" checked={t.is_published} onChange={(e) => set("is_published", e.target.checked)} />Publicado no portal (visível sem login)</label>
        <div className="stack">
          <span className="label">Inscrição online dos times</span>
          {bool("registration.open", "Inscrições abertas (o link de inscrição aceita novos times)")}
          <div className="form-grid">
            <div className="field"><label htmlFor="zl">Zelle (telefone ou e-mail)</label><input id="zl" className="input" value={S.registration?.zelle ?? ""} onChange={(e) => setS("registration.zelle", e.target.value)} /></div>
            <div className="field"><label htmlFor="zn">Nome no Zelle</label><input id="zn" className="input" value={S.registration?.zelle_name ?? ""} onChange={(e) => setS("registration.zelle_name", e.target.value)} /></div>
            {num("registration.min_deposit_percent", "Sinal mínimo (% da inscrição)")}
          </div>
          <div className="field"><label htmlFor="ri">Instruções de pagamento (opcional)</label><textarea id="ri" className="input" style={{ minHeight: 70 }} value={S.registration?.instructions ?? ""} onChange={(e) => setS("registration.instructions", e.target.value)} /></div>
          {!isNew && <span className="hint">Link para enviar aos times: {`${window.location.origin}${window.location.pathname}#/inscricao/${t.slug}`}</span>}
        </div>
        {!isNew ? <div className="form-grid">
          <div className="field"><span className="label">Logo da edição</span><div className="row"><TeamLogo url={t.logo_url} name={t.name} size={64} />
            <input type="file" accept="image/*" onChange={(e) => upload("tournament-logos", "logo", "logo_url", e.target.files?.[0])} />
            {t.logo_url && <button className="btn ghost sm" onClick={() => set("logo_url", null)}>Remover</button>}</div></div>
          <div className="field"><span className="label">Banner</span>{t.banner_url && <img src={t.banner_url} alt="Banner" style={{ borderRadius: 10, maxHeight: 120, objectFit: "cover" }} />}
            <input type="file" accept="image/*" onChange={(e) => upload("tournament-banners", "banner", "banner_url", e.target.files?.[0])} /></div>
        </div> : <p className="hint">Salve a edição para enviar logo, banner e regulamento em PDF.</p>}
      </div>}

      {tab === "partidas" && <div className="card stack lg">
        <div className="form-grid">
          {num("match_duration_minutes", "Tempo de jogo (min)", "Duração total de bola rolando")}
          {num("halves", "Número de tempos")}
          {num("half_time_minutes", "Intervalo (min)")}
          {num("break_between_matches_minutes", "Intervalo entre jogos (min)")}
          {num("min_rest_minutes", "Descanso mínimo do time (min)")}
          {num("courts", "Quantidade de quadras")}
          <div className="field"><label htmlFor="cn">Nomes das quadras</label><input id="cn" className="input" value={(S.court_names ?? []).join(", ")} onChange={(e) => setS("court_names", e.target.value.split(",").map((x: string) => x.trim()).filter(Boolean))} /><span className="hint">Separados por vírgula</span></div>
          <div className="field"><label htmlFor="ds">Início do dia</label><input id="ds" className="input" type="time" value={S.daily_start_time} onChange={(e) => setS("daily_start_time", e.target.value)} /></div>
          <div className="field"><label htmlFor="tz">Fuso horário da quadra</label><select id="tz" className="input" value={S.timezone} onChange={(e) => setS("timezone", e.target.value)}>
            {TIMEZONES.map(([k, l]) => <option key={k} value={k}>{l}</option>)}{!TIMEZONES.some(([k]) => k === S.timezone) && <option value={S.timezone}>{S.timezone}</option>}</select></div>
          <div className="field"><label htmlFor="de">Fim do dia</label><input id="de" className="input" type="time" value={S.daily_end_time} onChange={(e) => setS("daily_end_time", e.target.value)} /></div>
        </div>
        <div className="row">{bool("knockout.third_place_match", "Disputa de 3º lugar")}{bool("league.double_round", "Pontos corridos em turno e returno")}{bool("groups.double_round", "Grupos em turno e returno")}</div>
        <div className="form-grid">{num("groups.count", "Quantidade de grupos")}{num("groups.qualifiers_per_group", "Classificados por grupo")}</div>
        <div className="stack">
          <span className="label">Tempo por fase (usado no calendário automático)</span>
          <p className="hint">Tempo de tabela = duração reservada para o jogo. Intervalo = entre um jogo e o próximo da mesma fase. Antes da fase = espera quando a fase começa. Em branco usa os valores gerais acima.</p>
          <div className="table-wrap"><table>
            <thead><tr><th>Fase</th><th>Tempo de tabela (min)</th><th>Intervalo (min)</th><th>Antes da fase (min)</th></tr></thead>
            <tbody>{STAGES.map(([k, l]) => (
              <tr key={k}><td>{l}</td>
                {(["slot_minutes", "gap_minutes", "gap_before_minutes"] as const).map((f) => (
                  <td key={f}><input className="input" style={{ height: 36, maxWidth: 110 }} type="number" min={0} aria-label={`${l} ${f}`}
                    value={S.stage_timing?.[k]?.[f] ?? ""} onChange={(e) => setS(`stage_timing.${k}.${f}`, e.target.value === "" ? null : Number(e.target.value))} /></td>))}
              </tr>))}</tbody>
          </table></div>
        </div>
      </div>}

      {tab === "matamata" && <PairingsEditor S={S} setS={setS} />}

      {tab === "pontuacao" && <div className="card stack lg">
        <div className="form-grid">{num("points.win", "Pontos por vitória")}{num("points.draw", "Pontos por empate")}{num("points.loss", "Pontos por derrota")}</div>
        <div className="stack"><span className="label">Critérios de desempate (em ordem)</span>
          {S.tiebreakers.map((k: string, i: number) => (
            <div key={k} className="row nowrap card" style={{ padding: "8px 12px" }}>
              <b className="gold num" style={{ width: 24 }}>{i + 1}</b><span className="grow">{TB_ALL.find((x) => x[0] === k)?.[1] ?? k}</span>
              <button className="btn ghost sm" onClick={() => moveTb(i, -1)} aria-label="Subir">↑</button>
              <button className="btn ghost sm" onClick={() => moveTb(i, 1)} aria-label="Descer">↓</button>
              <button className="btn ghost sm" onClick={() => setS("tiebreakers", S.tiebreakers.filter((x: string) => x !== k))} aria-label="Remover">✕</button>
            </div>))}
          <div className="row">{TB_ALL.filter(([k]) => !S.tiebreakers.includes(k)).map(([k, l]) => <button key={k} className="btn secondary sm" onClick={() => setS("tiebreakers", [...S.tiebreakers, k])}>+ {l}</button>)}</div>
        </div>
        <div className="form-grid">{num("fair_play.yellow", "Peso do amarelo (disciplina)")}{num("fair_play.red", "Peso do vermelho (disciplina)")}</div>
      </div>}

      {tab === "regras" && <div className="card stack lg">
        <div className="form-grid">
          {num("cards.yellow_suspension_threshold", "Amarelos para suspensão")}{num("cards.red_suspension_matches", "Jogos de suspensão por vermelho")}
          {num("walkover.tolerance_minutes", "Tolerância para entrar em campo (min)", "Depois disso o time perde por W.O.")}
          {num("walkover.score_for", "Placar do W.O. (vencedor)")}{num("walkover.score_against", "Placar do W.O. (perdedor)")}
          {num("max_players_per_team", "Máximo de jogadores por time", "Em branco = sem limite")}{num("min_players_per_team", "Mínimo de jogadores por time")}
        </div>
        <div className="stack">
          {bool("captains_can_add_players", "Capitães podem adicionar jogadores")}
          {bool("captain_additions_require_approval", "Jogadores adicionados por capitães precisam de aprovação")}
          {bool("auto_score_from_events", "Placar atualiza automaticamente ao lançar gols")}
          {bool("strict_goal_events", "Exigir autor de todos os gols para finalizar")}
        </div>
      </div>}

      {tab === "regulamento" && <div className="card stack lg">
        <div className="notice">Os critérios de desempate, a regra de W.O. e o código de conduta (tolerância zero) entram automaticamente no regulamento e na ficha de inscrição, a partir das configurações. Aqui vai o restante do regulamento.</div>
        <div><button type="button" className="btn secondary sm" onClick={() => { set("rules", { ...t.rules, content: RULES_TEMPLATE }); toast("Modelo inserido. Revise e clique em Salvar."); }}>Usar o modelo de regulamento do Kings of the Court</button></div>
        <div className="field"><label htmlFor="rules">Regulamento (use # para títulos e - para listas)</label>
          <textarea id="rules" className="input" style={{ minHeight: 360, fontFamily: "ui-monospace, monospace", fontSize: 13 }} value={t.rules?.content ?? ""} onChange={(e) => set("rules", { ...t.rules, content: e.target.value })} /></div>
        {!isNew && <div className="field"><span className="label">PDF do regulamento (opcional)</span>
          {t.rules?.document_path && <span className="muted small">Atual: {t.rules.document_path}</span>}
          <input type="file" accept="application/pdf" onChange={(e) => upload("documents", "regulamento", "rules", e.target.files?.[0])} /></div>}
      </div>}

      {tab === "premios" && !isNew && <Awards tournamentId={id!} />}

      {confirm && <ConfirmDialog
        title={confirm === "delete" ? "Excluir campeonato" : confirm === "reset" ? "Zerar jogos e sorteio" : "Arquivar campeonato"}
        destructive={confirm !== "archive"} requireReason={confirm !== "archive"}
        message={confirm === "delete" ? `Apaga "${t.name}" por completo: times, elencos, jogos, sorteio, resultados e pagamentos. Não dá para desfazer. Fica registrado na auditoria.`
          : confirm === "reset" ? "Apaga sorteio, jogos, resultados, classificação e premiações desta edição. Os times, elencos e pagamentos continuam. Use para refazer os testes."
          : "A edição sai de destaque e fica no histórico."}
        confirmLabel={confirm === "delete" ? "Excluir tudo" : confirm === "reset" ? "Zerar" : "Arquivar"} onClose={() => setConfirm(null)}
        onConfirm={async (reason) => {
          const kind = confirm; setConfirm(null);
          if (kind === "archive") {
            const r = await supabase.from("tournaments").update({ status: "archived" }).eq("id", id!);
            if (r.error) return toast(friendlyError(r.error.message), "error");
            toast("Campeonato arquivado."); await reloadList(); return nav("/admin/campeonatos");
          }
          const r = await rpc(kind === "delete" ? "delete_tournament" : "reset_competition", { p_tournament_id: id, p_reason: reason });
          if (!r.ok) return toast(r.error, "error");
          toast(kind === "delete" ? "Campeonato excluído." : "Jogos e sorteio zerados. Os times continuam.");
          await reloadList();
          if (kind === "delete") nav("/admin/campeonatos");
        }} />}
    </>
  );
}

function Awards({ tournamentId }: { tournamentId: string }) {
  const toast = useToast();
  const st = useLoad(async () => {
    const [players, champ] = await Promise.all([
      q<VPlayerStats[]>(supabase.from("v_player_stats").select("*").eq("tournament_id", tournamentId).order("player_name")),
      q<any>(supabase.from("v_tournament_champions").select("*").eq("tournament_id", tournamentId).maybeSingle()),
    ]);
    return { players, champ };
  }, [tournamentId]);
  const [sel, setSel] = useState<Record<string, string>>({});
  const save = async (type: string) => {
    if (!sel[type]) return;
    const r = await rpc("set_award", { p_tournament_id: tournamentId, p_award_type: type, p_player_id: sel[type] });
    if (!r.ok) return toast(r.error, "error");
    toast("Premiação registrada."); st.reload(true);
  };
  return (
    <Async state={st}>{({ players, champ }) => (
      <div className="card stack lg">
        <p className="muted">Campeão, vice e artilheiro são definidos automaticamente quando a competição termina. Defina aqui os prêmios escolhidos pela organização.</p>
        <div className="form-grid">
          <div><span className="label">Campeão</span><p>{champ?.champion_name ?? "—"}</p></div>
          <div><span className="label">Vice</span><p>{champ?.runner_up_name ?? "—"}</p></div>
          <div><span className="label">Artilheiro</span><p>{champ?.top_scorer_name ? `${champ.top_scorer_name} (${champ.top_scorer_goals})` : "—"}</p></div>
        </div>
        {[["best_player", "Melhor jogador", champ?.best_player_name], ["best_goalkeeper", "Melhor goleiro", champ?.best_goalkeeper_name], ["top_assists", "Líder de assistências", ""]].map(([type, label, cur]) => (
          <div key={type} className="row" style={{ alignItems: "flex-end" }}>
            <div className="field grow"><label htmlFor={type}>{label}{cur ? ` (atual: ${cur})` : ""}</label>
              <select id={type} className="input" value={sel[type] ?? ""} onChange={(e) => setSel({ ...sel, [type]: e.target.value })}>
                <option value="">Selecione…</option>{players.map((p) => <option key={p.player_id} value={p.player_id}>{p.player_name} — {p.team_name}</option>)}
              </select></div>
            <button className="btn secondary" onClick={() => save(type)}>Salvar</button>
          </div>))}
      </div>
    )}</Async>
  );
}

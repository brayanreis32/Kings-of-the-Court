export const TZ = "America/Sao_Paulo";

export function fmtDateTime(iso?: string | null): string {
  if (!iso) return "A definir";
  const d = new Date(iso);
  return d.toLocaleString("pt-BR", { timeZone: TZ, weekday: "short", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" });
}
export function fmtDate(iso?: string | null): string {
  if (!iso) return "—";
  return new Date(iso.length === 10 ? iso + "T12:00:00" : iso).toLocaleDateString("pt-BR", { timeZone: TZ });
}
export function fmtTime(iso?: string | null): string {
  if (!iso) return "--:--";
  return new Date(iso).toLocaleTimeString("pt-BR", { timeZone: TZ, hour: "2-digit", minute: "2-digit" });
}
export function relative(iso?: string | null): string {
  if (!iso) return "";
  const diff = (Date.now() - new Date(iso).getTime()) / 1000;
  if (diff < 60) return "agora";
  if (diff < 3600) return `há ${Math.floor(diff / 60)} min`;
  if (diff < 86400) return `há ${Math.floor(diff / 3600)} h`;
  return fmtDate(iso);
}
/** datetime-local input value (in São Paulo time) <-> ISO */
export function toLocalInput(iso?: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  const p = new Intl.DateTimeFormat("sv-SE", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" }).format(d);
  return p.replace(" ", "T");
}
export function fromLocalInput(v: string): string {
  // São Paulo has no DST since 2019: fixed -03:00
  return new Date(`${v}:00-03:00`).toISOString();
}

export const STATUS_LABEL: Record<string, string> = {
  scheduled: "Agendado", live: "Ao vivo", paused: "Pausado", completed: "Encerrado", postponed: "Adiado", cancelled: "Cancelado",
};
export const TOURNAMENT_STATUS: Record<string, string> = {
  draft: "Rascunho", registration: "Inscrições", ready: "Pronto", live: "Em andamento", completed: "Encerrado", archived: "Arquivado",
};
export const FORMAT_LABEL: Record<string, string> = {
  knockout: "Mata-mata", league: "Pontos corridos", groups: "Fase de grupos", groups_knockout: "Grupos + mata-mata",
};
export const ROLE_LABEL: Record<string, string> = { admin: "Administrador", operator: "Operador", captain: "Capitão", player: "Jogador" };
export const POSITION_LABEL: Record<string, string> = { goalkeeper: "Goleiro", defender: "Defensor", midfielder: "Meio-campo", forward: "Atacante" };
export const EVENT_LABEL: Record<string, string> = {
  goal: "Gol", penalty_goal: "Gol de pênalti", own_goal: "Gol contra", yellow_card: "Cartão amarelo",
  red_card: "Cartão vermelho", penalty_miss: "Pênalti perdido", other: "Outro",
};
export const CATEGORY_LABEL: Record<string, string> = {
  general: "Aviso geral", team: "Aviso do time", schedule_change: "Alteração de horário", match: "Aviso de jogo", rules: "Regulamento", final: "Final",
};
export const AUDIENCE_LABEL: Record<string, string> = {
  public: "Público", participants: "Participantes", captains: "Capitães", team: "Um time", staff: "Organização",
};
export function slugify(s: string): string {
  return s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/(^-|-$)/g, "");
}

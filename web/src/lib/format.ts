/** Time zone used to display and enter times: the current tournament's settings.timezone. */
let TZ = "America/New_York";
export function setTimeZone(tz?: string | null) { if (tz) TZ = tz; }
export function getTimeZone() { return TZ; }
export const TIMEZONES: [string, string][] = [
  ["America/New_York", "Leste dos EUA (Nova York, Miami, Boston)"],
  ["America/Chicago", "Centro dos EUA (Chicago, Dallas, Houston)"],
  ["America/Denver", "Montanhas dos EUA (Denver, Salt Lake City)"],
  ["America/Phoenix", "Arizona (Phoenix)"],
  ["America/Los_Angeles", "Pacífico dos EUA (Los Angeles, San Francisco, Seattle)"],
  ["America/Anchorage", "Alasca"],
  ["Pacific/Honolulu", "Havaí"],
  ["America/Toronto", "Canadá — Leste (Toronto)"],
  ["America/Sao_Paulo", "Brasil — Brasília"],
];

export function fmtDateTime(iso?: string | null): string {
  if (!iso) return "A definir";
  const d = new Date(iso);
  return d.toLocaleString("pt-BR", { timeZone: TZ, weekday: "short", day: "2-digit", month: "2-digit", hour: "numeric", minute: "2-digit", hour12: true });
}
export function fmtDate(iso?: string | null): string {
  if (!iso) return "—";
  return new Date(iso.length === 10 ? iso + "T12:00:00" : iso).toLocaleDateString("pt-BR", { timeZone: TZ });
}
export function fmtTime(iso?: string | null): string {
  if (!iso) return "--:--";
  return new Date(iso).toLocaleTimeString("pt-BR", { timeZone: TZ, hour: "numeric", minute: "2-digit", hour12: true });
}
export function relative(iso?: string | null): string {
  if (!iso) return "";
  const diff = (Date.now() - new Date(iso).getTime()) / 1000;
  if (diff < 60) return "agora";
  if (diff < 3600) return `há ${Math.floor(diff / 60)} min`;
  if (diff < 86400) return `há ${Math.floor(diff / 3600)} h`;
  return fmtDate(iso);
}
/** Offset (ms) of the time zone at a given instant: local wall time − UTC. */
function tzOffset(utcMs: number, tz: string): number {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: tz, hourCycle: "h23", year: "numeric", month: "2-digit",
    day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" }).formatToParts(new Date(utcMs)).map((x) => [x.type, x.value]));
  return Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second) - utcMs;
}
/** datetime-local input value (wall time in the tournament time zone) <-> ISO. DST-aware. */
export function toLocalInput(iso?: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  const p = new Intl.DateTimeFormat("sv-SE", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" }).format(d);
  return p.replace(" ", "T");
}
export function fromLocalInput(v: string): string {
  const [date, time] = v.split("T");
  const [y, mo, d] = date.split("-").map(Number);
  const [h, mi] = time.split(":").map(Number);
  const wall = Date.UTC(y, mo - 1, d, h, mi);
  let utc = wall - tzOffset(wall, TZ);
  utc = wall - tzOffset(utc, TZ);          // second pass handles DST boundaries
  return new Date(utc).toISOString();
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

export function usd(v?: number | string | null): string {
  if (v == null || v === "") return "";
  return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0 }).format(Number(v));
}

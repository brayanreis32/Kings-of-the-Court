import { supabase } from "./supabase";

export type RpcResult<T> = { ok: true; data: T } | { ok: false; error: string };

const TRANSLATIONS: [string, string][] = [
  ["Knockout match tied", "Empate no mata-mata: registre a disputa de pênaltis para definir o vencedor."],
  ["is finalized", "Jogo finalizado. Para alterar, um administrador deve reabri-lo informando o motivo."],
  ["A reason", "Informe o motivo (mínimo de 5 caracteres)."],
  ["A cancellation reason", "Informe o motivo do cancelamento (mínimo de 5 caracteres)."],
  ["already an active", "Já existe um sorteio ativo. Cancele-o com justificativa antes de sortear novamente."],
  ["can no longer be cancelled", "O sorteio já tem jogos iniciados e não pode mais ser cancelado."],
  ["Both teams must be defined", "Os dois times precisam estar definidos."],
  ["lower than", "O placar não pode ser menor que os gols registrados. Remova os eventos antes."],
  ["Roster limit reached", "Limite de jogadores do elenco atingido."],
  ["not in the roster", "O jogador não pertence ao elenco deste time."],
  ["reopen it first", "Este jogo já foi encerrado. Reabra-o primeiro."],
  ["already started", "O jogo seguinte do chaveamento já começou. Reabra-o primeiro."],
  ["live or paused", "Só é possível registrar eventos com o jogo em andamento ou pausado."],
  ["Invalid status change", "Mudança de status não permitida."],
  ["Draws are only allowed before", "O sorteio só pode ser feito antes do início do campeonato."],
  ["Matches already exist", "Já existem jogos para esta fase. Remova-os antes de sortear."],
  ["At least 2 teams", "São necessários pelo menos 2 times."],
  ["Too many teams", "Mais times do que o limite do campeonato."],
  ["All group matches must be completed", "Todos os jogos da fase de grupos precisam estar encerrados."],
  ["already has an account", "Este jogador já tem conta."],
  ["has no e-mail", "O jogador não tem e-mail cadastrado."],
  ["cannot remove your own administrator", "Você não pode remover seu próprio acesso de administrador."],
  ["Only administrators", "Somente administradores podem executar esta ação."],
  ["Poll is closed", "Esta votação não está aberta."],
  ["Too many votes", "Muitos votos vindos desta mesma rede. Tente pela internet do celular."],
  ["Invalid vote", "Voto inválido."],
  ["run the broadcast", "Você não tem permissão para operar a transmissão."],
  ["Final score is required", "Informe o placar final."],
  ["Walkover requires", "Selecione o time vencedor do W.O."],
];

export function friendlyError(message: string, code?: string): string {
  const m = message.toLowerCase();
  if (code === "23505") {
    if (m.includes("jersey")) return "Este número de camisa já está em uso no time.";
    if (m.includes("player_per_tournament")) return "Este jogador já está inscrito em outro time nesta edição.";
    if (m.includes("slug")) return "Já existe um campeonato com este identificador.";
    if (m.includes("short_name")) return "Já existe um time com esta abreviação.";
    if (m.includes("name")) return "Já existe um registro com este nome.";
    return "Registro duplicado.";
  }
  for (const [k, v] of TRANSLATIONS) if (message.includes(k)) return v;
  if (code === "42501" || m.includes("permission denied") || m.includes("not allowed")) {
    return "Você não tem permissão para esta ação.";
  }
  if (m.includes("failed to fetch")) return "Falha de conexão. Verifique a internet e tente novamente.";
  return message;
}

export async function rpc<T = unknown>(fn: string, params: Record<string, unknown> = {}): Promise<RpcResult<T>> {
  const { data, error } = await supabase.rpc(fn, params);
  if (error) return { ok: false, error: friendlyError(error.message, error.code) };
  return { ok: true, data: data as T };
}

export async function sendInvitation(invitationId: string): Promise<RpcResult<{ mode: string }>> {
  const redirect = appBaseUrl();
  const { data, error } = await supabase.functions.invoke("send-invitation", {
    body: { invitation_id: invitationId, redirect_to: redirect },
  });
  if (error) {
    let msg = error.message;
    try {
      const ctx = (error as { context?: Response }).context;
      if (ctx) msg = (await ctx.json()).error ?? msg;
    } catch { /* keep generic message */ }
    return { ok: false, error: friendlyError(msg) };
  }
  return { ok: true, data };
}

/** Base URL of the app (no hash). Auth e-mails redirect here; main.tsx detects the token. */
export function appBaseUrl(): string {
  return `${window.location.origin}${window.location.pathname}`;
}

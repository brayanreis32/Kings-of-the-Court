// Pure helpers of the youtube-live function (no network), tested in
// supabase/tests/youtube.test.ts with plain Node.

export interface ChatMessage { id: string; channel: string; author: string; photo: string | null; text: string; at: string }

/** "2", "#2", "voto 2", "opção 2!" → option index 1. Anything else is just a comment. */
export function parseVote(text: string, options: number): number | null {
  const m = /^\s*(?:(?:voto|vote|opção|opcao|número|numero)\s*)?#?\s*([1-8])\s*[!.]*\s*$/i.exec(text ?? "");
  if (!m) return null;
  const i = Number(m[1]) - 1;
  return i < options ? i : null;
}

// deno-lint-ignore no-explicit-any
export function toMessages(items: any[]): ChatMessage[] {
  return (items ?? [])
    .filter((x) => x?.snippet?.hasDisplayContent !== false && x?.snippet?.displayMessage && x?.authorDetails?.channelId)
    .map((x) => ({
      id: x.id, channel: x.authorDetails.channelId, author: x.authorDetails.displayName ?? "",
      photo: x.authorDetails.profileImageUrl ?? null, text: String(x.snippet.displayMessage).slice(0, 300), at: x.snippet.publishedAt,
    }));
}

/** First valid vote of each channel sent after the poll was opened. */
export function collectVotes(messages: ChatMessage[], options: number, openedAt: string): { channel: string; option: number }[] {
  const seen = new Set<string>();
  const out: { channel: string; option: number }[] = [];
  for (const m of messages) {
    if (seen.has(m.channel) || new Date(m.at).getTime() < new Date(openedAt).getTime()) continue;
    const option = parseVote(m.text, options);
    if (option == null) continue;
    seen.add(m.channel);
    out.push({ channel: m.channel, option });
  }
  return out;
}

/** Google error → message for the operator. */
export function explainGoogleError(reason: string | undefined): string {
  switch (reason) {
    case "quotaExceeded": case "dailyLimitExceeded": return "A cota diária gratuita do YouTube acabou. Ela volta à meia-noite (horário da Califórnia).";
    case "rateLimitExceeded": return "O YouTube pediu para ir mais devagar. Tentando de novo.";
    case "liveChatEnded": return "O chat desta live já foi encerrado.";
    case "liveChatDisabled": return "O chat está desativado nesta live.";
    case "liveChatNotFound": return "O chat desta live não foi encontrado.";
    case "keyInvalid": case "API_KEY_INVALID": case "accessNotConfigured": case "forbidden": case "badRequest":
      return "A chave do YouTube não foi aceita. Confira se a YouTube Data API v3 está ativada.";
    default: return "O YouTube não respondeu como esperado. Tentando de novo.";
  }
}

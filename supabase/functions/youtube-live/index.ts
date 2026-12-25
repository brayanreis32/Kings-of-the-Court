// =====================================================================
// youtube-live (broadcast crew only)
// Reads the live chat and the numbers of the YouTube live, counts chat
// votes for the open poll and stores the numbers for the graphics.
// The API key stays here (secret YOUTUBE_API_KEY), never in the browser.
// POST { tournament_id, page_token? }
// =====================================================================
import { corsHeaders, json } from "../_shared/cors.ts";
import { adminClient, callerClient } from "../_shared/clients.ts";
import { collectVotes, explainGoogleError, toMessages } from "../_shared/youtube.ts";

const API = "https://www.googleapis.com/youtube/v3";
const STATS_EVERY_MS = 60_000;

async function google(path: string, params: Record<string, string>, key: string) {
  const res = await fetch(`${API}/${path}?${new URLSearchParams({ ...params, key })}`, { signal: AbortSignal.timeout(10_000) });
  const body = await res.json().catch(() => ({}));
  return { ok: res.ok, body, reason: body?.error?.errors?.[0]?.reason as string | undefined };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  try {
    const { tournament_id, page_token } = await req.json().catch(() => ({}));
    // Runs as the caller: the database refuses anyone who is not crew.
    const { data: b, error } = await callerClient(req).rpc("ensure_broadcast", { p_tournament_id: tournament_id });
    if (error || !b) return json({ error: "Você não tem permissão para esta ação." }, 403);

    const key = Deno.env.get("YOUTUBE_API_KEY");
    if (!key) return json({ error: "Falta a chave do YouTube.", code: "no_key" });
    if (!b.youtube_video_id) return json({ error: "Informe o link da live do YouTube.", code: "no_video" });

    const admin = adminClient();
    let stats = b.youtube_stats ?? {};
    let chatId: string | null = b.youtube_chat_id;
    if (!chatId || !stats.at || Date.now() - new Date(stats.at).getTime() > STATS_EVERY_MS) {
      const v = await google("videos", { part: "liveStreamingDetails,statistics", id: b.youtube_video_id }, key);
      if (!v.ok) return json({ error: explainGoogleError(v.reason), code: v.reason ?? "youtube" });
      const item = v.body.items?.[0];
      if (!item) return json({ error: "Live não encontrada. Confira o link.", code: "not_found" });
      chatId = item.liveStreamingDetails?.activeLiveChatId ?? null;
      const n = (x: unknown) => (x == null ? null : Number(x));
      stats = { ...stats, at: new Date().toISOString(), likes: n(item.statistics?.likeCount), viewers: n(item.liveStreamingDetails?.concurrentViewers) };
    }
    if (!chatId) {
      await admin.from("broadcasts").update({ youtube_stats: stats, youtube_chat_id: null }).eq("id", b.id);
      return json({ error: "A live ainda não começou ou o chat está desativado.", code: "no_chat", stats });
    }

    const params: Record<string, string> = { part: "snippet,authorDetails", liveChatId: chatId, maxResults: "200" };
    if (page_token) params.pageToken = String(page_token);
    const c = await google("liveChat/messages", params, key);
    if (!c.ok) {
      // Forget the chat id so the next call looks it up again.
      await admin.from("broadcasts").update({ youtube_stats: stats, youtube_chat_id: null }).eq("id", b.id);
      return json({ error: explainGoogleError(c.reason), code: c.reason ?? "youtube", stats });
    }
    stats = { ...stats, chat_at: new Date().toISOString() };
    await admin.from("broadcasts").update({ youtube_stats: stats, youtube_chat_id: chatId }).eq("id", b.id);

    const messages = toMessages(c.body.items);
    let votes = 0;
    const { data: poll } = await admin.from("polls").select("id, options, opened_at, chat_votes")
      .eq("tournament_id", tournament_id).eq("status", "open").maybeSingle();
    if (poll?.chat_votes) {
      const list = collectVotes(messages, poll.options.length, poll.opened_at);
      if (list.length) votes = (await admin.rpc("record_chat_votes", { p_poll_id: poll.id, p_votes: list })).data ?? 0;
    }
    return json({ messages, votes, stats, next_page_token: c.body.nextPageToken ?? null, interval_ms: c.body.pollingIntervalMillis ?? 5000 });
  } catch (e) {
    console.error("youtube-live", e instanceof Error ? e.message : e);
    return json({ error: "Falha ao falar com o YouTube. Tentando de novo.", code: "network" }, 502);
  }
});

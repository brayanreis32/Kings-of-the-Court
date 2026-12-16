import { supabase } from "./supabase";

const LIMITS: Record<string, number> = {
  "tournament-logos": 2, "tournament-banners": 5, "team-logos": 2, "player-photos": 3, documents: 10, "payment-receipts": 10,
};
const TYPES: Record<string, string[]> = {
  "tournament-logos": ["image/png", "image/jpeg", "image/webp", "image/svg+xml"],
  "tournament-banners": ["image/png", "image/jpeg", "image/webp"],
  "team-logos": ["image/png", "image/jpeg", "image/webp", "image/svg+xml"],
  "player-photos": ["image/png", "image/jpeg", "image/webp"],
  documents: ["application/pdf"],
  "payment-receipts": ["image/png", "image/jpeg", "image/webp", "image/heic", "image/heif", "application/pdf"],
};

/** Uploads to `{bucket}/{entityId}/{kind}-{ts}.{ext}` (path rule enforced by Storage RLS). */
export async function uploadFile(bucket: string, entityId: string, kind: string, file: File): Promise<{ ok: true; url: string; path: string } | { ok: false; error: string }> {
  const type = file.type || (/\.(heic|heif)$/i.test(file.name) ? "image/heic" : "");
  if (!TYPES[bucket]?.includes(type)) return { ok: false, error: "Formato não suportado." };
  if (file.size > LIMITS[bucket] * 1024 * 1024) return { ok: false, error: `Arquivo muito grande (máx. ${LIMITS[bucket]} MB).` };
  const ext = file.name.split(".").pop()?.toLowerCase() ?? "png";
  const path = `${entityId}/${kind}-${Date.now()}.${ext}`;
  const { error } = await supabase.storage.from(bucket).upload(path, file, { contentType: type, upsert: bucket !== "payment-receipts", cacheControl: "3600" });
  if (error) return { ok: false, error: error.message.includes("row-level security") ? "Você não tem permissão para enviar este arquivo." : error.message };
  const url = bucket === "documents" || bucket === "payment-receipts" ? "" : supabase.storage.from(bucket).getPublicUrl(path).data.publicUrl;
  return { ok: true, url, path };
}

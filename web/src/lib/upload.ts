import { supabase } from "./supabase";

const LIMITS: Record<string, number> = {
  "tournament-logos": 2, "tournament-banners": 5, "team-logos": 2, "player-photos": 3, documents: 10, "payment-receipts": 10, "broadcast-media": 5,
};
const TYPES: Record<string, string[]> = {
  "tournament-logos": ["image/png", "image/jpeg", "image/webp", "image/svg+xml"],
  "tournament-banners": ["image/png", "image/jpeg", "image/webp"],
  "team-logos": ["image/png", "image/jpeg", "image/webp", "image/svg+xml"],
  "player-photos": ["image/png", "image/jpeg", "image/webp"],
  documents: ["application/pdf"],
  "broadcast-media": ["image/png", "image/jpeg", "image/webp"],
  "payment-receipts": ["image/png", "image/jpeg", "image/webp", "image/heic", "image/heif", "application/pdf"],
};

/**
 * Images are shrunk in the browser before upload, so any phone photo works
 * (large PNG/JPG, iPhone HEIC where the browser can read it) and the stored
 * file stays light. Crests keep transparency (PNG); photos become JPEG.
 */
const RESIZE: Record<string, { max: number; type: "image/png" | "image/jpeg" | "image/webp"; always: boolean }> = {
  "team-logos": { max: 512, type: "image/png", always: true },
  "tournament-logos": { max: 512, type: "image/png", always: true },
  "player-photos": { max: 640, type: "image/jpeg", always: true },
  "tournament-banners": { max: 1920, type: "image/jpeg", always: true },
  "broadcast-media": { max: 1920, type: "image/webp", always: true },    // WebP keeps transparency and stays light
  "payment-receipts": { max: 2000, type: "image/jpeg", always: false },   // only when too big or not a web format
};

function decode(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => { URL.revokeObjectURL(url); resolve(img); };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error("decode")); };
    img.src = url;
  });
}

async function shrink(file: File, max: number, type: "image/png" | "image/jpeg" | "image/webp"): Promise<Blob | null> {
  try {
    const img = await decode(file);
    const scale = Math.min(1, max / Math.max(img.naturalWidth, img.naturalHeight));
    const w = Math.max(1, Math.round(img.naturalWidth * scale));
    const h = Math.max(1, Math.round(img.naturalHeight * scale));
    const canvas = document.createElement("canvas");
    canvas.width = w; canvas.height = h;
    const ctx = canvas.getContext("2d");
    if (!ctx) return null;
    if (type === "image/jpeg") { ctx.fillStyle = "#ffffff"; ctx.fillRect(0, 0, w, h); }
    ctx.drawImage(img, 0, 0, w, h);
    return await new Promise<Blob | null>((res) => canvas.toBlob((b) => res(b), type, 0.88));
  } catch {
    return null;
  }
}

/** Uploads to `{bucket}/{entityId}/{kind}-{ts}.{ext}` (path rule enforced by Storage RLS). */
export async function uploadFile(bucket: string, entityId: string, kind: string, file: File): Promise<{ ok: true; url: string; path: string } | { ok: false; error: string }> {
  let type = file.type || (/\.(heic|heif)$/i.test(file.name) ? "image/heic" : "");
  let ext = file.name.split(".").pop()?.toLowerCase() ?? "bin";
  let body: Blob = file;

  const rule = RESIZE[bucket];
  const isRaster = type.startsWith("image/") && type !== "image/svg+xml";
  const notWebFormat = isRaster && !["image/png", "image/jpeg", "image/webp"].includes(type);
  const tooBig = file.size > LIMITS[bucket] * 1024 * 1024;
  if (rule && isRaster && (rule.always || tooBig || notWebFormat)) {
    const small = await shrink(file, rule.max, rule.type);
    if (small) {
      // a browser that cannot write WebP answers with PNG
      body = small; type = small.type || rule.type; ext = type === "image/png" ? "png" : type === "image/webp" ? "webp" : "jpg";
    } else if (notWebFormat && !TYPES[bucket]?.includes(type)) {
      return { ok: false, error: "Não foi possível ler esta imagem. Envie em PNG ou JPG (no iPhone, um print da imagem funciona)." };
    }
  }

  if (!TYPES[bucket]?.includes(type)) return { ok: false, error: "Formato não suportado. Envie em PNG ou JPG." };
  if (body.size > LIMITS[bucket] * 1024 * 1024) return { ok: false, error: `Arquivo muito grande (máx. ${LIMITS[bucket]} MB).` };
  const path = `${entityId}/${kind}-${Date.now()}.${ext}`;
  const { error } = await supabase.storage.from(bucket).upload(path, body, { contentType: type, upsert: bucket !== "payment-receipts", cacheControl: "3600" });
  if (error) return { ok: false, error: error.message.includes("row-level security") ? "Você não tem permissão para enviar este arquivo." : error.message };
  const url = bucket === "documents" || bucket === "payment-receipts" ? "" : supabase.storage.from(bucket).getPublicUrl(path).data.publicUrl;
  return { ok: true, url, path };
}

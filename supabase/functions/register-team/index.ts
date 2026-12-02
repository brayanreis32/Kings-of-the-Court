// =====================================================================
// register-team (public — no login required)
// Called by the registration page. Creates the captain's own account
// (e-mail + password, already confirmed, no e-mail needed) and registers
// the team + roster atomically in the database. If the database step
// fails, the new account is removed so the captain can try again.
//
// POST {
//   slug, team_name, short_name, captain_name, email, phone, password,
//   captain_plays, captain_jersey,
//   players: [{ name, jersey, email?, position? }]
// }
// =====================================================================
import { corsHeaders, json } from "../_shared/cors.ts";
import { adminClient } from "../_shared/clients.ts";

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Dados inválidos" }, 400);
  }
  const email = String(body.email ?? "").trim().toLowerCase();
  const password = String(body.password ?? "");
  const captainName = String(body.captain_name ?? "").trim();
  const slug = String(body.slug ?? "").trim().toLowerCase();
  const players = Array.isArray(body.players) ? body.players.slice(0, 40) : [];

  if (!slug) return json({ error: "Link de inscrição inválido" }, 400);
  if (!EMAIL.test(email)) return json({ error: "Informe um e-mail válido" }, 400);
  if (password.length < 8) return json({ error: "A senha precisa ter pelo menos 8 caracteres" }, 400);
  if (captainName.length < 2) return json({ error: "Informe o nome do capitão" }, 400);
  if (body.accept_terms !== true || body.accept_liability !== true) {
    return json({ error: "É preciso aceitar o regulamento, os critérios de desempate, o código de conduta e o termo de responsabilidade" }, 400);
  }

  const admin = adminClient();

  // Registration open? (cheap check before creating any account)
  const { data: info, error: infoErr } = await admin.rpc("get_registration_info", { p_slug: slug });
  if (infoErr || !info) return json({ error: "Campeonato não encontrado" }, 404);
  if (!info.open) return json({ error: "As inscrições deste campeonato estão fechadas" }, 409);
  if (info.spots_available === false) return json({ error: "Todas as vagas já foram preenchidas" }, 409);

  const { data: created, error: createErr } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name: captainName },
  });
  if (createErr || !created?.user) {
    const exists = /already|registered|exists/i.test(createErr?.message ?? "");
    return json({
      error: exists
        ? "Este e-mail já tem uma conta. Use outro e-mail ou fale com a organização."
        : `Não foi possível criar a conta: ${createErr?.message ?? "erro desconhecido"}`,
    }, exists ? 409 : 500);
  }

  const ip = (req.headers.get("x-forwarded-for") ?? req.headers.get("cf-connecting-ip") ?? "").split(",")[0].trim();
  const payload = {
    slug,
    accept_terms: true,
    accept_liability: true,
    ip,
    user_agent: (req.headers.get("user-agent") ?? "").slice(0, 400),
    team_name: String(body.team_name ?? "").trim(),
    short_name: String(body.short_name ?? "").trim(),
    captain_name: captainName,
    email,
    phone: String(body.phone ?? "").trim(),
    captain_plays: Boolean(body.captain_plays),
    captain_jersey: body.captain_jersey ?? null,
    players: players.map((p: any) => ({
      name: String(p?.name ?? "").trim(),
      jersey: p?.jersey === "" || p?.jersey == null ? null : Number(p.jersey),
      email: String(p?.email ?? "").trim(),
      position: p?.position ?? null,
    })),
  };

  const { data: reg, error: regErr } = await admin.rpc("register_team_service", {
    p_user_id: created.user.id,
    p_payload: payload,
  });
  if (regErr) {
    await admin.auth.admin.deleteUser(created.user.id);   // rollback the account
    return json({ error: regErr.message }, 422);
  }
  return json({ ok: true, ...reg });
});

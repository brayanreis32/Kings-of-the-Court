// =====================================================================
// send-invitation
// Sends the individual access e-mail for an invitation created by
// add_participant / create_invitation / set_team_captain / create_staff_invitation.
//
// POST { "invitation_id": "<uuid>", "redirect_to": "https://app.../activate" }
// Authorization: Bearer <user JWT>   (admin, or the captain of the team)
//
// Flow: authorize with the CALLER's JWT (SQL decides) -> create the Auth
// user with inviteUserByEmail (the DB trigger links player/captain/staff
// role automatically) -> stamp sent_at. If the account already exists but
// was never activated, a password-setup (recovery) e-mail is sent instead.
// =====================================================================
import { corsHeaders, json } from "../_shared/cors.ts";
import { adminClient, callerClient } from "../_shared/clients.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: { invitation_id?: string; redirect_to?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }
  const invitationId = body.invitation_id ?? "";
  if (!UUID.test(invitationId)) return json({ error: "invitation_id is required" }, 400);

  const siteUrl = Deno.env.get("SITE_URL") ?? "";
  // Only allow redirects to our own app.
  const redirectTo = body.redirect_to && siteUrl && body.redirect_to.startsWith(siteUrl)
    ? body.redirect_to
    : `${siteUrl}/activate`;

  // 1) Authorization — evaluated by Postgres with the caller's identity.
  const caller = callerClient(req);
  const { data: allowed, error: authErr } = await caller.rpc("can_send_invitation", { p_invitation_id: invitationId });
  if (authErr) return json({ error: authErr.message }, 401);
  if (!allowed) return json({ error: "You are not allowed to send this invitation" }, 403);

  // 2) Load the invitation with the privileged client.
  const admin = adminClient();
  const { data: inv, error: invErr } = await admin
    .from("invitations")
    .select("id, email, invite_role, status, player_id, team_id, accepted_profile_id, players(full_name), teams(name)")
    .eq("id", invitationId)
    .single();
  if (invErr || !inv) return json({ error: "Invitation not found" }, 404);

  const fullName = (inv as any).players?.full_name ?? "";
  const teamName = (inv as any).teams?.name ?? "";

  // 3a) Account already created but never activated -> password setup e-mail.
  if (inv.status === "accepted" && inv.accepted_profile_id) {
    const { error } = await admin.auth.resetPasswordForEmail(inv.email, { redirectTo });
    if (error) return json({ error: error.message }, 502);
    await admin.from("invitations").update({ sent_at: new Date().toISOString() }).eq("id", inv.id);
    return json({ ok: true, mode: "resend" });
  }

  // 3b) New account -> Supabase invite e-mail (user sets own password).
  const { error: sendErr } = await admin.auth.admin.inviteUserByEmail(inv.email, {
    redirectTo,
    data: { full_name: fullName, team_name: teamName, invitation_id: inv.id },
  });
  if (sendErr) {
    const exists = /already (been )?registered|already exists/i.test(sendErr.message);
    return json({
      error: exists
        ? "This e-mail already has an account. Ask the participant to sign in: the link is applied automatically on login."
        : sendErr.message,
    }, exists ? 409 : 502);
  }

  // The auth trigger has linked the account and marked the invitation as accepted.
  await admin.from("invitations")
    .update({ sent_at: new Date().toISOString() })
    .eq("id", inv.id);
  await admin.from("invitations")
    .update({ status: "sent" })
    .eq("id", inv.id)
    .eq("status", "pending");

  return json({ ok: true, mode: "invite" });
});

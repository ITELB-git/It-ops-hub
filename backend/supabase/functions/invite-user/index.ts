// Creates an account for a company e-mail and sends the invitation e-mail.
//
// POST { kind: "it_user",  email, full_name, role_code, allowed_site_ids? }   (needs users.manage)
// POST { kind: "employee", employee_id }  -> invites the employee's e-mail to the staff app (needs employees.write)
// POST { kind: "resend",   it_user_id }   -> sends the invitation again to an IT user who has not accepted it (needs users.manage)
//
// The database refuses e-mails outside org_settings.allowed_email_domains.
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";

serve(async (req, body) => {
  const user = userClient(req);
  const admin = serviceClient();
  const kind = str(body.kind, "kind");
  const redirectTo = Deno.env.get("ITMS_INVITE_REDIRECT_URL") ?? undefined;

  let email: string;
  if (kind === "it_user") {
    await requirePerm(user, "users.manage");
    email = str(body.email, "email").toLowerCase();
    const role = await admin.from("roles").select("id").eq("code", str(body.role_code, "role_code")).single();
    if (role.error) throw new HttpError(400, "unknown role");
    const ins = await admin.from("it_users").insert({
      email,
      username: email.split("@")[0],
      full_name: str(body.full_name, "full_name"),
      role_id: role.data.id,
      allowed_site_ids: (body.allowed_site_ids as string[] | undefined) ?? null,
    }).select("id").single();
    if (ins.error) throw new HttpError(400, ins.error.message); // includes "not in the organization's allowed domains"
  } else if (kind === "employee") {
    await requirePerm(user, "employees.write");
    const emp = await admin.from("employees").select("email").eq("id", str(body.employee_id, "employee_id")).single();
    if (emp.error || !emp.data.email) throw new HttpError(400, "employee has no e-mail");
    email = (emp.data.email as string).toLowerCase();
  } else if (kind === "resend") {
    await requirePerm(user, "users.manage");
    const u = await admin.from("it_users").select("email, auth_subject_id").eq("id", str(body.it_user_id, "it_user_id")).is("deleted_at", null).single();
    if (u.error) throw new HttpError(404, "IT user not found");
    if (u.data.auth_subject_id) throw new HttpError(400, "the invitation was already accepted");
    email = (u.data.email as string).toLowerCase();
  } else {
    throw new HttpError(400, `unknown kind ${kind}`);
  }

  const { data: allowed } = await admin.rpc("email_domain_allowed", { p_email: email });
  if (allowed !== true) throw new HttpError(400, "e-mail domain is not allowed for this organization");

  const inv = await admin.auth.admin.inviteUserByEmail(email, { redirectTo });
  if (inv.error) throw new HttpError(400, inv.error.message);
  const { data: linked, error } = await admin.rpc("link_account_by_email", { p_auth_subject: inv.data.user.id, p_email: email });
  if (error) throw new HttpError(400, error.message);

  await user.rpc("audit_write", { p_action: "USER_INVITE", p_target_table: kind === "employee" ? "employees" : "it_users", p_target_id: email, p_details: { kind } });
  return json({ invited: email, linked });
});

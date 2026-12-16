// ITMS password vault.
//
// Passwords are encrypted here with AES-256-GCM. The key never reaches the
// database or the apps: it lives in the function's secrets
//   VAULT_KEY_ID = k1             (current key id)
//   VAULT_KEY_k1 = <base64 32 bytes>   (one variable per key, for rotation)
//
// POST { action: "put",    target_type, target_id, label, username?, value }
// POST { action: "reveal", secret_id }                      -> { value }
// POST { action: "reveal", target_type, target_id, label }  -> { value }
// Listing (no values) is a plain read of the `vault_secrets_meta` view.
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";

const b64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const toHex = (b: Uint8Array) => "\\x" + Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const fromHex = (s: string) => {
  const h = s.startsWith("\\x") ? s.slice(2) : s;
  return Uint8Array.from(h.match(/../g) ?? [], (x) => parseInt(x, 16));
};

async function key(id: string): Promise<CryptoKey> {
  const raw = Deno.env.get(`VAULT_KEY_${id}`);
  if (!raw) throw new HttpError(500, `vault key ${id} is not configured`);
  const bytes = b64(raw);
  if (bytes.length !== 32) throw new HttpError(500, "vault key must be 32 bytes");
  return crypto.subtle.importKey("raw", bytes, "AES-GCM", false, ["encrypt", "decrypt"]);
}

serve(async (req, body) => {
  const user = userClient(req);
  const admin = serviceClient();
  const action = str(body.action, "action");

  if (action === "put") {
    await requirePerm(user, "vault.write");
    const target_type = str(body.target_type, "target_type");
    const target_id = (body.target_id as string | undefined) ?? null;
    const label = str(body.label, "label");
    const value = str(body.value, "value");
    const keyId = Deno.env.get("VAULT_KEY_ID") ?? "k1";
    const nonce = crypto.getRandomValues(new Uint8Array(12));
    const sealed = new Uint8Array(
      await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce }, await key(keyId), new TextEncoder().encode(value)),
    );
    const row = {
      target_type,
      target_id,
      label,
      username: (body.username as string | undefined) ?? null,
      ciphertext: toHex(sealed.slice(0, sealed.length - 16)),
      auth_tag: toHex(sealed.slice(sealed.length - 16)),
      nonce: toHex(nonce),
      key_id: keyId,
      password_updated_at: new Date().toISOString(),
    };
    const { data: me } = await user.rpc("my_profile");
    const existing = await admin.from("vault_secrets").select("id, row_version")
      .eq("target_type", target_type).eq("label", label).is("deleted_at", null)
      .filter("target_id", target_id === null ? "is" : "eq", target_id).maybeSingle();
    const res = existing.data
      ? await admin.from("vault_secrets").update({ ...row, row_version: existing.data.row_version }).eq("id", existing.data.id)
        .select("id").single()
      : await admin.from("vault_secrets").insert({ ...row, created_by_it_id: me?.id ?? null }).select("id").single();
    if (res.error) throw new HttpError(400, res.error.message);
    await user.rpc("audit_write", {
      p_action: "VAULT_WRITE", p_target_table: "vault_secrets", p_target_id: res.data.id, p_details: { label, target_type, target_id },
    });
    return json({ id: res.data.id });
  }

  if (action === "reveal") {
    let id = body.secret_id as string | undefined;
    if (!id) {
      const t = str(body.target_type, "target_type");
      const q = admin.from("vault_secrets").select("id").eq("target_type", t).eq("label", str(body.label, "label"))
        .is("deleted_at", null);
      const found = await (body.target_id ? q.eq("target_id", body.target_id as string) : q.is("target_id", null)).maybeSingle();
      if (!found.data) return json({ value: null });
      id = found.data.id as string;
    }
    // Authorizes and writes VAULT_REVEAL / VAULT_REVEAL_DENIED to the audit log as the caller.
    const { data: ok, error } = await user.rpc("vault_authorize_reveal", { p_secret: id });
    if (error) throw new HttpError(401, error.message);
    if (ok !== true) throw new HttpError(403, "not allowed to reveal this password");
    const { data: s, error: e2 } = await admin.from("vault_secrets").select("ciphertext, nonce, auth_tag, key_id")
      .eq("id", id).single();
    if (e2) throw new HttpError(404, e2.message);
    const sealed = new Uint8Array([...fromHex(s.ciphertext), ...fromHex(s.auth_tag)]);
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromHex(s.nonce) }, await key(s.key_id), sealed);
    return json({ value: new TextDecoder().decode(plain) });
  }

  throw new HttpError(400, `unknown action ${action}`);
});

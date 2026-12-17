// WhatsApp Business Cloud API helpers (Meta Graph API).
//
// Secrets (Supabase → Edge Functions → Secrets):
//   WA_PHONE_NUMBER_ID   the organization's WhatsApp Business phone number id
//   WA_ACCESS_TOKEN      a permanent (system user) access token
//   WA_APP_SECRET        Meta app secret, to check webhook signatures
//   WA_VERIFY_TOKEN      any string; also typed in the Meta webhook settings
//   WA_GRAPH_VERSION     optional, e.g. v23.0
//   WA_INQUIRY_TEMPLATE  name of the approved template for vendor inquiries
//                        (business-initiated messages must use a template)
//   WA_TEMPLATE_LANG     optional, template language code, default "ar"
import { HttpError } from "./common.ts";

export const graph = () => `https://graph.facebook.com/${Deno.env.get("WA_GRAPH_VERSION") ?? "v23.0"}`;

export function waConfig() {
  const phoneId = Deno.env.get("WA_PHONE_NUMBER_ID");
  const token = Deno.env.get("WA_ACCESS_TOKEN");
  if (!phoneId || !token) throw new HttpError(501, "WhatsApp is not configured on the server");
  return { phoneId, token };
}

/** Sends a message; returns the WhatsApp message id. */
export async function waSend(payload: Record<string, unknown>): Promise<string> {
  const { phoneId, token } = waConfig();
  const res = await fetch(`${graph()}/${phoneId}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ messaging_product: "whatsapp", ...payload }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    const msg = body?.error?.message ?? `HTTP ${res.status}`;
    throw new HttpError(502, `WhatsApp: ${msg}`);
  }
  const id = body?.messages?.[0]?.id;
  if (typeof id !== "string") throw new HttpError(502, "WhatsApp: no message id returned");
  return id;
}

/** Downloads a media file sent to the business number. */
export async function waMedia(mediaId: string): Promise<{ bytes: Uint8Array; mime: string }> {
  const { token } = waConfig();
  const meta = await fetch(`${graph()}/${mediaId}`, { headers: { Authorization: `Bearer ${token}` } });
  if (!meta.ok) throw new Error(`media lookup failed: HTTP ${meta.status}`);
  const info = await meta.json();
  const file = await fetch(info.url, { headers: { Authorization: `Bearer ${token}` } });
  if (!file.ok) throw new Error(`media download failed: HTTP ${file.status}`);
  return { bytes: new Uint8Array(await file.arrayBuffer()), mime: info.mime_type ?? file.headers.get("content-type") ?? "application/octet-stream" };
}

/** Checks Meta's X-Hub-Signature-256 header over the raw request body. */
export async function waSignatureOk(raw: string, header: string | null): Promise<boolean> {
  const secret = Deno.env.get("WA_APP_SECRET");
  if (!secret || !header?.startsWith("sha256=")) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw)));
  const hex = [...sig].map((b) => b.toString(16).padStart(2, "0")).join("");
  const given = header.slice(7);
  if (given.length !== hex.length) return false;
  let diff = 0;
  for (let i = 0; i < hex.length; i++) diff |= hex.charCodeAt(i) ^ given.charCodeAt(i);
  return diff === 0;
}

/** "+249912345678" → "249912345678" (the API's format) and back. */
export const toWa = (e164: string) => e164.replace(/[^0-9]/g, "");
export const fromWa = (wa: string) => `+${wa.replace(/[^0-9]/g, "")}`;

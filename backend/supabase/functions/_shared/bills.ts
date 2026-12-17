// Monthly internet / SIM bills: store the file, register the bill, read it with Claude.
import Anthropic from "npm:@anthropic-ai/sdk@1";
import { encodeBase64 } from "jsr:@std/encoding/base64";
import { encodeHex } from "jsr:@std/encoding/hex";
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { HttpError } from "./common.ts";

export const MAX_BYTES = 20 * 1024 * 1024;
const IMAGE_TYPES = new Set(["image/jpeg", "image/png"]);

const SYSTEM = `You read monthly bills from internet providers and telecom companies (mobile lines, data SIMs,
GPS tracking SIMs) addressed to a company's IT department. The bill may be in Arabic, English or both.
Copy what is written; never guess a value that is not legible: leave it empty (or 0) and list its path in
low_confidence_fields. Amounts are numbers without currency symbols or thousands separators; "total_due" is
the amount to pay for this bill. Dates are YYYY-MM-DD. "billing_month" is the month billed as YYYY-MM.
"account_number" is the customer, account or contract number. "lines" lists the numbers / circuits billed
when the bill itemizes them (line, package, amount). "currency" is the ISO 4217 code when it can be told.`;

const s = { type: "string" };
const n = { type: "number" };
const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["issuer_name", "bill_number", "account_number", "billing_month", "issue_date", "due_date", "currency",
    "total_due", "lines", "overall_confidence", "low_confidence_fields"],
  properties: {
    issuer_name: s,
    bill_number: s,
    account_number: s,
    billing_month: s,
    issue_date: s,
    due_date: s,
    currency: s,
    total_due: n,
    lines: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["line", "package", "amount"],
        properties: { line: s, package: s, amount: n },
      },
    },
    overall_confidence: n,
    low_confidence_fields: { type: "array", items: s },
  },
};

export const extFor = (mime: string) => mime === "application/pdf" ? "pdf" : mime === "image/png" ? "png" : "jpg";

export async function sha256(bytes: Uint8Array): Promise<string> {
  return encodeHex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes as BufferSource)));
}

/** Reads a bill with Claude; null when the server has no ANTHROPIC_API_KEY. */
export async function readBill(bytes: Uint8Array, mime: string): Promise<Record<string, unknown> | null> {
  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) return null;
  if (bytes.length > MAX_BYTES) throw new HttpError(413, "file is larger than 20 MB");
  const data = encodeBase64(bytes);
  const source = mime === "application/pdf"
    ? { type: "document" as const, source: { type: "base64" as const, media_type: "application/pdf" as const, data } }
    : IMAGE_TYPES.has(mime)
    ? { type: "image" as const, source: { type: "base64" as const, media_type: mime as "image/jpeg" | "image/png", data } }
    : null;
  if (!source) throw new HttpError(415, `unsupported file type ${mime}; use JPEG, PNG or PDF`);

  const res = await new Anthropic({ apiKey }).beta.messages.create({
    model: Deno.env.get("EXTRACT_MODEL") ?? "claude-opus-5-5",
    max_tokens: 16000,
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    system: SYSTEM,
    output_config: { effort: "medium", format: { type: "json_schema", schema: SCHEMA } },
    messages: [{ role: "user", content: [source, { type: "text", text: "Read this bill and return its contents." }] }],
  });
  if (res.stop_reason === "refusal" || res.stop_reason === "max_tokens") return null;
  const text = res.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
  try {
    return { ...JSON.parse(text), provider: `anthropic:${res.model}` };
  } catch {
    return null;
  }
}

/** Bill columns filled from a reading, only where still empty. */
export function fieldsFrom(x: Record<string, unknown> | null, bill: Record<string, unknown>): Record<string, unknown> {
  if (!x) return {};
  const out: Record<string, unknown> = {};
  const str = (v: unknown) => (typeof v === "string" ? v.trim() : "");
  const month = str(x.billing_month).match(/^(\d{4})-(\d{2})/);
  const due = str(x.due_date).match(/^\d{4}-\d{2}-\d{2}$/);
  const cur = str(x.currency).toUpperCase();
  if (bill.amount == null && typeof x.total_due === "number" && x.total_due > 0) out.amount = x.total_due;
  if (!bill.currency && /^[A-Z]{3}$/.test(cur)) out.currency = cur;
  if (!bill.bill_number && str(x.bill_number)) out.bill_number = str(x.bill_number);
  if (!bill.account_ref && str(x.account_number)) out.account_ref = str(x.account_number);
  if (!bill.period_month && month) out.period_month = `${month[1]}-${month[2]}-01`;
  if (!bill.due_date && due) out.due_date = due[0];
  return out;
}

/**
 * Registers a bill that arrived by WhatsApp or e-mail from a billing vendor:
 * stores the file, creates the bill (status received) and reads it.
 * Returns the bill id, or null when the same file was already registered.
 */
export async function intakeBill(
  db: SupabaseClient,
  v: { vendor: { id: string; bill_service: string | null }; bytes: Uint8Array; mime: string; source: "whatsapp" | "email"; notes?: string },
): Promise<string | null> {
  const hash = await sha256(v.bytes);
  const { data: dup } = await db.from("telecom_bills").select("id").eq("file_sha256", hash).is("deleted_at", null).maybeSingle();
  if (dup) return null;
  const id = crypto.randomUUID();
  const key = `bills/${id}/bill-${hash.slice(0, 12)}.${extFor(v.mime)}`;
  const up = await db.storage.from("signed-forms").upload(key, v.bytes, { contentType: v.mime, upsert: true });
  if (up.error) throw new Error(up.error.message);
  const row: Record<string, unknown> = {
    id,
    service: v.vendor.bill_service ?? "other",
    vendor_id: v.vendor.id,
    source: v.source,
    file_key: key,
    file_mime: v.mime,
    file_sha256: hash,
    notes: v.notes ?? null,
  };
  let extracted: Record<string, unknown> | null = null;
  try {
    extracted = await readBill(v.bytes, v.mime);
  } catch (e) {
    console.error("bill reading failed", e);
  }
  const { error } = await db.from("telecom_bills").insert({ ...row, extracted_json: extracted, ...fieldsFrom(extracted, row) });
  if (error) throw new Error(error.message);
  return id;
}

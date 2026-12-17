// ITMS: read a vendor invoice (scan, photo or PDF) with Claude.
//
// POST { purchase_id }  ->  { extracted }
// POST { inquiry_id }   ->  { extracted }   (invoice a vendor sent over WhatsApp)
//
// The invoice is taken from the private `signed-forms` bucket
// (purchases/<id>/invoice-...), sent to the Claude API, and the reading is
// stored on the purchase (invoice_extracted_json). Nothing is received here:
// the app compares the reading with the order, a person confirms, and only
// then are the items added to assets.
//
// Secrets (Supabase → Edge Functions → Secrets):
//   ANTHROPIC_API_KEY   required; without it the function answers 501 and
//                       the app falls back to manual entry.
//   EXTRACT_MODEL       optional, defaults to claude-opus-5-5.
import Anthropic from "npm:@anthropic-ai/sdk@1";
import { encodeBase64 } from "jsr:@std/encoding/base64";
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";

const MAX_BYTES = 20 * 1024 * 1024;
const IMAGE_TYPES = new Set(["image/jpeg", "image/png"]);

const SYSTEM = `You read supplier invoices for an IT department (computers, phones, printers, network gear,
accessories, software licences). The invoice may be in Arabic, English or both. Copy what is written;
never guess a value that is not legible: leave it empty (or 0 for numbers) and list its path in
low_confidence_fields. One entry in "lines" per invoice line, in the invoice's order. Quantities and
prices are numbers without currency symbols or thousands separators. "serials" lists the serial numbers,
IMEIs or service tags printed for that line, copied character by character (empty if none).
"currency" is the ISO 4217 code when it can be told from the invoice, otherwise empty.`;

const str_ = { type: "string" };
const num = { type: "number" };
const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["vendor_name", "invoice_number", "invoice_date", "currency", "lines", "subtotal", "tax", "total",
    "overall_confidence", "low_confidence_fields"],
  properties: {
    vendor_name: str_,
    invoice_number: str_,
    invoice_date: str_,
    currency: str_,
    lines: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["description", "quantity", "unit_price", "line_total", "serials"],
        properties: { description: str_, quantity: num, unit_price: num, line_total: num, serials: { type: "array", items: str_ } },
      },
    },
    subtotal: num,
    tax: num,
    total: num,
    overall_confidence: num,
    low_confidence_fields: { type: "array", items: str_ },
  },
};

serve(async (req, body) => {
  const user = userClient(req);
  await requirePerm(user, "procurement.write");
  const inquiryId = typeof body.inquiry_id === "string" && body.inquiry_id ? body.inquiry_id : null;
  const purchaseId = inquiryId ? null : str(body.purchase_id, "purchase_id");

  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) throw new HttpError(501, "invoice reading is not configured on the server");

  const table = inquiryId ? "vendor_inquiries" : "purchases";
  const rowId = (inquiryId ?? purchaseId)!;
  const { data: row, error } = await user.from(table)
    .select("id, status, invoice_key, invoice_mime").eq("id", rowId).is("deleted_at", null).maybeSingle();
  if (error) throw new HttpError(400, error.message);
  if (!row) throw new HttpError(404, inquiryId ? "inquiry not found" : "purchase not found");
  if (!row.invoice_key) throw new HttpError(409, "no invoice uploaded");
  if (!inquiryId && !["approved", "ordered"].includes(row.status)) throw new HttpError(409, `purchase is ${row.status}`);
  const po = row;

  const file = await serviceClient().storage.from("signed-forms").download(po.invoice_key);
  if (file.error || !file.data) throw new HttpError(404, "invoice file not found in storage");
  const bytes = new Uint8Array(await file.data.arrayBuffer());
  if (bytes.length > MAX_BYTES) throw new HttpError(413, "file is larger than 20 MB");
  const mime = po.invoice_mime ?? file.data.type;
  const data = encodeBase64(bytes);

  const source = mime === "application/pdf"
    ? { type: "document" as const, source: { type: "base64" as const, media_type: "application/pdf" as const, data } }
    : IMAGE_TYPES.has(mime)
    ? { type: "image" as const, source: { type: "base64" as const, media_type: mime as "image/jpeg" | "image/png", data } }
    : null;
  if (!source) throw new HttpError(415, `unsupported file type ${mime}; upload JPEG, PNG or PDF`);

  const model = Deno.env.get("EXTRACT_MODEL") ?? "claude-opus-5-5";
  const client = new Anthropic({ apiKey });
  const res = await client.beta.messages.create({
    model,
    max_tokens: 16000,
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    system: SYSTEM,
    output_config: { effort: "medium", format: { type: "json_schema", schema: SCHEMA } },
    messages: [{
      role: "user",
      content: [source, { type: "text", text: "Read this supplier invoice and return its contents." }],
    }],
  });

  if (res.stop_reason === "refusal") throw new HttpError(422, "the invoice could not be read automatically; enter it manually");
  if (res.stop_reason === "max_tokens") throw new HttpError(422, "the invoice is too long to read automatically");
  const text = res.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
  let extracted: Record<string, unknown>;
  try {
    extracted = JSON.parse(text);
  } catch {
    throw new HttpError(502, "unexpected answer from the extraction service");
  }

  const { error: upErr } = await user.from(table).update({
    invoice_extracted_json: { ...extracted, provider: `anthropic:${res.model}` },
    ...(inquiryId ? {} : { invoice_extracted_at: new Date().toISOString() }),
  }).eq("id", rowId);
  if (upErr) throw new HttpError(403, upErr.message);

  return json({ extracted });
});

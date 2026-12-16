// ITMS: read a signed custody form (scan or photo) with Claude.
//
// POST { doc_id }  ->  { extracted, confidence, signature_detected }
//
// The signed file is taken from the private `signed-forms` bucket, sent to
// the Claude API, and the result is stored on the form (status "extracted").
// Nothing is applied to the employee file here: a technician compares the
// reading with what was printed, then verifies, and someone with
// custody.approve approves it in the app.
//
// Secrets (Supabase → Edge Functions → Secrets):
//   ANTHROPIC_API_KEY   required; without it the function answers 501 and
//                       the app falls back to manual reading.
//   EXTRACT_MODEL       optional, defaults to claude-opus-5-5.
import Anthropic from "npm:@anthropic-ai/sdk@1";
import { encodeBase64 } from "jsr:@std/encoding/base64";
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";

const MAX_BYTES = 20 * 1024 * 1024;
const IMAGE_TYPES = new Set(["image/jpeg", "image/png"]);

const SYSTEM = `You read IT custody forms (equipment handover, return, return from leave, final clearance)
that an employee signed on paper and that were then scanned or photographed. The form may be in Arabic,
English or both. Copy what is written on the page; do not guess values that are not legible, leave them
as empty strings and list their paths in low_confidence_fields. Serial numbers, asset tags, phone numbers
and ICCIDs must be copied character by character. "present" for an accessory is true when the form
marks it as handed over / present, false when it is marked missing. "returned" for an asset is true when
the form marks it as returned by the employee. signature_present is true only if a handwritten signature
is visible in the employee signature area.`;

const str_ = { type: "string" };
const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["doc_number", "doc_type", "employee", "assets", "sims", "accessories", "signature_present",
    "signer_name", "signed_date", "missing_items_notes", "handwritten_notes", "overall_confidence",
    "low_confidence_fields"],
  properties: {
    doc_number: str_,
    doc_type: { type: "string", enum: ["handover", "return", "leave_return", "final_clearance", "unknown"] },
    employee: {
      type: "object",
      additionalProperties: false,
      required: ["name", "code", "department", "branch"],
      properties: { name: str_, code: str_, department: str_, branch: str_ },
    },
    assets: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["tag", "category", "model", "serial", "returned"],
        properties: { tag: str_, category: str_, model: str_, serial: str_, returned: { type: "boolean" } },
      },
    },
    sims: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["provider", "number", "iccid"],
        properties: { provider: str_, number: str_, iccid: str_ },
      },
    },
    accessories: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["asset_tag", "type", "present"],
        properties: { asset_tag: str_, type: str_, present: { type: "boolean" } },
      },
    },
    signature_present: { type: "boolean" },
    signer_name: str_,
    signed_date: str_,
    missing_items_notes: str_,
    handwritten_notes: str_,
    overall_confidence: { type: "number" },
    low_confidence_fields: { type: "array", items: str_ },
  },
};

serve(async (req, body) => {
  const user = userClient(req);
  await requirePerm(user, "custody.write");
  const docId = str(body.doc_id, "doc_id");

  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) throw new HttpError(501, "extraction is not configured on the server");

  // Read through the caller's client so RLS decides whether they may see the form.
  const { data: doc, error } = await user.from("clearance_docs")
    .select("id, status, signed_file_key, signed_file_mime").eq("id", docId).is("deleted_at", null).maybeSingle();
  if (error) throw new HttpError(400, error.message);
  if (!doc) throw new HttpError(404, "form not found");
  if (!doc.signed_file_key) throw new HttpError(409, "no signed file uploaded for this form");
  if (!["uploaded", "extracted"].includes(doc.status)) throw new HttpError(409, `form is ${doc.status}`);

  const file = await serviceClient().storage.from("signed-forms").download(doc.signed_file_key);
  if (file.error || !file.data) throw new HttpError(404, "signed file not found in storage");
  const bytes = new Uint8Array(await file.data.arrayBuffer());
  if (bytes.length > MAX_BYTES) throw new HttpError(413, "file is larger than 20 MB");
  const mime = doc.signed_file_mime ?? file.data.type;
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
      content: [source, { type: "text", text: "Read this signed custody form and return its contents." }],
    }],
  });

  if (res.stop_reason === "refusal") throw new HttpError(422, "the form could not be read automatically; enter it manually");
  if (res.stop_reason === "max_tokens") throw new HttpError(422, "the form is too long to read automatically");
  const text = res.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
  let extracted: Record<string, unknown>;
  try {
    extracted = JSON.parse(text);
  } catch {
    throw new HttpError(502, "unexpected answer from the extraction service");
  }

  const confidence = {
    overall: extracted.overall_confidence,
    low: extracted.low_confidence_fields,
  };
  const { error: upErr } = await user.from("clearance_docs").update({
    status: "extracted",
    extraction_provider: `anthropic:${res.model}`,
    extracted_json: extracted,
    field_confidence: confidence,
    signature_detected: extracted.signature_present === true,
    extracted_at: new Date().toISOString(),
  }).eq("id", docId);
  if (upErr) throw new HttpError(403, upErr.message);

  return json({ extracted, confidence, signature_detected: extracted.signature_present === true });
});

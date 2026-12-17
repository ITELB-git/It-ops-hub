// ITMS: monthly internet and SIM bills (deploy with --no-verify-jwt; each mode
// checks its own caller).
//
// POST { bill_id }   (signed-in user with sims.write)
//   Reads the uploaded bill file with Claude and fills the bill's amount,
//   month, due date, bill and account numbers where they are still empty.
//   The reading is stored in extracted_json; a person checks it in the app.
//
// POST /bills  header x-intake-secret: <BILLS_INTAKE_SECRET>
//   { from, subject?, text?, attachments: [{ filename, content_type, content_base64 }] }
//   Inbound e-mail (forwarded by a mail rule or an inbound-mail service such as
//   Power Automate, Postmark, SendGrid or Mailgun). When the sender's address
//   is the e-mail of a vendor marked as a monthly biller (vendors.bill_service),
//   each PDF / image attachment becomes a bill (source "email") and is read.
//
// Secrets: ANTHROPIC_API_KEY (reading; without it bills are registered unread),
//          EXTRACT_MODEL (optional), BILLS_INTAKE_SECRET (e-mail intake).
import { decodeBase64 } from "jsr:@std/encoding/base64";
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";
import { fieldsFrom, intakeBill, MAX_BYTES, readBill } from "../_shared/bills.ts";

serve(async (req, body) => {
  const secret = req.headers.get("x-intake-secret");
  if (secret !== null) return await intake(secret, body);

  const user = userClient(req);
  await requirePerm(user, "sims.write");
  const billId = str(body.bill_id, "bill_id");
  const { data: bill, error } = await user.from("telecom_bills").select("*").eq("id", billId).is("deleted_at", null).maybeSingle();
  if (error) throw new HttpError(400, error.message);
  if (!bill) throw new HttpError(404, "bill not found");
  if (!bill.file_key) throw new HttpError(409, "no bill file uploaded");
  if (!Deno.env.get("ANTHROPIC_API_KEY")) throw new HttpError(501, "bill reading is not configured on the server");

  const file = await serviceClient().storage.from("signed-forms").download(bill.file_key);
  if (file.error || !file.data) throw new HttpError(404, "bill file not found in storage");
  const bytes = new Uint8Array(await file.data.arrayBuffer());
  const extracted = await readBill(bytes, bill.file_mime ?? file.data.type);
  if (!extracted) throw new HttpError(422, "the bill could not be read automatically; enter it manually");
  const { error: upErr } = await user.from("telecom_bills").update({ extracted_json: extracted, ...fieldsFrom(extracted, bill) }).eq("id", billId);
  if (upErr) throw new HttpError(403, upErr.message);
  return json({ extracted });
});

async function intake(secret: string, body: Record<string, unknown>): Promise<Response> {
  const expected = Deno.env.get("BILLS_INTAKE_SECRET");
  if (!expected || secret !== expected) throw new HttpError(401, "bad intake secret");
  const fromRaw = str(body.from, "from");
  const from = (fromRaw.match(/<([^>]+)>/)?.[1] ?? fromRaw).trim().toLowerCase();
  const db = serviceClient();
  const { data: vendor } = await db.from("vendors").select("id, name, bill_service").ilike("email", from)
    .not("bill_service", "is", null).is("deleted_at", null).limit(1).maybeSingle();

  const msgId = typeof body.message_id === "string" && body.message_id ? body.message_id : crypto.randomUUID();
  const created: string[] = [];
  if (vendor) {
    const atts = Array.isArray(body.attachments) ? body.attachments : [];
    for (const a of atts as Record<string, unknown>[]) {
      const mime = String(a.content_type ?? "").toLowerCase().split(";")[0];
      if (!["application/pdf", "image/jpeg", "image/png"].includes(mime) || typeof a.content_base64 !== "string") continue;
      const bytes = decodeBase64(a.content_base64);
      if (bytes.length > MAX_BYTES) continue;
      const id = await intakeBill(db, {
        vendor,
        bytes,
        mime,
        source: "email",
        notes: typeof body.subject === "string" ? `البريد: ${body.subject}`.slice(0, 500) : undefined,
      });
      if (id) created.push(id);
    }
  }
  await db.from("inbound_messages").upsert({
    channel: "email",
    provider_message_id: msgId,
    from_e164: from,
    msg_type: created.length ? "document" : "text",
    body: typeof body.subject === "string" ? body.subject : null,
    raw_json: { subject: body.subject ?? null, attachments: (body.attachments as unknown[] | undefined)?.length ?? 0 },
    vendor_id: vendor?.id ?? null,
    bill_id: created[0] ?? null,
    status: created.length ? "linked" : "ignored",
    processed_at: new Date().toISOString(),
  }, { onConflict: "channel,provider_message_id", ignoreDuplicates: true });
  return json({ bills: created });
}

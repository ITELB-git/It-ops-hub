// ITMS: WhatsApp Business webhook (Meta calls it; deploy with --no-verify-jwt).
//
// GET  : subscription check (hub.mode / hub.verify_token / hub.challenge).
// POST : incoming messages. A message from a registered vendor's WhatsApp
//        number is attached to that vendor's open inquiry (the one it replies
//        to, else the latest): text is appended to `replies`; an image or PDF
//        is stored as the vendor's invoice / quotation (status "invoiced").
//        The linked employee request moves to "purchasing".
//        An image or PDF from a monthly biller (vendors.bill_service: internet
//        provider, telecom company) with no open inquiry becomes a bill.
//        Every message is also logged in inbound_messages.
import { json, serviceClient } from "../_shared/common.ts";
import { fromWa, waMedia, waSignatureOk } from "../_shared/whatsapp.ts";
import { intakeBill } from "../_shared/bills.ts";

const OPEN = ["sent", "replied", "available", "invoiced"];

Deno.serve(async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET") {
    const ok = url.searchParams.get("hub.mode") === "subscribe" &&
      url.searchParams.get("hub.verify_token") === Deno.env.get("WA_VERIFY_TOKEN");
    return ok ? new Response(url.searchParams.get("hub.challenge") ?? "") : new Response("forbidden", { status: 403 });
  }
  if (req.method !== "POST") return new Response("POST only", { status: 405 });

  const raw = await req.text();
  if (!(await waSignatureOk(raw, req.headers.get("X-Hub-Signature-256")))) return new Response("bad signature", { status: 401 });

  const db = serviceClient();
  // deno-lint-ignore no-explicit-any
  let payload: any;
  try {
    payload = JSON.parse(raw);
  } catch {
    return new Response("bad json", { status: 400 });
  }
  for (const entry of payload.entry ?? []) {
    for (const change of entry.changes ?? []) {
      for (const m of change.value?.messages ?? []) {
        try {
          await handle(db, m);
        } catch (e) {
          console.error("webhook message failed", m?.id, e);
        }
      }
    }
  }
  // Always 200 so Meta does not retry messages already logged.
  return json({ ok: true });
});

// deno-lint-ignore no-explicit-any
async function handle(db: ReturnType<typeof serviceClient>, m: any) {
  const from = fromWa(String(m.from ?? ""));
  const type = ["text", "image", "document", "audio", "location"].includes(m.type) ? m.type : "other";
  const text: string = m.text?.body ?? m.image?.caption ?? m.document?.caption ?? "";
  const media = m.image ?? m.document;

  const { data: vendor } = await db.from("vendors").select("id, name, bill_service").eq("whatsapp", from).is("deleted_at", null).limit(1).maybeSingle();

  // The inquiry being answered: the quoted message first, else the latest open one.
  let inquiry = null;
  if (vendor) {
    const ctx = m.context?.id;
    if (ctx) {
      const r = await db.from("vendor_inquiries").select("*").eq("wa_message_id", ctx).maybeSingle();
      inquiry = r.data;
    }
    if (!inquiry) {
      const r = await db.from("vendor_inquiries").select("*").eq("vendor_id", vendor.id).in("status", OPEN)
        .is("deleted_at", null).order("sent_at", { ascending: false }).limit(1).maybeSingle();
      inquiry = r.data;
    }
  }

  let mediaKey: string | null = null, mime: string | null = null;
  if (inquiry && media?.id && (type === "image" || type === "document")) {
    const file = await waMedia(media.id);
    mime = file.mime;
    const ext = mime === "application/pdf" ? "pdf" : mime === "image/png" ? "png" : "jpg";
    mediaKey = `purchases/inquiries/${inquiry.id}/${m.id}.${ext}`;
    await db.storage.from("signed-forms").upload(mediaKey, file.bytes, { contentType: mime, upsert: true });
  }

  // A monthly bill from an internet provider / telecom company.
  let billId: string | null = null;
  if (!inquiry && vendor?.bill_service && media?.id && (type === "image" || type === "document")) {
    const file = await waMedia(media.id);
    billId = await intakeBill(db, { vendor, bytes: file.bytes, mime: file.mime, source: "whatsapp", notes: text || undefined });
  }

  await db.from("inbound_messages").upsert({
    channel: "whatsapp",
    provider_message_id: m.id,
    from_e164: from,
    msg_type: type,
    body: text || null,
    media_object_key: mediaKey,
    raw_json: m,
    vendor_id: vendor?.id ?? null,
    inquiry_id: inquiry?.id ?? null,
    bill_id: billId,
    status: inquiry || billId ? "linked" : "received",
    processed_at: new Date().toISOString(),
  }, { onConflict: "channel,provider_message_id", ignoreDuplicates: true });

  if (!inquiry) return;
  const at = new Date(Number(m.timestamp ?? Date.now() / 1000) * 1000).toISOString();
  const replies = [...(inquiry.replies ?? []), { at, text, media_key: mediaKey, mime, provider_id: m.id }];
  const status = mediaKey && ["image", "document"].includes(type)
    ? "invoiced"
    : (inquiry.status === "sent" ? "replied" : inquiry.status);
  await db.from("vendor_inquiries").update({
    replies,
    last_reply_at: at,
    status,
    ...(mediaKey ? { invoice_key: mediaKey, invoice_mime: mime } : {}),
  }).eq("id", inquiry.id);

  if (inquiry.request_id) {
    await db.from("it_requests").update({ status: "purchasing" }).eq("id", inquiry.request_id).eq("status", "approved");
  }
}

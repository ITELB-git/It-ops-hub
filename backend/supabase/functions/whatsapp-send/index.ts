// ITMS: send a vendor inquiry from the organization's WhatsApp Business number.
//
// POST { inquiry_id }  ->  { status, wa_message_id }
//
// The inquiry row is created by the app (status "queued") and read here with
// the caller's rights (procurement.write). With WA_INQUIRY_TEMPLATE set, the
// approved template is sent with 4 body parameters:
//   {{1}} vendor name   {{2}} item   {{3}} quantity   {{4}} reference
// Without it the message text is sent as is, which WhatsApp only delivers
// within 24 hours of the vendor's last message.
import { HttpError, json, requirePerm, serve, serviceClient, str, userClient } from "../_shared/common.ts";
import { toWa, waConfig, waSend } from "../_shared/whatsapp.ts";

serve(async (req, body) => {
  const user = userClient(req);
  await requirePerm(user, "procurement.write");
  const id = str(body.inquiry_id, "inquiry_id");
  waConfig();

  const { data: q, error } = await user.from("vendor_inquiries")
    .select("id, status, message_text, request_id, vendor_id, vendors(name, whatsapp), it_requests(request_number, title, quantity)")
    .eq("id", id).is("deleted_at", null).maybeSingle();
  if (error) throw new HttpError(400, error.message);
  if (!q) throw new HttpError(404, "inquiry not found");
  if (!["queued", "failed"].includes(q.status)) throw new HttpError(409, `inquiry is ${q.status}`);
  // deno-lint-ignore no-explicit-any
  const vendor = (q as any).vendors, request = (q as any).it_requests;
  if (!vendor?.whatsapp) throw new HttpError(409, "the vendor has no WhatsApp number");

  const template = Deno.env.get("WA_INQUIRY_TEMPLATE");
  const payload = template
    ? {
      to: toWa(vendor.whatsapp),
      type: "template",
      template: {
        name: template,
        language: { code: Deno.env.get("WA_TEMPLATE_LANG") ?? "ar" },
        components: [{
          type: "body",
          parameters: [
            vendor.name ?? "",
            request?.title ?? q.message_text.slice(0, 200),
            String(request?.quantity ?? 1),
            request?.request_number ?? id.slice(0, 8),
          ].map((text) => ({ type: "text", text })),
        }],
      },
    }
    : { to: toWa(vendor.whatsapp), type: "text", text: { body: q.message_text, preview_url: false } };

  const admin = serviceClient();
  try {
    const waId = await waSend(payload);
    await admin.from("vendor_inquiries").update({ status: "sent", wa_message_id: waId, sent_at: new Date().toISOString(), send_error: null })
      .eq("id", id);
    return json({ status: "sent", wa_message_id: waId });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    await admin.from("vendor_inquiries").update({ status: "failed", send_error: msg }).eq("id", id);
    throw e;
  }
});

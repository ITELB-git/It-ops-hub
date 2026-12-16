// Shared helpers for ITMS Edge Functions (Deno).
import { createClient, SupabaseClient } from "jsr:@supabase/supabase-js@2";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

export class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

/** Client acting as the signed-in caller: RLS and has_perm() see the real user. */
export function userClient(req: Request): SupabaseClient {
  const auth = req.headers.get("Authorization");
  if (!auth) throw new HttpError(401, "not signed in");
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
}

/** Service-role client: bypasses RLS. Only used after the caller was authorized. */
export function serviceClient(): SupabaseClient {
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
}

export async function requirePerm(user: SupabaseClient, perm: string): Promise<void> {
  const { data, error } = await user.rpc("has_perm", { perm, row_site: null });
  if (error) throw new HttpError(401, error.message);
  if (data !== true) throw new HttpError(403, `missing permission ${perm}`);
}

export function serve(handler: (req: Request, body: Record<string, unknown>) => Promise<Response>) {
  Deno.serve(async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    if (req.method !== "POST") return json({ error: "POST only" }, 405);
    try {
      const body = (await req.json()) as Record<string, unknown>;
      return await handler(req, body);
    } catch (e) {
      if (e instanceof HttpError) return json({ error: e.message }, e.status);
      console.error(e);
      return json({ error: "internal error" }, 500);
    }
  });
}

export const str = (v: unknown, name: string): string => {
  if (typeof v !== "string" || v.trim() === "") throw new HttpError(400, `${name} is required`);
  return v.trim();
};

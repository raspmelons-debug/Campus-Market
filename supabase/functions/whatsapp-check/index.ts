// WhatsApp (Meta Cloud API) calls this when someone messages Campus Market's number.
// If the message holds a sign-up code, the sender's number is confirmed on that account.
// Receiving messages is free, and this never sends any. Setup: supabase/PHONE-CHECK.md
const env = (name: string) => Deno.env.get(name) ?? "";

async function signedByMeta(body: string, header: string | null) {
  const secret = env("META_APP_SECRET");
  const hex = (header ?? "").replace(/^sha256=/, "");
  if (!secret || !/^[0-9a-f]{64}$/.test(hex)) return false;
  const text = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", text.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const signature = Uint8Array.from(hex.match(/../g)!, (pair) => parseInt(pair, 16));
  return crypto.subtle.verify("HMAC", key, signature, text.encode(body));
}

async function finish(code: string, phone: string | null) {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  const res = await fetch(env("SUPABASE_URL") + "/rest/v1/rpc/finish_phone_check", {
    method: "POST",
    headers: { apikey: key, Authorization: "Bearer " + key, "Content-Type": "application/json" },
    body: JSON.stringify({ p_code: code, p_phone: phone }),
  });
  if (!res.ok) throw new Error("finish_phone_check answered " + res.status);
}

Deno.serve(async (req) => {
  if (req.method === "GET") {
    // Meta asks once, when the address is entered, whether we know the agreed word
    const q = new URL(req.url).searchParams;
    const token = env("META_VERIFY_TOKEN");
    const ok = token && q.get("hub.mode") === "subscribe" && q.get("hub.verify_token") === token;
    return ok ? new Response(q.get("hub.challenge")) : new Response("Not allowed", { status: 403 });
  }

  const body = await req.text();
  if (!await signedByMeta(body, req.headers.get("x-hub-signature-256"))) return new Response("Not allowed", { status: 401 });

  try {
    for (const entry of JSON.parse(body).entry ?? []) {
      for (const change of entry.changes ?? []) {
        for (const message of change.value?.messages ?? []) {
          const code = message.text?.body?.match(/\bcode ([0-9A-F]{8})\b/i)?.[1];
          // WhatsApp leaves out "from" for some people who use a WhatsApp username
          if (code) await finish(code.toUpperCase(), message.from ?? null);
        }
      }
    }
  } catch (error) {
    console.error(String(error));
    return new Response("Try again", { status: 500 }); // Meta sends it again later
  }
  return new Response("ok");
});

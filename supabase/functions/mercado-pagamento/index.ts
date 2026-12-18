// AuFish - Mercado Coletivo - confirmacao automatica de pagamento (webhook do Cakto).
// Separada da funcao de ACESSO (cakto-webhook). O segredo vive so aqui (env MERCADO_CAKTO_SECRET).
// Valida a assinatura HMAC do Cakto antes de marcar qualquer pagamento.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const SECRET = Deno.env.get("MERCADO_CAKTO_SECRET") || "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") || "";
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";

const enc = new TextEncoder();
function toHex(buf) {
  return Array.from(new Uint8Array(buf)).map(function (b) { return b.toString(16).padStart(2, "0"); }).join("");
}
async function hmacHex(secret, msg) {
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", key, enc.encode(msg)));
}
function safeEq(a, b) {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

const PAGOS = ["purchase_approved", "subscription_renewed", "subscription_late_recovered", "smart_installment_paid"];
const NAO_PAGOS = ["refund", "chargeback", "subscription_canceled"];

Deno.serve(async function (req) {
  if (req.method !== "POST") return new Response("ok", { status: 200 });
  if (!SECRET || !SUPABASE_URL || !SERVICE_ROLE) return new Response("missing server config", { status: 500 });

  const raw = await req.text();

  let ok = false;
  const sig = (req.headers.get("x-cakto-signature") || "").replace(/^v1=/, "");
  const ts = req.headers.get("x-cakto-timestamp") || "";
  if (sig && ts) {
    const skew = Math.abs(Date.now() / 1000 - Number(ts));
    if (Number.isFinite(skew) && skew <= 300) {
      const expected = await hmacHex(SECRET, ts + "." + raw);
      ok = safeEq(expected, sig);
    }
  }
  let body = {};
  try { body = JSON.parse(raw); } catch (_e) { body = {}; }
  if (!ok && body && typeof body.secret === "string") ok = safeEq(body.secret, SECRET);
  if (!ok) return new Response("invalid signature", { status: 401 });

  const event = body.event;
  let data = body.data;
  if (Array.isArray(data)) data = data[0] || {};
  const token = data && typeof data.callback === "string" ? data.callback : "";
  if (!token) return new Response("no callback token", { status: 200 });

  let pago = null;
  if (PAGOS.indexOf(event) >= 0 || data.status === "paid") pago = true;
  else if (NAO_PAGOS.indexOf(event) >= 0 || ["refunded", "chargedback", "canceled"].indexOf(data.status) >= 0) pago = false;
  if (pago === null) return new Response("ignored", { status: 200 });

  const patch = { pago: pago, pago_em: pago ? (data.paidAt || new Date().toISOString()) : null, pagamento_tx: data.id || null };

  const sb = createClient(SUPABASE_URL, SERVICE_ROLE, { auth: { persistSession: false } });
  const r1 = await sb.from("mercado_participantes").update(patch).eq("pagamento_ref", token).select("grupo_id");
  if (!r1.data || r1.data.length === 0) {
    await sb.from("mercado_pedidos").update(patch).eq("pagamento_ref", token);
  }
  return new Response("ok", { status: 200 });
});

// AuFish — Edge Function: recebe o webhook da Cakto e libera/suspende o acesso.
// Chama as funcoes SQL ras_webhook_liberar / ras_webhook_suspender (service_role).
//
// Deploy (Supabase CLI, na pasta do projeto):
//   supabase functions deploy cakto-webhook --no-verify-jwt
// Segredo do webhook (o MESMO que voce digitou ao criar o webhook na Cakto):
//   supabase secrets set CAKTO_WEBHOOK_SECRET="cole_aqui_o_segredo_da_cakto"
// (opcional) dias por pagamento, padrao 30:
//   supabase secrets set CAKTO_DIAS="30"
// URL para cadastrar na Cakto:
//   https://<SEU-PROJETO>.supabase.co/functions/v1/cakto-webhook
//
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY ja sao injetados pelo runtime do Supabase.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const SECRET       = Deno.env.get("CAKTO_WEBHOOK_SECRET") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY  = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const DIAS         = parseInt(Deno.env.get("CAKTO_DIAS") ?? "30", 10) || 30;

// Eventos que LIBERAM acesso (dinheiro recebido)
const LIBERAR  = new Set(["purchase_approved", "subscription_renewed"]);
// Eventos que SUSPENDEM acesso (estorno / chargeback / cancelamento)
const SUSPENDER = new Set(["refund", "chargeback", "subscription_canceled"]);

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}

// Reforco opcional: confere a assinatura HMAC-SHA256 se a Cakto enviar
// (X-Cakto-Signature: v1=<hex> ou <hex>, X-Cakto-Timestamp). Nunca lanca;
// a autenticacao PRINCIPAL e o campo "secret" no corpo.
async function assinaturaOk(raw: string, sigHeader: string | null, tsHeader: string | null): Promise<boolean> {
  try {
    if (!sigHeader || !tsHeader || !SECRET) return false;
    const ts = parseInt(tsHeader, 10);
    if (!ts) return false;
    const v1 = sigHeader.split(",").map((s) => s.trim()).find((p) => p.startsWith("v1="));
    const esperado = (v1 ? v1.slice(3) : sigHeader.trim()).toLowerCase();
    const key = await crypto.subtle.importKey(
      "raw", new TextEncoder().encode(SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
    );
    const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(ts + "." + raw));
    const hex = [...new Uint8Array(mac)].map((b) => b.toString(16).padStart(2, "0")).join("");
    return hex === esperado;
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json(405, { erro: "use POST" });
  if (!SECRET || !SUPABASE_URL || !SERVICE_KEY) return json(500, { erro: "faltam variaveis de ambiente (CAKTO_WEBHOOK_SECRET / SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY)" });

  const raw = await req.text();

  let payload: any;
  try { payload = JSON.parse(raw); } catch { return json(400, { erro: "json invalido" }); }

  // Autenticacao: "secret" no corpo (PRINCIPAL) OU assinatura HMAC (reforco).
  let autorizado = false;
  if (payload && typeof payload.secret === "string" && payload.secret === SECRET) {
    autorizado = true;
  } else if (await assinaturaOk(raw, req.headers.get("x-cakto-signature"), req.headers.get("x-cakto-timestamp"))) {
    autorizado = true;
  }
  if (!autorizado) return json(401, { erro: "nao autorizado" });

  const event: string = payload?.event ?? "";
  const liberar = LIBERAR.has(event);
  const suspender = SUSPENDER.has(event);
  // Eventos que nao mexem no acesso (pix_gerado, boleto_gerado, purchase_refused, checkout_abandonment, ...): confirma 200.
  if (!liberar && !suspender) return json(200, { ok: true, ignorado: event });

  // Webhook V2 pode mandar data como lista (disparo Agrupado) ou objeto.
  const itens = Array.isArray(payload.data) ? payload.data : [payload.data];

  const sb = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false } });
  const resultados: any[] = [];
  let houveErroRpc = false;

  for (const d of itens) {
    const email: string | null = d?.customer?.email ?? d?.customerEmail ?? null;
    if (!email) { resultados.push({ erro: "sem e-mail", id: d?.id ?? null }); continue; }
    const ref = String(d?.id ?? d?.refId ?? event);
    try {
      if (liberar) {
        const valor = Number(d?.amount ?? 0) || 0;
        const { data, error } = await sb.rpc("ras_webhook_liberar", { p_email: email, p_dias: DIAS, p_valor: valor, p_ref: ref });
        if (error) throw error;
        resultados.push({ email, acao: "liberar", res: data });
      } else {
        const { data, error } = await sb.rpc("ras_webhook_suspender", { p_email: email, p_ref: ref });
        if (error) throw error;
        resultados.push({ email, acao: "suspender", res: data });
      }
    } catch (e) {
      houveErroRpc = true;
      resultados.push({ email, erro: String((e as any)?.message ?? e) });
    }
  }

  // Erro ao chamar o banco -> 500 (a Cakto marca como falha; voce pode "Reenviar Evento").
  // Caso contrario -> 200 (processado).
  return json(houveErroRpc ? 500 : 200, { ok: !houveErroRpc, event, resultados });
});

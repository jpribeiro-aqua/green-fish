// AuFish — Edge Function: recebe o webhook da Cakto e libera/suspende o acesso.
// Chama as funções SQL ras_webhook_liberar / ras_webhook_suspender (service_role).
//
// Deploy (Supabase CLI, na pasta do projeto):
//   supabase functions deploy cakto-webhook --no-verify-jwt
// Segredo do webhook (o mesmo que a Cakto gera ao criar o webhook):
//   supabase secrets set CAKTO_WEBHOOK_SECRET="cole_aqui_o_segredo_da_cakto"
// (opcional) dias por pagamento, padrão 30:
//   supabase secrets set CAKTO_DIAS="30"
// URL para cadastrar na Cakto:
//   https://<SEU-PROJETO>.supabase.co/functions/v1/cakto-webhook
//
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já são injetados pelo runtime do Supabase.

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

// Verifica a assinatura HMAC-SHA256 da Cakto (X-Cakto-Signature: v1=<hex>, X-Cakto-Timestamp)
// Retorna true (ok), false (inválida) ou null (sem cabeçalhos → usar o secret do corpo).
async function assinaturaOk(raw: string, sigHeader: string | null, tsHeader: string | null): Promise<boolean | null> {
  if (!sigHeader || !tsHeader) return null;
  const ts = parseInt(tsHeader, 10);
  if (!ts || Math.abs(Date.now() / 1000 - ts) > 300) return false; // janela de 5 min
  const v1 = sigHeader.split(",").map((s) => s.trim()).find((p) => p.startsWith("v1="));
  if (!v1) return false;
  const esperado = v1.slice(3).toLowerCase();
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(ts + "." + raw));
  const hex = [...new Uint8Array(mac)].map((b) => b.toString(16).padStart(2, "0")).join("");
  if (hex.length !== esperado.length) return false;
  let diff = 0;
  for (let i = 0; i < hex.length; i++) diff |= hex.charCodeAt(i) ^ esperado.charCodeAt(i); // comparação em tempo constante
  return diff === 0;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json(405, { erro: "use POST" });
  if (!SECRET || !SUPABASE_URL || !SERVICE_KEY) return json(500, { erro: "faltam variáveis de ambiente (CAKTO_WEBHOOK_SECRET / SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY)" });

  const raw = await req.text();

  // 1) Autenticação: assinatura HMAC (preferida) ou secret no corpo (fallback)
  let autorizado = false;
  const sigRes = await assinaturaOk(raw, req.headers.get("x-cakto-signature"), req.headers.get("x-cakto-timestamp"));
  if (sigRes === true) autorizado = true;
  else if (sigRes === false) return json(401, { erro: "assinatura inválida" });

  let payload: any;
  try { payload = JSON.parse(raw); } catch { return json(400, { erro: "json inválido" }); }

  if (!autorizado) {
    if (payload && typeof payload.secret === "string" && payload.secret === SECRET) autorizado = true;
    else return json(401, { erro: "secret inválido" });
  }

  const event: string = payload?.event ?? "";
  const liberar = LIBERAR.has(event);
  const suspender = SUSPENDER.has(event);
  // Eventos que não mexem no acesso (pix_gerado, boleto_gerado, purchase_refused, checkout_abandonment, ...): confirma 200.
  if (!liberar && !suspender) return json(200, { ok: true, ignorado: event });

  // Webhook V2 pode mandar data como lista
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

  // Erro ao chamar o banco → 500 (a Cakto marca como falha; você pode "Reenviar Evento").
  // Caso contrário → 200 (processado; a Cakto não re-tenta em erro de negócio).
  return json(houveErroRpc ? 500 : 200, { ok: !houveErroRpc, event, resultados });
});

# Webhook do Cakto → confirmação automática de pagamento (AuFish)

O segredo NUNCA fica no app público. Ele vive só aqui, como variável de ambiente do Supabase.
A função valida a assinatura HMAC do Cakto antes de marcar qualquer pagamento.

## 1) Rodar o SQL (uma vez)
Rode no Supabase (SQL Editor): `supabase_mercado_pagamentos.sql` e `supabase_mercado_pagamentos_auto.sql`.

## 2) Criar o webhook no painel do Cakto
- Evento(s): `purchase_approved` (e, se quiser, `refund` e `chargeback`).
- URL do webhook:
  `https://esoxotcseujyomsqefiv.functions.supabase.co/cakto-webhook`
- O Cakto vai gerar um **secret** para esse webhook. Copie.

## 3) Guardar o secret no Supabase (NÃO no código)
No seu computador, com a Supabase CLI:
```
supabase login
supabase link --project-ref esoxotcseujyomsqefiv
supabase secrets set CAKTO_WEBHOOK_SECRET=COLE_AQUI_O_SECRET_DO_CAKTO
```
(SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já são injetadas automaticamente nas Edge Functions.)

## 4) Publicar a função
```
supabase functions deploy cakto-webhook --no-verify-jwt
```
`--no-verify-jwt` é necessário: o Cakto não manda um JWT do Supabase; quem garante a segurança é a assinatura HMAC validada dentro da função.

## 5) Como o pedido é casado
Quando o cliente toca em "💳 Pagar", o app gera um token e abre o checkout com `?callback=<token>`.
O Cakto devolve esse token em `data.callback`, e a função acha a linha com `pagamento_ref = token`
e marca `pago = true`. Idempotente (reentregas não causam problema).

## Teste
Use "Reenviar Evento" no painel do Cakto, ou um pagamento de teste. Veja os logs em
Supabase → Edge Functions → cakto-webhook → Logs.

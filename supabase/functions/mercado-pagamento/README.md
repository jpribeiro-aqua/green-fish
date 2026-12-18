# mercado-pagamento — confirmação automática de pagamento do Mercado Coletivo

SEPARADA da função `cakto-webhook` (que controla o ACESSO ao app). Não mexa naquela.

- URL: https://esoxotcseujyomsqefiv.supabase.co/functions/v1/mercado-pagamento
- Segredo (env no Supabase): `MERCADO_CAKTO_SECRET` = o secret gerado pelo Cakto ao criar ESTE webhook.
- Deploy com "Verify JWT" DESLIGADO (o Cakto não manda JWT; a segurança é a assinatura HMAC validada dentro da função).
- Casa o pagamento pelo token do `?callback=` (volta em `data.callback`), achando a linha com `pagamento_ref = token` e marcando `pago = true`.
- Idempotente. Responde 200 em < 8s.

## Passos
1. SQL já rodado (mercado_pagamentos + _auto).
2. No Cakto: criar um webhook para `purchase_approved` (e refund/chargeback) apontando para a URL acima; copiar o secret.
3. No Supabase: Edge Functions > (esta função) > Secrets/Settings, criar `MERCADO_CAKTO_SECRET` = secret do Cakto.
4. Na compra em grupo, preencher o "Link de pagamento Cakto".

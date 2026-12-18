-- Confirmação automática via webhook do Cakto: colunas para casar pagamento e evitar duplicidade.
alter table mercado_participantes add column if not exists pagamento_ref text;
alter table mercado_participantes add column if not exists pagamento_tx  text;
alter table mercado_pedidos      add column if not exists pagamento_tx  text;
create index if not exists idx_part_pagref on mercado_participantes(pagamento_ref);
create index if not exists idx_ped_pagref  on mercado_pedidos(pagamento_ref);

-- Observacao livre no pedido pessoal (comanda). Opcional: o app funciona sem isso.
alter table mercado_pedidos add column if not exists obs text;

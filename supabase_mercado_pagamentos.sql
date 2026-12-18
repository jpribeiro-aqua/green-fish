-- ======================================================================
-- Mercado Coletivo · Pedidos e pagamentos (idempotente, não-destrutivo)
-- Rode no Supabase: SQL Editor > New query > cole tudo > Run
-- ======================================================================

-- 1) Pagamento nos participantes da compra em grupo
alter table mercado_participantes add column if not exists pago     boolean not null default false;
alter table mercado_participantes add column if not exists pago_em  timestamptz;
alter table mercado_participantes add column if not exists valor    numeric;

-- 2) Destino de pagamento do grupo (o organizador cadastra)
alter table mercado_grupos add column if not exists pix_chave  text;
alter table mercado_grupos add column if not exists cakto_link text;

-- 3) Pedidos pessoais (planilha "Montar meu pedido")
create table if not exists mercado_pedidos(
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid(),
  grupo_id    uuid references mercado_grupos(id) on delete set null,
  itens       jsonb,
  total       numeric,
  municipio   text,
  uf          text,
  lat         double precision,
  lng         double precision,
  pago        boolean not null default false,
  pago_em     timestamptz,
  pagamento_ref text,
  status      text not null default 'aberto',
  criado_em   timestamptz not null default now()
);
alter table mercado_pedidos enable row level security;

-- dono do pedido faz tudo no que é dele
drop policy if exists mp_own on mercado_pedidos;
create policy mp_own on mercado_pedidos
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

-- organizador do grupo pode LER os pedidos ligados ao grupo dele
drop policy if exists mp_org_read on mercado_pedidos;
create policy mp_org_read on mercado_pedidos
  for select using (
    grupo_id is not null and exists (
      select 1 from mercado_grupos g
      where g.id = mercado_pedidos.grupo_id and g.organizador = auth.uid()
    )
  );

-- organizador do grupo pode CONFIRMAR pagamento dos pedidos do grupo dele
drop policy if exists mp_org_update on mercado_pedidos;
create policy mp_org_update on mercado_pedidos
  for update using (
    grupo_id is not null and exists (
      select 1 from mercado_grupos g
      where g.id = mercado_pedidos.grupo_id and g.organizador = auth.uid()
    )
  );

-- 4) Organizador pode confirmar pagamento dos PARTICIPANTES do grupo dele
drop policy if exists part_org_update on mercado_participantes;
create policy part_org_update on mercado_participantes
  for update using (
    exists (
      select 1 from mercado_grupos g
      where g.id = mercado_participantes.grupo_id and g.organizador = auth.uid()
    )
  );

-- modo de cobranca por compra (fixo | quantidade | manual)
alter table mercado_grupos add column if not exists cobranca text not null default 'fixo';

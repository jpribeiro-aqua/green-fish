-- =====================================================================
-- AuFish — Mercado Coletivo (compra de insumos em grupo por região)
-- Tabelas: anúncios (catálogo), compras em grupo e participantes.
-- Rode no Supabase > SQL Editor > New query > Run (idempotente; pode rodar de novo).
-- Não altera nada do que já existe (cultivos, cobrança, webhook etc.).
-- =====================================================================

-- 1) Catálogo de anúncios (insumos, equipamentos, alevinos, tecnologia, serviços)
create table if not exists public.mercado_anuncios (
  id           uuid primary key default gen_random_uuid(),
  vendedor     uuid not null default auth.uid(),
  categoria    text not null default 'insumo',   -- insumo | equipamento | alevino | tecnologia | servico
  subcategoria text,                              -- racao | corretivo | fertilizante | sal | probiotico | ...
  titulo       text not null,
  descricao    text,
  preco        numeric,
  unidade      text,                              -- "saco 25kg", "tonelada", "un"...
  foto         text,
  municipio    text,
  uf           text,
  lat          numeric,
  lng          numeric,
  ativo        boolean not null default true,
  criado_em    timestamptz not null default now()
);

-- 2) Compras em grupo (a compra coletiva por região)
create table if not exists public.mercado_grupos (
  id          uuid primary key default gen_random_uuid(),
  organizador uuid not null default auth.uid(),
  anuncio_id  uuid references public.mercado_anuncios(id) on delete set null,
  titulo      text not null,
  categoria   text not null default 'insumo',
  unidade     text,
  preco_cheio numeric,
  preco_grupo numeric,
  meta        integer not null default 5,         -- quantos participantes pra fechar o grupo
  municipio   text,
  uf          text,
  lat         numeric,
  lng         numeric,
  rota        text,                               -- ex.: "BR-304"
  prazo       timestamptz,
  status      text not null default 'aberto',     -- aberto | fechado | cancelado | entregue
  criado_em   timestamptz not null default now()
);

-- 3) Participantes de cada grupo
create table if not exists public.mercado_participantes (
  grupo_id   uuid not null references public.mercado_grupos(id) on delete cascade,
  user_id    uuid not null default auth.uid(),
  quantidade integer not null default 1,
  em         timestamptz not null default now(),
  primary key (grupo_id, user_id)
);

create index if not exists mercado_anuncios_cat   on public.mercado_anuncios (categoria, ativo);
create index if not exists mercado_grupos_status  on public.mercado_grupos (status, uf, municipio);
create index if not exists mercado_part_user      on public.mercado_participantes (user_id);

-- ---------------------------------------------------------------------
-- Segurança (RLS): todos logados VEEM o catálogo e os grupos;
-- só o DONO/ORGANIZADOR mexe no que é dele; cada um ENTRA/SAI de si mesmo.
-- ---------------------------------------------------------------------
alter table public.mercado_anuncios      enable row level security;
alter table public.mercado_grupos        enable row level security;
alter table public.mercado_participantes enable row level security;

-- Anúncios
drop policy if exists merc_anuncio_ler     on public.mercado_anuncios;
drop policy if exists merc_anuncio_criar   on public.mercado_anuncios;
drop policy if exists merc_anuncio_alterar on public.mercado_anuncios;
drop policy if exists merc_anuncio_apagar  on public.mercado_anuncios;
create policy merc_anuncio_ler     on public.mercado_anuncios for select to authenticated using (true);
create policy merc_anuncio_criar   on public.mercado_anuncios for insert to authenticated with check (vendedor = auth.uid());
create policy merc_anuncio_alterar on public.mercado_anuncios for update to authenticated using (vendedor = auth.uid()) with check (vendedor = auth.uid());
create policy merc_anuncio_apagar  on public.mercado_anuncios for delete to authenticated using (vendedor = auth.uid());

-- Grupos
drop policy if exists merc_grupo_ler     on public.mercado_grupos;
drop policy if exists merc_grupo_criar   on public.mercado_grupos;
drop policy if exists merc_grupo_alterar on public.mercado_grupos;
drop policy if exists merc_grupo_apagar  on public.mercado_grupos;
create policy merc_grupo_ler     on public.mercado_grupos for select to authenticated using (true);
create policy merc_grupo_criar   on public.mercado_grupos for insert to authenticated with check (organizador = auth.uid());
create policy merc_grupo_alterar on public.mercado_grupos for update to authenticated using (organizador = auth.uid()) with check (organizador = auth.uid());
create policy merc_grupo_apagar  on public.mercado_grupos for delete to authenticated using (organizador = auth.uid());

-- Participantes
drop policy if exists merc_part_ler     on public.mercado_participantes;
drop policy if exists merc_part_entrar  on public.mercado_participantes;
drop policy if exists merc_part_alterar on public.mercado_participantes;
drop policy if exists merc_part_sair    on public.mercado_participantes;
create policy merc_part_ler     on public.mercado_participantes for select to authenticated using (true);
create policy merc_part_entrar  on public.mercado_participantes for insert to authenticated with check (user_id = auth.uid());
create policy merc_part_alterar on public.mercado_participantes for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy merc_part_sair    on public.mercado_participantes for delete to authenticated using (user_id = auth.uid());

grant select, insert, update, delete on public.mercado_anuncios      to authenticated;
grant select, insert, update, delete on public.mercado_grupos        to authenticated;
grant select, insert, update, delete on public.mercado_participantes to authenticated;

select 'ok' as mercado;

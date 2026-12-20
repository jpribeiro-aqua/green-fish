-- AuFish — tabela de leads (Funil / CRM), acesso REST com a anon key
create table if not exists public.leads (
  id bigint generated always as identity primary key,
  nome text,
  tipo text,
  canal text,
  municipio text,
  uf text,
  cluster text,
  prioridade text,
  etapa text default 'Prospecção',
  cliente_aufish boolean default false,
  lat double precision,
  lon double precision,
  dist_loja numeric,
  volume_sacos numeric,
  contato text,
  proximo_passo text,
  data_prox date,
  obs text,
  empresa_osm_id bigint,
  fonte text default 'manual',
  em bigint,
  updated_at timestamptz default now()
);
alter table public.leads enable row level security;
drop policy if exists "leads anon all" on public.leads;
create policy "leads anon all" on public.leads
  for all to anon, authenticated
  using (true) with check (true);

-- ============================================================
-- Mercado Coletivo — Etapa 4: localização por participante
-- Rode no Supabase > SQL Editor > New query > Run.
-- Idempotente (pode rodar de novo). Não altera dados existentes.
-- ============================================================

alter table public.mercado_participantes
  add column if not exists lat numeric,
  add column if not exists lng numeric;

select 'etapa4 ok' as mercado;

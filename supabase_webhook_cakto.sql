-- =====================================================================
-- AuFish — Liberação automática por pagamento (Cakto / webhook)
-- Rode no Supabase > SQL Editor > New query > Run (pode rodar de novo; é idempotente).
-- Depende de: supabase_setup.sql, supabase_cobranca.sql, supabase_equipes.sql já instalados.
--
-- O que este arquivo cria:
--   1) ras_webhook_liberar(email, dias, valor, ref)  -> SÓ service_role (o robô)
--        Libera o acesso de quem pagou. Se a pessoa ainda NÃO tem conta,
--        guarda um "direito por e-mail" (direitos/<email>) que será aplicado
--        no primeiro login dela.
--   2) ras_webhook_suspender(email, ref)             -> SÓ service_role (o robô)
--        Suspende o acesso em caso de estorno/cancelamento.
--   3) ras_aplicar_direito()                         -> usuário autenticado
--        No login, aplica o "direito por e-mail" guardado (o fallback).
-- Nada aqui apaga ou altera as funções que já existem.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Robô libera o acesso de quem pagou (ou guarda o direito por e-mail)
-- ---------------------------------------------------------------------
create or replace function public.ras_webhook_liberar(p_email text, p_dias integer, p_valor numeric, p_ref text)
returns text
language plpgsql volatile security definer set search_path = public as $$
declare
  uid uuid;
  a jsonb;
  base timestamptz;
  novo timestamptz;
  nowms bigint := (extract(epoch from now()) * 1000)::bigint;
  dias int := coalesce(nullif(p_dias, 0), 30);
begin
  if p_email is null or position('@' in p_email) = 0 then
    raise exception 'e-mail inválido';
  end if;

  -- acha o usuário pelo e-mail da compra
  select id into uid from auth.users where lower(email) = lower(p_email) limit 1;

  -- AINDA NÃO TEM CONTA: guarda o direito; será aplicado no 1º login (fallback)
  if uid is null then
    insert into public.ras_docs (path, col, data, updated_at)
      values ('direitos/' || lower(p_email), 'direitos',
              jsonb_build_object('dias', dias, 'valor', p_valor, 'ref', p_ref, 'em', nowms, 'origem', 'cakto'),
              now())
      on conflict (path) do update set data = public.ras_docs.data || excluded.data, updated_at = now();
    return 'direito_guardado';
  end if;

  -- JÁ TEM CONTA: inscrição + acesso ativos
  insert into public.ras_docs (path, col, data, updated_at)
    values ('inscricoes/' || uid, 'inscricoes',
            coalesce((select data from public.ras_docs where path = 'inscricoes/' || uid), '{}'::jsonb)
              || jsonb_build_object('status', 'ativa', 'origem', 'cakto', 'em', nowms),
            now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  insert into public.ras_docs (path, col, data, updated_at)
    values ('acessos/' || uid, 'acessos',
            coalesce((select data from public.ras_docs where path = 'acessos/' || uid), '{}'::jsonb)
              || jsonb_build_object('status', 'ativo', 'em', nowms, 'origem', 'cakto'),
            now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  -- assinatura: estende o vencimento (soma os dias a partir do maior entre agora e o vencimento atual)
  select data into a from public.ras_docs where path = 'assinaturas/' || uid;
  base := greatest(now(), coalesce(to_timestamp((a->>'vencimento')::bigint / 1000.0), now()));
  novo := base + (dias || ' days')::interval;
  a := coalesce(a, '{}'::jsonb) || jsonb_build_object(
         'plano', 'basico',                                   -- "basico" = o Plano 1 (que você renomeou para Essencial)
         'vencimento', (extract(epoch from novo) * 1000)::bigint,
         'origem', 'cakto',
         'ultimo_pagamento', nowms);
  if a->>'criada' is null then a := a || jsonb_build_object('criada', nowms); end if;
  insert into public.ras_docs (path, col, data, updated_at)
    values ('assinaturas/' || uid, 'assinaturas', a, now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  delete from public.ras_docs where path = 'avisos/' || uid;   -- limpa aviso de pagamento pendente, se houver
  return 'liberado';
end
$$;

-- ---------------------------------------------------------------------
-- 2) Robô suspende em caso de estorno / cancelamento
-- ---------------------------------------------------------------------
create or replace function public.ras_webhook_suspender(p_email text, p_ref text)
returns text
language plpgsql volatile security definer set search_path = public as $$
declare
  uid uuid;
  a jsonb;
  nowms bigint := (extract(epoch from now()) * 1000)::bigint;
begin
  select id into uid from auth.users where lower(email) = lower(p_email) limit 1;

  -- se a pessoa nem se cadastrou, tira o direito guardado
  if uid is null then
    delete from public.ras_docs where path = 'direitos/' || lower(p_email);
    return 'direito_removido';
  end if;

  -- marca a assinatura como cancelada manualmente (o app bloqueia por isto)
  select data into a from public.ras_docs where path = 'assinaturas/' || uid;
  a := coalesce(a, '{}'::jsonb) || jsonb_build_object('override', 'cancelado', 'cancelada_em', nowms, 'origem', 'cakto');
  insert into public.ras_docs (path, col, data, updated_at)
    values ('assinaturas/' || uid, 'assinaturas', a, now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  -- suspende o acesso
  insert into public.ras_docs (path, col, data, updated_at)
    values ('acessos/' || uid, 'acessos',
            coalesce((select data from public.ras_docs where path = 'acessos/' || uid), '{}'::jsonb)
              || jsonb_build_object('status', 'suspenso', 'em', nowms, 'origem', 'cakto'),
            now())
    on conflict (path) do update set data = excluded.data, updated_at = now();
  return 'suspenso';
end
$$;

-- ---------------------------------------------------------------------
-- 3) Fallback: no login, a pessoa aplica o "direito por e-mail" guardado
-- ---------------------------------------------------------------------
create or replace function public.ras_aplicar_direito()
returns text
language plpgsql volatile security definer set search_path = public as $$
declare
  myemail text;
  d jsonb;
  a jsonb;
  uid uuid := auth.uid();
  base timestamptz;
  novo timestamptz;
  nowms bigint := (extract(epoch from now()) * 1000)::bigint;
  dias int;
begin
  if uid is null then return 'sem_login'; end if;
  select lower(email) into myemail from auth.users where id = uid;
  if myemail is null then return 'sem_email'; end if;

  select data into d from public.ras_docs where path = 'direitos/' || myemail;
  if d is null then return 'nenhum'; end if;

  dias := coalesce((d->>'dias')::int, 30);

  insert into public.ras_docs (path, col, data, updated_at)
    values ('inscricoes/' || uid, 'inscricoes',
            coalesce((select data from public.ras_docs where path = 'inscricoes/' || uid), '{}'::jsonb)
              || jsonb_build_object('status', 'ativa', 'origem', 'cakto', 'em', nowms),
            now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  insert into public.ras_docs (path, col, data, updated_at)
    values ('acessos/' || uid, 'acessos',
            coalesce((select data from public.ras_docs where path = 'acessos/' || uid), '{}'::jsonb)
              || jsonb_build_object('status', 'ativo', 'em', nowms, 'origem', 'cakto'),
            now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  select data into a from public.ras_docs where path = 'assinaturas/' || uid;
  base := greatest(now(), coalesce(to_timestamp((a->>'vencimento')::bigint / 1000.0), now()));
  novo := base + (dias || ' days')::interval;
  a := coalesce(a, '{}'::jsonb) || jsonb_build_object(
         'plano', 'basico',
         'vencimento', (extract(epoch from novo) * 1000)::bigint,
         'origem', 'cakto',
         'ultimo_pagamento', nowms);
  if a->>'criada' is null then a := a || jsonb_build_object('criada', nowms); end if;
  insert into public.ras_docs (path, col, data, updated_at)
    values ('assinaturas/' || uid, 'assinaturas', a, now())
    on conflict (path) do update set data = excluded.data, updated_at = now();

  delete from public.ras_docs where path = 'direitos/' || myemail;  -- direito consumido
  return 'aplicado';
end
$$;

-- ---------------------------------------------------------------------
-- Permissões: o robô (service_role) libera/suspende; o usuário aplica o seu direito
-- ---------------------------------------------------------------------
revoke all on function public.ras_webhook_liberar(text, integer, numeric, text) from public, anon, authenticated;
grant execute on function public.ras_webhook_liberar(text, integer, numeric, text) to service_role;

revoke all on function public.ras_webhook_suspender(text, text) from public, anon, authenticated;
grant execute on function public.ras_webhook_suspender(text, text) to service_role;

grant execute on function public.ras_aplicar_direito() to authenticated;

-- Fim.

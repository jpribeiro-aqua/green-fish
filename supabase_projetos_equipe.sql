-- =====================================================================
-- Green Fish — administrador de equipe lê (SÓ LEITURA) os projetos dos
-- membros da equipe dele. O dono continua lendo os de todos.
-- Ninguém edita/exclui os dados de outra pessoa (só a própria pessoa grava).
-- Rode no Supabase > SQL Editor DEPOIS de supabase_projetos_dono.sql
-- (pode rodar de novo sem problema). Requer: ras_is_dono, ras_is_admin,
-- ras_em_dia, ras_da_minha_equipe, ras_pendente, ras_liberado_por_mim.
-- =====================================================================

create or replace function public.ras_pode(p text, escrever boolean) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare
  s1 text := split_part(p, '/', 1);
  s2 text := split_part(p, '/', 2);
  s3 text := split_part(p, '/', 3);
  eu text := auth.uid()::text;
begin
  if eu is null then return false; end if;
  if s1 = 'data' then
    if s2 = 'users' and s3 = eu then return not escrever or public.ras_em_dia(auth.uid()); end if;
    -- só leitura dos dados de outra pessoa:
    if s2 = 'users' and not escrever then
      if public.ras_is_dono() then return true; end if;                  -- dono lê os projetos de todos
      return public.ras_is_admin() and public.ras_da_minha_equipe(s3);   -- admin lê os da equipe dele
    end if;
    return false;
  end if;
  if s1 in ('assinaturas') then
    return (not escrever and s2 = eu) or public.ras_is_dono();
  end if;
  if s1 in ('avisos') then
    return s2 = eu or public.ras_is_dono();
  end if;
  if s1 in ('inscricoes', 'perfis', 'acessos') then
    if s2 = eu then return not escrever or s1 <> 'acessos' or public.ras_is_dono(); end if;
    if public.ras_is_dono() then return true; end if;
    if escrever then return false; end if;
    return public.ras_is_admin()
       and (public.ras_da_minha_equipe(s2)
            or (public.ras_pendente(s2) and public.ras_da_minha_equipe(s2))
            or public.ras_liberado_por_mim(s2));
  end if;
  if s1 = 'config' then return (not escrever) or public.ras_is_dono(); end if;
  return false;
end
$$;

select 'ok' as projetos_equipe;

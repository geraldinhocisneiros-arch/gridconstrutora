-- Endurecimento apontado pelo verificador de segurança do Supabase.

-- 1) Funções de gatilho com search_path fixo (evita sequestro por schema).
alter function public.escopo_exige_rascunho()   set search_path = public, pg_temp;
alter function public.obras_guard_update()      set search_path = public, pg_temp;
alter function public.perfis_guard()            set search_path = public, pg_temp;
alter function public.obras_before_insert()     set search_path = public, pg_temp;
alter function public.orcamentos_before_insert() set search_path = public, pg_temp;
alter function public.orcamentos_guard_update() set search_path = public, pg_temp;

-- 2) Gatilho de cadastro: não precisa (nem deve) ser chamável pela API.
--    O gatilho continua disparando normalmente; EXECUTE é checado só na criação do gatilho.
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- Observação: papel_atual(), usuario_ativo(), tem_papel() e as ações do fluxo
-- permanecem executáveis por "authenticated" DE PROPÓSITO: as políticas RLS as
-- chamam com o papel do usuário logado, e cada ação valida o perfil internamente.

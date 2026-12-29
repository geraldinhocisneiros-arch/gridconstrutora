-- Corrige a proteção das colunas controladas pelo fluxo.
--
-- Problema: a "chave" app.via_fluxo era definida com set_config(..., true), que vale até o FIM
-- DA TRANSAÇÃO. Dentro de uma mesma transação, um UPDATE direto feito DEPOIS de chamar uma função
-- do fluxo passava pela guarda. (Pela API do Supabase cada chamada é uma transação separada, então
-- não era explorável hoje, mas a proteção era frágil.)
--
-- Correção: as guardas passam a olhar QUEM executa. Um UPDATE vindo do cliente roda como
-- "authenticated"/"anon" e é bloqueado; o mesmo UPDATE feito dentro das funções do fluxo
-- (SECURITY DEFINER, dono = postgres) roda como o dono e é liberado. Não depende de estado de sessão.
--
-- Obs.: os set_config('app.via_fluxo', ...) que restam dentro das funções do fluxo passam a ser
-- inertes (inofensivos). Serão removidos na próxima vez que cada função for reescrita.

create or replace function public.obras_guard_update() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated', 'anon') then
    if new.etapa is distinct from old.etapa
       or new.orcamento_vigente_id is distinct from old.orcamento_vigente_id
       or new.pedido_numero is distinct from old.pedido_numero
       or new.pedido_recebido_em is distinct from old.pedido_recebido_em
       or new.prazo_inicio is distinct from old.prazo_inicio
       or new.inicio_real is distinct from old.inicio_real
       or new.conclusao_real is distinct from old.conclusao_real
       or new.motivo_encerramento is distinct from old.motivo_encerramento
       or new.codigo is distinct from old.codigo then
      raise exception 'Este campo é controlado pelo fluxo da obra. Use a ação correspondente no sistema.'
        using errcode = '42501';
    end if;
  end if;
  new.atualizado_em := now();
  return new;
end $$;

create or replace function public.orcamentos_guard_update() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated', 'anon') then
    if new.status is distinct from old.status or new.enviado_em is distinct from old.enviado_em
       or new.aprovado_em is distinct from old.aprovado_em or new.versao is distinct from old.versao
       or new.obra_id is distinct from old.obra_id or new.tipo is distinct from old.tipo then
      raise exception 'Use as ações do orçamento (enviar, aprovar) para mudar o status.' using errcode = '42501';
    end if;
    if old.status <> 'rascunho' then
      raise exception 'Orçamento já enviado não pode ser editado. Crie uma revisão ou aditivo.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

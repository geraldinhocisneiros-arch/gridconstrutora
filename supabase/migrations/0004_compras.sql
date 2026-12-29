-- =============================================================================
-- Grid Construtora · Fase 2 · COMPRAS
-- Levantamento de materiais, fornecedores, mapa de cotações (mín. 3 por material),
-- aprovação/liberação, frete e conferência de entrega.
--
-- Os marcos cotacoes, compras_liberadas, frete e materiais_entregues passam a ser
-- concluídos AUTOMATICAMENTE por este módulo (não mais à mão).
-- Pagamento a fornecedores NÃO está aqui: é a Fase 4.
-- =============================================================================

create type public.compra_status as enum ('em_cotacao', 'em_aprovacao', 'liberada');

-- ---------- Fornecedores -----------------------------------------------------
create table public.fornecedores (
  id            uuid primary key default gen_random_uuid(),
  razao_social  text not null,
  nome_fantasia text,
  cnpj          text unique,
  tipo          text not null default 'material' check (tipo in ('material', 'frete', 'ambos')),
  contato_nome  text,
  telefone      text,
  email         text,
  cidade        text,
  uf            char(2),
  ativo         boolean not null default true,
  observacoes   text,
  criado_em     timestamptz not null default now(),
  criado_por    uuid references public.perfis (id)
);

-- ---------- Compra da obra (uma por obra) -----------------------------------
create table public.compras (
  obra_id      uuid primary key references public.obras (id) on delete cascade,
  status       public.compra_status not null default 'em_cotacao',
  enviado_por  uuid references public.perfis (id),
  enviado_em   timestamptz,
  liberado_por uuid references public.perfis (id),
  liberado_em  timestamptz,
  criado_em    timestamptz not null default now()
);

-- ---------- Materiais levantados na visita ----------------------------------
create table public.obra_materiais (
  id                          uuid primary key default gen_random_uuid(),
  obra_id                     uuid not null references public.obras (id) on delete cascade,
  ordem                       int not null default 0,
  descricao                   text not null,
  unidade                     text not null default 'un',
  quantidade                  numeric(14,3) not null check (quantidade > 0),
  observacao                  text,
  cotacao_item_escolhido_id   uuid,
  justificativa_escolha       text,
  justificativa_poucas_cotacoes text,
  criado_em                   timestamptz not null default now(),
  criado_por                  uuid references public.perfis (id)
);
create index obra_materiais_obra_idx on public.obra_materiais (obra_id, ordem);

-- ---------- Cotações (uma por fornecedor por obra) --------------------------
create table public.cotacoes (
  id                 uuid primary key default gen_random_uuid(),
  obra_id            uuid not null references public.obras (id) on delete cascade,
  fornecedor_id      uuid not null references public.fornecedores (id),
  prazo_entrega_dias int check (prazo_entrega_dias >= 0),
  condicao_pagamento text,
  validade           date,
  observacao         text,
  criado_em          timestamptz not null default now(),
  criado_por         uuid references public.perfis (id),
  unique (obra_id, fornecedor_id)
);

create table public.cotacao_itens (
  id             uuid primary key default gen_random_uuid(),
  cotacao_id     uuid not null references public.cotacoes (id) on delete cascade,
  material_id    uuid not null references public.obra_materiais (id) on delete cascade,
  preco_unitario numeric(14,2) not null check (preco_unitario > 0),
  unique (cotacao_id, material_id)
);
create index cotacao_itens_material_idx on public.cotacao_itens (material_id);

alter table public.obra_materiais
  add constraint obra_materiais_escolhido_fk
  foreign key (cotacao_item_escolhido_id) references public.cotacao_itens (id) on delete set null;

-- ---------- Frete e recebimento ---------------------------------------------
create table public.fretes (
  id            uuid primary key default gen_random_uuid(),
  obra_id       uuid not null references public.obras (id) on delete cascade,
  fornecedor_id uuid not null references public.fornecedores (id),
  descricao     text,
  origem        text,
  destino       text,
  valor         numeric(14,2) not null check (valor >= 0),
  data_prevista date,
  observacao    text,
  criado_em     timestamptz not null default now(),
  criado_por    uuid references public.perfis (id)
);

create table public.entregas (
  id           uuid primary key default gen_random_uuid(),
  obra_id      uuid not null references public.obras (id) on delete cascade,
  recebido_em  date not null default current_date,
  recebido_por uuid references public.perfis (id),
  nota_fiscal  text,
  observacao   text,
  criado_em    timestamptz not null default now()
);

create table public.entrega_itens (
  id          uuid primary key default gen_random_uuid(),
  entrega_id  uuid not null references public.entregas (id) on delete cascade,
  material_id uuid not null references public.obra_materiais (id) on delete cascade,
  quantidade  numeric(14,3) not null check (quantidade > 0)
);
create index entrega_itens_material_idx on public.entrega_itens (material_id);

-- ---------- Guardas (só valem para o cliente: authenticated/anon) ------------
-- Materiais: só com a obra em preparação e a compra ainda em cotação.
create function public.materiais_guard() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare v_obra uuid := coalesce(new.obra_id, old.obra_id);
begin
  if current_user in ('authenticated', 'anon') then
    if not exists (select 1 from public.obras where id = v_obra and etapa = 'preparacao') then
      raise exception 'Materiais só podem ser alterados com a obra em preparação.' using errcode = '42501';
    end if;
    if exists (select 1 from public.compras where obra_id = v_obra and status <> 'em_cotacao') then
      raise exception 'A compra já foi enviada para aprovação. Peça a devolução para editar.' using errcode = '42501';
    end if;
    if tg_op = 'INSERT' then
      new.cotacao_item_escolhido_id := null;
      new.justificativa_escolha := null;
      new.justificativa_poucas_cotacoes := null;
      new.criado_por := auth.uid();
    elsif tg_op = 'UPDATE' then
      if new.obra_id is distinct from old.obra_id then
        raise exception 'Não é possível mover o material para outra obra.' using errcode = '42501';
      end if;
      if (new.cotacao_item_escolhido_id, new.justificativa_escolha, new.justificativa_poucas_cotacoes)
         is distinct from (old.cotacao_item_escolhido_id, old.justificativa_escolha, old.justificativa_poucas_cotacoes)
         and not public.tem_papel('compras') then
        raise exception 'Somente Compras escolhe o fornecedor e registra justificativas.' using errcode = '42501';
      end if;
      if new.cotacao_item_escolhido_id is not null
         and new.cotacao_item_escolhido_id is distinct from old.cotacao_item_escolhido_id
         and not exists (
           select 1 from public.cotacao_itens ci join public.cotacoes c on c.id = ci.cotacao_id
            where ci.id = new.cotacao_item_escolhido_id and ci.material_id = new.id and c.obra_id = new.obra_id) then
        raise exception 'A cotação escolhida não pertence a este material.' using errcode = '42501';
      end if;
    end if;
  end if;
  return coalesce(new, old);
end $$;
create trigger materiais_guard before insert or update or delete on public.obra_materiais
  for each row execute function public.materiais_guard();

-- Cotações e itens: obra em preparação, compra em cotação, fornecedor de material, item da mesma obra.
create function public.cotacoes_guard() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare v_obra uuid; v_tipo text;
begin
  if current_user in ('authenticated', 'anon') then
    if tg_table_name = 'cotacoes' then
      v_obra := coalesce(new.obra_id, old.obra_id);
    else
      select obra_id into v_obra from public.cotacoes where id = coalesce(new.cotacao_id, old.cotacao_id);
    end if;
    if not exists (select 1 from public.obras where id = v_obra and etapa = 'preparacao') then
      raise exception 'Cotações só podem ser alteradas com a obra em preparação.' using errcode = '42501';
    end if;
    if exists (select 1 from public.compras where obra_id = v_obra and status <> 'em_cotacao') then
      raise exception 'A compra já foi enviada para aprovação. Peça a devolução para editar.' using errcode = '42501';
    end if;
    if tg_table_name = 'cotacoes' and tg_op in ('INSERT', 'UPDATE') then
      select tipo into v_tipo from public.fornecedores where id = new.fornecedor_id;
      if v_tipo is null or v_tipo = 'frete' then
        raise exception 'Este fornecedor não é de material.' using errcode = '42501';
      end if;
      if tg_op = 'UPDATE' and (new.obra_id is distinct from old.obra_id or new.fornecedor_id is distinct from old.fornecedor_id) then
        raise exception 'Não é possível trocar obra ou fornecedor de uma cotação.' using errcode = '42501';
      end if;
      new.criado_por := coalesce(old.criado_por, auth.uid());
    end if;
    if tg_table_name = 'cotacao_itens' and tg_op in ('INSERT', 'UPDATE') then
      if not exists (select 1 from public.obra_materiais where id = new.material_id and obra_id = v_obra) then
        raise exception 'Material não pertence a esta obra.' using errcode = '42501';
      end if;
    end if;
  end if;
  return coalesce(new, old);
end $$;
create trigger cotacoes_guard before insert or update or delete on public.cotacoes
  for each row execute function public.cotacoes_guard();
create trigger cotacao_itens_guard before insert or update or delete on public.cotacao_itens
  for each row execute function public.cotacoes_guard();

-- ---------- Marcos passam a ser do módulo -----------------------------------
update public.marco_regras
   set conclusao_manual = false, modulo = 'Compras'
 where tipo in ('frete', 'materiais_entregues');
update public.marco_regras set modulo = 'Compras' where tipo in ('cotacoes', 'compras_liberadas');

-- Conclusão/dispensa automática de marco (uso interno; nunca exposta à API).
create function public._marco_auto(
  p_obra uuid, p_tipo public.marco_tipo, p_texto text, p_status public.marco_status default 'concluido'
) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.obra_marcos
     set status = p_status, concluido_em = now(), concluido_por = auth.uid(), observacao = p_texto
   where obra_id = p_obra and tipo = p_tipo and status = 'pendente';
  if found then
    perform public.registrar_evento(p_obra,
      case when p_status = 'concluido' then 'marco_concluido' else 'marco_dispensado' end, null, null,
      (select rotulo from public.marco_regras where tipo = p_tipo) || ' — ' || p_texto,
      jsonb_build_object('marco', p_tipo, 'automatico', true));
  end if;
end $$;

-- ---------- Ações do módulo (RPC) -------------------------------------------

-- Análise: o que falta para enviar a compra à aprovação (fonte única da regra).
create function public.analisar_compra(p_obra uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r record; v_pend text[] := '{}'; v_exc int := 0; v_total numeric := 0;
  v_n int; v_min numeric; v_esc numeric; v_visita public.marco_status; v_mats int;
begin
  if not public.tem_papel('compras', 'financeiro') then
    raise exception 'Seu perfil não pode analisar compras.' using errcode = '42501';
  end if;
  select status into v_visita from public.obra_marcos where obra_id = p_obra and tipo = 'visita_tecnica';
  if v_visita is null or v_visita = 'pendente' then
    v_pend := array_append(v_pend, 'Visita técnica ainda não realizada');
  end if;
  select count(*) into v_mats from public.obra_materiais where obra_id = p_obra;
  if v_mats = 0 then v_pend := array_append(v_pend, 'Nenhum material levantado'); end if;

  for r in select m.id, m.descricao, m.quantidade, m.cotacao_item_escolhido_id, m.justificativa_escolha, m.justificativa_poucas_cotacoes
             from public.obra_materiais m where m.obra_id = p_obra order by m.ordem, m.criado_em loop
    select count(distinct c.fornecedor_id), min(ci.preco_unitario) into v_n, v_min
      from public.cotacao_itens ci join public.cotacoes c on c.id = ci.cotacao_id where ci.material_id = r.id;
    if v_n < 3 then
      v_exc := v_exc + 1;
      if length(trim(coalesce(r.justificativa_poucas_cotacoes, ''))) < 10 then
        v_pend := array_append(v_pend, format('"%s": %s cotação(ões); mínimo 3 (ou justifique)', r.descricao, v_n));
      end if;
    end if;
    if r.cotacao_item_escolhido_id is null then
      v_pend := array_append(v_pend, format('"%s": escolha o fornecedor', r.descricao));
    else
      select ci.preco_unitario into v_esc from public.cotacao_itens ci where ci.id = r.cotacao_item_escolhido_id;
      v_total := v_total + r.quantidade * v_esc;
      if v_esc > v_min and length(trim(coalesce(r.justificativa_escolha, ''))) < 10 then
        v_pend := array_append(v_pend, format('"%s": o fornecedor escolhido não é o mais barato; justifique', r.descricao));
      end if;
    end if;
  end loop;
  return jsonb_build_object('pendencias', to_jsonb(v_pend), 'excecoes', v_exc, 'total', v_total);
end $$;

create function public.enviar_compra_aprovacao(p_obra uuid) returns public.compras
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; c public.compras; a jsonb;
begin
  if not public.tem_papel('compras') then
    raise exception 'Somente Compras envia a compra para aprovação.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa <> 'preparacao' then raise exception 'A obra precisa estar em preparação.'; end if;

  insert into public.compras (obra_id) values (p_obra) on conflict (obra_id) do nothing;
  select * into c from public.compras where obra_id = p_obra for update;
  if c.status <> 'em_cotacao' then raise exception 'A compra já foi enviada para aprovação.'; end if;

  a := public.analisar_compra(p_obra);
  if jsonb_array_length(a -> 'pendencias') > 0 then
    raise exception E'Pendências para enviar à aprovação:\n- %',
      (select string_agg(x, E'\n- ') from jsonb_array_elements_text(a -> 'pendencias') x);
  end if;

  update public.compras set status = 'em_aprovacao', enviado_por = auth.uid(), enviado_em = now()
   where obra_id = p_obra returning * into c;
  if (a ->> 'excecoes')::int = 0 then
    perform public._marco_auto(p_obra, 'cotacoes', 'Mínimo de 3 cotações por material atendido');
  end if;
  perform public.registrar_evento(p_obra, 'compra_enviada', ob.etapa, ob.etapa,
    'Compra enviada para aprovação' || case when (a ->> 'excecoes')::int > 0
      then ' (' || (a ->> 'excecoes') || ' material(is) com menos de 3 cotações; só a diretoria libera)' else '' end,
    jsonb_build_object('total', a -> 'total', 'excecoes', a -> 'excecoes'));
  return c;
end $$;

create function public.liberar_compra(p_obra uuid) returns public.compras
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; c public.compras; a jsonb; v_just text; v_papel public.papel := public.papel_atual();
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria libera a compra.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  select * into c from public.compras where obra_id = p_obra for update;
  if not found or c.status <> 'em_aprovacao' then raise exception 'Não há compra aguardando aprovação.'; end if;

  if c.enviado_por = auth.uid() and v_papel <> 'diretoria' then
    raise exception 'Quem enviou a compra não pode liberá-la (separação de funções).' using errcode = '42501';
  end if;
  a := public.analisar_compra(p_obra);
  if jsonb_array_length(a -> 'pendencias') > 0 then
    raise exception 'A compra tem pendências; devolva para Compras corrigir.';
  end if;
  if (a ->> 'excecoes')::int > 0 and v_papel <> 'diretoria' then
    raise exception 'Compra com menos de 3 cotações por material só pode ser liberada pela diretoria.' using errcode = '42501';
  end if;

  update public.compras set status = 'liberada', liberado_por = auth.uid(), liberado_em = now()
   where obra_id = p_obra returning * into c;

  if (a ->> 'excecoes')::int > 0 then
    select string_agg(m.descricao || ': ' || trim(m.justificativa_poucas_cotacoes), '; ') into v_just
      from public.obra_materiais m
     where m.obra_id = p_obra
       and (select count(distinct c2.fornecedor_id) from public.cotacao_itens ci
              join public.cotacoes c2 on c2.id = ci.cotacao_id where ci.material_id = m.id) < 3;
    perform public._marco_auto(p_obra, 'cotacoes', 'Exceção aprovada pela diretoria: ' || v_just, 'dispensado');
  end if;
  perform public._marco_auto(p_obra, 'compras_liberadas', 'Compra liberada');
  perform public.registrar_evento(p_obra, 'compra_liberada', ob.etapa, ob.etapa, 'Compra liberada',
    jsonb_build_object('total', a -> 'total', 'excecoes', a -> 'excecoes'));
  return c;
end $$;

create function public.devolver_compra(p_obra uuid, p_motivo text) returns public.compras
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; c public.compras;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria devolve a compra.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo da devolução (mínimo 10 caracteres).'; end if;
  select * into ob from public.obras where id = p_obra for update;
  select * into c from public.compras where obra_id = p_obra for update;
  if not found or c.status <> 'em_aprovacao' then raise exception 'Não há compra aguardando aprovação.'; end if;

  update public.compras set status = 'em_cotacao', enviado_por = null, enviado_em = null
   where obra_id = p_obra returning * into c;
  -- A conclusão automática das cotações deixa de valer.
  update public.obra_marcos set status = 'pendente', concluido_em = null, concluido_por = null, observacao = null
   where obra_id = p_obra and tipo = 'cotacoes' and status = 'concluido';
  perform public.registrar_evento(p_obra, 'compra_devolvida', ob.etapa, ob.etapa, 'Compra devolvida: ' || trim(p_motivo));
  return c;
end $$;

create function public.contratar_frete(
  p_obra uuid, p_fornecedor uuid, p_valor numeric, p_descricao text default null,
  p_origem text default null, p_destino text default null, p_data_prevista date default null, p_obs text default null
) returns public.fretes
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; c public.compras; f public.fretes; v_tipo text;
begin
  if not public.tem_papel('compras') then
    raise exception 'Somente Compras contrata frete.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then raise exception 'A obra precisa estar em preparação ou execução.'; end if;
  select * into c from public.compras where obra_id = p_obra;
  if not found or c.status <> 'liberada' then raise exception 'A compra precisa estar liberada antes de contratar o frete.'; end if;
  select tipo into v_tipo from public.fornecedores where id = p_fornecedor;
  if v_tipo is null or v_tipo = 'material' then raise exception 'Este fornecedor não é transportador.'; end if;
  if p_valor is null or p_valor < 0 then raise exception 'Informe o valor do frete.'; end if;

  insert into public.fretes (obra_id, fornecedor_id, descricao, origem, destino, valor, data_prevista, observacao, criado_por)
  values (p_obra, p_fornecedor, p_descricao, p_origem, p_destino, p_valor, p_data_prevista, p_obs, auth.uid())
  returning * into f;
  perform public._marco_auto(p_obra, 'frete', 'Frete contratado');
  perform public.registrar_evento(p_obra, 'frete_contratado', ob.etapa, ob.etapa,
    'Frete contratado' || coalesce(' — ' || nullif(trim(p_descricao), ''), ''), jsonb_build_object('frete_id', f.id));
  return f;
end $$;

-- Conferência de entrega na obra. p_itens: [{"material_id": "...", "quantidade": 10}, ...]
create function public.registrar_recebimento(
  p_obra uuid, p_itens jsonb, p_nota_fiscal text default null, p_obs text default null
) returns public.entregas
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; e public.entregas; it jsonb; v_mat uuid; v_qtd numeric; v_frete public.marco_status; v_falta int;
begin
  if not public.tem_papel('compras', 'campo') then
    raise exception 'Seu perfil não pode registrar recebimento.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then raise exception 'A obra precisa estar em preparação ou execução.'; end if;
  if not exists (select 1 from public.compras where obra_id = p_obra and status = 'liberada') then
    raise exception 'A compra ainda não foi liberada.';
  end if;
  select status into v_frete from public.obra_marcos where obra_id = p_obra and tipo = 'frete';
  if v_frete is null or v_frete = 'pendente' then
    raise exception 'Contrate o frete (ou peça à diretoria para dispensá-lo) antes de registrar o recebimento.';
  end if;
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Informe ao menos um item recebido.';
  end if;

  insert into public.entregas (obra_id, recebido_por, nota_fiscal, observacao)
  values (p_obra, auth.uid(), nullif(trim(p_nota_fiscal), ''), nullif(trim(p_obs), '')) returning * into e;

  for it in select * from jsonb_array_elements(p_itens) loop
    v_mat := (it ->> 'material_id')::uuid;
    v_qtd := (it ->> 'quantidade')::numeric;
    if v_qtd is null or v_qtd <= 0 then raise exception 'Quantidade recebida inválida.'; end if;
    if not exists (select 1 from public.obra_materiais where id = v_mat and obra_id = p_obra) then
      raise exception 'Material não pertence a esta obra.';
    end if;
    insert into public.entrega_itens (entrega_id, material_id, quantidade) values (e.id, v_mat, v_qtd);
  end loop;

  select count(*) into v_falta from public.obra_materiais m
   where m.obra_id = p_obra
     and coalesce((select sum(ei.quantidade) from public.entrega_itens ei where ei.material_id = m.id), 0) < m.quantidade;
  if v_falta = 0 then
    perform public._marco_auto(p_obra, 'materiais_entregues', 'Todos os materiais recebidos e conferidos');
  end if;
  perform public.registrar_evento(p_obra, 'recebimento', ob.etapa, ob.etapa,
    'Recebimento registrado' || case when v_falta = 0 then ' (completo)' else ' (faltam ' || v_falta || ' item(ns))' end,
    jsonb_build_object('entrega_id', e.id));
  return e;
end $$;

-- ---------- Views ------------------------------------------------------------
create view public.v_materiais_resumo with (security_invoker = true) as
select m.id as material_id, m.obra_id, m.ordem, m.descricao, m.unidade, m.quantidade,
       coalesce((select sum(ei.quantidade) from public.entrega_itens ei where ei.material_id = m.id), 0) as recebido,
       (select count(distinct c.fornecedor_id) from public.cotacao_itens ci
          join public.cotacoes c on c.id = ci.cotacao_id where ci.material_id = m.id) as qtd_cotacoes,
       (select min(ci.preco_unitario) from public.cotacao_itens ci where ci.material_id = m.id) as menor_preco,
       esc.preco_unitario as preco_escolhido,
       esc.fornecedor_id as fornecedor_escolhido
  from public.obra_materiais m
  left join lateral (
    select ci.preco_unitario, c.fornecedor_id
      from public.cotacao_itens ci join public.cotacoes c on c.id = ci.cotacao_id
     where ci.id = m.cotacao_item_escolhido_id
  ) esc on true;

-- ---------- RLS --------------------------------------------------------------
alter table public.fornecedores    enable row level security;
alter table public.compras         enable row level security;
alter table public.obra_materiais  enable row level security;
alter table public.cotacoes        enable row level security;
alter table public.cotacao_itens   enable row level security;
alter table public.fretes          enable row level security;
alter table public.entregas        enable row level security;
alter table public.entrega_itens   enable row level security;

create policy fornecedores_select on public.fornecedores for select to authenticated
  using (public.tem_papel('compras', 'financeiro'));
create policy fornecedores_write on public.fornecedores for all to authenticated
  using (public.tem_papel('compras')) with check (public.tem_papel('compras'));

create policy compras_select on public.compras for select to authenticated using (public.usuario_ativo());

create policy materiais_select on public.obra_materiais for select to authenticated using (public.usuario_ativo());
create policy materiais_write on public.obra_materiais for all to authenticated
  using (public.tem_papel('campo', 'compras', 'comercial')) with check (public.tem_papel('campo', 'compras', 'comercial'));

create policy cotacoes_select on public.cotacoes for select to authenticated
  using (public.tem_papel('compras', 'financeiro'));
create policy cotacoes_write on public.cotacoes for all to authenticated
  using (public.tem_papel('compras')) with check (public.tem_papel('compras'));
create policy cotacao_itens_select on public.cotacao_itens for select to authenticated
  using (public.tem_papel('compras', 'financeiro'));
create policy cotacao_itens_write on public.cotacao_itens for all to authenticated
  using (public.tem_papel('compras')) with check (public.tem_papel('compras'));

create policy fretes_select on public.fretes for select to authenticated using (public.tem_papel('compras', 'financeiro'));
create policy entregas_select on public.entregas for select to authenticated using (public.usuario_ativo());
create policy entrega_itens_select on public.entrega_itens for select to authenticated using (public.usuario_ativo());

-- ---------- Permissões (novas tabelas/funções recebem grants padrão no Supabase) ----
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete on public.compras, public.fretes, public.entregas, public.entrega_itens from authenticated;

revoke execute on function public._marco_auto(uuid, public.marco_tipo, text, public.marco_status) from public, anon, authenticated;
revoke execute on function public.materiais_guard(), public.cotacoes_guard() from public, anon, authenticated;
revoke execute on function
  public.analisar_compra(uuid), public.enviar_compra_aprovacao(uuid), public.liberar_compra(uuid),
  public.devolver_compra(uuid, text),
  public.contratar_frete(uuid, uuid, numeric, text, text, text, date, text),
  public.registrar_recebimento(uuid, jsonb, text, text)
  from public, anon;
grant execute on function
  public.analisar_compra(uuid), public.enviar_compra_aprovacao(uuid), public.liberar_compra(uuid),
  public.devolver_compra(uuid, text),
  public.contratar_frete(uuid, uuid, numeric, text, text, text, date, text),
  public.registrar_recebimento(uuid, jsonb, text, text)
  to authenticated;

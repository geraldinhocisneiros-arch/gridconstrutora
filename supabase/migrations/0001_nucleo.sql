-- =============================================================================
-- Grid Construtora · Fase 1 · NÚCLEO
-- Clientes, obras, orçamentos/escopo, fluxo com travas, marcos e auditoria.
--
-- Princípio: as regras do fluxo vivem AQUI (banco), não na tela. Quem tentar
-- pular etapa por outro cliente/API também é barrado.
-- =============================================================================

-- ---------- Tipos ------------------------------------------------------------
create type public.papel as enum ('diretoria', 'comercial', 'compras', 'financeiro', 'campo');

create type public.etapa_obra as enum (
  'solicitacao',        -- e-mail/pedido de orçamento recebido
  'orcamento_enviado',  -- orçamento enviado, aguardando aprovação
  'aguardando_pedido',  -- orçamento aprovado, aguardando o pedido (PO) do cliente
  'preparacao',         -- pedido recebido: contagem dos 7 dias (visita, compras, contrato)
  'em_execucao',
  'concluida',          -- obra concluída e aceita pelo cliente
  'faturada',           -- (Fase 3) NF emitida
  'recebida',           -- (Fase 3) paga
  'perdida',            -- cliente não aprovou / não emitiu pedido
  'cancelada'
);

create type public.marco_tipo as enum (
  'visita_tecnica',
  'relatorio_fotografico',
  'cotacoes',
  'compras_liberadas',
  'frete',
  'materiais_entregues',
  'contrato_empreitada',
  'termo_aceite'
);

create type public.marco_status as enum ('pendente', 'concluido', 'dispensado');
create type public.orcamento_status as enum ('rascunho', 'enviado', 'aprovado', 'recusado', 'substituido');
create type public.orcamento_tipo as enum ('original', 'revisao', 'aditivo');

-- ---------- Perfis / permissões ---------------------------------------------
create table public.perfis (
  id        uuid primary key references auth.users (id) on delete cascade,
  nome      text not null,
  papel     public.papel not null default 'campo',
  ativo     boolean not null default false,
  criado_em timestamptz not null default now()
);

-- Funções auxiliares (security definer para não esbarrar na RLS de perfis).
create function public.papel_atual() returns public.papel
language sql stable security definer set search_path = public, pg_temp as $$
  select papel from public.perfis where id = auth.uid() and ativo
$$;

create function public.usuario_ativo() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.perfis where id = auth.uid() and ativo)
$$;

-- A diretoria sempre pode; os demais, só se o papel estiver na lista.
create function public.tem_papel(variadic p public.papel[]) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public.papel_atual() = 'diretoria' or public.papel_atual() = any (p), false)
$$;

-- Todo usuário novo nasce INATIVO (a diretoria ativa e define o papel).
-- Exceção: o primeiro usuário do sistema vira diretoria ativa (bootstrap).
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_primeiro boolean;
begin
  perform pg_advisory_xact_lock(7001);
  select not exists (select 1 from public.perfis) into v_primeiro;
  insert into public.perfis (id, nome, papel, ativo)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'nome', ''), split_part(new.email, '@', 1)),
    case when v_primeiro then 'diretoria'::public.papel else 'campo'::public.papel end,
    v_primeiro
  );
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- Ninguém se rebaixa/desativa sozinho (evita ficar sem diretoria).
create function public.perfis_guard() returns trigger
language plpgsql as $$
begin
  if old.id = auth.uid() and (new.papel is distinct from old.papel or new.ativo is distinct from old.ativo) then
    raise exception 'Você não pode alterar o próprio papel ou desativar a si mesmo.' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger perfis_guard before update on public.perfis
  for each row execute function public.perfis_guard();

-- ---------- Clientes ---------------------------------------------------------
create table public.clientes (
  id                   uuid primary key default gen_random_uuid(),
  razao_social         text not null,
  nome_fantasia        text,
  cnpj                 text unique,
  contato_nome         text,
  contato_email        text,
  contato_telefone     text,
  prazo_pagamento_dias int not null default 60 check (prazo_pagamento_dias > 0),
  observacoes          text,
  criado_em            timestamptz not null default now(),
  criado_por           uuid references public.perfis (id)
);

-- ---------- Obras ------------------------------------------------------------
create sequence public.obra_seq;

create table public.obras (
  id                     uuid primary key default gen_random_uuid(),
  codigo                 text not null unique,
  cliente_id             uuid not null references public.clientes (id),
  titulo                 text not null,
  loja                   text,
  endereco               text,
  cidade                 text,
  uf                     char(2),
  origem                 text not null default 'email',
  solicitacao_texto      text,
  solicitacao_recebida_em timestamptz not null default now(),
  responsavel_id         uuid references public.perfis (id),

  -- Campos controlados pelo fluxo (só mudam via funções abaixo):
  etapa                  public.etapa_obra not null default 'solicitacao',
  orcamento_vigente_id   uuid,
  pedido_numero          text,
  pedido_recebido_em     date,
  prazo_inicio_dias      int not null default 7 check (prazo_inicio_dias > 0),
  prazo_inicio           date,
  inicio_real            date,
  conclusao_real         date,
  motivo_encerramento    text,

  criado_em              timestamptz not null default now(),
  criado_por             uuid references public.perfis (id),
  atualizado_em          timestamptz not null default now()
);
create index obras_etapa_idx on public.obras (etapa);
create index obras_cliente_idx on public.obras (cliente_id);

create function public.obras_before_insert() returns trigger
language plpgsql as $$
begin
  new.codigo := 'OB-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.obra_seq')::text, 4, '0');
  new.criado_por := auth.uid();
  -- Obra sempre nasce como solicitação, sem campos de fluxo preenchidos.
  new.etapa := 'solicitacao';
  new.orcamento_vigente_id := null;
  new.pedido_numero := null;
  new.pedido_recebido_em := null;
  new.prazo_inicio := null;
  new.inicio_real := null;
  new.conclusao_real := null;
  new.motivo_encerramento := null;
  return new;
end $$;
create trigger obras_before_insert before insert on public.obras
  for each row execute function public.obras_before_insert();

create function public.obras_guard_update() returns trigger
language plpgsql as $$
begin
  if current_setting('app.via_fluxo', true) is distinct from 'on' then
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
create trigger obras_guard_update before update on public.obras
  for each row execute function public.obras_guard_update();

-- ---------- Orçamentos e escopo ---------------------------------------------
create table public.orcamentos (
  id          uuid primary key default gen_random_uuid(),
  obra_id     uuid not null references public.obras (id) on delete cascade,
  versao      int  not null,
  tipo        public.orcamento_tipo not null default 'original',
  status      public.orcamento_status not null default 'rascunho',
  observacoes text,
  enviado_em  timestamptz,
  aprovado_em timestamptz,
  criado_em   timestamptz not null default now(),
  criado_por  uuid references public.perfis (id),
  unique (obra_id, versao)
);

alter table public.obras
  add constraint obras_orcamento_vigente_fk
  foreign key (orcamento_vigente_id) references public.orcamentos (id);

create function public.orcamentos_before_insert() returns trigger
language plpgsql as $$
declare v_existe boolean;
begin
  select exists (select 1 from public.orcamentos where obra_id = new.obra_id) into v_existe;
  select coalesce(max(versao), 0) + 1 into new.versao from public.orcamentos where obra_id = new.obra_id;
  if not v_existe then new.tipo := 'original'; end if;
  new.status := 'rascunho';
  new.enviado_em := null;
  new.aprovado_em := null;
  new.criado_por := auth.uid();
  return new;
end $$;
create trigger orcamentos_before_insert before insert on public.orcamentos
  for each row execute function public.orcamentos_before_insert();

create function public.orcamentos_guard_update() returns trigger
language plpgsql as $$
begin
  if current_setting('app.via_fluxo', true) is distinct from 'on' then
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
create trigger orcamentos_guard_update before update on public.orcamentos
  for each row execute function public.orcamentos_guard_update();

-- Escopo: o que todos precisam enxergar (sem valores).
create table public.escopo_itens (
  id           uuid primary key default gen_random_uuid(),
  orcamento_id uuid not null references public.orcamentos (id) on delete cascade,
  ordem        int not null default 0,
  descricao    text not null,
  unidade      text not null default 'un',
  quantidade   numeric(14,3) not null default 1 check (quantidade > 0)
);
create index escopo_itens_orc_idx on public.escopo_itens (orcamento_id);

-- Valores: restritos a diretoria/comercial/financeiro (campo não vê preço nem margem).
create table public.escopo_valores (
  item_id        uuid primary key references public.escopo_itens (id) on delete cascade,
  custo_unitario numeric(14,2) not null default 0 check (custo_unitario >= 0),
  preco_unitario numeric(14,2) not null default 0 check (preco_unitario >= 0)
);

-- Itens/valores só mudam enquanto o orçamento é rascunho.
create function public.escopo_exige_rascunho() returns trigger
language plpgsql as $$
declare v_orc uuid; v_status public.orcamento_status;
begin
  if tg_table_name = 'escopo_itens' then
    v_orc := coalesce(new.orcamento_id, old.orcamento_id);
  else
    select i.orcamento_id into v_orc from public.escopo_itens i where i.id = coalesce(new.item_id, old.item_id);
  end if;
  select status into v_status from public.orcamentos where id = v_orc;
  -- v_status nulo = orçamento sendo apagado em cascata; deixa passar.
  if v_status is not null and v_status <> 'rascunho' then
    raise exception 'Orçamento já enviado não pode ser editado. Crie uma revisão ou aditivo.' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
create trigger escopo_itens_rascunho before insert or update or delete on public.escopo_itens
  for each row execute function public.escopo_exige_rascunho();
create trigger escopo_valores_rascunho before insert or update or delete on public.escopo_valores
  for each row execute function public.escopo_exige_rascunho();

-- ---------- Regras de marcos e transições (dados, não código) ----------------
create table public.marco_regras (
  tipo             public.marco_tipo primary key,
  rotulo           text not null,
  ordem            int not null,
  papeis           public.papel[] not null,           -- quem conclui (diretoria sempre pode)
  depende_de       public.marco_tipo[] not null default '{}',
  exigido_para     text not null check (exigido_para in ('execucao', 'conclusao')),
  conclusao_manual boolean not null default true,     -- false = só o módulo correspondente conclui
  modulo           text                                -- qual módulo assumirá o marco
);

insert into public.marco_regras (tipo, rotulo, ordem, papeis, depende_de, exigido_para, conclusao_manual, modulo) values
  ('visita_tecnica',        'Visita técnica realizada',                1, '{comercial,campo}',  '{}',                      'execucao', true,  null),
  ('relatorio_fotografico', 'Relatório fotográfico da loja',           2, '{comercial,campo}',  '{visita_tecnica}',        'execucao', true,  'Relatório com IA (Fase 5)'),
  ('cotacoes',              'Mínimo de 3 cotações no sistema',         3, '{compras}',          '{visita_tecnica}',        'execucao', false, 'Compras (Fase 2)'),
  ('compras_liberadas',     'Compras liberadas',                       4, '{compras}',          '{cotacoes}',              'execucao', false, 'Compras (Fase 2)'),
  ('frete',                 'Frete contratado (buscar e levar à obra)',5, '{compras}',          '{compras_liberadas}',     'execucao', true,  'Compras (Fase 2)'),
  ('materiais_entregues',   'Materiais entregues na obra',             6, '{compras,campo}',    '{frete}',                 'execucao', true,  'Compras (Fase 2)'),
  ('contrato_empreitada',   'Contrato de empreitada global válido',    7, '{financeiro}',       '{}',                      'execucao', false, 'Terceiros (Fase 4)'),
  ('termo_aceite',          'Termo de aceite assinado pelo cliente',   8, '{comercial,campo}',  '{}',                      'conclusao', true, null);

create table public.etapa_transicoes (
  de                 public.etapa_obra not null,
  para               public.etapa_obra not null,
  papeis             public.papel[] not null,         -- diretoria sempre pode
  exige_justificativa boolean not null default false,
  primary key (de, para)
);

insert into public.etapa_transicoes (de, para, papeis, exige_justificativa) values
  ('aguardando_pedido', 'preparacao',  '{comercial}',     false),
  ('preparacao',        'em_execucao', '{comercial,campo}', false),
  ('em_execucao',       'concluida',   '{comercial,campo}', false),
  ('solicitacao',       'cancelada',   '{comercial}',     true),
  ('orcamento_enviado', 'perdida',     '{comercial}',     true),
  ('aguardando_pedido', 'perdida',     '{comercial}',     true),
  ('preparacao',        'cancelada',   '{}',              true),
  ('em_execucao',       'cancelada',   '{}',              true);

create table public.obra_marcos (
  id            uuid primary key default gen_random_uuid(),
  obra_id       uuid not null references public.obras (id) on delete cascade,
  tipo          public.marco_tipo not null references public.marco_regras (tipo),
  status        public.marco_status not null default 'pendente',
  concluido_em  timestamptz,
  concluido_por uuid references public.perfis (id),
  observacao    text,
  unique (obra_id, tipo)
);

-- ---------- Auditoria (somente leitura para todos; escrita só pelas funções) --
create table public.obra_eventos (
  id      bigint generated always as identity primary key,
  obra_id uuid not null references public.obras (id) on delete cascade,
  em      timestamptz not null default now(),
  por     uuid references public.perfis (id),
  tipo    text not null,
  de      public.etapa_obra,
  para    public.etapa_obra,
  texto   text,
  detalhe jsonb not null default '{}'
);
create index obra_eventos_obra_idx on public.obra_eventos (obra_id, em desc);

create function public.registrar_evento(
  p_obra uuid, p_tipo text, p_de public.etapa_obra, p_para public.etapa_obra,
  p_texto text default null, p_detalhe jsonb default '{}'
) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.obra_eventos (obra_id, por, tipo, de, para, texto, detalhe)
  values (p_obra, auth.uid(), p_tipo, p_de, p_para, p_texto, coalesce(p_detalhe, '{}'));
$$;
revoke execute on function public.registrar_evento from public, anon, authenticated;

-- ---------- Ações do fluxo (RPC) --------------------------------------------

-- Envia um orçamento (rascunho → enviado). Se a obra estava em "solicitação",
-- avança para "orçamento enviado".
create function public.enviar_orcamento(p_orcamento uuid) returns public.orcamentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orcamentos; ob public.obras; v_itens int; v_sem_preco int;
begin
  if not public.tem_papel('comercial') then
    raise exception 'Seu perfil não pode enviar orçamentos.' using errcode = '42501';
  end if;
  select * into o from public.orcamentos where id = p_orcamento for update;
  if not found then raise exception 'Orçamento não encontrado.'; end if;
  if o.status <> 'rascunho' then raise exception 'Só é possível enviar um orçamento em rascunho.'; end if;

  select count(*) into v_itens from public.escopo_itens where orcamento_id = o.id;
  if v_itens = 0 then raise exception 'O orçamento precisa de ao menos 1 item de escopo.'; end if;
  select count(*) into v_sem_preco
    from public.escopo_itens i left join public.escopo_valores v on v.item_id = i.id
   where i.orcamento_id = o.id and coalesce(v.preco_unitario, 0) = 0;
  if v_sem_preco > 0 then
    raise exception '% item(ns) do escopo estão sem preço de venda.', v_sem_preco;
  end if;

  perform set_config('app.via_fluxo', 'on', true);
  -- Nova versão enviada substitui versões anteriores ainda "enviadas" (não aditivos).
  if o.tipo <> 'aditivo' then
    update public.orcamentos set status = 'substituido'
     where obra_id = o.obra_id and id <> o.id and status = 'enviado' and tipo <> 'aditivo';
  end if;
  update public.orcamentos set status = 'enviado', enviado_em = now() where id = o.id returning * into o;

  select * into ob from public.obras where id = o.obra_id for update;
  if ob.etapa = 'solicitacao' then
    update public.obras set etapa = 'orcamento_enviado' where id = ob.id;
    perform public.registrar_evento(ob.id, 'etapa', 'solicitacao', 'orcamento_enviado',
      'Orçamento v' || o.versao || ' enviado', jsonb_build_object('orcamento_id', o.id));
  else
    perform public.registrar_evento(ob.id, 'orcamento_enviado', ob.etapa, ob.etapa,
      o.tipo || ' v' || o.versao || ' enviado', jsonb_build_object('orcamento_id', o.id));
  end if;
  return o;
end $$;

-- Aprova um orçamento enviado (cliente aprovou). Se a obra estava "orçamento
-- enviado", avança para "aguardando pedido".
create function public.aprovar_orcamento(p_orcamento uuid) returns public.orcamentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orcamentos; ob public.obras;
begin
  if not public.tem_papel('comercial') then
    raise exception 'Seu perfil não pode aprovar orçamentos.' using errcode = '42501';
  end if;
  select * into o from public.orcamentos where id = p_orcamento for update;
  if not found then raise exception 'Orçamento não encontrado.'; end if;
  if o.status <> 'enviado' then raise exception 'Só é possível aprovar um orçamento já enviado.'; end if;

  select * into ob from public.obras where id = o.obra_id for update;
  if ob.etapa in ('perdida', 'cancelada', 'faturada', 'recebida') then
    raise exception 'A obra está encerrada (%).', ob.etapa;
  end if;

  perform set_config('app.via_fluxo', 'on', true);
  if o.tipo <> 'aditivo' then
    update public.orcamentos set status = 'substituido'
     where obra_id = o.obra_id and id <> o.id and status = 'aprovado' and tipo <> 'aditivo';
  end if;
  update public.orcamentos set status = 'aprovado', aprovado_em = now() where id = o.id returning * into o;
  if o.tipo <> 'aditivo' then
    update public.obras set orcamento_vigente_id = o.id where id = ob.id;
  end if;

  if ob.etapa = 'orcamento_enviado' and o.tipo <> 'aditivo' then
    update public.obras set etapa = 'aguardando_pedido' where id = ob.id;
    perform public.registrar_evento(ob.id, 'etapa', 'orcamento_enviado', 'aguardando_pedido',
      'Orçamento v' || o.versao || ' aprovado pelo cliente', jsonb_build_object('orcamento_id', o.id));
  else
    perform public.registrar_evento(ob.id, 'orcamento_aprovado', ob.etapa, ob.etapa,
      o.tipo || ' v' || o.versao || ' aprovado', jsonb_build_object('orcamento_id', o.id));
  end if;
  return o;
end $$;

create function public.recusar_orcamento(p_orcamento uuid, p_motivo text) returns public.orcamentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orcamentos;
begin
  if not public.tem_papel('comercial') then
    raise exception 'Seu perfil não pode recusar orçamentos.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 5 then raise exception 'Informe o motivo da recusa.'; end if;
  select * into o from public.orcamentos where id = p_orcamento for update;
  if not found then raise exception 'Orçamento não encontrado.'; end if;
  if o.status <> 'enviado' then raise exception 'Só é possível recusar um orçamento enviado.'; end if;
  perform set_config('app.via_fluxo', 'on', true);
  update public.orcamentos set status = 'recusado', observacoes = coalesce(observacoes || E'\n', '') || 'Recusado: ' || p_motivo
   where id = o.id returning * into o;
  perform public.registrar_evento(o.obra_id, 'orcamento_recusado', null, null,
    o.tipo || ' v' || o.versao || ' recusado: ' || p_motivo, jsonb_build_object('orcamento_id', o.id));
  return o;
end $$;

-- Cria nova versão (revisão copia o escopo vigente; aditivo começa vazio).
create function public.nova_versao_orcamento(p_obra uuid, p_tipo public.orcamento_tipo) returns public.orcamentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orcamentos; v_base uuid; v_novo_item uuid; r record;
begin
  if not public.tem_papel('comercial') then
    raise exception 'Seu perfil não pode criar orçamentos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.obras where id = p_obra) then raise exception 'Obra não encontrada.'; end if;
  if exists (select 1 from public.orcamentos where obra_id = p_obra and status = 'rascunho') then
    raise exception 'Já existe um orçamento em rascunho nesta obra. Conclua ou envie antes de criar outro.';
  end if;

  perform set_config('app.via_fluxo', 'on', true);
  insert into public.orcamentos (obra_id, tipo) values (p_obra, p_tipo) returning * into o;

  if p_tipo = 'revisao' then
    select id into v_base from public.orcamentos
     where obra_id = p_obra and tipo <> 'aditivo' and status in ('aprovado', 'enviado', 'recusado') and id <> o.id
     order by versao desc limit 1;
    if v_base is not null then
      for r in
        select i.descricao, i.unidade, i.quantidade, i.ordem, v.custo_unitario, v.preco_unitario
          from public.escopo_itens i left join public.escopo_valores v on v.item_id = i.id
         where i.orcamento_id = v_base order by i.ordem
      loop
        insert into public.escopo_itens (orcamento_id, ordem, descricao, unidade, quantidade)
        values (o.id, r.ordem, r.descricao, r.unidade, r.quantidade) returning id into v_novo_item;
        if public.tem_papel('comercial', 'financeiro') then
          insert into public.escopo_valores (item_id, custo_unitario, preco_unitario)
          values (v_novo_item, coalesce(r.custo_unitario, 0), coalesce(r.preco_unitario, 0));
        end if;
      end loop;
    end if;
  end if;
  return o;
end $$;

-- Ações que mudam a etapa da obra (travas centrais).
create function public.avancar_etapa(
  p_obra uuid, p_para public.etapa_obra, p_justificativa text default null, p_dados jsonb default '{}'
) returns public.obras
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  ob public.obras; t public.etapa_transicoes; v_papel public.papel := public.papel_atual();
  v_pend text[]; v_pedido text; v_data date; v_inicio date; v_atraso int := 0;
begin
  if v_papel is null then raise exception 'Usuário sem acesso.' using errcode = '42501'; end if;

  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;

  if p_para in ('orcamento_enviado', 'aguardando_pedido') then
    raise exception 'Esta etapa avança ao enviar/aprovar o orçamento.';
  end if;
  select * into t from public.etapa_transicoes where de = ob.etapa and para = p_para;
  if not found then
    raise exception 'Não é possível ir de "%" para "%".', ob.etapa, p_para;
  end if;
  if not (v_papel = 'diretoria' or v_papel = any (t.papeis)) then
    raise exception 'Seu perfil (%) não pode executar esta ação.', v_papel using errcode = '42501';
  end if;
  if t.exige_justificativa and length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'Informe uma justificativa (mínimo 10 caracteres).';
  end if;

  perform set_config('app.via_fluxo', 'on', true);

  if ob.etapa = 'aguardando_pedido' and p_para = 'preparacao' then
    -- TRAVA: sem número do pedido do cliente, não se avança (nem se compra).
    v_pedido := nullif(trim(coalesce(p_dados ->> 'pedido_numero', '')), '');
    if v_pedido is null then raise exception 'Informe o número do pedido do cliente.'; end if;
    v_data := coalesce(nullif(p_dados ->> 'pedido_recebido_em', '')::date, current_date);
    if ob.orcamento_vigente_id is null then raise exception 'A obra não tem orçamento aprovado.'; end if;

    update public.obras
       set etapa = 'preparacao', pedido_numero = v_pedido, pedido_recebido_em = v_data,
           prazo_inicio = v_data + prazo_inicio_dias
     where id = ob.id;
    insert into public.obra_marcos (obra_id, tipo) select ob.id, tipo from public.marco_regras;

  elsif ob.etapa = 'preparacao' and p_para = 'em_execucao' then
    -- TRAVA: todos os marcos exigidos para a execução concluídos ou dispensados.
    select array_agg(r.rotulo order by r.ordem) into v_pend
      from public.obra_marcos m join public.marco_regras r on r.tipo = m.tipo
     where m.obra_id = ob.id and r.exigido_para = 'execucao' and m.status = 'pendente';
    if v_pend is not null then
      raise exception 'Pendências para iniciar a obra: %', array_to_string(v_pend, '; ');
    end if;
    v_inicio := coalesce(nullif(p_dados ->> 'inicio_real', '')::date, current_date);
    v_atraso := greatest(v_inicio - ob.prazo_inicio, 0);
    update public.obras set etapa = 'em_execucao', inicio_real = v_inicio where id = ob.id;

  elsif ob.etapa = 'em_execucao' and p_para = 'concluida' then
    -- TRAVA: sem termo de aceite do cliente não conclui (e portanto não fatura).
    select array_agg(r.rotulo order by r.ordem) into v_pend
      from public.obra_marcos m join public.marco_regras r on r.tipo = m.tipo
     where m.obra_id = ob.id and r.exigido_para = 'conclusao' and m.status = 'pendente';
    if v_pend is not null then
      raise exception 'Pendências para concluir a obra: %', array_to_string(v_pend, '; ');
    end if;
    update public.obras
       set etapa = 'concluida', conclusao_real = coalesce(nullif(p_dados ->> 'conclusao_real', '')::date, current_date)
     where id = ob.id;

  else
    -- perdida / cancelada
    update public.obras set etapa = p_para, motivo_encerramento = trim(p_justificativa) where id = ob.id;
  end if;

  perform public.registrar_evento(ob.id, 'etapa', ob.etapa, p_para, nullif(trim(coalesce(p_justificativa, '')), ''),
    case when v_atraso > 0 then jsonb_build_object('atraso_dias', v_atraso) else '{}'::jsonb end);

  select * into ob from public.obras where id = p_obra;
  return ob;
end $$;

create function public.concluir_marco(p_obra uuid, p_tipo public.marco_tipo, p_observacao text default null)
returns public.obra_marcos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; r public.marco_regras; m public.obra_marcos; v_papel public.papel := public.papel_atual(); v_dep text;
begin
  if v_papel is null then raise exception 'Usuário sem acesso.' using errcode = '42501'; end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  select * into r from public.marco_regras where tipo = p_tipo;

  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'Marcos só podem ser concluídos com a obra em preparação ou execução.';
  end if;
  if r.exigido_para = 'conclusao' and ob.etapa <> 'em_execucao' then
    raise exception '"%" só pode ser registrado com a obra em execução.', r.rotulo;
  end if;
  if not (v_papel = 'diretoria' or v_papel = any (r.papeis)) then
    raise exception 'Seu perfil (%) não pode concluir "%".', v_papel, r.rotulo using errcode = '42501';
  end if;
  if not r.conclusao_manual then
    raise exception '"%" é concluído automaticamente pelo módulo %. Para seguir sem ele, a diretoria deve dispensar com justificativa.',
      r.rotulo, coalesce(r.modulo, 'correspondente');
  end if;

  select string_agg(rr.rotulo, '; ') into v_dep
    from public.obra_marcos mm join public.marco_regras rr on rr.tipo = mm.tipo
   where mm.obra_id = ob.id and mm.tipo = any (r.depende_de) and mm.status = 'pendente';
  if v_dep is not null then raise exception 'Antes é preciso concluir: %', v_dep; end if;

  perform set_config('app.via_fluxo', 'on', true);
  update public.obra_marcos
     set status = 'concluido', concluido_em = now(), concluido_por = auth.uid(), observacao = nullif(trim(p_observacao), '')
   where obra_id = ob.id and tipo = p_tipo and status = 'pendente'
   returning * into m;
  if not found then raise exception 'Este marco já foi concluído ou dispensado.'; end if;

  perform public.registrar_evento(ob.id, 'marco_concluido', ob.etapa, ob.etapa, r.rotulo,
    jsonb_build_object('marco', p_tipo));
  return m;
end $$;

-- Dispensa de marco: SOMENTE diretoria, sempre com justificativa (fica auditado).
create function public.dispensar_marco(p_obra uuid, p_tipo public.marco_tipo, p_justificativa text)
returns public.obra_marcos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; r public.marco_regras; m public.obra_marcos;
begin
  if public.papel_atual() is distinct from 'diretoria' then
    raise exception 'Somente a diretoria pode dispensar uma etapa.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'Informe a justificativa da dispensa (mínimo 10 caracteres).';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'Marcos só podem ser dispensados com a obra em preparação ou execução.';
  end if;
  select * into r from public.marco_regras where tipo = p_tipo;

  perform set_config('app.via_fluxo', 'on', true);
  update public.obra_marcos
     set status = 'dispensado', concluido_em = now(), concluido_por = auth.uid(), observacao = trim(p_justificativa)
   where obra_id = ob.id and tipo = p_tipo and status = 'pendente'
   returning * into m;
  if not found then raise exception 'Este marco já foi concluído ou dispensado.'; end if;

  perform public.registrar_evento(ob.id, 'marco_dispensado', ob.etapa, ob.etapa,
    r.rotulo || ' — dispensado: ' || trim(p_justificativa), jsonb_build_object('marco', p_tipo));
  return m;
end $$;

-- Execução só para quem está logado (nunca anon).
revoke execute on function
  public.enviar_orcamento(uuid), public.aprovar_orcamento(uuid), public.recusar_orcamento(uuid, text),
  public.nova_versao_orcamento(uuid, public.orcamento_tipo),
  public.avancar_etapa(uuid, public.etapa_obra, text, jsonb),
  public.concluir_marco(uuid, public.marco_tipo, text), public.dispensar_marco(uuid, public.marco_tipo, text),
  public.papel_atual(), public.usuario_ativo(), public.tem_papel(public.papel[])
  from public, anon;
grant execute on function
  public.enviar_orcamento(uuid), public.aprovar_orcamento(uuid), public.recusar_orcamento(uuid, text),
  public.nova_versao_orcamento(uuid, public.orcamento_tipo),
  public.avancar_etapa(uuid, public.etapa_obra, text, jsonb),
  public.concluir_marco(uuid, public.marco_tipo, text), public.dispensar_marco(uuid, public.marco_tipo, text),
  public.papel_atual(), public.usuario_ativo(), public.tem_papel(public.papel[])
  to authenticated;

-- ---------- Views ------------------------------------------------------------
create view public.v_orcamento_totais with (security_invoker = true) as
select o.id as orcamento_id, o.obra_id, o.status, o.tipo,
       sum(i.quantidade * v.preco_unitario) as total_preco,
       sum(i.quantidade * v.custo_unitario) as total_custo
  from public.orcamentos o
  left join public.escopo_itens i on i.orcamento_id = o.id
  left join public.escopo_valores v on v.item_id = i.id
 group by o.id;

create view public.v_obras_painel with (security_invoker = true) as
select ob.id, ob.codigo, ob.titulo, ob.loja, ob.cidade, ob.uf, ob.etapa, ob.cliente_id,
       coalesce(c.nome_fantasia, c.razao_social) as cliente_nome,
       ob.pedido_numero, ob.pedido_recebido_em, ob.prazo_inicio, ob.inicio_real, ob.conclusao_real,
       ob.solicitacao_recebida_em, ob.responsavel_id,
       (ob.prazo_inicio - current_date) as dias_para_inicio,
       case
         when ob.etapa <> 'preparacao' then null
         when ob.prazo_inicio < current_date then 'atrasada'
         when ob.prazo_inicio - current_date <= 2 then 'critica'
         else 'no_prazo'
       end as situacao_prazo,
       (select count(*) from public.obra_marcos m join public.marco_regras r on r.tipo = m.tipo
         where m.obra_id = ob.id and r.exigido_para = 'execucao' and m.status = 'pendente') as marcos_pendentes,
       ap.total_preco as valor_aprovado,
       case when ap.total_preco > 0
            then round((1 - ap.total_custo / ap.total_preco) * 100, 1) end as margem_prevista_pct
  from public.obras ob
  join public.clientes c on c.id = ob.cliente_id
  left join lateral (
    select sum(t.total_preco) as total_preco, sum(t.total_custo) as total_custo
      from public.v_orcamento_totais t where t.obra_id = ob.id and t.status = 'aprovado'
  ) ap on true;

-- ---------- RLS ---------------------------------------------------------------
alter table public.perfis            enable row level security;
alter table public.clientes          enable row level security;
alter table public.obras             enable row level security;
alter table public.orcamentos        enable row level security;
alter table public.escopo_itens      enable row level security;
alter table public.escopo_valores    enable row level security;
alter table public.marco_regras      enable row level security;
alter table public.etapa_transicoes  enable row level security;
alter table public.obra_marcos       enable row level security;
alter table public.obra_eventos      enable row level security;

-- perfis: ativos veem colegas; cada um sempre vê o próprio (para saber que está inativo);
-- só a diretoria altera.
create policy perfis_select on public.perfis for select to authenticated
  using (id = auth.uid() or public.usuario_ativo());
create policy perfis_update on public.perfis for update to authenticated
  using (public.papel_atual() = 'diretoria') with check (public.papel_atual() = 'diretoria');

-- clientes
create policy clientes_select on public.clientes for select to authenticated using (public.usuario_ativo());
create policy clientes_insert on public.clientes for insert to authenticated
  with check (public.tem_papel('comercial', 'financeiro'));
create policy clientes_update on public.clientes for update to authenticated
  using (public.tem_papel('comercial', 'financeiro')) with check (public.tem_papel('comercial', 'financeiro'));

-- obras: todos os ativos enxergam (o escopo é de conhecimento geral); comercial cria/edita dados cadastrais.
create policy obras_select on public.obras for select to authenticated using (public.usuario_ativo());
create policy obras_insert on public.obras for insert to authenticated with check (public.tem_papel('comercial'));
create policy obras_update on public.obras for update to authenticated
  using (public.tem_papel('comercial')) with check (public.tem_papel('comercial'));

-- orçamentos e escopo: todos leem; comercial escreve (status só via RPC, itens só em rascunho).
create policy orcamentos_select on public.orcamentos for select to authenticated using (public.usuario_ativo());
create policy orcamentos_insert on public.orcamentos for insert to authenticated with check (public.tem_papel('comercial'));
create policy orcamentos_update on public.orcamentos for update to authenticated
  using (public.tem_papel('comercial')) with check (public.tem_papel('comercial'));
create policy orcamentos_delete on public.orcamentos for delete to authenticated
  using (public.tem_papel('comercial') and status = 'rascunho');

create policy escopo_itens_select on public.escopo_itens for select to authenticated using (public.usuario_ativo());
create policy escopo_itens_write on public.escopo_itens for all to authenticated
  using (public.tem_papel('comercial')) with check (public.tem_papel('comercial'));

-- valores (custo/preço/margem): campo e compras NÃO enxergam.
create policy escopo_valores_select on public.escopo_valores for select to authenticated
  using (public.tem_papel('comercial', 'financeiro'));
create policy escopo_valores_write on public.escopo_valores for all to authenticated
  using (public.tem_papel('comercial')) with check (public.tem_papel('comercial'));

-- regras: leitura para todos os ativos; ninguém altera pela API.
create policy marco_regras_select on public.marco_regras for select to authenticated using (public.usuario_ativo());
create policy etapa_transicoes_select on public.etapa_transicoes for select to authenticated using (public.usuario_ativo());

-- marcos e eventos: somente leitura pela API (escrita só pelas funções acima).
create policy obra_marcos_select on public.obra_marcos for select to authenticated using (public.usuario_ativo());
create policy obra_eventos_select on public.obra_eventos for select to authenticated using (public.usuario_ativo());

-- Nada para o papel anônimo.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
-- Usuários logados: sem DELETE em tabelas de auditoria/regras e sem escrita direta em marcos.
revoke insert, update, delete on public.obra_marcos, public.obra_eventos, public.marco_regras, public.etapa_transicoes from authenticated;
revoke delete on public.obras, public.clientes, public.perfis from authenticated;
revoke insert, delete on public.perfis from authenticated;

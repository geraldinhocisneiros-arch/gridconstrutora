-- =============================================================================
-- Fase 4 · Terceiros (empreitada) e caixa de obra
-- Contrato válido → avanço medido pelo campo (sem valores) → pagamento limitado ao avanço,
-- solicitado por uma pessoa e aprovado por outra. Caixa de obra como livro-razão imutável.
-- Toda escrita passa por RPC (security definer). Campo nunca vê valor de contrato.
-- =============================================================================

create type public.contrato_status as enum ('rascunho', 'vigente', 'encerrado', 'rescindido');

create table public.terceiros (
  id            uuid primary key default gen_random_uuid(),
  nome          text not null,
  documento     text unique,                       -- CPF/CNPJ só com dígitos
  tipo          text not null default 'pj' check (tipo in ('pf', 'pj')),
  contato_nome  text,
  telefone      text,
  email         text,
  chave_pix     text,
  cidade        text,
  uf            char(2),
  ativo         boolean not null default true,
  observacoes   text,
  criado_em     timestamptz not null default now(),
  criado_por    uuid references public.perfis (id)
);

create table public.contratos (
  id                   uuid primary key default gen_random_uuid(),
  obra_id              uuid not null references public.obras (id),
  terceiro_id          uuid not null references public.terceiros (id),
  objeto               text not null,
  valor_global         numeric(14,2) not null check (valor_global > 0),
  adiantamento_max_pct numeric(5,2) not null default 20 check (adiantamento_max_pct between 0 and 100),
  vigencia_inicio      date not null,
  vigencia_fim         date not null,
  status               public.contrato_status not null default 'rascunho',
  assinado_em          date,
  docs_conferidos      boolean not null default false,
  ativado_por          uuid references public.perfis (id),
  ativado_em           timestamptz,
  encerrado_em         timestamptz,
  motivo_encerramento  text,
  criado_em            timestamptz not null default now(),
  criado_por           uuid references public.perfis (id),
  check (vigencia_fim >= vigencia_inicio)
);
create index contratos_obra_idx on public.contratos (obra_id);

create table public.avancos_contrato (
  id             uuid primary key default gen_random_uuid(),
  contrato_id    uuid not null references public.contratos (id) on delete cascade,
  avanco_pct     numeric(5,2) not null check (avanco_pct between 0 and 100),
  data           date not null default current_date,
  observacao     text,
  registrado_por uuid references public.perfis (id),
  criado_em      timestamptz not null default now()
);
create index avancos_contrato_idx on public.avancos_contrato (contrato_id, avanco_pct desc);

create table public.pagamentos_terceiros (
  id               uuid primary key default gen_random_uuid(),
  contrato_id      uuid not null references public.contratos (id),
  obra_id          uuid not null references public.obras (id),
  tipo             text not null check (tipo in ('adiantamento', 'medicao')),
  valor            numeric(14,2) not null check (valor > 0),
  descricao        text not null,
  status           text not null default 'solicitado' check (status in ('solicitado', 'aprovado', 'pago', 'cancelado')),
  solicitado_por   uuid references public.perfis (id),
  solicitado_em    timestamptz not null default now(),
  aprovado_por     uuid references public.perfis (id),
  aprovado_em      timestamptz,
  pago_por         uuid references public.perfis (id),
  data_pagamento   date,
  forma            text,
  comprovante      text,
  cancelado_motivo text
);
create index pagamentos_terceiros_contrato_idx on public.pagamentos_terceiros (contrato_id, status);

create table public.caixa_movimentos (
  id              uuid primary key default gen_random_uuid(),
  obra_id         uuid not null references public.obras (id),
  tipo            text not null check (tipo in ('aporte', 'despesa', 'devolucao')),
  categoria       text check (categoria in ('alimentacao', 'hospedagem', 'passagem', 'ferramenta', 'material_avulso', 'combustivel', 'outros')),
  valor           numeric(14,2) not null check (valor > 0),
  data            date not null default current_date,
  descricao       text not null,
  comprovante     text,
  justificativa   text,                             -- despesa sem comprovante
  status          text not null default 'lancada' check (status in ('lancada', 'conferida', 'glosada')),
  responsavel_id  uuid references public.perfis (id),   -- quem recebeu o aporte
  conferido_por   uuid references public.perfis (id),
  conferido_em    timestamptz,
  motivo_glosa    text,
  registrado_por  uuid references public.perfis (id),
  criado_em       timestamptz not null default now(),
  check (tipo <> 'despesa' or categoria is not null)
);
create index caixa_movimentos_obra_idx on public.caixa_movimentos (obra_id, data);

-- ---------- Auxiliares internos -----------------------------------------------
create function public._avanco_atual(p_contrato uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(max(avanco_pct), 0) from public.avancos_contrato where contrato_id = p_contrato
$$;

create function public._pagamentos_ativos(p_contrato uuid, p_tipo text default null) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(valor), 0) from public.pagamentos_terceiros
   where contrato_id = p_contrato and status in ('solicitado', 'aprovado', 'pago') and (p_tipo is null or tipo = p_tipo)
$$;

create function public._saldo_caixa(p_obra uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(case when tipo = 'aporte' then valor
                           when tipo = 'devolucao' then -valor
                           when tipo = 'despesa' and status <> 'glosada' then -valor
                           else 0 end), 0)
    from public.caixa_movimentos where obra_id = p_obra
$$;

-- ---------- Contratos ---------------------------------------------------------
create function public.criar_contrato(
  p_obra uuid, p_terceiro uuid, p_objeto text, p_valor numeric, p_adiant_pct numeric,
  p_inicio date, p_fim date
) returns public.contratos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; t public.terceiros; c public.contratos;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria cria contrato.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'Contratos só podem ser criados com a obra em preparação ou execução.';
  end if;
  select * into t from public.terceiros where id = p_terceiro;
  if not found or not t.ativo then raise exception 'Terceiro não encontrado ou inativo.'; end if;
  if length(trim(coalesce(p_objeto, ''))) < 10 then raise exception 'Descreva o objeto do contrato (mínimo 10 caracteres).'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor global do contrato.'; end if;
  if p_adiant_pct is null or p_adiant_pct < 0 or p_adiant_pct > 100 then raise exception 'Percentual de adiantamento inválido (0 a 100).'; end if;
  if p_inicio is null or p_fim is null or p_fim < p_inicio then raise exception 'Vigência inválida.'; end if;
  insert into public.contratos (obra_id, terceiro_id, objeto, valor_global, adiantamento_max_pct, vigencia_inicio, vigencia_fim, criado_por)
  values (p_obra, p_terceiro, trim(p_objeto), p_valor, p_adiant_pct, p_inicio, p_fim, auth.uid()) returning * into c;
  perform public.registrar_evento(p_obra, 'contrato_criado', null, null,
    'Contrato com ' || t.nome || ' criado (rascunho)', jsonb_build_object('contrato_id', c.id, 'valor', p_valor));
  return c;
end $$;

create function public.descartar_contrato(p_contrato uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria descarta contrato.' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'rascunho' then raise exception 'Só rascunhos podem ser descartados. Contratos vigentes são encerrados ou rescindidos.'; end if;
  delete from public.contratos where id = p_contrato;
  perform public.registrar_evento(c.obra_id, 'contrato_descartado', null, null, 'Rascunho de contrato descartado');
end $$;

create function public.ativar_contrato(p_contrato uuid, p_assinado_em date, p_docs_conferidos boolean) returns public.contratos
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; t public.terceiros;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria ativa contrato.' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'rascunho' then raise exception 'Este contrato já foi ativado ou encerrado.'; end if;
  if p_assinado_em is null or p_assinado_em > current_date then raise exception 'Informe a data de assinatura (não pode ser futura).'; end if;
  if not coalesce(p_docs_conferidos, false) then
    raise exception 'Confirme a conferência dos documentos do terceiro (identificação, certidões, seguro) antes de ativar.';
  end if;
  if c.vigencia_fim < current_date then raise exception 'A vigência do contrato já terminou (%).', to_char(c.vigencia_fim, 'DD/MM/YYYY'); end if;
  update public.contratos
     set status = 'vigente', assinado_em = p_assinado_em, docs_conferidos = true, ativado_por = auth.uid(), ativado_em = now()
   where id = p_contrato returning * into c;
  select * into t from public.terceiros where id = c.terceiro_id;
  perform public._marco_auto(c.obra_id, 'contrato_empreitada', 'Contrato vigente com ' || t.nome);
  perform public.registrar_evento(c.obra_id, 'contrato_ativado', null, null,
    'Contrato com ' || t.nome || ' ativado', jsonb_build_object('contrato_id', c.id));
  return c;
end $$;

create function public.aditar_contrato(p_contrato uuid, p_novo_valor numeric, p_motivo text) returns public.contratos
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; v_antigo numeric;
begin
  if public.papel_atual() <> 'diretoria' then
    raise exception 'Somente a Diretoria altera o valor de um contrato vigente.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo do aditivo (mínimo 10 caracteres).'; end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'vigente' then raise exception 'Só contratos vigentes recebem aditivo.'; end if;
  if p_novo_valor is null or p_novo_valor <= 0 then raise exception 'Informe o novo valor.'; end if;
  if p_novo_valor < public._pagamentos_ativos(p_contrato) then
    raise exception 'O novo valor não pode ser menor que os pagamentos já solicitados/pagos (R$ %).',
      to_char(public._pagamentos_ativos(p_contrato), 'FM999G999G990D00');
  end if;
  v_antigo := c.valor_global;
  update public.contratos set valor_global = p_novo_valor where id = p_contrato returning * into c;
  perform public.registrar_evento(c.obra_id, 'contrato_aditivo', null, null,
    'Aditivo de contrato: R$ ' || to_char(v_antigo, 'FM999G999G990D00') || ' → R$ ' || to_char(p_novo_valor, 'FM999G999G990D00') || ' (' || trim(p_motivo) || ')',
    jsonb_build_object('contrato_id', c.id, 'de', v_antigo, 'para', p_novo_valor));
  return c;
end $$;

create function public.registrar_avanco(p_contrato uuid, p_pct numeric, p_obs text default null) returns public.avancos_contrato
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; a public.avancos_contrato; v_ult numeric;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial registra o avanço (quem paga não mede).' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'vigente' then raise exception 'O contrato não está vigente.'; end if;
  v_ult := public._avanco_atual(p_contrato);
  if p_pct is null or p_pct <= v_ult or p_pct > 100 then
    raise exception 'O avanço acumulado deve ser maior que o último (% %%) e no máximo 100.', v_ult;
  end if;
  insert into public.avancos_contrato (contrato_id, avanco_pct, observacao, registrado_por)
  values (p_contrato, p_pct, nullif(trim(p_obs), ''), auth.uid()) returning * into a;
  perform public.registrar_evento(c.obra_id, 'avanco_contrato', null, null,
    'Avanço do contrato: ' || p_pct || '%' || coalesce(' — ' || nullif(trim(p_obs), ''), ''),
    jsonb_build_object('contrato_id', c.id, 'avanco', p_pct));
  return a;
end $$;

create function public.encerrar_contrato(p_contrato uuid, p_obs text default null) returns public.contratos
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; v_pago numeric;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria encerra contrato.' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'vigente' then raise exception 'O contrato não está vigente.'; end if;
  if public._avanco_atual(p_contrato) < 100 then raise exception 'O avanço ainda não chegou a 100%%.'; end if;
  if exists (select 1 from public.pagamentos_terceiros where contrato_id = p_contrato and status in ('solicitado', 'aprovado')) then
    raise exception 'Há pagamentos pendentes (solicitados ou aprovados, ainda não pagos).';
  end if;
  select coalesce(sum(valor), 0) into v_pago from public.pagamentos_terceiros where contrato_id = p_contrato and status = 'pago';
  if v_pago < c.valor_global - 0.005 then
    raise exception 'Falta pagar R$ %. Pague o saldo ou peça à diretoria um aditivo reduzindo o valor.',
      to_char(c.valor_global - v_pago, 'FM999G999G990D00');
  end if;
  update public.contratos set status = 'encerrado', encerrado_em = now(), motivo_encerramento = nullif(trim(p_obs), '')
   where id = p_contrato returning * into c;
  perform public.registrar_evento(c.obra_id, 'contrato_encerrado', null, null, 'Contrato encerrado (concluído e quitado)',
    jsonb_build_object('contrato_id', c.id));
  return c;
end $$;

create function public.rescindir_contrato(p_contrato uuid, p_motivo text) returns public.contratos
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; ob public.obras;
begin
  if public.papel_atual() <> 'diretoria' then
    raise exception 'Somente a Diretoria rescinde contrato.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'vigente' then raise exception 'O contrato não está vigente.'; end if;
  if exists (select 1 from public.pagamentos_terceiros where contrato_id = p_contrato and status in ('solicitado', 'aprovado')) then
    raise exception 'Cancele antes os pagamentos pendentes deste contrato.';
  end if;
  update public.contratos set status = 'rescindido', encerrado_em = now(), motivo_encerramento = trim(p_motivo)
   where id = p_contrato returning * into c;
  select * into ob from public.obras where id = c.obra_id for update;
  if ob.etapa = 'preparacao' and not exists (
       select 1 from public.contratos where obra_id = c.obra_id and status in ('vigente', 'encerrado')) then
    update public.obra_marcos set status = 'pendente', concluido_em = null, concluido_por = null, observacao = null
     where obra_id = c.obra_id and tipo = 'contrato_empreitada' and status = 'concluido';
  end if;
  perform public.registrar_evento(c.obra_id, 'contrato_rescindido', null, null, 'Contrato rescindido: ' || trim(p_motivo),
    jsonb_build_object('contrato_id', c.id));
  return c;
end $$;

-- ---------- Pagamentos a terceiros --------------------------------------------
create function public.solicitar_pagamento_terceiro(
  p_contrato uuid, p_tipo text, p_valor numeric, p_descricao text
) returns public.pagamentos_terceiros
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contratos; ob public.obras; p public.pagamentos_terceiros; v_ativos numeric; v_av numeric;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria solicita pagamento.' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p_contrato for update;
  if not found then raise exception 'Contrato não encontrado.'; end if;
  if c.status <> 'vigente' then raise exception 'O contrato não está vigente.'; end if;
  select * into ob from public.obras where id = c.obra_id;
  if ob.etapa not in ('preparacao', 'em_execucao', 'concluida') then raise exception 'A obra não está em uma etapa que permita pagamentos.'; end if;
  if p_tipo not in ('adiantamento', 'medicao') then raise exception 'Tipo de pagamento inválido.'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor.'; end if;
  if length(trim(coalesce(p_descricao, ''))) < 5 then raise exception 'Descreva o pagamento (mínimo 5 caracteres).'; end if;

  v_ativos := public._pagamentos_ativos(p_contrato);
  if v_ativos + p_valor > c.valor_global + 0.005 then
    raise exception 'O pagamento ultrapassa o valor do contrato (R$ %). Já solicitado/pago: R$ %.',
      to_char(c.valor_global, 'FM999G999G990D00'), to_char(v_ativos, 'FM999G999G990D00');
  end if;
  if p_tipo = 'adiantamento' then
    if public._pagamentos_ativos(p_contrato, 'adiantamento') + p_valor > c.valor_global * c.adiantamento_max_pct / 100 + 0.005 then
      raise exception 'Adiantamentos passariam do limite do contrato (% %% = R$ %).',
        c.adiantamento_max_pct, to_char(c.valor_global * c.adiantamento_max_pct / 100, 'FM999G999G990D00');
    end if;
  else
    v_av := public._avanco_atual(p_contrato);
    if v_av <= 0 then raise exception 'Nenhum avanço medido ainda. O Campo precisa registrar o avanço antes de qualquer medição.'; end if;
    if v_ativos + p_valor > c.valor_global * v_av / 100 + 0.005 then
      raise exception 'O pagamento passa do que o avanço medido (% %%) permite: no máximo R$ % no total do contrato (já solicitado/pago: R$ %).',
        v_av, to_char(c.valor_global * v_av / 100, 'FM999G999G990D00'), to_char(v_ativos, 'FM999G999G990D00');
    end if;
  end if;
  insert into public.pagamentos_terceiros (contrato_id, obra_id, tipo, valor, descricao, solicitado_por)
  values (p_contrato, c.obra_id, p_tipo, p_valor, trim(p_descricao), auth.uid()) returning * into p;
  perform public.registrar_evento(c.obra_id, 'pagamento_terceiro', null, null,
    'Pagamento solicitado (' || p_tipo || '): R$ ' || to_char(p_valor, 'FM999G999G990D00'),
    jsonb_build_object('pagamento_id', p.id, 'contrato_id', c.id));
  return p;
end $$;

create function public.aprovar_pagamento_terceiro(p_pagamento uuid) returns public.pagamentos_terceiros
language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.pagamentos_terceiros; c public.contratos;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria aprova pagamento.' using errcode = '42501';
  end if;
  select * into p from public.pagamentos_terceiros where id = p_pagamento for update;
  if not found then raise exception 'Pagamento não encontrado.'; end if;
  if p.status <> 'solicitado' then raise exception 'O pagamento não está aguardando aprovação.'; end if;
  if p.solicitado_por = auth.uid() and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem solicitou o pagamento não pode aprová-lo (separação de funções).' using errcode = '42501';
  end if;
  select * into c from public.contratos where id = p.contrato_id;
  if c.status <> 'vigente' then raise exception 'O contrato não está mais vigente.'; end if;
  update public.pagamentos_terceiros set status = 'aprovado', aprovado_por = auth.uid(), aprovado_em = now()
   where id = p_pagamento returning * into p;
  perform public.registrar_evento(p.obra_id, 'pagamento_terceiro', null, null,
    'Pagamento aprovado: R$ ' || to_char(p.valor, 'FM999G999G990D00'), jsonb_build_object('pagamento_id', p.id));
  return p;
end $$;

create function public.registrar_pagamento_terceiro(
  p_pagamento uuid, p_data date, p_forma text, p_comprovante text
) returns public.pagamentos_terceiros
language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.pagamentos_terceiros;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria registra pagamento.' using errcode = '42501';
  end if;
  select * into p from public.pagamentos_terceiros where id = p_pagamento for update;
  if not found then raise exception 'Pagamento não encontrado.'; end if;
  if p.status <> 'aprovado' then raise exception 'O pagamento precisa estar aprovado antes de ser baixado.'; end if;
  if p_data is null or p_data > current_date then raise exception 'Data de pagamento inválida (não pode ser futura).'; end if;
  if length(trim(coalesce(p_forma, ''))) = 0 then raise exception 'Informe a forma de pagamento (PIX, TED…).'; end if;
  if length(trim(coalesce(p_comprovante, ''))) = 0 then raise exception 'Informe o comprovante (nº da transação ou referência).'; end if;
  update public.pagamentos_terceiros
     set status = 'pago', pago_por = auth.uid(), data_pagamento = p_data, forma = trim(p_forma), comprovante = trim(p_comprovante)
   where id = p_pagamento returning * into p;
  perform public.registrar_evento(p.obra_id, 'pagamento_terceiro', null, null,
    'Pagamento a terceiro efetuado: R$ ' || to_char(p.valor, 'FM999G999G990D00'), jsonb_build_object('pagamento_id', p.id));
  return p;
end $$;

create function public.cancelar_pagamento_terceiro(p_pagamento uuid, p_motivo text) returns public.pagamentos_terceiros
language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.pagamentos_terceiros;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria cancela pagamento.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into p from public.pagamentos_terceiros where id = p_pagamento for update;
  if not found then raise exception 'Pagamento não encontrado.'; end if;
  if p.status not in ('solicitado', 'aprovado') then raise exception 'Só pagamentos ainda não efetuados podem ser cancelados.'; end if;
  update public.pagamentos_terceiros set status = 'cancelado', cancelado_motivo = trim(p_motivo)
   where id = p_pagamento returning * into p;
  perform public.registrar_evento(p.obra_id, 'pagamento_terceiro', null, null,
    'Pagamento cancelado: ' || trim(p_motivo), jsonb_build_object('pagamento_id', p.id));
  return p;
end $$;

-- ---------- Caixa de obra -----------------------------------------------------
create function public.aportar_caixa(p_obra uuid, p_valor numeric, p_responsavel uuid, p_descricao text) returns public.caixa_movimentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; m public.caixa_movimentos; resp public.perfis;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria faz aporte no caixa.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao', 'concluida') then raise exception 'A obra não está em uma etapa que permita caixa.'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor do aporte.'; end if;
  select * into resp from public.perfis where id = p_responsavel and ativo;
  if not found then raise exception 'Informe um responsável ativo pelo caixa.'; end if;
  if length(trim(coalesce(p_descricao, ''))) < 3 then raise exception 'Descreva o aporte.'; end if;
  insert into public.caixa_movimentos (obra_id, tipo, valor, descricao, responsavel_id, registrado_por)
  values (p_obra, 'aporte', p_valor, trim(p_descricao), p_responsavel, auth.uid()) returning * into m;
  perform public.registrar_evento(p_obra, 'caixa', null, null,
    'Aporte no caixa: R$ ' || to_char(p_valor, 'FM999G999G990D00') || ' (responsável ' || resp.nome || ')',
    jsonb_build_object('movimento_id', m.id));
  return m;
end $$;

create function public.registrar_despesa_caixa(
  p_obra uuid, p_categoria text, p_valor numeric, p_data date, p_descricao text,
  p_comprovante text default null, p_justificativa text default null
) returns public.caixa_movimentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; m public.caixa_movimentos; v_saldo numeric;
begin
  if not public.tem_papel('campo', 'compras', 'financeiro') then
    raise exception 'Seu perfil não pode lançar despesa no caixa.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao', 'concluida') then raise exception 'A obra não está em uma etapa que permita caixa.'; end if;
  if p_categoria not in ('alimentacao', 'hospedagem', 'passagem', 'ferramenta', 'material_avulso', 'combustivel', 'outros') then
    raise exception 'Categoria inválida.';
  end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor.'; end if;
  if p_data is null or p_data > current_date then raise exception 'Data inválida (não pode ser futura).'; end if;
  if length(trim(coalesce(p_descricao, ''))) < 5 then raise exception 'Descreva a despesa (mínimo 5 caracteres).'; end if;
  if length(trim(coalesce(p_comprovante, ''))) = 0 and length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'Informe o comprovante (nº da nota/recibo) ou justifique a falta (mínimo 10 caracteres).';
  end if;
  v_saldo := public._saldo_caixa(p_obra);
  if p_valor > v_saldo + 0.005 then
    raise exception 'Saldo do caixa insuficiente (R$ %). Peça um novo aporte ao Financeiro.', to_char(v_saldo, 'FM999G999G990D00');
  end if;
  insert into public.caixa_movimentos (obra_id, tipo, categoria, valor, data, descricao, comprovante, justificativa, registrado_por)
  values (p_obra, 'despesa', p_categoria, p_valor, p_data, trim(p_descricao), nullif(trim(p_comprovante), ''),
          nullif(trim(p_justificativa), ''), auth.uid()) returning * into m;
  perform public.registrar_evento(p_obra, 'caixa', null, null,
    'Despesa no caixa (' || p_categoria || '): R$ ' || to_char(p_valor, 'FM999G999G990D00') ||
      case when m.comprovante is null then ' — SEM comprovante' else '' end,
    jsonb_build_object('movimento_id', m.id));
  return m;
end $$;

create function public.conferir_despesa_caixa(p_mov uuid, p_aceitar boolean, p_motivo text default null) returns public.caixa_movimentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.caixa_movimentos;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria confere despesas.' using errcode = '42501';
  end if;
  select * into m from public.caixa_movimentos where id = p_mov for update;
  if not found or m.tipo <> 'despesa' then raise exception 'Despesa não encontrada.'; end if;
  if m.status <> 'lancada' then raise exception 'Esta despesa já foi conferida.'; end if;
  if m.registrado_por = auth.uid() and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem lançou a despesa não pode conferi-la (separação de funções).' using errcode = '42501';
  end if;
  if not p_aceitar and length(trim(coalesce(p_motivo, ''))) < 10 then
    raise exception 'Para glosar, informe o motivo (mínimo 10 caracteres).';
  end if;
  update public.caixa_movimentos
     set status = case when p_aceitar then 'conferida' else 'glosada' end, conferido_por = auth.uid(), conferido_em = now(),
         motivo_glosa = case when p_aceitar then null else trim(p_motivo) end
   where id = p_mov returning * into m;
  perform public.registrar_evento(m.obra_id, 'caixa', null, null,
    case when p_aceitar then 'Despesa conferida: R$ ' else 'Despesa GLOSADA (' || trim(p_motivo) || '): R$ ' end || to_char(m.valor, 'FM999G999G990D00'),
    jsonb_build_object('movimento_id', m.id));
  return m;
end $$;

create function public.devolver_saldo_caixa(p_obra uuid, p_valor numeric, p_obs text default null) returns public.caixa_movimentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.caixa_movimentos; v_saldo numeric;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria registra devolução.' using errcode = '42501';
  end if;
  perform 1 from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  v_saldo := public._saldo_caixa(p_obra);
  if p_valor is null or p_valor <= 0 or p_valor > v_saldo + 0.005 then
    raise exception 'Valor inválido: o saldo do caixa é R$ %.', to_char(v_saldo, 'FM999G999G990D00');
  end if;
  insert into public.caixa_movimentos (obra_id, tipo, valor, descricao, registrado_por)
  values (p_obra, 'devolucao', p_valor, coalesce(nullif(trim(p_obs), ''), 'Devolução de saldo'), auth.uid()) returning * into m;
  perform public.registrar_evento(p_obra, 'caixa', null, null,
    'Devolução de saldo do caixa: R$ ' || to_char(p_valor, 'FM999G999G990D00'), jsonb_build_object('movimento_id', m.id));
  return m;
end $$;

-- ---------- Leituras com controle de papel -------------------------------------
-- Campo vê o contrato sem valores: terceiro, objeto, situação e avanço.
create function public.contratos_campo(p_obra uuid)
returns table (id uuid, terceiro text, objeto text, status public.contrato_status, avanco numeric, vigencia_fim date)
language sql stable security definer set search_path = public, pg_temp as $$
  select c.id, t.nome, c.objeto, c.status, public._avanco_atual(c.id), c.vigencia_fim
    from public.contratos c join public.terceiros t on t.id = c.terceiro_id
   where c.obra_id = p_obra and public.usuario_ativo() and c.status <> 'rascunho'
   order by c.criado_em
$$;

-- Custo comprometido × orçado (compras liberadas + fretes + contratos + caixa).
create function public.custos_obra(p_obra uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_orc_custo numeric; v_orc_preco numeric; v_compras numeric; v_frete numeric; v_contr numeric; v_contr_pago numeric;
        v_contr_aprov numeric; v_caixa_gasto numeric; v_caixa_saldo numeric; v_comp numeric;
begin
  if not public.tem_papel('financeiro', 'comercial') then
    raise exception 'Seu perfil não pode ver custos.' using errcode = '42501';
  end if;
  select coalesce(sum(total_custo), 0), coalesce(sum(total_preco), 0) into v_orc_custo, v_orc_preco
    from public.v_orcamento_totais where obra_id = p_obra and status = 'aprovado';
  select coalesce(sum(m.quantidade * ci.preco_unitario), 0) into v_compras
    from public.obra_materiais m
    join public.cotacao_itens ci on ci.id = m.cotacao_item_escolhido_id
    join public.compras c on c.obra_id = m.obra_id and c.status = 'liberada'
   where m.obra_id = p_obra;
  select coalesce(sum(valor), 0) into v_frete from public.fretes where obra_id = p_obra;
  select coalesce(sum(valor_global), 0) into v_contr from public.contratos where obra_id = p_obra and status in ('vigente', 'encerrado');
  select coalesce(sum(valor), 0) into v_contr_pago from public.pagamentos_terceiros where obra_id = p_obra and status = 'pago';
  select coalesce(sum(valor), 0) into v_contr_aprov from public.pagamentos_terceiros where obra_id = p_obra and status = 'aprovado';
  select coalesce(sum(valor), 0) into v_caixa_gasto from public.caixa_movimentos where obra_id = p_obra and tipo = 'despesa' and status <> 'glosada';
  v_caixa_saldo := public._saldo_caixa(p_obra);
  v_comp := v_compras + v_frete + v_contr + v_caixa_gasto;
  return jsonb_build_object(
    'orcado_custo', v_orc_custo, 'orcado_preco', v_orc_preco,
    'compras', v_compras, 'frete', v_frete, 'contratos', v_contr, 'contratos_pago', v_contr_pago,
    'contratos_aprovado_a_pagar', v_contr_aprov, 'caixa_gasto', v_caixa_gasto, 'caixa_saldo', v_caixa_saldo,
    'comprometido', v_comp, 'saldo_orcado', v_orc_custo - v_comp,
    'margem_prevista', case when v_orc_preco > 0 then round((v_orc_preco - v_comp) / v_orc_preco * 100, 1) end);
end $$;

-- ---------- RLS e permissões ---------------------------------------------------
alter table public.terceiros            enable row level security;
alter table public.contratos            enable row level security;
alter table public.avancos_contrato     enable row level security;
alter table public.pagamentos_terceiros enable row level security;
alter table public.caixa_movimentos     enable row level security;

create policy terceiros_select on public.terceiros for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy terceiros_write  on public.terceiros for all to authenticated
  using (public.tem_papel('financeiro')) with check (public.tem_papel('financeiro'));
create policy contratos_select on public.contratos for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy avancos_select   on public.avancos_contrato for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy pag_terceiros_select on public.pagamentos_terceiros for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy caixa_select on public.caixa_movimentos for select to authenticated using (public.tem_papel('financeiro', 'comercial', 'campo', 'compras'));

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete on public.contratos, public.avancos_contrato, public.pagamentos_terceiros, public.caixa_movimentos from authenticated;

revoke execute on function public._avanco_atual(uuid), public._pagamentos_ativos(uuid, text), public._saldo_caixa(uuid)
  from public, anon, authenticated;
revoke execute on function
  public.criar_contrato(uuid, uuid, text, numeric, numeric, date, date),
  public.descartar_contrato(uuid),
  public.ativar_contrato(uuid, date, boolean),
  public.aditar_contrato(uuid, numeric, text),
  public.registrar_avanco(uuid, numeric, text),
  public.encerrar_contrato(uuid, text),
  public.rescindir_contrato(uuid, text),
  public.solicitar_pagamento_terceiro(uuid, text, numeric, text),
  public.aprovar_pagamento_terceiro(uuid),
  public.registrar_pagamento_terceiro(uuid, date, text, text),
  public.cancelar_pagamento_terceiro(uuid, text),
  public.aportar_caixa(uuid, numeric, uuid, text),
  public.registrar_despesa_caixa(uuid, text, numeric, date, text, text, text),
  public.conferir_despesa_caixa(uuid, boolean, text),
  public.devolver_saldo_caixa(uuid, numeric, text),
  public.contratos_campo(uuid),
  public.custos_obra(uuid)
  from public, anon;
grant execute on function
  public.criar_contrato(uuid, uuid, text, numeric, numeric, date, date),
  public.descartar_contrato(uuid),
  public.ativar_contrato(uuid, date, boolean),
  public.aditar_contrato(uuid, numeric, text),
  public.registrar_avanco(uuid, numeric, text),
  public.encerrar_contrato(uuid, text),
  public.rescindir_contrato(uuid, text),
  public.solicitar_pagamento_terceiro(uuid, text, numeric, text),
  public.aprovar_pagamento_terceiro(uuid),
  public.registrar_pagamento_terceiro(uuid, date, text, text),
  public.cancelar_pagamento_terceiro(uuid, text),
  public.aportar_caixa(uuid, numeric, uuid, text),
  public.registrar_despesa_caixa(uuid, text, numeric, date, text, text, text),
  public.conferir_despesa_caixa(uuid, boolean, text),
  public.devolver_saldo_caixa(uuid, numeric, text),
  public.contratos_campo(uuid),
  public.custos_obra(uuid)
  to authenticated;

update public.marco_regras set modulo = 'Terceiros' where tipo = 'contrato_empreitada';

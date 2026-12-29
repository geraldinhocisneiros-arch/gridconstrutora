-- =============================================================================
-- Fase 3 · Recebimento
-- NF (registrada, não emitida aqui) → portal do cliente → antecipação (decidir em 7 dias)
-- → pagamento em até 60 dias (prazo do cliente) com retenções esperadas × aplicadas.
-- Toda escrita passa por RPC (security definer); ninguém grava direto nas tabelas.
-- Visível só para financeiro, comercial e diretoria. Campo/compras não veem valores.
-- =============================================================================

create type public.nf_status as enum ('emitida', 'no_portal', 'quitada', 'cancelada');
create type public.retencao_tipo as enum ('iss', 'inss', 'irrf', 'pis', 'cofins', 'csll', 'outras');
create type public.antecipacao_status as enum ('pendente', 'solicitada', 'realizada', 'dispensada');

create table public.notas_fiscais (
  id                uuid primary key default gen_random_uuid(),
  obra_id           uuid not null references public.obras (id),
  numero            text not null unique,
  emissao           date not null,
  valor_bruto       numeric(14,2) not null check (valor_bruto > 0),
  vencimento        date not null,
  status            public.nf_status not null default 'emitida',
  portal_em         date,
  portal_protocolo  text,
  observacao        text,
  cancelada_motivo  text,
  criado_em         timestamptz not null default now(),
  criado_por        uuid references public.perfis (id),
  check (vencimento >= emissao)
);
create index notas_fiscais_obra_idx on public.notas_fiscais (obra_id);
create index notas_fiscais_status_idx on public.notas_fiscais (status, vencimento);

create table public.nf_retencoes (
  id              uuid primary key default gen_random_uuid(),
  nf_id           uuid not null references public.notas_fiscais (id) on delete cascade,
  tipo            public.retencao_tipo not null,
  valor_esperado  numeric(14,2) not null default 0 check (valor_esperado >= 0),
  valor_aplicado  numeric(14,2) check (valor_aplicado >= 0),   -- preenchido no pagamento
  unique (nf_id, tipo)
);

create table public.nf_antecipacoes (
  nf_id          uuid primary key references public.notas_fiscais (id) on delete cascade,
  status         public.antecipacao_status not null default 'pendente',
  prazo          date not null,                 -- emissão + 7 dias
  instituicao    text,
  solicitada_em  date,
  realizada_em   date,
  valor_base     numeric(14,2),                 -- bruto − retenções esperadas
  valor_liquido  numeric(14,2),                 -- o que entrou no caixa
  custo          numeric(14,2),                 -- base − líquido
  justificativa  text,
  decidido_por   uuid references public.perfis (id)
);

create table public.nf_pagamentos (
  nf_id               uuid primary key references public.notas_fiscais (id) on delete cascade,
  data_pagamento      date not null,
  valor_recebido      numeric(14,2) not null check (valor_recebido >= 0),
  retencoes_aplicadas numeric(14,2) not null default 0,
  diferenca           numeric(14,2) not null default 0,   -- bruto − retenções aplicadas − recebido
  justificativa       text,
  registrado_por      uuid references public.perfis (id),
  criado_em           timestamptz not null default now()
);

-- ---------- Funções internas ---------------------------------------------------
create function public._valor_aprovado(p_obra uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(total_preco), 0) from public.v_orcamento_totais where obra_id = p_obra and status = 'aprovado'
$$;

-- Obra vira "recebida" quando tudo foi faturado e todas as NFs ativas estão quitadas.
create function public._atualizar_etapa_recebimento(p_obra uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; v_abertas int; v_ativas int; v_faturado numeric;
begin
  select * into ob from public.obras where id = p_obra for update;
  if ob.etapa <> 'faturada' then return; end if;
  select count(*) filter (where status in ('emitida', 'no_portal')), count(*), coalesce(sum(valor_bruto), 0)
    into v_abertas, v_ativas, v_faturado
    from public.notas_fiscais where obra_id = p_obra and status <> 'cancelada';
  if v_ativas > 0 and v_abertas = 0 and v_faturado >= public._valor_aprovado(p_obra) - 0.005 then
    update public.obras set etapa = 'recebida' where id = p_obra;
    perform public.registrar_evento(p_obra, 'etapa', 'faturada', 'recebida', 'Todas as NFs quitadas');
  end if;
end $$;

-- ---------- Registrar NF -------------------------------------------------------
create function public.registrar_nota_fiscal(
  p_obra uuid, p_numero text, p_emissao date, p_valor numeric,
  p_retencoes jsonb default '[]', p_vencimento date default null, p_obs text default null
) returns public.notas_fiscais
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  ob public.obras; cli public.clientes; nf public.notas_fiscais; r jsonb;
  v_tipo public.retencao_tipo; v_val numeric; v_ret numeric := 0; v_tipos text[] := '{}';
  v_aprovado numeric; v_ja numeric; v_venc date;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria registra nota fiscal.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('concluida', 'faturada') then
    raise exception 'A NF só pode ser registrada com a obra concluída (termo de aceite assinado).';
  end if;
  if length(trim(coalesce(p_numero, ''))) = 0 then raise exception 'Informe o número da NF.'; end if;
  if p_emissao is null or p_emissao > current_date then raise exception 'Data de emissão inválida (não pode ser futura).'; end if;
  if ob.conclusao_real is not null and p_emissao < ob.conclusao_real then
    raise exception 'A NF não pode ser anterior à conclusão da obra (%).', to_char(ob.conclusao_real, 'DD/MM/YYYY');
  end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor da NF.'; end if;

  v_aprovado := public._valor_aprovado(p_obra);
  select coalesce(sum(valor_bruto), 0) into v_ja from public.notas_fiscais where obra_id = p_obra and status <> 'cancelada';
  if v_ja + p_valor > v_aprovado + 0.005 then
    raise exception 'O faturamento (R$ %) passaria do valor aprovado (R$ %). Para cobrar mais, crie um aditivo aprovado.',
      to_char(v_ja + p_valor, 'FM999G999G990D00'), to_char(v_aprovado, 'FM999G999G990D00');
  end if;

  if p_retencoes is null or jsonb_typeof(p_retencoes) <> 'array' then raise exception 'Retenções em formato inválido.'; end if;
  for r in select * from jsonb_array_elements(p_retencoes) loop
    v_tipo := (r ->> 'tipo')::public.retencao_tipo;
    v_val := coalesce((r ->> 'valor')::numeric, 0);
    if v_val < 0 then raise exception 'Valor de retenção inválido.'; end if;
    if v_tipo::text = any (v_tipos) then raise exception 'Retenção "%" informada mais de uma vez.', v_tipo; end if;
    v_tipos := array_append(v_tipos, v_tipo::text);
    v_ret := v_ret + v_val;
  end loop;
  if v_ret >= p_valor then raise exception 'As retenções não podem ser iguais ou maiores que o valor da NF.'; end if;

  select * into cli from public.clientes where id = ob.cliente_id;
  v_venc := coalesce(p_vencimento, p_emissao + cli.prazo_pagamento_dias);
  if v_venc < p_emissao then raise exception 'O vencimento não pode ser anterior à emissão.'; end if;

  begin
    insert into public.notas_fiscais (obra_id, numero, emissao, valor_bruto, vencimento, observacao, criado_por)
    values (p_obra, trim(p_numero), p_emissao, p_valor, v_venc, nullif(trim(p_obs), ''), auth.uid())
    returning * into nf;
  exception when unique_violation then
    raise exception 'Já existe uma NF com o número %.', trim(p_numero);
  end;

  for r in select * from jsonb_array_elements(p_retencoes) loop
    insert into public.nf_retencoes (nf_id, tipo, valor_esperado)
    values (nf.id, (r ->> 'tipo')::public.retencao_tipo, coalesce((r ->> 'valor')::numeric, 0));
  end loop;
  insert into public.nf_antecipacoes (nf_id, prazo) values (nf.id, p_emissao + 7);

  if ob.etapa = 'concluida' then
    update public.obras set etapa = 'faturada' where id = p_obra;
    perform public.registrar_evento(p_obra, 'etapa', 'concluida', 'faturada', 'NF ' || nf.numero || ' registrada');
  end if;
  perform public.registrar_evento(p_obra, 'nf_registrada', null, null,
    'NF ' || nf.numero || ' registrada, vencimento ' || to_char(v_venc, 'DD/MM/YYYY'),
    jsonb_build_object('nf_id', nf.id, 'valor', p_valor, 'retencoes_esperadas', v_ret,
                       'faturado', v_ja + p_valor, 'aprovado', v_aprovado));
  return nf;
end $$;

-- ---------- Portal e vencimento ------------------------------------------------
create function public.lancar_nf_portal(
  p_nf uuid, p_data date default current_date, p_protocolo text default null,
  p_novo_vencimento date default null, p_motivo text default null
) returns public.notas_fiscais
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria atualiza a NF.' using errcode = '42501';
  end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status <> 'emitida' then raise exception 'Esta NF já foi lançada no portal ou encerrada.'; end if;
  if p_data is null or p_data < nf.emissao or p_data > current_date then
    raise exception 'Data de lançamento inválida (entre a emissão e hoje).';
  end if;
  if p_novo_vencimento is not null and p_novo_vencimento <> nf.vencimento then
    if length(trim(coalesce(p_motivo, ''))) < 10 then
      raise exception 'Para alterar o vencimento informe o motivo (mínimo 10 caracteres).';
    end if;
    if p_novo_vencimento < nf.emissao then raise exception 'O vencimento não pode ser anterior à emissão.'; end if;
    update public.notas_fiscais set vencimento = p_novo_vencimento where id = p_nf;
  end if;
  update public.notas_fiscais
     set status = 'no_portal', portal_em = p_data, portal_protocolo = nullif(trim(p_protocolo), '')
   where id = p_nf returning * into nf;
  perform public.registrar_evento(nf.obra_id, 'nf_portal', null, null,
    'NF ' || nf.numero || ' lançada no portal do cliente (vencimento ' || to_char(nf.vencimento, 'DD/MM/YYYY') || ')',
    jsonb_build_object('nf_id', nf.id, 'vencimento', nf.vencimento));
  return nf;
end $$;

create function public.ajustar_vencimento(p_nf uuid, p_novo date, p_motivo text) returns public.notas_fiscais
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais; v_antigo date;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria ajusta o vencimento.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status not in ('emitida', 'no_portal') then raise exception 'Só NFs em aberto podem ter o vencimento ajustado.'; end if;
  if p_novo is null or p_novo < nf.emissao then raise exception 'O vencimento não pode ser anterior à emissão.'; end if;
  v_antigo := nf.vencimento;
  update public.notas_fiscais set vencimento = p_novo where id = p_nf returning * into nf;
  perform public.registrar_evento(nf.obra_id, 'nf_vencimento', null, null,
    'NF ' || nf.numero || ': vencimento ' || to_char(v_antigo, 'DD/MM/YYYY') || ' → ' || to_char(p_novo, 'DD/MM/YYYY') || ' (' || trim(p_motivo) || ')',
    jsonb_build_object('nf_id', nf.id, 'de', v_antigo, 'para', p_novo));
  return nf;
end $$;

-- ---------- Antecipação --------------------------------------------------------
create function public.solicitar_antecipacao(p_nf uuid, p_instituicao text) returns public.nf_antecipacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais; a public.nf_antecipacoes;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria solicita antecipação.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_instituicao, ''))) = 0 then raise exception 'Informe a instituição (banco/FIDC).'; end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status not in ('emitida', 'no_portal') then raise exception 'A NF não está em aberto.'; end if;
  select * into a from public.nf_antecipacoes where nf_id = p_nf for update;
  if a.status <> 'pendente' then raise exception 'A antecipação desta NF já está "%".', a.status; end if;
  update public.nf_antecipacoes set status = 'solicitada', instituicao = trim(p_instituicao), solicitada_em = current_date,
         decidido_por = auth.uid()
   where nf_id = p_nf returning * into a;
  perform public.registrar_evento(nf.obra_id, 'antecipacao', null, null,
    'NF ' || nf.numero || ': antecipação solicitada a ' || trim(p_instituicao), jsonb_build_object('nf_id', nf.id));
  return a;
end $$;

create function public.concluir_antecipacao(p_nf uuid, p_data date, p_valor_liquido numeric) returns public.nf_antecipacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais; a public.nf_antecipacoes; v_base numeric;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria conclui a antecipação.' using errcode = '42501';
  end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status not in ('emitida', 'no_portal') then raise exception 'A NF não está em aberto.'; end if;
  select * into a from public.nf_antecipacoes where nf_id = p_nf for update;
  if a.status <> 'solicitada' then raise exception 'Solicite a antecipação antes de concluí-la.'; end if;
  if p_data is null or p_data < nf.emissao or p_data > current_date then raise exception 'Data inválida (entre a emissão e hoje).'; end if;
  select nf.valor_bruto - coalesce(sum(valor_esperado), 0) into v_base from public.nf_retencoes where nf_id = p_nf;
  if p_valor_liquido is null or p_valor_liquido <= 0 or p_valor_liquido > v_base then
    raise exception 'O valor líquido deve ser maior que zero e não pode passar de R$ % (NF menos retenções).',
      to_char(v_base, 'FM999G999G990D00');
  end if;
  update public.nf_antecipacoes
     set status = 'realizada', realizada_em = p_data, valor_base = v_base, valor_liquido = p_valor_liquido,
         custo = v_base - p_valor_liquido, decidido_por = auth.uid()
   where nf_id = p_nf returning * into a;
  perform public.registrar_evento(nf.obra_id, 'antecipacao', null, null,
    'NF ' || nf.numero || ': antecipada, custo R$ ' || to_char(a.custo, 'FM999G999G990D00'),
    jsonb_build_object('nf_id', nf.id, 'custo', a.custo, 'liquido', a.valor_liquido));
  return a;
end $$;

create function public.dispensar_antecipacao(p_nf uuid, p_justificativa text) returns public.nf_antecipacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais; a public.nf_antecipacoes;
begin
  if public.papel_atual() <> 'diretoria' then
    raise exception 'Somente a Diretoria pode dispensar a antecipação.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_justificativa, ''))) < 10 then raise exception 'Informe a justificativa (mínimo 10 caracteres).'; end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  select * into a from public.nf_antecipacoes where nf_id = p_nf for update;
  if a.status not in ('pendente', 'solicitada') then raise exception 'A antecipação desta NF já está "%".', a.status; end if;
  update public.nf_antecipacoes set status = 'dispensada', justificativa = trim(p_justificativa), decidido_por = auth.uid()
   where nf_id = p_nf returning * into a;
  perform public.registrar_evento(nf.obra_id, 'antecipacao', null, null,
    'NF ' || nf.numero || ': antecipação dispensada pela diretoria (' || trim(p_justificativa) || ')',
    jsonb_build_object('nf_id', nf.id));
  return a;
end $$;

-- ---------- Pagamento ----------------------------------------------------------
create function public.registrar_pagamento_nf(
  p_nf uuid, p_data date, p_valor numeric, p_retencoes jsonb default '[]', p_justificativa text default null
) returns public.nf_pagamentos
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  nf public.notas_fiscais; a public.nf_antecipacoes; pg public.nf_pagamentos; r jsonb;
  v_tipo public.retencao_tipo; v_val numeric; v_ap numeric := 0; v_esp numeric; v_dif numeric; v_tipos text[] := '{}';
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria registra pagamento.' using errcode = '42501';
  end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status not in ('emitida', 'no_portal') then raise exception 'Esta NF não está em aberto.'; end if;
  if p_data is null or p_data < nf.emissao or p_data > current_date then
    raise exception 'Data de pagamento inválida (entre a emissão e hoje).';
  end if;
  if p_valor is null or p_valor < 0 then raise exception 'Informe o valor recebido.'; end if;
  if p_retencoes is null or jsonb_typeof(p_retencoes) <> 'array' then raise exception 'Retenções em formato inválido.'; end if;

  select * into a from public.nf_antecipacoes where nf_id = p_nf for update;
  if a.status = 'solicitada' then
    raise exception 'Há uma antecipação solicitada em andamento. Conclua ou peça à diretoria para dispensá-la antes de baixar a NF.';
  end if;

  for r in select * from jsonb_array_elements(p_retencoes) loop
    v_tipo := (r ->> 'tipo')::public.retencao_tipo;
    v_val := coalesce((r ->> 'valor')::numeric, 0);
    if v_val < 0 then raise exception 'Valor de retenção inválido.'; end if;
    if v_tipo::text = any (v_tipos) then raise exception 'Retenção "%" informada mais de uma vez.', v_tipo; end if;
    v_tipos := array_append(v_tipos, v_tipo::text);
    v_ap := v_ap + v_val;
    insert into public.nf_retencoes (nf_id, tipo, valor_esperado, valor_aplicado) values (p_nf, v_tipo, 0, v_val)
      on conflict (nf_id, tipo) do update set valor_aplicado = excluded.valor_aplicado;
  end loop;
  update public.nf_retencoes set valor_aplicado = 0 where nf_id = p_nf and valor_aplicado is null;

  v_dif := round(nf.valor_bruto - v_ap - p_valor, 2);
  if abs(v_dif) > 0.01 and length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'O valor recebido (R$ %) + retenções (R$ %) não fecha com a NF (R$ %): diferença de R$ %. Informe a justificativa (glosa, desconto, multa…).',
      to_char(p_valor, 'FM999G999G990D00'), to_char(v_ap, 'FM999G999G990D00'),
      to_char(nf.valor_bruto, 'FM999G999G990D00'), to_char(v_dif, 'FM999G999G990D00');
  end if;

  insert into public.nf_pagamentos (nf_id, data_pagamento, valor_recebido, retencoes_aplicadas, diferenca, justificativa, registrado_por)
  values (p_nf, p_data, p_valor, v_ap, v_dif, nullif(trim(p_justificativa), ''), auth.uid()) returning * into pg;
  update public.notas_fiscais set status = 'quitada' where id = p_nf;
  if a.status = 'pendente' then
    update public.nf_antecipacoes set status = 'dispensada', justificativa = 'NF quitada antes da decisão de antecipar' where nf_id = p_nf;
  end if;

  select coalesce(sum(valor_esperado), 0) into v_esp from public.nf_retencoes where nf_id = p_nf;
  perform public.registrar_evento(nf.obra_id, 'nf_quitada', null, null,
    'NF ' || nf.numero || ' quitada' ||
      case when abs(v_dif) > 0.01 then ' com diferença de R$ ' || to_char(v_dif, 'FM999G999G990D00') else '' end ||
      case when abs(v_ap - v_esp) > 0.01 then '; retenção aplicada R$ ' || to_char(v_ap, 'FM999G999G990D00') || ' × esperada R$ ' || to_char(v_esp, 'FM999G999G990D00') else '' end,
    jsonb_build_object('nf_id', nf.id, 'recebido', p_valor, 'diferenca', v_dif, 'ret_aplicada', v_ap, 'ret_esperada', v_esp));
  perform public._atualizar_etapa_recebimento(nf.obra_id);
  return pg;
end $$;

-- ---------- Cancelar NF --------------------------------------------------------
create function public.cancelar_nota_fiscal(p_nf uuid, p_motivo text) returns public.notas_fiscais
language plpgsql security definer set search_path = public, pg_temp as $$
declare nf public.notas_fiscais; a public.nf_antecipacoes; ob public.obras;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria cancela NF.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into nf from public.notas_fiscais where id = p_nf for update;
  if not found then raise exception 'NF não encontrada.'; end if;
  if nf.status not in ('emitida', 'no_portal') then raise exception 'Só NFs em aberto podem ser canceladas.'; end if;
  select * into a from public.nf_antecipacoes where nf_id = p_nf for update;
  if a.status in ('solicitada', 'realizada') then
    raise exception 'A NF tem antecipação % e não pode ser cancelada por aqui.', a.status;
  end if;
  update public.notas_fiscais set status = 'cancelada', cancelada_motivo = trim(p_motivo) where id = p_nf returning * into nf;
  update public.nf_antecipacoes set status = 'dispensada', justificativa = 'NF cancelada' where nf_id = p_nf and status = 'pendente';
  perform public.registrar_evento(nf.obra_id, 'nf_cancelada', null, null,
    'NF ' || nf.numero || ' cancelada: ' || trim(p_motivo), jsonb_build_object('nf_id', nf.id));
  select * into ob from public.obras where id = nf.obra_id for update;
  if ob.etapa = 'faturada' and not exists (select 1 from public.notas_fiscais where obra_id = ob.id and status <> 'cancelada') then
    update public.obras set etapa = 'concluida' where id = ob.id;
    perform public.registrar_evento(ob.id, 'etapa', 'faturada', 'concluida', 'Sem NF ativa');
  end if;
  return nf;
end $$;

-- ---------- Visão de recebíveis -----------------------------------------------
create view public.v_recebiveis with (security_invoker = true) as
select nf.id as nf_id, nf.obra_id, ob.codigo, ob.titulo, coalesce(c.nome_fantasia, c.razao_social) as cliente_nome,
       nf.numero, nf.emissao, nf.valor_bruto, nf.vencimento, nf.status, nf.portal_em,
       coalesce(rt.esperado, 0) as ret_esperada,
       rt.aplicado as ret_aplicada,
       nf.valor_bruto - coalesce(rt.esperado, 0) as liquido_esperado,
       case when nf.status = 'quitada' then 'quitada'
            when nf.status = 'cancelada' then 'cancelada'
            when nf.vencimento < current_date then 'vencida'
            else 'a_vencer' end as situacao,
       (nf.vencimento - current_date) as dias_para_vencer,
       an.status as antecip_status, an.prazo as antecip_prazo,
       case when an.status = 'pendente' then an.prazo - current_date end as dias_para_antecipar,
       an.custo as antecip_custo,
       pg.data_pagamento, pg.valor_recebido, pg.diferenca
  from public.notas_fiscais nf
  join public.obras ob on ob.id = nf.obra_id
  join public.clientes c on c.id = ob.cliente_id
  left join lateral (select sum(valor_esperado) as esperado, sum(valor_aplicado) as aplicado
                       from public.nf_retencoes where nf_id = nf.id) rt on true
  left join public.nf_antecipacoes an on an.nf_id = nf.id
  left join public.nf_pagamentos pg on pg.nf_id = nf.id;

-- ---------- RLS e permissões ---------------------------------------------------
alter table public.notas_fiscais   enable row level security;
alter table public.nf_retencoes    enable row level security;
alter table public.nf_antecipacoes enable row level security;
alter table public.nf_pagamentos   enable row level security;

create policy notas_fiscais_select   on public.notas_fiscais   for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy nf_retencoes_select    on public.nf_retencoes    for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy nf_antecipacoes_select on public.nf_antecipacoes for select to authenticated using (public.tem_papel('financeiro', 'comercial'));
create policy nf_pagamentos_select   on public.nf_pagamentos   for select to authenticated using (public.tem_papel('financeiro', 'comercial'));

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete on public.notas_fiscais, public.nf_retencoes, public.nf_antecipacoes, public.nf_pagamentos from authenticated;

revoke execute on function public._valor_aprovado(uuid), public._atualizar_etapa_recebimento(uuid) from public, anon, authenticated;
revoke execute on function
  public.registrar_nota_fiscal(uuid, text, date, numeric, jsonb, date, text),
  public.lancar_nf_portal(uuid, date, text, date, text),
  public.ajustar_vencimento(uuid, date, text),
  public.solicitar_antecipacao(uuid, text),
  public.concluir_antecipacao(uuid, date, numeric),
  public.dispensar_antecipacao(uuid, text),
  public.registrar_pagamento_nf(uuid, date, numeric, jsonb, text),
  public.cancelar_nota_fiscal(uuid, text)
  from public, anon;
grant execute on function
  public.registrar_nota_fiscal(uuid, text, date, numeric, jsonb, date, text),
  public.lancar_nf_portal(uuid, date, text, date, text),
  public.ajustar_vencimento(uuid, date, text),
  public.solicitar_antecipacao(uuid, text),
  public.concluir_antecipacao(uuid, date, numeric),
  public.dispensar_antecipacao(uuid, text),
  public.registrar_pagamento_nf(uuid, date, numeric, jsonb, text),
  public.cancelar_nota_fiscal(uuid, text)
  to authenticated;

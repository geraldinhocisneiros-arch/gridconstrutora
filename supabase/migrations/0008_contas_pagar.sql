-- =============================================================================
-- Fase 4b · Contas a pagar (fornecedores de materiais, fretes e despesas gerais da empresa)
-- Lançar (NF/boleto) → aprovar (outra pessoa) → pagar (forma + comprovante). Estorno só da diretoria.
-- Título de material/frete nasce amarrado ao que foi LIBERADO na compra da obra e ao que foi RECEBIDO
-- (conferência de 3 pontas: pedido × entrega × cobrança). Despesa geral não tem obra.
-- Toda escrita passa por RPC (security definer). Financeiro/Diretoria veem tudo; Compras só veem
-- títulos de material/frete (somente leitura); Campo e Comercial não veem contas a pagar.
-- =============================================================================

create table public.titulos_pagar (
  id               uuid primary key default gen_random_uuid(),
  origem           text not null check (origem in ('material', 'frete', 'geral')),
  obra_id          uuid references public.obras (id),
  fornecedor_id    uuid references public.fornecedores (id),
  beneficiario     text not null,
  categoria        text check (categoria in ('aluguel', 'energia_agua', 'telefone_internet', 'contabilidade', 'software',
                                              'veiculos', 'impostos_taxas', 'pessoal', 'marketing', 'manutencao', 'seguros', 'outros')),
  descricao        text not null,
  numero_documento text,
  emissao          date not null,
  vencimento       date not null,
  valor            numeric(14,2) not null check (valor > 0),
  parcela          int not null default 1,
  parcelas         int not null default 1,
  grupo_id         uuid not null default gen_random_uuid(),
  codigo_pagamento text,
  antecipado       boolean not null default false,   -- cobrado antes de o material ser recebido
  excede_liberado  boolean not null default false,   -- acima do valor liberado na compra (só diretoria)
  justificativa    text,
  status           text not null default 'lancado' check (status in ('lancado', 'aprovado', 'pago', 'cancelado')),
  lancado_por      uuid references public.perfis (id),
  lancado_em       timestamptz not null default now(),
  aprovado_por     uuid references public.perfis (id),
  aprovado_em      timestamptz,
  cancelado_por    uuid references public.perfis (id),
  cancelado_motivo text,
  check (origem = 'geral' or (obra_id is not null and fornecedor_id is not null)),
  check (origem <> 'geral' or (obra_id is null and categoria is not null)),
  check (vencimento >= emissao),
  check (parcela between 1 and parcelas)
);
create index titulos_pagar_venc_idx on public.titulos_pagar (status, vencimento);
create index titulos_pagar_obra_idx on public.titulos_pagar (obra_id, fornecedor_id, origem);
create index titulos_pagar_grupo_idx on public.titulos_pagar (grupo_id, parcela);
-- Mesmo fornecedor (ou beneficiário) não pode ter o mesmo documento/parcela duas vezes (anti pagamento em duplicidade).
create unique index titulos_pagar_doc_unico on public.titulos_pagar
  (coalesce(fornecedor_id::text, lower(beneficiario)), numero_documento, parcela)
  where status <> 'cancelado' and numero_documento is not null;

create table public.titulo_pagamentos (
  id             uuid primary key default gen_random_uuid(),
  titulo_id      uuid not null references public.titulos_pagar (id),
  data_pagamento date not null,
  forma          text not null,
  comprovante    text not null,
  valor_base     numeric(14,2) not null,
  juros          numeric(14,2) not null default 0 check (juros >= 0),
  multa          numeric(14,2) not null default 0 check (multa >= 0),
  desconto       numeric(14,2) not null default 0 check (desconto >= 0),
  valor_pago     numeric(14,2) not null,
  pago_por       uuid references public.perfis (id),
  criado_em      timestamptz not null default now(),
  estornado_em   timestamptz,
  estornado_por  uuid references public.perfis (id),
  estorno_motivo text,
  check (desconto <= valor_base),
  check (valor_pago = valor_base + juros + multa - desconto)
);
create unique index titulo_pagamentos_ativo on public.titulo_pagamentos (titulo_id) where estornado_em is null;

create table public.titulo_eventos (
  id        uuid primary key default gen_random_uuid(),
  titulo_id uuid not null references public.titulos_pagar (id) on delete cascade,
  por       uuid references public.perfis (id),
  em        timestamptz not null default now(),
  tipo      text not null,
  texto     text not null
);
create index titulo_eventos_idx on public.titulo_eventos (titulo_id, em);

-- ---------- Compromissos por obra × fornecedor (liberado × recebido × cobrado × pago) ----------
create view public.v_compromissos_fornecedor with (security_invoker = true) as
with mat as (
  select m.obra_id, c.fornecedor_id,
         sum(m.quantidade * ci.preco_unitario) as liberado,
         sum(least(coalesce(rec.q, 0), m.quantidade) * ci.preco_unitario) as recebido
    from public.obra_materiais m
    join public.cotacao_itens ci on ci.id = m.cotacao_item_escolhido_id
    join public.cotacoes c on c.id = ci.cotacao_id
    join public.compras cp on cp.obra_id = m.obra_id and cp.status = 'liberada'
    left join lateral (select sum(quantidade) as q from public.entrega_itens where material_id = m.id) rec on true
   group by m.obra_id, c.fornecedor_id
), fr as (
  select obra_id, fornecedor_id, sum(valor) as liberado from public.fretes group by obra_id, fornecedor_id
), base as (
  select obra_id, fornecedor_id, 'material'::text as origem, liberado, recebido from mat
  union all
  select obra_id, fornecedor_id, 'frete'::text, liberado, null::numeric from fr
)
select b.obra_id, ob.codigo as obra_codigo, ob.titulo as obra_titulo, b.fornecedor_id,
       coalesce(f.nome_fantasia, f.razao_social) as fornecedor_nome, b.origem,
       b.liberado, b.recebido,
       coalesce(t.titulado, 0) as titulado, coalesce(t.pago, 0) as pago,
       b.liberado - coalesce(t.titulado, 0) as a_lancar,
       coalesce(t.vencido, 0) as vencido
  from base b
  join public.obras ob on ob.id = b.obra_id
  join public.fornecedores f on f.id = b.fornecedor_id
  left join lateral (
    select sum(valor) filter (where status <> 'cancelado') as titulado,
           sum(valor) filter (where status = 'pago') as pago,
           sum(valor) filter (where status in ('lancado', 'aprovado') and vencimento < current_date) as vencido
      from public.titulos_pagar
     where origem = b.origem and obra_id = b.obra_id and fornecedor_id = b.fornecedor_id
  ) t on true;

-- ---------- Visão dos títulos --------------------------------------------------
create view public.v_titulos with (security_invoker = true) as
select t.*, ob.codigo as obra_codigo, ob.titulo as obra_titulo,
       coalesce(f.nome_fantasia, f.razao_social) as fornecedor_nome,
       case when t.status = 'pago' then 'paga'
            when t.status = 'cancelado' then 'cancelada'
            when t.vencimento < current_date then 'vencida'
            else 'a_vencer' end as situacao,
       (t.vencimento - current_date) as dias_para_vencer,
       pg.data_pagamento, pg.valor_pago, pg.juros, pg.multa, pg.desconto, pg.forma as pgto_forma, pg.comprovante as pgto_comprovante
  from public.titulos_pagar t
  left join public.obras ob on ob.id = t.obra_id
  left join public.fornecedores f on f.id = t.fornecedor_id
  left join public.titulo_pagamentos pg on pg.titulo_id = t.id and pg.estornado_em is null;

-- ---------- Auxiliar interna ---------------------------------------------------
create function public._titulo_evento(p_titulo uuid, p_tipo text, p_texto text) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.titulo_eventos (titulo_id, por, tipo, texto) values (p_titulo, auth.uid(), p_tipo, p_texto)
$$;

create function public._brl(p numeric) returns text
language sql immutable set search_path = public, pg_temp as $$
  select 'R$ ' || to_char(p, 'FM999G999G990D00')
$$;

-- ---------- Lançar -------------------------------------------------------------
create function public.lancar_titulo(
  p_origem text, p_obra uuid, p_fornecedor uuid, p_beneficiario text, p_categoria text,
  p_descricao text, p_numero_doc text, p_emissao date, p_vencimento date, p_valor numeric,
  p_parcelas int default 1, p_modo text default 'dividir', p_mensal boolean default true,
  p_intervalo_dias int default 30, p_codigo text default null, p_justificativa text default null
) returns setof public.titulos_pagar
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  f public.fornecedores; ob public.obras; t public.titulos_pagar;
  v_benef text; v_doc text := nullif(trim(coalesce(p_numero_doc, '')), ''); v_just text := nullif(trim(coalesce(p_justificativa, '')), '');
  v_total numeric; v_base numeric; v_val numeric; v_venc date; i int;
  v_lib numeric; v_rec numeric; v_tit numeric; v_antec boolean := false; v_exc boolean := false; v_grupo uuid := gen_random_uuid();
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria lança contas a pagar.' using errcode = '42501';
  end if;
  if p_origem not in ('material', 'frete', 'geral') then raise exception 'Origem inválida.'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor.'; end if;
  if p_parcelas is null or p_parcelas < 1 or p_parcelas > 36 then raise exception 'O número de parcelas deve ficar entre 1 e 36.'; end if;
  if p_modo not in ('dividir', 'repetir') then raise exception 'Modo de parcelamento inválido.'; end if;
  if not p_mensal and (p_intervalo_dias is null or p_intervalo_dias < 1 or p_intervalo_dias > 365) then
    raise exception 'Informe o intervalo entre parcelas (1 a 365 dias).';
  end if;
  if length(trim(coalesce(p_descricao, ''))) < 5 then raise exception 'Descreva a conta (mínimo 5 caracteres).'; end if;
  if p_emissao is null or p_emissao > current_date then raise exception 'A data de emissão não pode ser futura.'; end if;
  if p_vencimento is null or p_vencimento < p_emissao then raise exception 'O vencimento não pode ser anterior à emissão.'; end if;
  if p_vencimento > current_date + 730 then raise exception 'Vencimento a mais de 2 anos: confira a data.'; end if;
  if p_origem <> 'geral' and v_doc is null then raise exception 'Informe o número da nota fiscal ou documento do fornecedor.'; end if;

  v_total := case when p_modo = 'repetir' then round(p_valor, 2) * p_parcelas else round(p_valor, 2) end;
  v_base  := case when p_modo = 'repetir' then round(p_valor, 2) else trunc(round(p_valor, 2) / p_parcelas, 2) end;
  if v_base <= 0 then raise exception 'Valor pequeno demais para % parcelas.', p_parcelas; end if;

  if p_origem = 'geral' then
    if p_obra is not null then raise exception 'Despesa geral não tem obra. Despesa de obra entra por compra, frete, contrato ou caixa da obra.'; end if;
    if p_categoria is null then raise exception 'Escolha a categoria da despesa.'; end if;
    if p_fornecedor is not null then
      select * into f from public.fornecedores where id = p_fornecedor;
      if not found or not f.ativo then raise exception 'Fornecedor não encontrado ou inativo.'; end if;
      v_benef := coalesce(f.nome_fantasia, f.razao_social);
    else
      v_benef := trim(coalesce(p_beneficiario, ''));
      if length(v_benef) < 3 then raise exception 'Informe o favorecido (mínimo 3 caracteres).'; end if;
    end if;
  else
    if p_categoria is not null then raise exception 'Categoria só vale para despesa geral.'; end if;
    select * into f from public.fornecedores where id = p_fornecedor;
    if not found or not f.ativo then raise exception 'Fornecedor não encontrado ou inativo.'; end if;
    if p_origem = 'material' and f.tipo not in ('material', 'ambos') then raise exception 'Este fornecedor não é de material.'; end if;
    if p_origem = 'frete' and f.tipo not in ('frete', 'ambos') then raise exception 'Este fornecedor não é transportador.'; end if;
    select * into ob from public.obras where id = p_obra;
    if not found then raise exception 'Obra não encontrada.'; end if;
    if ob.etapa in ('solicitacao', 'orcamento_enviado', 'aguardando_pedido', 'perdida', 'cancelada') then
      raise exception 'A obra não está em uma etapa que permita lançar contas a pagar.';
    end if;
    v_benef := coalesce(f.nome_fantasia, f.razao_social);
  end if;

  -- Documento repetido é o erro mais comum e o mais caro: checa antes de qualquer outra regra de valor.
  if v_doc is not null then
    for i in 1..p_parcelas loop
      if exists (select 1 from public.titulos_pagar
                  where coalesce(fornecedor_id::text, lower(beneficiario)) = coalesce(p_fornecedor::text, lower(v_benef))
                    and numero_documento = v_doc and parcela = i and status <> 'cancelado') then
        raise exception 'Já existe conta de % com o documento % (parcela %). Evita pagamento em duplicidade.', v_benef, v_doc, i;
      end if;
    end loop;
  end if;

  if p_origem <> 'geral' then
    perform pg_advisory_xact_lock(hashtextextended(p_obra::text || p_fornecedor::text || p_origem, 0));
    select liberado, recebido, titulado into v_lib, v_rec, v_tit
      from public.v_compromissos_fornecedor where obra_id = p_obra and fornecedor_id = p_fornecedor and origem = p_origem;
    if not found then
      if p_origem = 'material' then raise exception 'Este fornecedor não tem material liberado na compra desta obra.'; end if;
      raise exception 'Este fornecedor não tem frete contratado nesta obra.';
    end if;
    if v_tit + v_total > v_lib + 0.005 then
      if public.papel_atual() <> 'diretoria' then
        raise exception 'O total (%) passa do valor liberado para este fornecedor (% já cobrados de %). Acima do liberado só a Diretoria lança, com justificativa.',
          public._brl(v_tit + v_total), public._brl(v_tit), public._brl(v_lib) using errcode = '42501';
      end if;
      if v_just is null or length(v_just) < 10 then raise exception 'Informe a justificativa do valor acima do liberado (mínimo 10 caracteres).'; end if;
      v_exc := true;
    end if;
    if p_origem = 'material' and v_tit + v_total > v_rec + 0.005 then
      if v_just is null or length(v_just) < 10 then
        raise exception 'Este valor (%) passa do que já foi RECEBIDO e conferido na obra (%). Se for pagamento antecipado, informe a justificativa (mínimo 10 caracteres).',
          public._brl(v_tit + v_total), public._brl(v_rec);
      end if;
      v_antec := true;
    end if;
  end if;

  for i in 1..p_parcelas loop
    v_venc := case when p_mensal then p_vencimento + make_interval(months => i - 1)
                   else p_vencimento + (i - 1) * p_intervalo_dias end;
    v_val := case when p_modo = 'dividir' and i = p_parcelas then v_total - v_base * (p_parcelas - 1) else v_base end;
    insert into public.titulos_pagar (origem, obra_id, fornecedor_id, beneficiario, categoria, descricao, numero_documento,
                                      emissao, vencimento, valor, parcela, parcelas, grupo_id, codigo_pagamento,
                                      antecipado, excede_liberado, justificativa, lancado_por)
    values (p_origem, p_obra, p_fornecedor, v_benef, p_categoria,
            trim(p_descricao), v_doc, p_emissao, greatest(v_venc, p_emissao), v_val, i, p_parcelas, v_grupo,
            nullif(trim(coalesce(p_codigo, '')), ''), v_antec, v_exc, v_just, auth.uid())
    returning * into t;
    perform public._titulo_evento(t.id, 'lancado', 'Lançado: ' || public._brl(t.valor) || ' · vence ' || to_char(t.vencimento, 'DD/MM/YYYY')
      || case when t.parcelas > 1 then ' · parcela ' || t.parcela || '/' || t.parcelas else '' end
      || case when v_antec then ' · ANTECIPADO: ' || v_just when v_exc then ' · ACIMA DO LIBERADO: ' || v_just else '' end);
    if t.obra_id is not null and i = 1 then
      perform public.registrar_evento(t.obra_id, 'titulo_pagar', null, null,
        'Conta a pagar lançada (' || p_origem || '): ' || public._brl(v_total) || ' — ' || v_benef,
        jsonb_build_object('titulo_id', t.id, 'doc', v_doc));
    end if;
    return next t;
  end loop;
  return;
end $$;

-- ---------- Ajustar vencimento / código de pagamento ---------------------------------
create function public.ajustar_titulo(p_titulo uuid, p_vencimento date, p_codigo text, p_motivo text)
returns public.titulos_pagar
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.titulos_pagar;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria ajusta contas a pagar.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo do ajuste (mínimo 10 caracteres).'; end if;
  select * into t from public.titulos_pagar where id = p_titulo for update;
  if not found then raise exception 'Conta não encontrada.'; end if;
  if t.status not in ('lancado', 'aprovado') then raise exception 'Só contas ainda não pagas podem ser ajustadas.'; end if;
  if p_vencimento is null or p_vencimento < t.emissao then raise exception 'O vencimento não pode ser anterior à emissão.'; end if;
  if p_vencimento > current_date + 730 then raise exception 'Vencimento a mais de 2 anos: confira a data.'; end if;
  update public.titulos_pagar set vencimento = p_vencimento, codigo_pagamento = nullif(trim(coalesce(p_codigo, '')), '')
   where id = p_titulo returning * into t;
  perform public._titulo_evento(t.id, 'ajustado', 'Ajuste: vencimento ' || to_char(t.vencimento, 'DD/MM/YYYY') || ' — ' || trim(p_motivo));
  return t;
end $$;

-- ---------- Aprovar ------------------------------------------------------------------
create function public.aprovar_titulo(p_titulo uuid) returns public.titulos_pagar
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.titulos_pagar;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria aprova contas a pagar.' using errcode = '42501';
  end if;
  select * into t from public.titulos_pagar where id = p_titulo for update;
  if not found then raise exception 'Conta não encontrada.'; end if;
  if t.status <> 'lancado' then raise exception 'A conta não está aguardando aprovação.'; end if;
  if t.lancado_por = auth.uid() and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem lançou a conta não pode aprová-la (separação de funções).' using errcode = '42501';
  end if;
  update public.titulos_pagar set status = 'aprovado', aprovado_por = auth.uid(), aprovado_em = now()
   where id = p_titulo returning * into t;
  perform public._titulo_evento(t.id, 'aprovado', 'Aprovado para pagamento: ' || public._brl(t.valor));
  if t.obra_id is not null then
    perform public.registrar_evento(t.obra_id, 'titulo_pagar', null, null,
      'Conta a pagar aprovada: ' || public._brl(t.valor) || ' — ' || t.beneficiario, jsonb_build_object('titulo_id', t.id));
  end if;
  return t;
end $$;

-- ---------- Pagar (baixa) --------------------------------------------------------------
create function public.pagar_titulo(
  p_titulo uuid, p_data date, p_forma text, p_comprovante text,
  p_juros numeric default 0, p_multa numeric default 0, p_desconto numeric default 0
) returns public.titulos_pagar
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.titulos_pagar; v_j numeric := coalesce(p_juros, 0); v_m numeric := coalesce(p_multa, 0); v_d numeric := coalesce(p_desconto, 0);
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria registra pagamento.' using errcode = '42501';
  end if;
  select * into t from public.titulos_pagar where id = p_titulo for update;
  if not found then raise exception 'Conta não encontrada.'; end if;
  if t.status <> 'aprovado' then raise exception 'A conta precisa estar aprovada antes de ser paga.'; end if;
  if p_data is null or p_data > current_date then raise exception 'Data de pagamento inválida (não pode ser futura).'; end if;
  if p_data < t.emissao then raise exception 'O pagamento não pode ser anterior à emissão da conta.'; end if;
  if length(trim(coalesce(p_forma, ''))) = 0 then raise exception 'Informe a forma de pagamento (PIX, boleto, TED…).'; end if;
  if length(trim(coalesce(p_comprovante, ''))) = 0 then raise exception 'Informe o comprovante (nº da autenticação/transação).'; end if;
  if v_j < 0 or v_m < 0 or v_d < 0 then raise exception 'Juros, multa e desconto não podem ser negativos.'; end if;
  if v_d > t.valor then raise exception 'O desconto não pode passar do valor da conta.'; end if;
  insert into public.titulo_pagamentos (titulo_id, data_pagamento, forma, comprovante, valor_base, juros, multa, desconto, valor_pago, pago_por)
  values (t.id, p_data, trim(p_forma), trim(p_comprovante), t.valor, v_j, v_m, v_d, t.valor + v_j + v_m - v_d, auth.uid());
  update public.titulos_pagar set status = 'pago' where id = p_titulo returning * into t;
  perform public._titulo_evento(t.id, 'pago', 'Pago em ' || to_char(p_data, 'DD/MM/YYYY') || ' (' || trim(p_forma) || '): '
    || public._brl(t.valor + v_j + v_m - v_d) || case when v_j + v_m > 0 then ' · encargos ' || public._brl(v_j + v_m) else '' end
    || case when v_d > 0 then ' · desconto ' || public._brl(v_d) else '' end);
  if t.obra_id is not null then
    perform public.registrar_evento(t.obra_id, 'titulo_pagar', null, null,
      'Fornecedor pago: ' || public._brl(t.valor + v_j + v_m - v_d) || ' — ' || t.beneficiario, jsonb_build_object('titulo_id', t.id));
  end if;
  return t;
end $$;

-- ---------- Estornar pagamento (só diretoria) ----------------------------------------------
create function public.estornar_pagamento_titulo(p_titulo uuid, p_motivo text) returns public.titulos_pagar
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.titulos_pagar;
begin
  if public.papel_atual() <> 'diretoria' then
    raise exception 'Somente a Diretoria estorna pagamento.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo do estorno (mínimo 10 caracteres).'; end if;
  select * into t from public.titulos_pagar where id = p_titulo for update;
  if not found then raise exception 'Conta não encontrada.'; end if;
  if t.status <> 'pago' then raise exception 'A conta não está paga.'; end if;
  update public.titulo_pagamentos set estornado_em = now(), estornado_por = auth.uid(), estorno_motivo = trim(p_motivo)
   where titulo_id = p_titulo and estornado_em is null;
  update public.titulos_pagar set status = 'aprovado' where id = p_titulo returning * into t;
  perform public._titulo_evento(t.id, 'estornado', 'Pagamento estornado: ' || trim(p_motivo));
  if t.obra_id is not null then
    perform public.registrar_evento(t.obra_id, 'titulo_pagar', null, null,
      'Pagamento a fornecedor estornado: ' || public._brl(t.valor) || ' — ' || trim(p_motivo), jsonb_build_object('titulo_id', t.id));
  end if;
  return t;
end $$;

-- ---------- Cancelar (opcionalmente as parcelas seguintes ainda abertas) ---------------------
create function public.cancelar_titulo(p_titulo uuid, p_motivo text, p_restantes boolean default false)
returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.titulos_pagar; r record; n int := 0;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria cancela contas a pagar.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into t from public.titulos_pagar where id = p_titulo for update;
  if not found then raise exception 'Conta não encontrada.'; end if;
  if t.status not in ('lancado', 'aprovado') then
    raise exception 'Só contas ainda não pagas podem ser canceladas (conta paga: peça o estorno à Diretoria).';
  end if;
  for r in
    select id, obra_id, valor, beneficiario from public.titulos_pagar
     where status in ('lancado', 'aprovado')
       and (id = p_titulo or (p_restantes and grupo_id = t.grupo_id and parcela > t.parcela))
     order by parcela for update
  loop
    update public.titulos_pagar set status = 'cancelado', cancelado_por = auth.uid(), cancelado_motivo = trim(p_motivo) where id = r.id;
    perform public._titulo_evento(r.id, 'cancelado', 'Cancelado: ' || trim(p_motivo));
    if r.obra_id is not null then
      perform public.registrar_evento(r.obra_id, 'titulo_pagar', null, null,
        'Conta a pagar cancelada: ' || public._brl(r.valor) || ' — ' || trim(p_motivo), jsonb_build_object('titulo_id', r.id));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- Painel: vencidos, próximos 7 dias, terceiros e projeção semanal -------------------
create function public.painel_pagar(p_semanas int default 9) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; v_sem jsonb; n int := least(greatest(coalesce(p_semanas, 9), 1), 26);
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria vê o painel de contas a pagar.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('inicio', w.ini, 'fim', w.fim, 'entradas', w.ent, 'saidas', w.sai,
           'saldo', w.ent - w.sai, 'acumulado', w.acum) order by w.i), '[]')
    into v_sem
  from (
   select s.*, sum(s.ent - s.sai) over (order by s.i) as acum from (
    select g.i, current_date + 7 * g.i as ini, current_date + 7 * g.i + 6 as fim,
           coalesce((select sum(t.valor) from public.titulos_pagar t
                      where t.status in ('lancado', 'aprovado')
                        and greatest(t.vencimento, current_date) between current_date + 7 * g.i and current_date + 7 * g.i + 6), 0) as sai,
           coalesce((select sum(r.liquido_esperado) from public.v_recebiveis r
                      where r.situacao in ('a_vencer', 'vencida') and coalesce(r.antecip_status::text, '') <> 'realizada'
                        and greatest(r.vencimento, current_date) between current_date + 7 * g.i and current_date + 7 * g.i + 6), 0) as ent
      from generate_series(0, n - 1) as g(i)
   ) s
  ) w;
  select jsonb_build_object(
    'vencido_valor',  coalesce(sum(valor) filter (where status in ('lancado', 'aprovado') and vencimento < current_date), 0),
    'vencido_qtd',    count(*) filter (where status in ('lancado', 'aprovado') and vencimento < current_date),
    'sete_dias_valor', coalesce(sum(valor) filter (where status in ('lancado', 'aprovado') and vencimento between current_date and current_date + 6), 0),
    'sete_dias_qtd',   count(*) filter (where status in ('lancado', 'aprovado') and vencimento between current_date and current_date + 6),
    'a_aprovar_valor', coalesce(sum(valor) filter (where status = 'lancado'), 0),
    'a_aprovar_qtd',   count(*) filter (where status = 'lancado'),
    'aprovado_valor',  coalesce(sum(valor) filter (where status = 'aprovado'), 0),
    'aprovado_qtd',    count(*) filter (where status = 'aprovado'),
    'em_aberto_valor', coalesce(sum(valor) filter (where status in ('lancado', 'aprovado')), 0),
    'antecipados_abertos', count(*) filter (where status in ('lancado', 'aprovado') and antecipado),
    'acima_liberado_abertos', count(*) filter (where status in ('lancado', 'aprovado') and excede_liberado)
  ) into v from public.titulos_pagar;
  v := v || jsonb_build_object(
    'pago_30d', coalesce((select sum(valor_pago) from public.titulo_pagamentos where estornado_em is null and data_pagamento >= current_date - 30), 0),
    'terceiros_solicitados_valor', coalesce((select sum(valor) from public.pagamentos_terceiros where status = 'solicitado'), 0),
    'terceiros_solicitados_qtd',   (select count(*) from public.pagamentos_terceiros where status = 'solicitado'),
    'terceiros_aprovados_valor',   coalesce((select sum(valor) from public.pagamentos_terceiros where status = 'aprovado'), 0),
    'terceiros_aprovados_qtd',     (select count(*) from public.pagamentos_terceiros where status = 'aprovado'),
    'adiante_saidas', coalesce((select sum(valor) from public.titulos_pagar where status in ('lancado', 'aprovado')
                                  and greatest(vencimento, current_date) >= current_date + 7 * n), 0),
    'adiante_entradas', coalesce((select sum(liquido_esperado) from public.v_recebiveis
                                  where situacao in ('a_vencer', 'vencida') and coalesce(antecip_status::text, '') <> 'realizada'
                                    and greatest(vencimento, current_date) >= current_date + 7 * n), 0),
    'semanas', v_sem);
  return v;
end $$;

-- ---------- custos_obra: agora também o que foi COBRADO e PAGO pelos fornecedores ----------
create or replace function public.custos_obra(p_obra uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_orc_custo numeric; v_orc_preco numeric; v_compras numeric; v_frete numeric; v_contr numeric; v_contr_pago numeric;
        v_contr_aprov numeric; v_caixa_gasto numeric; v_caixa_saldo numeric; v_comp numeric;
        v_loc numeric; v_loc_sem int; v_viag numeric;
        v_tit numeric; v_tit_pago numeric; v_tit_venc numeric; v_excesso numeric;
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
  select coalesce(sum(custo), 0), count(*) filter (where status <> 'cancelada' and diaria is null) into v_loc, v_loc_sem
    from public.v_locacoes where obra_id = p_obra;
  select coalesce(sum(valor), 0) into v_viag from public.viagem_custos where obra_id = p_obra and status <> 'glosada';
  select coalesce(sum(valor) filter (where status <> 'cancelado'), 0),
         coalesce(sum(valor) filter (where status = 'pago'), 0),
         coalesce(sum(valor) filter (where status in ('lancado', 'aprovado') and vencimento < current_date), 0)
    into v_tit, v_tit_pago, v_tit_venc
    from public.titulos_pagar where obra_id = p_obra;
  select coalesce(sum(greatest(titulado - liberado, 0)), 0) into v_excesso
    from public.v_compromissos_fornecedor where obra_id = p_obra;
  v_comp := v_compras + v_frete + v_contr + v_caixa_gasto + v_loc + v_viag + v_excesso;
  return jsonb_build_object(
    'orcado_custo', v_orc_custo, 'orcado_preco', v_orc_preco,
    'compras', v_compras, 'frete', v_frete, 'contratos', v_contr, 'contratos_pago', v_contr_pago,
    'contratos_aprovado_a_pagar', v_contr_aprov, 'caixa_gasto', v_caixa_gasto, 'caixa_saldo', v_caixa_saldo,
    'locacoes', v_loc, 'locacoes_sem_diaria', v_loc_sem, 'viagens', v_viag,
    'fornecedores_cobrado', v_tit, 'fornecedores_pago', v_tit_pago, 'fornecedores_vencido', v_tit_venc,
    'fornecedores_excesso', v_excesso,
    'comprometido', v_comp, 'saldo_orcado', v_orc_custo - v_comp,
    'margem_prevista', case when v_orc_preco > 0 then round((v_orc_preco - v_comp) / v_orc_preco * 100, 1) end);
end $$;

-- ============================================================================
-- RLS e permissões
-- ============================================================================
alter table public.titulos_pagar     enable row level security;
alter table public.titulo_pagamentos enable row level security;
alter table public.titulo_eventos    enable row level security;

create policy titulos_pagar_select on public.titulos_pagar for select to authenticated
  using (public.tem_papel('financeiro') or (public.tem_papel('compras') and origem <> 'geral'));
create policy titulo_pagamentos_select on public.titulo_pagamentos for select to authenticated
  using (exists (select 1 from public.titulos_pagar t where t.id = titulo_id));
create policy titulo_eventos_select on public.titulo_eventos for select to authenticated
  using (exists (select 1 from public.titulos_pagar t where t.id = titulo_id));

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete on public.titulos_pagar, public.titulo_pagamentos, public.titulo_eventos from authenticated;

revoke execute on function public._titulo_evento(uuid, text, text), public._brl(numeric) from public, anon, authenticated;
revoke execute on function
  public.lancar_titulo(text, uuid, uuid, text, text, text, text, date, date, numeric, int, text, boolean, int, text, text),
  public.ajustar_titulo(uuid, date, text, text),
  public.aprovar_titulo(uuid),
  public.pagar_titulo(uuid, date, text, text, numeric, numeric, numeric),
  public.estornar_pagamento_titulo(uuid, text),
  public.cancelar_titulo(uuid, text, boolean),
  public.painel_pagar(int),
  public.custos_obra(uuid)
  from public, anon;
grant execute on function
  public.lancar_titulo(text, uuid, uuid, text, text, text, text, date, date, numeric, int, text, boolean, int, text, text),
  public.ajustar_titulo(uuid, date, text, text),
  public.aprovar_titulo(uuid),
  public.pagar_titulo(uuid, date, text, text, numeric, numeric, numeric),
  public.estornar_pagamento_titulo(uuid, text),
  public.cancelar_titulo(uuid, text, boolean),
  public.painel_pagar(int),
  public.custos_obra(uuid)
  to authenticated;

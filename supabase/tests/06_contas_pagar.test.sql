-- Teste da Fase 4b (Contas a pagar). Banco NOVO, após 00_stub_supabase.sql e as migrações 0001 a 0008.
create schema if not exists tt;
grant usage on schema tt to authenticated;

create or replace function tt.deve_falhar(p_sql text, p_frag text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if position(lower(p_frag) in lower(sqlerrm)) = 0 then
      raise exception 'ERRO ERRADO. esperado conter "%", veio "%" (sql: %)', p_frag, sqlerrm, p_sql;
    end if;
    return;
  end;
  raise exception 'ERA PARA FALHAR e passou: %', p_sql;
end $$;
create or replace function tt.eu(p_user uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true); end $$;
create or replace function tt.preparar(p_com uuid, p_cli uuid, p_titulo text) returns uuid language plpgsql as $$
declare v_obra uuid; v_orc uuid; v_item uuid;
begin
  perform tt.eu(p_com);
  insert into public.obras (cliente_id, titulo) values (p_cli, p_titulo) returning id into v_obra;
  insert into public.orcamentos (obra_id) values (v_obra) returning id into v_orc;
  insert into public.escopo_itens (orcamento_id, descricao, quantidade) values (v_orc, 'Item', 100) returning id into v_item;
  insert into public.escopo_valores (item_id, custo_unitario, preco_unitario) values (v_item, 60, 100);
  perform public.enviar_orcamento(v_orc);
  perform public.aprovar_orcamento(v_orc);
  perform public.avancar_etapa(v_obra, 'preparacao', null, '{"pedido_numero":"PO-1"}');
  return v_obra;
end $$;
grant execute on all functions in schema tt to authenticated;

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_fin2 uuid; u_cam uuid;
  v_cli uuid; o1 uuid; o2 uuid; m1 uuid; m2 uuid; f1 uuid; f2 uuid; f3 uuid; ft uuid; c1 uuid; c2 uuid; c3 uuid;
  i1 uuid; i2 uuid; t1 uuid; t2 uuid; t3 uuid; t4 uuid; t5 uuid; tf uuid; tg uuid; n int; j jsonb; r record; v numeric; v2 numeric;
begin
  insert into auth.users (email) values ('dir@x.com') returning id into u_dir;
  insert into auth.users (email) values ('com@x.com') returning id into u_com;
  insert into auth.users (email) values ('cmp@x.com') returning id into u_cmp;
  insert into auth.users (email) values ('fin@x.com') returning id into u_fin;
  insert into auth.users (email) values ('fin2@x.com') returning id into u_fin2;
  insert into auth.users (email) values ('cam@x.com') returning id into u_cam;
  update perfis set papel = 'comercial',  ativo = true where id = u_com;
  update perfis set papel = 'compras',    ativo = true where id = u_cmp;
  update perfis set papel = 'financeiro', ativo = true where id in (u_fin, u_fin2);
  update perfis set papel = 'campo',      ativo = true where id = u_cam;

  execute 'set local role authenticated';
  perform tt.eu(u_com);
  insert into clientes (razao_social) values ('Rede Varejo') returning id into v_cli;
  o1 := tt.preparar(u_com, v_cli, 'Obra A');
  o2 := tt.preparar(u_com, v_cli, 'Obra B (sem compra)');

  -- ===== Cenário de compras: f1 libera 5.000 (100 × 50), f2 libera 1.120 (40 × 28), frete 500 =====
  perform tt.eu(u_cam);
  insert into obra_materiais (obra_id, descricao, unidade, quantidade) values (o1, 'Porcelanato', 'm2', 100) returning id into m1;
  insert into obra_materiais (obra_id, descricao, unidade, quantidade) values (o1, 'Argamassa', 'sc', 40) returning id into m2;
  perform tt.eu(u_cmp);
  insert into fornecedores (razao_social, tipo) values ('Forn 1', 'material') returning id into f1;
  insert into fornecedores (razao_social, tipo) values ('Forn 2', 'material') returning id into f2;
  insert into fornecedores (razao_social, tipo) values ('Forn 3', 'material') returning id into f3;
  insert into fornecedores (razao_social, tipo) values ('Transp 1', 'frete') returning id into ft;
  insert into cotacoes (obra_id, fornecedor_id) values (o1, f1) returning id into c1;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c1, m1, 50), (c1, m2, 30);
  insert into cotacoes (obra_id, fornecedor_id) values (o1, f2) returning id into c2;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c2, m1, 55), (c2, m2, 28);
  insert into cotacoes (obra_id, fornecedor_id) values (o1, f3) returning id into c3;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c3, m1, 52), (c3, m2, 31);
  select id into i1 from cotacao_itens where cotacao_id = c1 and material_id = m1;
  select id into i2 from cotacao_itens where cotacao_id = c2 and material_id = m2;
  update obra_materiais set cotacao_item_escolhido_id = i1 where id = m1;
  update obra_materiais set cotacao_item_escolhido_id = i2 where id = m2;
  perform tt.eu(u_dir);
  perform dispensar_marco(o1, 'visita_tecnica', 'Visita dispensada no teste de contas a pagar');
  perform dispensar_marco(o1, 'relatorio_fotografico', 'Relatório dispensado no teste de contas a pagar');
  perform tt.eu(u_cmp);
  perform enviar_compra_aprovacao(o1);

  -- ===== Sem compra liberada, nada de título de material =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'não tem material liberado');
  perform liberar_compra(o1);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o2, f1), 'não tem material liberado');
  perform tt.eu(u_cmp);
  perform contratar_frete(o1, ft, 500, 'Coleta no Forn 1 e entrega na obra', 'Forn 1', 'Obra A', null, null);

  -- ===== Quem pode lançar e quem enxerga =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Somente Financeiro');
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Somente Financeiro');
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Somente Financeiro');
  perform tt.deve_falhar($q$select painel_pagar()$q$, 'Somente Financeiro');
  perform tt.eu(u_com);
  perform tt.deve_falhar($q$select painel_pagar()$q$, 'Somente Financeiro');

  -- ===== Validações de entrada =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','',current_date-1,current_date+10,100)$q$, o1, f1), 'número da nota fiscal');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date+1,current_date+10,100)$q$, o1, f1), 'emissão não pode ser futura');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date-5,100)$q$, o1, f1), 'anterior à emissão');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+900,100)$q$, o1, f1), 'mais de 2 anos');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,0)$q$, o1, f1), 'Informe o valor');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Cp','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Descreva a conta');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,'aluguel','Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Categoria só vale');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100,40)$q$, o1, f1), 'parcelas deve ficar entre 1 e 36');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100,1,'xis')$q$, o1, f1), 'parcelamento inválido');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, ft), 'não é de material');
  perform tt.deve_falhar(format($q$select lancar_titulo('frete','%s','%s',null,null,'Frete','CTE-1',current_date-1,current_date+10,100)$q$, o1, f1), 'não é transportador');
  perform tt.deve_falhar(format($q$select lancar_titulo('frete','%s','%s',null,null,'Frete','CTE-1',current_date-1,current_date+10,100)$q$, o2, ft), 'não tem frete contratado');
  perform tt.deve_falhar(format($q$select lancar_titulo('xx','%s','%s',null,null,'Compra','NF-1',current_date-1,current_date+10,100)$q$, o1, f1), 'Origem inválida');

  -- ===== Três pontas: liberado × recebido × cobrado =====
  perform tt.eu(u_cam);
  perform registrar_recebimento(o1, format('[{"material_id":"%s","quantidade":60}]', m1)::jsonb, 'NF 123', null);   -- f1 recebido = 3.000
  perform tt.eu(u_fin);
  select id into t1 from lancar_titulo('material', o1, f1, null, null, 'Porcelanato entrega 1', 'NF-100', current_date - 2, current_date + 10, 3000);
  assert (select status from titulos_pagar where id = t1) = 'lancado', 'nasce lançado';
  assert (select antecipado from titulos_pagar where id = t1) = false, 'dentro do recebido: não é antecipado';
  assert (select beneficiario from titulos_pagar where id = t1) = 'Forn 1', 'beneficiário vem do fornecedor';
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Sinal do lote','NF-101',current_date-1,current_date+10,500)$q$, o1, f1), 'RECEBIDO');
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Sinal do lote','NF-101',current_date-1,current_date+10,500,1,'dividir',true,30,null,'curto')$q$, o1, f1), 'RECEBIDO');
  select id into t2 from lancar_titulo('material', o1, f1, null, null, 'Sinal do lote', 'NF-101', current_date - 1, current_date + 10, 500,
                                       1, 'dividir', true, 30, null, 'Fornecedor exige sinal para reservar o lote');
  assert (select antecipado from titulos_pagar where id = t2), 'acima do recebido: marcado como antecipado';
  -- teto: acima do liberado só a diretoria, com justificativa
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Reajuste','NF-102',current_date-1,current_date+10,1600,1,'dividir',true,30,null,'Reajuste informado pelo fornecedor')$q$, o1, f1), 'só a Diretoria');
  perform tt.eu(u_dir);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Reajuste','NF-102',current_date-1,current_date+10,1600)$q$, o1, f1), 'justificativa do valor acima do liberado');
  select id into t3 from lancar_titulo('material', o1, f1, null, null, 'Reajuste', 'NF-102', current_date - 1, current_date + 10, 1600,
                                       1, 'dividir', true, 30, null, 'Reajuste informado pelo fornecedor, aceito pela diretoria');
  assert (select excede_liberado from titulos_pagar where id = t3), 'marcado como acima do liberado';
  select * into r from v_compromissos_fornecedor where obra_id = o1 and fornecedor_id = f1 and origem = 'material';
  assert r.liberado = 5000 and r.recebido = 3000 and r.titulado = 5100 and r.a_lancar = -100, 'compromisso de f1 confere';
  j := custos_obra(o1);
  assert (j ->> 'fornecedores_excesso')::numeric = 100, 'excesso cobrado sobre o liberado = 100';
  assert (j ->> 'comprometido')::numeric = 6120 + 500 + 100, 'comprometido soma o excesso (6.120 compras + 500 frete + 100)';

  -- f2: nada recebido ainda → não dá para cobrar sem justificativa
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Argamassa','NF-200',current_date-1,current_date+10,1120)$q$, o1, f2), 'RECEBIDO');
  perform tt.eu(u_cam);
  perform registrar_recebimento(o1, format('[{"material_id":"%s","quantidade":40},{"material_id":"%s","quantidade":40}]', m1, m2)::jsonb, 'NF 124', null);
  perform tt.eu(u_fin);
  select id into t4 from lancar_titulo('material', o1, f2, null, null, 'Argamassa', 'NF-200', current_date - 1, current_date + 10, 1120);
  assert (select antecipado from titulos_pagar where id = t4) = false, 'após o recebimento, cobrança normal';
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Argamassa','NF-201',current_date-1,current_date+10,1)$q$, o1, f2), 'só a Diretoria');

  -- Frete
  select id into tf from lancar_titulo('frete', o1, ft, null, null, 'Frete da obra A', 'CTE-1', current_date - 1, current_date + 5, 500);
  perform tt.deve_falhar(format($q$select lancar_titulo('frete','%s','%s',null,null,'Frete extra','CTE-2',current_date-1,current_date+5,1)$q$, o1, ft), 'só a Diretoria');

  -- ===== Duplicidade =====
  perform tt.deve_falhar(format($q$select lancar_titulo('material','%s','%s',null,null,'Outra','NF-100',current_date-1,current_date+10,10)$q$, o1, f1), 'duplicidade');

  -- ===== Visibilidade =====
  perform tt.eu(u_cam);  assert (select count(*) from titulos_pagar) = 0 and (select count(*) from v_titulos) = 0, 'campo não vê contas a pagar';
  perform tt.eu(u_com);  assert (select count(*) from titulos_pagar) = 0, 'comercial não vê contas a pagar';
  perform tt.eu(u_cmp);  assert (select count(*) from titulos_pagar) = 5, 'compras vê material e frete (5)';

  -- ===== Despesas gerais =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select lancar_titulo('geral','%s',null,'Imobiliária Centro','aluguel','Aluguel da sede',null,current_date-1,current_date+5,2500)$q$, o1), 'não tem obra');
  perform tt.deve_falhar($q$select lancar_titulo('geral',null,null,'Imobiliária Centro',null,'Aluguel da sede',null,current_date-1,current_date+5,2500)$q$, 'categoria');
  perform tt.deve_falhar($q$select lancar_titulo('geral',null,null,'Im','aluguel','Aluguel da sede',null,current_date-1,current_date+5,2500)$q$, 'favorecido');
  select count(*) into n from lancar_titulo('geral', null, null, 'Imobiliária Centro', 'aluguel', 'Aluguel da sede', 'CONTR-7', current_date - 1, current_date + 5, 2500, 12, 'repetir');
  assert n = 12, 'aluguel 12x';
  select grupo_id into tg from titulos_pagar where beneficiario = 'Imobiliária Centro' limit 1;
  assert (select count(distinct grupo_id) from titulos_pagar where beneficiario = 'Imobiliária Centro') = 1, 'mesmo grupo';
  assert (select sum(valor) from titulos_pagar where grupo_id = tg) = 30000, 'repetir: 12 × 2.500';
  assert (select vencimento from titulos_pagar where grupo_id = tg and parcela = 12) = current_date + 5 + interval '11 months', 'vencimento mensal';
  perform tt.deve_falhar($q$select lancar_titulo('geral',null,null,'Imobiliária Centro','aluguel','Aluguel da sede','CONTR-7',current_date-1,current_date+5,2500,12,'repetir')$q$, 'duplicidade');
  select count(*) into n from lancar_titulo('geral', null, null, 'Contador Silva', 'contabilidade', 'Honorários trimestre', null, current_date, current_date + 3, 1000, 3, 'dividir');
  assert (select array_agg(valor order by parcela) from titulos_pagar where beneficiario = 'Contador Silva') = array[333.33, 333.33, 333.34]::numeric[], 'dividir: centavos na última';
  select count(*) into n from lancar_titulo('geral', null, null, 'Gráfica Rápida', 'marketing', 'Material de divulgação', null, current_date, current_date + 3, 900, 3, 'dividir', false, 28);
  assert (select array_agg(vencimento - (current_date + 3) order by parcela) from titulos_pagar where beneficiario = 'Gráfica Rápida') = array[0, 28, 56], 'intervalo em dias';
  -- vencida
  select id into t5 from lancar_titulo('geral', null, null, 'Concessionária de Energia', 'energia_agua', 'Energia do mês', 'FAT-9', current_date - 40, current_date - 5, 800);
  assert (select situacao from v_titulos where id = t5) = 'vencida', 'situação vencida';
  assert (select dias_para_vencer from v_titulos where id = t5) = -5, 'dias para vencer negativo';
  perform tt.eu(u_cmp);  assert (select count(*) from titulos_pagar where origem = 'geral') = 0, 'compras não vê despesa geral';

  -- ===== Aprovação: quem lançou não aprova =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select aprovar_titulo('%s')$q$, t1), 'separação de funções');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select aprovar_titulo('%s')$q$, t1), 'Somente Financeiro');
  perform tt.eu(u_fin2);
  perform aprovar_titulo(t1);
  assert (select status from titulos_pagar where id = t1) = 'aprovado', 'aprovado por outra pessoa';
  perform tt.deve_falhar(format($q$select aprovar_titulo('%s')$q$, t1), 'não está aguardando');
  perform tt.eu(u_dir);
  perform aprovar_titulo(t3);   -- diretoria lançou e pode aprovar
  assert (select status from titulos_pagar where id = t3) = 'aprovado', 'diretoria é exceção à separação';

  -- ===== Pagamento =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, 'PIX', 'E123')$q$, t2), 'precisa estar aprovada');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date+1, 'PIX', 'E123')$q$, t1), 'não pode ser futura');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date-30, 'PIX', 'E123')$q$, t1), 'anterior à emissão');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, '', 'E123')$q$, t1), 'forma de pagamento');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, 'PIX', '')$q$, t1), 'comprovante');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, 'PIX', 'E123', -1)$q$, t1), 'não podem ser negativos');
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, 'PIX', 'E123', 0, 0, 3001)$q$, t1), 'desconto não pode passar');
  perform pagar_titulo(t1, current_date, 'PIX', 'E123456', 10, 5, 3);
  assert (select status from titulos_pagar where id = t1) = 'pago', 'pago';
  assert (select valor_pago from v_titulos where id = t1) = 3012, 'valor pago = 3000 + 10 + 5 − 3';
  assert (select juros + multa from v_titulos where id = t1) = 15, 'encargos registrados';
  perform tt.deve_falhar(format($q$select pagar_titulo('%s', current_date, 'PIX', 'E123456')$q$, t1), 'precisa estar aprovada');
  perform tt.deve_falhar(format($q$select cancelar_titulo('%s','Cancelar conta que já foi paga')$q$, t1), 'estorno');
  perform tt.deve_falhar(format($q$select ajustar_titulo('%s', current_date+20, null, 'Tentando mudar conta paga aí')$q$, t1), 'ainda não pagas');

  -- ===== Estorno: só a diretoria =====
  perform tt.eu(u_fin2);
  perform tt.deve_falhar(format($q$select estornar_pagamento_titulo('%s','Pagamento feito na conta errada')$q$, t1), 'Somente a Diretoria');
  perform tt.eu(u_dir);
  perform tt.deve_falhar(format($q$select estornar_pagamento_titulo('%s','curto')$q$, t1), 'motivo do estorno');
  perform tt.deve_falhar(format($q$select estornar_pagamento_titulo('%s','Pagamento feito na conta errada')$q$, t2), 'não está paga');
  perform estornar_pagamento_titulo(t1, 'Pagamento feito na conta errada');
  assert (select status from titulos_pagar where id = t1) = 'aprovado', 'estorno volta para aprovado';
  assert (select count(*) from titulo_pagamentos where titulo_id = t1 and estornado_em is null) = 0, 'nenhum pagamento ativo';
  assert (select count(*) from titulo_pagamentos where titulo_id = t1) = 1, 'o pagamento antigo fica registrado';
  perform tt.eu(u_fin);
  perform pagar_titulo(t1, current_date, 'TED', 'TED-998877');
  assert (select valor_pago from v_titulos where id = t1) = 3000, 'repagamento sem encargos';
  assert (select count(*) from titulo_pagamentos where titulo_id = t1) = 2, 'histórico com 2 pagamentos (1 estornado)';
  assert (select count(*) from titulo_eventos where titulo_id = t1) >= 5, 'trilha do título (lançado, aprovado, pago, estornado, pago)';

  -- ===== Ajustar e cancelar =====
  perform tt.deve_falhar(format($q$select ajustar_titulo('%s', current_date+20, null, 'curto')$q$, t2), 'motivo do ajuste');
  perform ajustar_titulo(t2, current_date + 20, '34191.79001 01043.510047', 'Fornecedor renegociou o vencimento');
  assert (select vencimento from titulos_pagar where id = t2) = current_date + 20, 'vencimento ajustado';
  assert (select codigo_pagamento from titulos_pagar where id = t2) = '34191.79001 01043.510047', 'código guardado';
  perform tt.deve_falhar(format($q$select cancelar_titulo('%s','curto')$q$, t2), 'motivo');
  assert cancelar_titulo(t2, 'Nota emitida em duplicidade pelo fornecedor') = 1, 'cancelou 1';
  assert (select status from titulos_pagar where id = t2) = 'cancelado', 'cancelado';
  select id into t2 from lancar_titulo('material', o1, f1, null, null, 'NF reemitida', 'NF-101', current_date - 1, current_date + 10, 100,
                                       1, 'dividir', true, 30, null, 'Reemissão após cancelamento, ainda sem recebimento');
  assert t2 is not null, 'documento cancelado pode ser lançado de novo';
  -- cancelar as parcelas restantes do aluguel (da 3ª em diante)
  select id into t3 from titulos_pagar where grupo_id = tg and parcela = 3;
  assert cancelar_titulo(t3, 'Contrato de aluguel rescindido em março', true) = 10, 'cancela da 3ª à 12ª';
  assert (select count(*) from titulos_pagar where grupo_id = tg and status = 'lancado') = 2, 'parcelas 1 e 2 seguem abertas';

  -- ===== Painel e projeção =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar($q$select painel_pagar()$q$, 'Somente Financeiro');
  perform tt.eu(u_fin);
  execute 'reset role';
  insert into notas_fiscais (obra_id, numero, emissao, valor_bruto, vencimento, status) values (o1, 'NF-S-1', current_date - 5, 10000, current_date + 20, 'emitida');
  insert into notas_fiscais (obra_id, numero, emissao, valor_bruto, vencimento, status) values (o1, 'NF-S-2', current_date - 5, 4000, current_date + 25, 'emitida');
  insert into nf_antecipacoes (nf_id, status, prazo, valor_liquido) select id, 'realizada', current_date + 2, 3900 from notas_fiscais where numero = 'NF-S-2';
  execute 'set local role authenticated';
  perform tt.eu(u_fin);
  j := painel_pagar();
  assert jsonb_array_length(j -> 'semanas') = 9, '9 semanas por padrão';
  assert (j ->> 'vencido_qtd')::int = 1 and (j ->> 'vencido_valor')::numeric = 800, 'vencido = a conta de energia';
  select coalesce(sum(valor), 0) into v from titulos_pagar where status in ('lancado', 'aprovado');
  assert (j ->> 'em_aberto_valor')::numeric = v, 'em aberto confere com a soma dos títulos';
  select coalesce(sum((s ->> 'saidas')::numeric), 0) into v2 from jsonb_array_elements(j -> 'semanas') s;
  assert v2 + (j ->> 'adiante_saidas')::numeric = v, 'saídas das semanas + adiante = tudo em aberto (nada some nem duplica)';
  select coalesce(sum((s ->> 'entradas')::numeric), 0) into v2 from jsonb_array_elements(j -> 'semanas') s;
  assert v2 + (j ->> 'adiante_entradas')::numeric = 10000, 'entradas: NF de 10.000; a NF já antecipada não entra de novo';
  assert (j -> 'semanas' -> 0 ->> 'saidas')::numeric >= 800, 'vencidos caem na primeira semana';
  assert (j -> 'semanas' -> 8 ->> 'acumulado')::numeric = ((select sum((s ->> 'entradas')::numeric - (s ->> 'saidas')::numeric) from jsonb_array_elements(j -> 'semanas') s)), 'acumulado fecha';
  assert (j ->> 'pago_30d')::numeric = 3000, 'pago nos últimos 30 dias (o estornado não conta)';
  assert jsonb_array_length(painel_pagar(4) -> 'semanas') = 4, 'horizonte configurável';
  assert (j ->> 'a_aprovar_qtd')::int >= 1, 'há contas a aprovar';

  -- ===== Custos da obra =====
  j := custos_obra(o1);
  assert (j ->> 'compras')::numeric = 6120, 'compras liberadas = 5.000 + 1.120';
  assert (j ->> 'fornecedores_excesso')::numeric = 0, 'após cancelar e relançar menor, não há mais excesso';
  assert (j ->> 'comprometido')::numeric = 6120 + 500, 'comprometido volta a compras + frete';
  assert (j ->> 'fornecedores_pago')::numeric = 3000, 'pago a fornecedores';
  assert (j ->> 'fornecedores_cobrado')::numeric = 3000 + 1600 + 1120 + 500 + 100, 'cobrado (sem cancelados)';
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select custos_obra('%s')$q$, o1), 'não pode ver custos');

  -- ===== Escrita direta negada =====
  perform tt.eu(u_fin);
  perform tt.deve_falhar($q$insert into titulos_pagar (origem, beneficiario, categoria, descricao, emissao, vencimento, valor) values ('geral','X','outros','Teste direto',current_date,current_date,1)$q$, 'permission denied');
  perform tt.deve_falhar(format($q$update titulos_pagar set valor = 1 where id = '%s'$q$, t1), 'permission denied');
  perform tt.deve_falhar(format($q$delete from titulo_pagamentos where titulo_id = '%s'$q$, t1), 'permission denied');
  perform tt.deve_falhar(format($q$update titulo_eventos set texto = 'x' where titulo_id = '%s'$q$, t1), 'permission denied');
  assert (select count(*) from obra_eventos where obra_id = o1 and tipo = 'titulo_pagar') >= 5, 'eventos da obra registrados';

  execute 'reset role';
  execute 'set local role anon';
  begin perform count(*) from titulos_pagar; raise exception 'anon leu titulos_pagar';
  exception when insufficient_privilege then null; end;
  begin perform painel_pagar(); raise exception 'anon executou painel_pagar';
  exception when insufficient_privilege then null; end;
  execute 'reset role';

  raise notice 'TODOS OS TESTES DE CONTAS A PAGAR PASSARAM';
end $$;

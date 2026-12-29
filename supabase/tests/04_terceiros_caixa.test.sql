-- Teste da Fase 4 (Terceiros e caixa de obra). Banco NOVO, após 00_stub_supabase.sql e as migrações 0001 a 0006.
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

-- Obra de R$ 10.000 (custo 6.000) em preparação; p_ate_pedido=false deixa em "aguardando pedido".
create or replace function tt.obra(p_com uuid, p_cli uuid, p_titulo text, p_prep boolean) returns uuid language plpgsql as $$
declare v_obra uuid; v_orc uuid; v_item uuid;
begin
  perform tt.eu(p_com);
  insert into public.obras (cliente_id, titulo) values (p_cli, p_titulo) returning id into v_obra;
  insert into public.orcamentos (obra_id) values (v_obra) returning id into v_orc;
  insert into public.escopo_itens (orcamento_id, descricao, quantidade) values (v_orc, 'Reforma', 100) returning id into v_item;
  insert into public.escopo_valores (item_id, custo_unitario, preco_unitario) values (v_item, 60, 100);
  perform public.enviar_orcamento(v_orc);
  perform public.aprovar_orcamento(v_orc);
  if p_prep then perform public.avancar_etapa(v_obra, 'preparacao', null, '{"pedido_numero":"PO-1"}'); end if;
  return v_obra;
end $$;
grant execute on all functions in schema tt to authenticated;

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_fin2 uuid; u_cam uuid;
  v_cli uuid; oa uuid; ob uuid; oc uuid; t1 uuid; t2 uuid; c1 uuid; c2 uuid; cb uuid;
  p1 uuid; p2 uuid; p3 uuid; p4 uuid; d1 uuid; d2 uuid; d3 uuid; j jsonb; n int;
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
  oa := tt.obra(u_com, v_cli, 'Obra A', true);
  oc := tt.obra(u_com, v_cli, 'Obra C (aguardando pedido)', false);

  -- ===== Terceiros: só financeiro cadastra; campo não vê =====
  perform tt.eu(u_com);
  perform tt.deve_falhar($q$insert into terceiros (nome) values ('X')$q$, 'row-level security');
  perform tt.eu(u_fin);
  insert into terceiros (nome, documento, tipo, chave_pix) values ('Empreiteira Alfa', '11222333000144', 'pj', 'alfa@pix') returning id into t1;
  insert into terceiros (nome, documento, tipo) values ('João Pedreiro', '12345678901', 'pf') returning id into t2;
  perform tt.deve_falhar($q$insert into terceiros (nome, documento) values ('Dup', '11222333000144')$q$, 'duplicate key');
  perform tt.eu(u_cam);  assert (select count(*) from terceiros) = 0, 'campo não vê terceiros';
  perform tt.eu(u_com);  assert (select count(*) from terceiros) = 2, 'comercial vê terceiros';

  -- ===== Contrato: criação e validações =====
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','Empreitada global de alvenaria e acabamento',30000,20,current_date,current_date+90)$q$, oa, t1), 'Somente Financeiro');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','Empreitada global de alvenaria e acabamento',30000,20,current_date,current_date+90)$q$, oc, t1), 'preparação ou execução');
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','curto',30000,20,current_date,current_date+90)$q$, oa, t1), 'objeto');
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','Empreitada global de alvenaria e acabamento',0,20,current_date,current_date+90)$q$, oa, t1), 'valor global');
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','Empreitada global de alvenaria e acabamento',30000,120,current_date,current_date+90)$q$, oa, t1), 'adiantamento');
  perform tt.deve_falhar(format($q$select criar_contrato('%s','%s','Empreitada global de alvenaria e acabamento',30000,20,current_date+10,current_date)$q$, oa, t1), 'Vigência');
  c1 := (criar_contrato(oa, t1, 'Empreitada global de alvenaria e acabamento', 30000, 20, current_date, current_date + 90)).id;
  assert (select status from contratos where id = c1) = 'rascunho', 'nasce rascunho';
  assert (select status from obra_marcos where obra_id = oa and tipo = 'contrato_empreitada') = 'pendente', 'rascunho não libera o marco';
  perform tt.deve_falhar(format($q$select registrar_avanco('%s', 10)$q$, c1), 'Somente Campo');

  -- ===== Ativação: assinatura, documentos e vigência =====
  perform tt.deve_falhar(format($q$select ativar_contrato('%s', current_date, false)$q$, c1), 'conferência dos documentos');
  perform tt.deve_falhar(format($q$select ativar_contrato('%s', current_date + 1, true)$q$, c1), 'assinatura');
  perform tt.deve_falhar(format($q$select ativar_contrato('%s', null, true)$q$, c1), 'assinatura');
  perform ativar_contrato(c1, current_date, true);
  assert (select status from contratos where id = c1) = 'vigente', 'vigente';
  assert (select status from obra_marcos where obra_id = oa and tipo = 'contrato_empreitada') = 'concluido', 'marco do contrato concluído automaticamente';
  perform tt.deve_falhar(format($q$select descartar_contrato('%s')$q$, c1), 'rascunhos');
  perform tt.deve_falhar(format($q$select concluir_marco('%s','contrato_empreitada')$q$, oa), 'automaticamente');

  -- ===== Campo: vê o contrato sem valores =====
  perform tt.eu(u_cam);
  assert (select count(*) from contratos) = 0, 'campo não lê a tabela de contratos';
  assert (select count(*) from contratos_campo(oa)) = 1, 'campo vê o contrato pela função';
  assert (select terceiro from contratos_campo(oa)) = 'Empreiteira Alfa', 'nome do terceiro';
  assert (select count(*) from pagamentos_terceiros) = 0, 'campo não vê pagamentos';

  -- ===== Avanço medido pelo campo =====
  perform registrar_avanco(c1, 30, 'Alvenaria dos 3 pavimentos pronta');
  perform tt.deve_falhar(format($q$select registrar_avanco('%s', 20)$q$, c1), 'maior que o último');
  perform tt.deve_falhar(format($q$select registrar_avanco('%s', 30)$q$, c1), 'maior que o último');
  perform tt.deve_falhar(format($q$select registrar_avanco('%s', 101)$q$, c1), 'no máximo 100');

  -- ===== Pagamentos: limites =====
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','adiantamento',1000,'Adiantamento')$q$, c1), 'Somente Financeiro');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','adiantamento',7000,'Adiantamento inicial')$q$, c1), 'limite');       -- 20% de 30.000 = 6.000
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','xx',100,'Adiantamento inicial')$q$, c1), 'Tipo');
  p1 := (solicitar_pagamento_terceiro(c1, 'adiantamento', 5000, 'Adiantamento inicial')).id;
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','adiantamento',2000,'Mais adiantamento')$q$, c1), 'limite');
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','medicao',5000,'Medição 1')$q$, c1), 'passa do que o avanço');  -- 30% = 9.000; já 5.000
  p2 := (solicitar_pagamento_terceiro(c1, 'medicao', 4000, 'Medição 1 (alvenaria)')).id;                                                  -- fecha 9.000
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','medicao',1,'Medição extra')$q$, c1), 'passa do que o avanço');

  -- ===== Separação de funções =====
  perform tt.deve_falhar(format($q$select aprovar_pagamento_terceiro('%s')$q$, p1), 'não pode aprová-lo');
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select aprovar_pagamento_terceiro('%s')$q$, p1), 'Somente Financeiro');
  perform tt.eu(u_fin2);
  perform tt.deve_falhar(format($q$select registrar_pagamento_terceiro('%s', current_date, 'PIX', 'E123')$q$, p1), 'aprovado antes');
  perform aprovar_pagamento_terceiro(p1);
  perform tt.deve_falhar(format($q$select registrar_pagamento_terceiro('%s', current_date + 1, 'PIX', 'E123')$q$, p1), 'futura');
  perform tt.deve_falhar(format($q$select registrar_pagamento_terceiro('%s', current_date, '', 'E123')$q$, p1), 'forma');
  perform tt.deve_falhar(format($q$select registrar_pagamento_terceiro('%s', current_date, 'PIX', '')$q$, p1), 'comprovante');
  perform registrar_pagamento_terceiro(p1, current_date, 'PIX', 'E2E-0001');
  assert (select status from pagamentos_terceiros where id = p1) = 'pago', 'pago';
  perform tt.deve_falhar(format($q$select cancelar_pagamento_terceiro('%s','Cancelamento indevido de pago')$q$, p1), 'ainda não efetuados');
  perform tt.deve_falhar(format($q$update pagamentos_terceiros set status='pago' where id='%s'$q$, p2), 'permission denied');
  -- diretoria pode aprovar o que ela mesma solicitou; cancelar libera o limite
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select cancelar_pagamento_terceiro('%s','curto')$q$, p2), 'motivo');
  perform cancelar_pagamento_terceiro(p2, 'Medição lançada com valor errado');
  p2 := (solicitar_pagamento_terceiro(c1, 'medicao', 4000, 'Medição 1 (alvenaria) corrigida')).id;
  perform tt.eu(u_dir);
  perform aprovar_pagamento_terceiro(p2);
  perform tt.eu(u_fin);
  perform registrar_pagamento_terceiro(p2, current_date, 'TED', 'TED-77');

  -- ===== Aditivo, encerramento =====
  perform tt.deve_falhar(format($q$select aditar_contrato('%s', 40000, 'Inclusão de mais um pavimento')$q$, c1), 'Somente a Diretoria');
  perform tt.eu(u_dir);
  perform tt.deve_falhar(format($q$select aditar_contrato('%s', 8000, 'Redução indevida abaixo do pago')$q$, c1), 'menor que os pagamentos');
  perform tt.deve_falhar(format($q$select aditar_contrato('%s', 40000, 'curto')$q$, c1), 'motivo');
  perform aditar_contrato(c1, 40000, 'Inclusão de mais um pavimento no escopo');
  assert (select valor_global from contratos where id = c1) = 40000, 'aditivo aplicado';
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select encerrar_contrato('%s')$q$, c1), '100');
  perform tt.eu(u_cam);
  perform registrar_avanco(c1, 100, 'Obra do terceiro concluída');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select encerrar_contrato('%s')$q$, c1), 'Falta pagar');
  p3 := (solicitar_pagamento_terceiro(c1, 'medicao', 31000, 'Medição final')).id;
  perform tt.deve_falhar(format($q$select encerrar_contrato('%s')$q$, c1), 'pendentes');
  perform tt.eu(u_fin2);
  perform aprovar_pagamento_terceiro(p3);
  perform registrar_pagamento_terceiro(p3, current_date, 'PIX', 'E2E-0003');
  perform encerrar_contrato(c1);
  assert (select status from contratos where id = c1) = 'encerrado', 'contrato encerrado e quitado';
  perform tt.deve_falhar(format($q$select solicitar_pagamento_terceiro('%s','medicao',1,'Depois de encerrar')$q$, c1), 'não está vigente');

  -- ===== Rescisão (obra B): reabre o marco =====
  ob := tt.obra(u_com, v_cli, 'Obra B', true);
  perform tt.eu(u_fin);
  cb := (criar_contrato(ob, t2, 'Empreitada de pintura e revestimentos', 8000, 20, current_date, current_date + 60)).id;
  perform ativar_contrato(cb, current_date, true);
  assert (select status from obra_marcos where obra_id = ob and tipo = 'contrato_empreitada') = 'concluido', 'B: marco concluído';
  p4 := (solicitar_pagamento_terceiro(cb, 'adiantamento', 1000, 'Adiantamento de material')).id;
  perform tt.eu(u_dir);
  perform tt.deve_falhar(format($q$select rescindir_contrato('%s','curto')$q$, cb), 'motivo');
  perform tt.deve_falhar(format($q$select rescindir_contrato('%s','Terceiro abandonou a obra sem aviso')$q$, cb), 'pendentes');
  perform cancelar_pagamento_terceiro(p4, 'Contrato será rescindido, sem pagar');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select rescindir_contrato('%s','Terceiro abandonou a obra sem aviso')$q$, cb), 'Somente a Diretoria');
  perform tt.eu(u_dir);
  perform rescindir_contrato(cb, 'Terceiro abandonou a obra sem aviso');
  assert (select status from obra_marcos where obra_id = ob and tipo = 'contrato_empreitada') = 'pendente', 'B: sem contrato vigente o marco volta a pendente';
  perform tt.eu(u_fin);
  -- rascunho pode ser descartado
  cb := (criar_contrato(ob, t2, 'Empreitada de pintura e revestimentos', 8000, 20, current_date, current_date + 60)).id;
  perform descartar_contrato(cb);
  assert not exists (select 1 from contratos where id = cb), 'rascunho descartado';

  -- ===== Caixa de obra (obra A) =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select aportar_caixa('%s', 1000, '%s', 'Aporte inicial do caixa')$q$, oa, u_cam), 'Somente Financeiro');
  perform tt.deve_falhar(format($q$insert into caixa_movimentos (obra_id, tipo, valor, descricao) values ('%s','aporte',999,'x')$q$, oa), 'permission denied');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select aportar_caixa('%s', 1000, '%s', 'Aporte inicial do caixa')$q$, oa, gen_random_uuid()), 'responsável');
  perform aportar_caixa(oa, 1000, u_cam, 'Aporte inicial do caixa');

  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select registrar_despesa_caixa('%s','viagem',100,current_date,'Almoço da equipe','NF 1',null)$q$, oa), 'Categoria');
  perform tt.deve_falhar(format($q$select registrar_despesa_caixa('%s','alimentacao',1200,current_date,'Almoço da equipe','NF 1',null)$q$, oa), 'Saldo do caixa insuficiente');
  perform tt.deve_falhar(format($q$select registrar_despesa_caixa('%s','alimentacao',100,current_date + 1,'Almoço da equipe','NF 1',null)$q$, oa), 'futura');
  d1 := (registrar_despesa_caixa(oa, 'alimentacao', 300, current_date, 'Almoço da equipe de acabamento', 'NF 4411', null)).id;
  perform tt.deve_falhar(format($q$select registrar_despesa_caixa('%s','ferramenta',100,current_date,'Disco de corte avulso',null,null)$q$, oa), 'comprovante');
  d2 := (registrar_despesa_caixa(oa, 'ferramenta', 100, current_date, 'Disco de corte avulso', null, 'Compra em feira sem nota fiscal emitida')).id;
  perform tt.deve_falhar(format($q$select conferir_despesa_caixa('%s', true)$q$, d1), 'Somente Financeiro');

  -- Financeiro lança despesa própria: não confere a própria, a diretoria sim.
  perform tt.eu(u_fin);
  d3 := (registrar_despesa_caixa(oa, 'combustivel', 50, current_date, 'Combustível da caminhonete', 'Cupom 889', null)).id;
  perform tt.deve_falhar(format($q$select conferir_despesa_caixa('%s', true)$q$, d3), 'não pode conferi-la');
  perform conferir_despesa_caixa(d1, true);
  assert (select status from caixa_movimentos where id = d1) = 'conferida', 'conferida';
  perform tt.deve_falhar(format($q$select conferir_despesa_caixa('%s', true)$q$, d1), 'já foi conferida');
  perform tt.deve_falhar(format($q$select conferir_despesa_caixa('%s', false, 'curto')$q$, d2), 'motivo');
  perform conferir_despesa_caixa(d2, false, 'Sem nota fiscal: despesa não aceita, valor volta ao caixa');
  assert (select status from caixa_movimentos where id = d2) = 'glosada', 'glosada';
  perform tt.eu(u_dir);
  perform conferir_despesa_caixa(d3, true);

  -- Saldo: 1000 − 300 − 50 (a glosada de 100 volta ao saldo) = 650
  perform tt.eu(u_fin);
  j := custos_obra(oa);
  assert (j ->> 'caixa_saldo')::numeric = 650, 'saldo do caixa = 650 (glosa devolve ao saldo)';
  perform tt.deve_falhar(format($q$select devolver_saldo_caixa('%s', 700)$q$, oa), 'saldo do caixa');
  perform devolver_saldo_caixa(oa, 650, 'Fim da obra: devolução do saldo');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select registrar_despesa_caixa('%s','alimentacao',1,current_date,'Lanche da equipe','NF 5',null)$q$, oa), 'Saldo do caixa insuficiente');

  -- Quem vê o caixa
  assert (select count(*) from caixa_movimentos) >= 5, 'campo vê o caixa que movimenta';
  perform tt.eu(u_cmp);  assert (select count(*) from caixa_movimentos) >= 5, 'compras vê o caixa';
  perform tt.eu(u_com);  assert (select count(*) from caixa_movimentos) >= 5, 'comercial vê o caixa';

  -- ===== Custos: só financeiro/comercial; comprometido × orçado =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select custos_obra('%s')$q$, oa), 'não pode ver custos');
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select custos_obra('%s')$q$, oa), 'não pode ver custos');
  perform tt.eu(u_fin);
  j := custos_obra(oa);
  assert (j ->> 'orcado_custo')::numeric = 6000, 'custo orçado';
  assert (j ->> 'contratos')::numeric = 40000, 'contratos (o rescindido da obra B fica de fora)';
  assert (j ->> 'contratos_pago')::numeric = 40000, 'pago aos terceiros';
  assert (j ->> 'caixa_gasto')::numeric = 350, 'caixa gasto (glosada fica de fora)';
  assert (j ->> 'comprometido')::numeric = 40350, 'comprometido total';
  assert (j ->> 'saldo_orcado')::numeric = -34350, 'estouro do orçado fica evidente';
  assert (j ->> 'caixa_saldo')::numeric = 0, 'caixa zerado';

  execute 'reset role';
  raise notice 'TODOS OS TESTES DE TERCEIROS E CAIXA PASSARAM';
end $$;

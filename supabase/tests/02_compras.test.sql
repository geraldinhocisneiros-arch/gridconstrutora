-- Teste da Fase 2 (Compras). Rode em banco NOVO, após 00_stub_supabase.sql e as migrações 0001 a 0004.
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

-- Leva uma obra nova até "preparação" (como comercial).
create or replace function tt.preparar(p_com uuid, p_cli uuid, p_titulo text) returns uuid language plpgsql as $$
declare v_obra uuid; v_orc uuid; v_item uuid;
begin
  perform tt.eu(p_com);
  insert into public.obras (cliente_id, titulo) values (p_cli, p_titulo) returning id into v_obra;
  insert into public.orcamentos (obra_id) values (v_obra) returning id into v_orc;
  insert into public.escopo_itens (orcamento_id, descricao, quantidade) values (v_orc, 'Item', 10) returning id into v_item;
  insert into public.escopo_valores (item_id, custo_unitario, preco_unitario) values (v_item, 6, 10);
  perform public.enviar_orcamento(v_orc);
  perform public.aprovar_orcamento(v_orc);
  perform public.avancar_etapa(v_obra, 'preparacao', null, '{"pedido_numero":"PO-1"}');
  return v_obra;
end $$;
grant execute on all functions in schema tt to authenticated;

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_cam uuid;
  v_cli uuid; v_obra uuid; v_obra2 uuid; m1 uuid; m2 uuid; f1 uuid; f2 uuid; f3 uuid; f4 uuid; ft uuid;
  c1 uuid; c2 uuid; c3 uuid; i_m1_c2 uuid; i_m2_c2 uuid; i_m1_c1 uuid; a jsonb; n int;
begin
  insert into auth.users (email) values ('dir@x.com') returning id into u_dir;   -- 1º = diretoria ativa
  insert into auth.users (email) values ('com@x.com') returning id into u_com;
  insert into auth.users (email) values ('cmp@x.com') returning id into u_cmp;
  insert into auth.users (email) values ('fin@x.com') returning id into u_fin;
  insert into auth.users (email) values ('cam@x.com') returning id into u_cam;
  update perfis set papel = 'comercial',  ativo = true where id = u_com;
  update perfis set papel = 'compras',    ativo = true where id = u_cmp;
  update perfis set papel = 'financeiro', ativo = true where id = u_fin;
  update perfis set papel = 'campo',      ativo = true where id = u_cam;

  execute 'set local role authenticated';
  perform tt.eu(u_com);
  insert into clientes (razao_social) values ('Rede Varejo') returning id into v_cli;

  -- ===== Cenário 1: caminho feliz (3 cotações) =====
  v_obra := tt.preparar(u_com, v_cli, 'Obra A');

  -- Campo levanta os materiais, mas não escolhe fornecedor.
  perform tt.eu(u_cam);
  insert into obra_materiais (obra_id, descricao, unidade, quantidade) values (v_obra, 'Porcelanato 60x60', 'm2', 100) returning id into m1;
  insert into obra_materiais (obra_id, descricao, unidade, quantidade) values (v_obra, 'Argamassa AC3', 'sc', 40) returning id into m2;
  perform tt.deve_falhar(format($q$update obra_materiais set justificativa_escolha='texto bem longo' where id='%s'$q$, m1), 'Somente Compras');
  perform tt.deve_falhar($q$insert into fornecedores (razao_social) values ('X')$q$, 'row-level security');
  assert (select count(*) from fornecedores) = 0, 'campo não vê fornecedores';

  -- Compras cadastra fornecedores (comercial não).
  perform tt.eu(u_com);
  perform tt.deve_falhar($q$insert into fornecedores (razao_social) values ('X')$q$, 'row-level security');
  perform tt.eu(u_cmp);
  insert into fornecedores (razao_social, tipo) values ('Forn 1', 'material') returning id into f1;
  insert into fornecedores (razao_social, tipo) values ('Forn 2', 'material') returning id into f2;
  insert into fornecedores (razao_social, tipo) values ('Forn 3', 'ambos')    returning id into f3;
  insert into fornecedores (razao_social, tipo) values ('Forn 4', 'material') returning id into f4;
  insert into fornecedores (razao_social, tipo) values ('Transp 1', 'frete')  returning id into ft;

  -- TRAVA: sem visita técnica não envia.
  perform tt.deve_falhar(format($q$select enviar_compra_aprovacao('%s')$q$, v_obra), 'Visita técnica ainda não realizada');
  perform tt.eu(u_dir);
  perform dispensar_marco(v_obra, 'visita_tecnica', 'Visita dispensada no teste de compras');
  perform dispensar_marco(v_obra, 'relatorio_fotografico', 'Relatório dispensado no teste de compras');

  -- TRAVA: menos de 3 cotações.
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select enviar_compra_aprovacao('%s')$q$, v_obra), 'mínimo 3');
  perform tt.deve_falhar(format($q$insert into cotacoes (obra_id, fornecedor_id) values ('%s','%s')$q$, v_obra, ft), 'não é de material');
  insert into cotacoes (obra_id, fornecedor_id, prazo_entrega_dias, condicao_pagamento) values (v_obra, f1, 5, '28 dias') returning id into c1;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c1, m1, 50), (c1, m2, 30);
  perform tt.deve_falhar(format($q$insert into cotacoes (obra_id, fornecedor_id) values ('%s','%s')$q$, v_obra, f1), 'duplicate key');
  insert into cotacoes (obra_id, fornecedor_id, prazo_entrega_dias) values (v_obra, f2, 3) returning id into c2;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c2, m1, 55), (c2, m2, 28);
  a := analisar_compra(v_obra);
  assert (a ->> 'excecoes')::int = 2, 'com 2 cotações, os 2 materiais estão em exceção';
  insert into cotacoes (obra_id, fornecedor_id) values (v_obra, f3) returning id into c3;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c3, m1, 52), (c3, m2, 31);
  a := analisar_compra(v_obra);
  assert (a ->> 'excecoes')::int = 0, 'com 3 cotações não há exceção';

  -- Escolha do fornecedor.
  select id into i_m1_c2 from cotacao_itens where cotacao_id = c2 and material_id = m1;
  select id into i_m2_c2 from cotacao_itens where cotacao_id = c2 and material_id = m2;
  select id into i_m1_c1 from cotacao_itens where cotacao_id = c1 and material_id = m1;
  perform tt.deve_falhar(format($q$update obra_materiais set cotacao_item_escolhido_id='%s' where id='%s'$q$, i_m1_c2, m2), 'não pertence');
  update obra_materiais set cotacao_item_escolhido_id = i_m1_c2 where id = m1;   -- 55: NÃO é o mais barato (50)
  update obra_materiais set cotacao_item_escolhido_id = i_m2_c2 where id = m2;   -- 28: o mais barato
  perform tt.deve_falhar(format($q$select enviar_compra_aprovacao('%s')$q$, v_obra), 'não é o mais barato');
  update obra_materiais set justificativa_escolha = 'Entrega em 3 dias, os outros levam 5 ou mais' where id = m1;

  perform enviar_compra_aprovacao(v_obra);
  assert (select status from compras where obra_id = v_obra) = 'em_aprovacao', 'compra em aprovação';
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'cotacoes') = 'concluido', 'marco cotações concluído automaticamente';
  assert (select (detalhe ->> 'total')::numeric from obra_eventos where obra_id = v_obra and tipo = 'compra_enviada') = 6620, 'total = 100*55 + 40*28';

  -- Travada: ninguém edita enquanto aguarda aprovação.
  perform tt.deve_falhar(format($q$insert into cotacoes (obra_id, fornecedor_id) values ('%s','%s')$q$, v_obra, f4), 'enviada para aprovação');
  perform tt.deve_falhar(format($q$delete from obra_materiais where id='%s'$q$, m2), 'enviada para aprovação');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$insert into obra_materiais (obra_id, descricao, quantidade) values ('%s','Novo',1)$q$, v_obra), 'enviada para aprovação');

  -- Devolução (somente financeiro/diretoria, com motivo) reabre a edição e desfaz o marco.
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select devolver_compra('%s','motivo suficientemente longo')$q$, v_obra), 'Somente Financeiro');
  perform tt.deve_falhar(format($q$select liberar_compra('%s')$q$, v_obra), 'Somente Financeiro');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select devolver_compra('%s','curto')$q$, v_obra), 'motivo da devolução');
  perform devolver_compra(v_obra, 'Faltou incluir o rejunte na lista');
  assert (select status from compras where obra_id = v_obra) = 'em_cotacao', 'devolvida';
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'cotacoes') = 'pendente', 'marco cotações volta a pendente';
  perform tt.eu(u_cam);
  insert into obra_materiais (obra_id, descricao, unidade, quantidade) values (v_obra, 'Rejunte', 'kg', 20);
  perform tt.eu(u_cmp);
  -- o novo material precisa de cotações: vira exceção justificada
  update obra_materiais set justificativa_poucas_cotacoes = 'Item de baixo valor, comprado junto ao fornecedor 2'
   where obra_id = v_obra and descricao = 'Rejunte';
  perform tt.deve_falhar(format($q$select enviar_compra_aprovacao('%s')$q$, v_obra), 'escolha o fornecedor');
  -- sem preço cotado não dá para escolher; remove o item extra e reenvia
  delete from obra_materiais where obra_id = v_obra and descricao = 'Rejunte';
  perform enviar_compra_aprovacao(v_obra);
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'cotacoes') = 'concluido', 'marco volta a concluído';

  -- Liberação pelo financeiro.
  perform tt.eu(u_fin);
  perform liberar_compra(v_obra);
  assert (select status from compras where obra_id = v_obra) = 'liberada', 'compra liberada';
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'compras_liberadas') = 'concluido', 'marco compras liberadas';

  -- Frete.
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select contratar_frete('%s','%s',500)$q$, v_obra, ft), 'Somente Compras');
  perform tt.deve_falhar(format($q$select concluir_marco('%s','frete')$q$, v_obra), 'não pode concluir');
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','frete')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.deve_falhar(format($q$select registrar_recebimento('%s','[{"material_id":"%s","quantidade":1}]')$q$, v_obra, m1), 'Contrate o frete');
  perform tt.deve_falhar(format($q$select contratar_frete('%s','%s',500)$q$, v_obra, f1), 'não é transportador');
  perform contratar_frete(v_obra, ft, 500, 'Coletar no Forn 2 e levar à obra', 'Forn 2', 'Obra A', null, null);
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'frete') = 'concluido', 'marco frete';

  -- Recebimento: parcial não conclui, total conclui.
  perform tt.eu(u_cam);
  perform registrar_recebimento(v_obra, format('[{"material_id":"%s","quantidade":60}]', m1)::jsonb, 'NF 123', null);
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'materiais_entregues') = 'pendente', 'recebimento parcial não conclui';
  perform tt.deve_falhar(format($q$select registrar_recebimento('%s','[{"material_id":"%s","quantidade":1}]')$q$, v_obra, gen_random_uuid()), 'não pertence');
  perform registrar_recebimento(v_obra, format('[{"material_id":"%s","quantidade":40},{"material_id":"%s","quantidade":40}]', m1, m2)::jsonb, 'NF 124', 'Conferido');
  assert (select status from obra_marcos where obra_id = v_obra and tipo = 'materiais_entregues') = 'concluido', 'recebimento total conclui';

  -- Visibilidade: campo vê recebimento mas não preços/frete; compras vê preços.
  assert (select recebido from v_materiais_resumo where material_id = m1) = 100, 'campo vê o recebido';
  assert (select preco_escolhido from v_materiais_resumo where material_id = m1) is null, 'campo não vê preço';
  assert (select count(*) from fretes) = 0 and (select count(*) from cotacoes) = 0, 'campo não vê frete nem cotações';
  perform tt.eu(u_cmp);
  assert (select preco_escolhido from v_materiais_resumo where material_id = m1) = 55, 'compras vê o preço escolhido';
  assert (select count(*) from fretes) = 1, 'compras vê o frete';
  perform tt.deve_falhar(format($q$update compras set status='em_cotacao' where obra_id='%s'$q$, v_obra), 'permission denied');
  perform tt.deve_falhar(format($q$insert into fretes (obra_id, fornecedor_id, valor) values ('%s','%s',1)$q$, v_obra, ft), 'permission denied');

  -- Com tudo pronto (contrato dispensado pela diretoria), a obra pode iniciar.
  perform tt.eu(u_dir);
  perform dispensar_marco(v_obra, 'contrato_empreitada', 'Mão de obra própria nesta obra');
  perform tt.eu(u_com);
  assert (select marcos_pendentes from v_obras_painel where id = v_obra) = 0, 'sem pendências';
  perform avancar_etapa(v_obra, 'em_execucao');

  -- ===== Cenário 2: exceção (menos de 3 cotações) só a diretoria libera =====
  v_obra2 := tt.preparar(u_com, v_cli, 'Obra B');
  perform tt.eu(u_cam);
  insert into obra_materiais (obra_id, descricao, quantidade) values (v_obra2, 'Tinta acrílica', 10) returning id into m1;
  perform tt.eu(u_dir);
  perform dispensar_marco(v_obra2, 'visita_tecnica', 'Visita dispensada no teste de compras');
  perform tt.eu(u_cmp);
  insert into cotacoes (obra_id, fornecedor_id) values (v_obra2, f1) returning id into c1;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c1, m1, 200);
  insert into cotacoes (obra_id, fornecedor_id) values (v_obra2, f2) returning id into c2;
  insert into cotacao_itens (cotacao_id, material_id, preco_unitario) values (c2, m1, 210);
  select id into i_m1_c1 from cotacao_itens where cotacao_id = c1;
  update obra_materiais set cotacao_item_escolhido_id = i_m1_c1 where id = m1;
  perform tt.deve_falhar(format($q$select enviar_compra_aprovacao('%s')$q$, v_obra2), 'mínimo 3');
  update obra_materiais set justificativa_poucas_cotacoes = 'Só dois fornecedores atendem a cor padrão da rede' where id = m1;
  perform enviar_compra_aprovacao(v_obra2);
  assert (select status from obra_marcos where obra_id = v_obra2 and tipo = 'cotacoes') = 'pendente', 'exceção: cotações seguem pendentes';
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select liberar_compra('%s')$q$, v_obra2), 'pela diretoria');
  perform tt.eu(u_dir);
  perform liberar_compra(v_obra2);
  assert (select status from obra_marcos where obra_id = v_obra2 and tipo = 'cotacoes') = 'dispensado', 'diretoria libera e a exceção fica registrada';
  assert (select observacao from obra_marcos where obra_id = v_obra2 and tipo = 'cotacoes') like '%Tinta acrílica%', 'justificativa auditada no marco';
  assert (select status from obra_marcos where obra_id = v_obra2 and tipo = 'compras_liberadas') = 'concluido', 'compras liberadas';

  execute 'reset role';
  raise notice 'TODOS OS TESTES DE COMPRAS PASSARAM';
end $$;

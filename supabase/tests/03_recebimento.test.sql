-- Teste da Fase 3 (Recebimento). Rode em banco NOVO, após 00_stub_supabase.sql e as migrações 0001 a 0005.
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

-- Leva uma obra de R$ 10.000 (100 × R$ 100) até "concluída", dispensando os marcos como diretoria.
create or replace function tt.obra_concluida(p_com uuid, p_dir uuid, p_cli uuid, p_titulo text) returns uuid language plpgsql as $$
declare v_obra uuid; v_orc uuid; v_item uuid; t text;
begin
  perform tt.eu(p_com);
  insert into public.obras (cliente_id, titulo) values (p_cli, p_titulo) returning id into v_obra;
  insert into public.orcamentos (obra_id) values (v_obra) returning id into v_orc;
  insert into public.escopo_itens (orcamento_id, descricao, quantidade) values (v_orc, 'Reforma', 100) returning id into v_item;
  insert into public.escopo_valores (item_id, custo_unitario, preco_unitario) values (v_item, 60, 100);
  perform public.enviar_orcamento(v_orc);
  perform public.aprovar_orcamento(v_orc);
  perform public.avancar_etapa(v_obra, 'preparacao', null, '{"pedido_numero":"PO-1"}');
  perform tt.eu(p_dir);
  foreach t in array array['visita_tecnica','relatorio_fotografico','cotacoes','compras_liberadas','frete','materiais_entregues','contrato_empreitada'] loop
    perform public.dispensar_marco(v_obra, t::public.marco_tipo, 'Dispensado no teste de recebimento');
  end loop;
  perform tt.eu(p_com);
  perform public.avancar_etapa(v_obra, 'em_execucao');
  perform public.concluir_marco(v_obra, 'termo_aceite');
  perform public.avancar_etapa(v_obra, 'concluida');
  return v_obra;
end $$;
grant execute on all functions in schema tt to authenticated;

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_cam uuid;
  v_cli uuid; oa uuid; ob uuid; nf1 uuid; nf2 uuid; nf3 uuid; nfb uuid; rec record; n int;
begin
  insert into auth.users (email) values ('dir@x.com') returning id into u_dir;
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
  insert into clientes (razao_social) values ('Rede Varejo') returning id into v_cli;   -- prazo padrão: 60 dias

  -- ===== Obra A: ciclo completo =====
  oa := tt.obra_concluida(u_com, u_dir, v_cli, 'Obra A');

  -- Só o financeiro registra; comercial vê, campo e compras não veem nada.
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,6000)$q$, oa), 'Somente Financeiro');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,6000)$q$, oa), 'Somente Financeiro');

  -- Validações da NF.
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date + 1,6000)$q$, oa), 'futura');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date - 1,6000)$q$, oa), 'anterior à conclusão');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,10500)$q$, oa), 'passaria do valor aprovado');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','',current_date,6000)$q$, oa), 'número da NF');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,6000,'[{"tipo":"iss","valor":6000}]')$q$, oa), 'maiores');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,6000,'[{"tipo":"iss","valor":10},{"tipo":"iss","valor":20}]')$q$, oa), 'mais de uma vez');

  -- NF 1: R$ 6.000 com retenções esperadas de 870.
  nf1 := (registrar_nota_fiscal(oa, '1001', current_date, 6000,
          '[{"tipo":"iss","valor":120},{"tipo":"inss","valor":660},{"tipo":"irrf","valor":90}]')).id;
  assert (select etapa from obras where id = oa) = 'faturada', 'obra vira faturada na 1ª NF';
  assert (select vencimento from notas_fiscais where id = nf1) = current_date + 60, 'vencimento = emissão + prazo do cliente (60)';
  assert (select prazo from nf_antecipacoes where nf_id = nf1) = current_date + 7, 'prazo de antecipação = emissão + 7';
  assert (select dias_para_antecipar from v_recebiveis where nf_id = nf1) = 7, 'faltam 7 dias para decidir';
  assert (select liquido_esperado from v_recebiveis where nf_id = nf1) = 5130, 'líquido esperado = 6000 − 870';
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1001',current_date,1000)$q$, oa), 'Já existe uma NF');
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1002',current_date,5000)$q$, oa), 'passaria do valor aprovado');

  -- Escrita direta é negada.
  perform tt.deve_falhar(format($q$update notas_fiscais set status='quitada' where id='%s'$q$, nf1), 'permission denied');
  perform tt.deve_falhar(format($q$insert into notas_fiscais (obra_id, numero, emissao, valor_bruto, vencimento) values ('%s','9',current_date,1,current_date)$q$, oa), 'permission denied');
  perform tt.deve_falhar(format($q$update nf_pagamentos set valor_recebido = 1$q$), 'permission denied');

  -- Quem enxerga o quê.
  assert (select count(*) from notas_fiscais) = 1, 'financeiro vê a NF';
  perform tt.eu(u_com);  assert (select count(*) from v_recebiveis) = 1, 'comercial vê os recebíveis';
  perform tt.eu(u_cam);  assert (select count(*) from v_recebiveis) = 0 and (select count(*) from notas_fiscais) = 0, 'campo não vê';
  perform tt.eu(u_cmp);  assert (select count(*) from v_recebiveis) = 0, 'compras não vê';
  perform tt.eu(u_fin);

  -- Portal e vencimento.
  perform tt.deve_falhar(format($q$select lancar_nf_portal('%s', current_date, 'P1', current_date + 90)$q$, nf1), 'motivo');
  perform lancar_nf_portal(nf1, current_date, 'PROTO-1');
  assert (select status from notas_fiscais where id = nf1) = 'no_portal', 'NF no portal';
  perform tt.deve_falhar(format($q$select lancar_nf_portal('%s')$q$, nf1), 'já foi lançada');
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select ajustar_vencimento('%s', current_date + 70, 'Cliente conta o prazo do portal')$q$, nf1), 'Somente Financeiro');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select ajustar_vencimento('%s', current_date + 70, 'curto')$q$, nf1), 'motivo');
  perform ajustar_vencimento(nf1, current_date + 70, 'Cliente conta o prazo a partir do portal');
  assert (select vencimento from notas_fiscais where id = nf1) = current_date + 70, 'vencimento ajustado';

  -- Antecipação: etapas e dispensa só pela diretoria.
  perform tt.deve_falhar(format($q$select concluir_antecipacao('%s', current_date, 5000)$q$, nf1), 'Solicite a antecipação');
  perform tt.deve_falhar(format($q$select dispensar_antecipacao('%s','Fluxo de caixa confortável este mês')$q$, nf1), 'Diretoria');
  perform tt.deve_falhar(format($q$select solicitar_antecipacao('%s','')$q$, nf1), 'instituição');
  perform solicitar_antecipacao(nf1, 'Banco X');
  perform tt.deve_falhar(format($q$select solicitar_antecipacao('%s','Banco X')$q$, nf1), 'já está');
  perform tt.deve_falhar(format($q$select concluir_antecipacao('%s', current_date, 5200)$q$, nf1), 'não pode passar');
  perform tt.deve_falhar(format($q$select registrar_pagamento_nf('%s', current_date, 5130)$q$, nf1), 'antecipação solicitada');
  perform tt.deve_falhar(format($q$select cancelar_nota_fiscal('%s','Emitida com valor errado por engano')$q$, nf1), 'antecipação');
  perform concluir_antecipacao(nf1, current_date, 5000);
  assert (select custo from nf_antecipacoes where nf_id = nf1) = 130, 'custo da antecipação = 5130 − 5000';

  -- NF 2 (R$ 4.000, sem retenção esperada).
  nf2 := (registrar_nota_fiscal(oa, '1002', current_date, 4000)).id;

  -- Pagamento da NF 1: retenções aplicadas = esperadas, valor fecha.
  perform tt.deve_falhar(format($q$select registrar_pagamento_nf('%s', current_date + 1, 5130)$q$, nf1), 'inválida');
  perform registrar_pagamento_nf(nf1, current_date, 5130,
          '[{"tipo":"iss","valor":120},{"tipo":"inss","valor":660},{"tipo":"irrf","valor":90}]');
  assert (select status from notas_fiscais where id = nf1) = 'quitada', 'NF 1 quitada';
  assert (select etapa from obras where id = oa) = 'faturada', 'ainda falta a NF 2';
  perform tt.deve_falhar(format($q$select registrar_pagamento_nf('%s', current_date, 5130)$q$, nf1), 'não está em aberto');

  -- Pagamento da NF 2: cliente reteve ISS não previsto e pagou a menos → exige justificativa.
  perform tt.deve_falhar(format($q$select registrar_pagamento_nf('%s', current_date, 3000, '[{"tipo":"iss","valor":80}]')$q$, nf2), 'não fecha');
  perform registrar_pagamento_nf(nf2, current_date, 3000, '[{"tipo":"iss","valor":80}]', 'Glosa de R$ 920 por item contestado pelo cliente');
  select * into rec from v_recebiveis where nf_id = nf2;
  assert rec.diferenca = 920 and rec.ret_aplicada = 80 and rec.ret_esperada = 0, 'divergência e retenção não prevista ficam visíveis';
  assert (select status from nf_antecipacoes where nf_id = nf2) = 'dispensada', 'antecipação pendente é encerrada ao quitar';
  assert (select etapa from obras where id = oa) = 'recebida', 'tudo faturado e quitado → obra recebida';
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','1003',current_date,1)$q$, oa), 'obra concluída');
  assert (select count(*) from obra_eventos where obra_id = oa and tipo in ('nf_registrada','nf_quitada','antecipacao','nf_portal')) >= 7, 'auditoria registrada';

  -- ===== Obra B: cancelamento, número queimado e dispensa pela diretoria =====
  ob := tt.obra_concluida(u_com, u_dir, v_cli, 'Obra B');
  perform tt.eu(u_fin);
  nfb := (registrar_nota_fiscal(ob, '2001', current_date, 10000)).id;
  assert (select etapa from obras where id = ob) = 'faturada', 'B faturada';
  perform tt.deve_falhar(format($q$select cancelar_nota_fiscal('%s','curto')$q$, nfb), 'motivo');
  perform cancelar_nota_fiscal(nfb, 'Valor emitido errado, será reemitida');
  assert (select etapa from obras where id = ob) = 'concluida', 'sem NF ativa a obra volta a concluída';
  assert (select status from nf_antecipacoes where nf_id = nfb) = 'dispensada', 'antecipação da NF cancelada encerrada';
  perform tt.deve_falhar(format($q$select registrar_nota_fiscal('%s','2001',current_date,10000)$q$, ob), 'Já existe uma NF');
  nf3 := (registrar_nota_fiscal(ob, '2002', current_date, 10000)).id;
  perform solicitar_antecipacao(nf3, 'FIDC Y');
  perform tt.eu(u_dir);
  perform dispensar_antecipacao(nf3, 'Taxa acima do aceitável; caixa suporta os 60 dias');
  assert (select status from nf_antecipacoes where nf_id = nf3) = 'dispensada', 'diretoria dispensa com justificativa';

  -- ===== Alertas por data (simulando NF antiga, como dono do banco) =====
  execute 'reset role';
  update notas_fiscais set emissao = current_date - 80, vencimento = current_date - 20 where id = nf3;
  update nf_antecipacoes set prazo = current_date - 73 where nf_id = nf3;
  execute 'set local role authenticated';
  perform tt.eu(u_fin);
  assert (select situacao from v_recebiveis where nf_id = nf3) = 'vencida', 'NF vencida aparece como vencida';
  assert (select dias_para_vencer from v_recebiveis where nf_id = nf3) = -20, 'dias de atraso';

  execute 'reset role';
  raise notice 'TODOS OS TESTES DE RECEBIMENTO PASSARAM';
end $$;

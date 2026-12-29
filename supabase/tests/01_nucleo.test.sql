-- Teste do núcleo: percorre o fluxo com papéis diferentes e tenta burlar as travas.
-- Uso (Postgres de teste, após 00_stub_supabase.sql e as migrações 0001 a 0004):
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/01_nucleo.test.sql
create schema if not exists tt;
grant usage on schema tt to authenticated;

-- Executa sql e exige erro cujo texto contenha frag.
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
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
end $$;
grant execute on all functions in schema tt to authenticated;

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_cam uuid; u_novo uuid;
  v_cli uuid; v_obra uuid; v_orc uuid; v_item uuid; n int; v_val numeric; v_etapa public.etapa_obra; v_prazo date;
begin
  -- Usuários (como superuser): o 1º vira diretoria ativa, os demais nascem inativos.
  insert into auth.users (email) values ('dir@x.com') returning id into u_dir;
  insert into auth.users (email) values ('com@x.com') returning id into u_com;
  insert into auth.users (email) values ('cmp@x.com') returning id into u_cmp;
  insert into auth.users (email) values ('fin@x.com') returning id into u_fin;
  insert into auth.users (email) values ('cam@x.com') returning id into u_cam;
  insert into auth.users (email) values ('novo@x.com') returning id into u_novo;
  assert (select papel from perfis where id = u_dir) = 'diretoria' and (select ativo from perfis where id = u_dir), 'primeiro usuário deve ser diretoria ativa';
  assert (select count(*) from perfis where ativo) = 1, 'demais usuários devem nascer inativos';

  -- Diretoria ativa os demais.
  execute 'set local role authenticated';
  perform tt.eu(u_dir);
  update perfis set papel = 'comercial',  ativo = true where id = u_com;
  update perfis set papel = 'compras',    ativo = true where id = u_cmp;
  update perfis set papel = 'financeiro', ativo = true where id = u_fin;
  update perfis set papel = 'campo',      ativo = true where id = u_cam;
  assert (select count(*) from perfis where ativo) = 5, 'diretoria deve conseguir ativar usuários';
  perform tt.deve_falhar($q$update perfis set papel='campo' where id = (select id from perfis where papel='diretoria')$q$, 'próprio papel');

  -- Usuário inativo: não enxerga nem escreve nada.
  perform tt.eu(u_novo);
  assert (select count(*) from clientes) = 0 and (select count(*) from obras) = 0, 'inativo não vê dados';
  perform tt.deve_falhar($q$insert into clientes (razao_social) values ('X')$q$, 'row-level security');
  update perfis set papel = 'diretoria', ativo = true where id = u_novo;
  assert (select papel from perfis where id = u_novo) = 'campo', 'inativo não pode se promover';

  -- Comercial cadastra cliente e obra.
  perform tt.eu(u_com);
  insert into clientes (razao_social, nome_fantasia) values ('Rede Varejo SA', 'Varejo') returning id into v_cli;
  insert into obras (cliente_id, titulo, loja, cidade, uf, etapa, pedido_numero)
    values (v_cli, 'Reforma Loja Centro', 'Loja 12', 'Goiânia', 'GO', 'em_execucao', 'FRAUDE') returning id into v_obra;
  select etapa into v_etapa from obras where id = v_obra;
  assert v_etapa = 'solicitacao', 'obra deve nascer em solicitação mesmo se o cliente tentar forçar etapa';
  assert (select pedido_numero from obras where id = v_obra) is null, 'pedido não pode ser forçado no insert';
  assert (select codigo from obras where id = v_obra) like 'OB-%-0001', 'código sequencial';

  -- Tentativas de burlar o fluxo.
  perform tt.deve_falhar(format($q$update obras set etapa='em_execucao' where id='%s'$q$, v_obra), 'controlado pelo fluxo');
  perform tt.deve_falhar(format($q$update obras set pedido_numero='123' where id='%s'$q$, v_obra), 'controlado pelo fluxo');
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','preparacao')$q$, v_obra), 'não é possível ir');
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','orcamento_enviado')$q$, v_obra), 'enviar/aprovar');

  -- Orçamento: sem itens / sem preço não envia.
  insert into orcamentos (obra_id) values (v_obra) returning id into v_orc;
  assert (select tipo from orcamentos where id = v_orc) = 'original', 'primeiro orçamento é original';
  perform tt.deve_falhar(format($q$select enviar_orcamento('%s')$q$, v_orc), 'ao menos 1 item');
  insert into escopo_itens (orcamento_id, descricao, unidade, quantidade) values (v_orc, 'Piso porcelanato', 'm2', 100) returning id into v_item;
  perform tt.deve_falhar(format($q$select enviar_orcamento('%s')$q$, v_orc), 'sem preço');
  insert into escopo_valores (item_id, custo_unitario, preco_unitario) values (v_item, 60, 100);
  perform tt.deve_falhar(format($q$update orcamentos set status='aprovado' where id='%s'$q$, v_orc), 'ações do orçamento');

  -- Compras/financeiro: papéis sem permissão para enviar.
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select enviar_orcamento('%s')$q$, v_orc), 'não pode enviar');

  perform tt.eu(u_com);
  perform enviar_orcamento(v_orc);
  assert (select etapa from obras where id = v_obra) = 'orcamento_enviado', 'envio avança a etapa';
  perform tt.deve_falhar(format($q$update escopo_itens set quantidade=1 where id='%s'$q$, v_item), 'já enviado');
  perform tt.deve_falhar(format($q$update escopo_valores set preco_unitario=1 where item_id='%s'$q$, v_item), 'já enviado');
  perform aprovar_orcamento(v_orc);
  assert (select etapa from obras where id = v_obra) = 'aguardando_pedido', 'aprovação avança a etapa';
  assert (select orcamento_vigente_id from obras where id = v_obra) = v_orc, 'orçamento vigente definido';

  -- Regressão: burlas feitas DEPOIS de chamar funções do fluxo, na MESMA transação, continuam barradas.
  perform tt.deve_falhar(format($q$update obras set etapa='concluida' where id='%s'$q$, v_obra), 'controlado pelo fluxo');
  perform tt.deve_falhar(format($q$update obras set pedido_numero='FRAUDE' where id='%s'$q$, v_obra), 'controlado pelo fluxo');
  perform tt.deve_falhar(format($q$update orcamentos set status='rascunho' where id='%s'$q$, v_orc), 'ações do orçamento');

  -- Valores: comercial vê margem; campo e compras NÃO veem preço/custo.
  select valor_aprovado into v_val from v_obras_painel where id = v_obra;
  assert v_val = 10000 and (select margem_prevista_pct from v_obras_painel where id = v_obra) = 40.0, 'comercial vê valor e margem';
  perform tt.eu(u_cam);
  assert (select count(*) from escopo_valores) = 0, 'campo não vê valores';
  assert (select valor_aprovado from v_obras_painel where id = v_obra) is null, 'campo não vê valor aprovado';
  assert (select count(*) from escopo_itens) = 1, 'campo vê o escopo (sem valores)';
  perform tt.eu(u_cmp);
  assert (select count(*) from escopo_valores) = 0, 'compras não vê valores';

  -- TRAVA do pedido do cliente.
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','preparacao','', '{"pedido_numero":"1"}')$q$, v_obra), 'não pode executar');
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','preparacao')$q$, v_obra), 'número do pedido');
  perform avancar_etapa(v_obra, 'preparacao', null, '{"pedido_numero":"PO-7788","pedido_recebido_em":"2026-03-02"}');
  select prazo_inicio into v_prazo from obras where id = v_obra;
  assert v_prazo = date '2026-03-09', 'prazo de início = pedido + 7 dias';
  assert (select count(*) from obra_marcos where obra_id = v_obra) = 8, 'marcos criados';
  assert (select situacao_prazo from v_obras_painel where id = v_obra) = 'atrasada', 'pedido antigo deve aparecer como atrasado';
  assert (select marcos_pendentes from v_obras_painel where id = v_obra) = 7, '7 marcos exigidos para execução';

  -- TRAVA de início: pendências.
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','em_execucao')$q$, v_obra), 'Pendências para iniciar');

  -- Marcos: dependências, papéis e módulos.
  perform tt.eu(u_cam);
  -- Fase 5: visita e relatório fotográfico são do módulo Campo (ver 05_campo); à mão, só a diretoria dispensa.
  perform tt.deve_falhar(format($q$select concluir_marco('%s','relatorio_fotografico')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.deve_falhar(format($q$select concluir_marco('%s','visita_tecnica')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.eu(u_dir);
  perform dispensar_marco(v_obra, 'visita_tecnica', 'Visita feita com o gerente da loja (teste do núcleo)');
  perform dispensar_marco(v_obra, 'relatorio_fotografico', 'Relatório dispensado no teste do núcleo');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','termo_aceite')$q$, v_obra), 'em execução');
  perform tt.deve_falhar(format($q$select dispensar_marco('%s','visita_tecnica','de novo')$q$, v_obra), 'Somente a diretoria');
  perform tt.deve_falhar(format($q$select concluir_marco('%s','cotacoes')$q$, v_obra), 'não pode concluir');
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','cotacoes')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.deve_falhar(format($q$select dispensar_marco('%s','cotacoes','sem tempo')$q$, v_obra), 'Somente a diretoria');
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select dispensar_marco('%s','cotacoes','fornecedor único aprovado pelo cliente')$q$, v_obra), 'Somente a diretoria');

  -- Diretoria dispensa com justificativa (auditado).
  perform tt.eu(u_dir);
  perform tt.deve_falhar(format($q$select dispensar_marco('%s','cotacoes','curto')$q$, v_obra), 'justificativa');
  perform dispensar_marco(v_obra, 'cotacoes', 'Fornecedor exclusivo exigido pelo cliente (padrão da rede)');
  perform dispensar_marco(v_obra, 'compras_liberadas', 'Compra única já aprovada pelo cliente');
  perform dispensar_marco(v_obra, 'contrato_empreitada', 'Mão de obra própria nesta obra, sem terceiros');

  -- Fase 2: frete e materiais entregues são do módulo de compras; sem ele, só a diretoria dispensa.
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','frete')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','materiais_entregues')$q$, v_obra), 'automaticamente pelo módulo');
  perform tt.eu(u_dir);
  perform dispensar_marco(v_obra, 'frete', 'Retirada feita pela própria equipe, sem transportadora');
  perform dispensar_marco(v_obra, 'materiais_entregues', 'Obra somente de mão de obra, sem materiais');

  perform tt.eu(u_com);
  perform avancar_etapa(v_obra, 'em_execucao', null, '{"inicio_real":"2026-03-12"}');
  assert (select etapa from obras where id = v_obra) = 'em_execucao', 'obra iniciada';
  assert (select (detalhe ->> 'atraso_dias')::int from obra_eventos where obra_id = v_obra and para = 'em_execucao') = 3, 'atraso de início registrado (3 dias)';

  -- TRAVA de conclusão: termo de aceite.
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','concluida')$q$, v_obra), 'Termo de aceite');
  perform tt.eu(u_cam);
  perform concluir_marco(v_obra, 'termo_aceite', 'Assinado pelo gerente da loja');
  perform avancar_etapa(v_obra, 'concluida');
  assert (select etapa from obras where id = v_obra) = 'concluida', 'obra concluída';

  -- Auditoria: tudo registrado e imutável.
  select count(*) into n from obra_eventos where obra_id = v_obra;
  assert n >= 11, format('eventos de auditoria esperados >= 11, veio %s', n);
  perform tt.deve_falhar(format($q$delete from obra_eventos where obra_id='%s'$q$, v_obra), 'permission denied');
  perform tt.deve_falhar(format($q$update obra_marcos set status='concluido' where obra_id='%s'$q$, v_obra), 'permission denied');
  perform tt.deve_falhar(format($q$delete from obras where id='%s'$q$, v_obra), 'permission denied');

  -- Encerramento exige justificativa; revisão copia o escopo vigente.
  perform tt.eu(u_com);
  insert into obras (cliente_id, titulo) values (v_cli, 'Outra') returning id into v_obra;
  perform tt.deve_falhar(format($q$select avancar_etapa('%s','cancelada','x')$q$, v_obra), 'justificativa');
  perform avancar_etapa(v_obra, 'cancelada', 'Cliente desistiu antes do orçamento');
  assert (select etapa from obras where id = v_obra) = 'cancelada', 'cancelamento com justificativa';

  execute 'reset role';
  raise notice 'TODOS OS TESTES PASSARAM';
end $$;

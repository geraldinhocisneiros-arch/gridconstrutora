-- Teste da Fase 5 (Campo: visita, fotos, relatório, ferramentas alugadas, viagens). Banco NOVO, após o stub e as migrações 0001 a 0007.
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

do $$
declare
  u_dir uuid; u_com uuid; u_cmp uuid; u_fin uuid; u_fin2 uuid; u_cam uuid; u_cam2 uuid; u_off uuid;
  v_cli uuid; oa uuid; ob uuid; vis uuid; vis2 uuid; r1 uuid; r2 uuid; f1 uuid; f2 uuid; f3 uuid; f4 uuid;
  l1 uuid; l2 uuid; l3 uuid; vg uuid; vg2 uuid; cv1 uuid; cv2 uuid; cv3 uuid; j jsonb; n int; x numeric;
begin
  insert into auth.users (email) values ('dir@x.com') returning id into u_dir;
  insert into auth.users (email) values ('com@x.com') returning id into u_com;
  insert into auth.users (email) values ('cmp@x.com') returning id into u_cmp;
  insert into auth.users (email) values ('fin@x.com') returning id into u_fin;
  insert into auth.users (email) values ('fin2@x.com') returning id into u_fin2;
  insert into auth.users (email) values ('cam@x.com') returning id into u_cam;
  insert into auth.users (email) values ('cam2@x.com') returning id into u_cam2;
  insert into auth.users (email) values ('off@x.com') returning id into u_off;   -- fica inativo
  update perfis set papel = 'comercial',  ativo = true where id = u_com;
  update perfis set papel = 'compras',    ativo = true where id = u_cmp;
  update perfis set papel = 'financeiro', ativo = true where id in (u_fin, u_fin2);
  update perfis set papel = 'campo',      ativo = true where id in (u_cam, u_cam2);

  execute 'set local role authenticated';
  perform tt.eu(u_com);
  insert into clientes (razao_social) values ('Rede Varejo') returning id into v_cli;
  oa := tt.obra(u_com, v_cli, 'Obra A', true);
  ob := tt.obra(u_com, v_cli, 'Obra B', true);

  -- ===== Marcos agora são do módulo =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select concluir_marco('%s','visita_tecnica')$q$, oa), 'automaticamente pelo módulo');

  -- ===== Visita técnica =====
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$select iniciar_visita('%s', current_date)$q$, oa), 'Somente Campo ou Comercial');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select iniciar_visita('%s', current_date + 1)$q$, oa), 'não pode ser futura');
  vis := (iniciar_visita(oa, current_date, null, 'Visita com o gerente da loja')).id;
  assert (select responsavel_id from visitas where id = vis) = u_cam, 'responsável padrão = quem registra';
  perform tt.deve_falhar(format($q$select iniciar_visita('%s', current_date)$q$, oa), 'Já existe uma visita aberta');
  perform tt.deve_falhar(format($q$select concluir_visita('%s', 'curto')$q$, vis), 'mínimo 20');
  perform tt.deve_falhar(format($q$select concluir_visita('%s', 'Loja com piso cerâmico trincado em 3 ambientes')$q$, vis), 'levantamento de materiais');
  insert into obra_materiais (obra_id, descricao, quantidade) values (oa, 'Porcelanato 60x60', 100);
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select concluir_visita('%s', 'Loja com piso cerâmico trincado em 3 ambientes')$q$, vis), 'Somente Campo ou Comercial');
  perform tt.eu(u_cam);
  perform concluir_visita(vis, 'Loja com piso cerâmico trincado em 3 ambientes');
  assert (select status from obra_marcos where obra_id = oa and tipo = 'visita_tecnica') = 'concluido', 'marco da visita concluído pelo módulo';
  perform tt.deve_falhar(format($q$select concluir_visita('%s', 'Loja com piso cerâmico trincado em 3 ambientes')$q$, vis), 'já foi concluída');
  assert (select count(*) from visitas where obra_id = oa) = 1, 'visita registrada';
  perform tt.deve_falhar($q$insert into visitas (obra_id, data, responsavel_id) values (gen_random_uuid(), current_date, gen_random_uuid())$q$, 'permission denied');

  -- ===== Fotos =====
  perform tt.eu(u_cmp);
  perform tt.deve_falhar(format($q$insert into storage.objects (bucket_id, name) values ('obra-fotos', '%s/x.jpg')$q$, oa), 'row-level security');
  perform tt.eu(u_cam);
  perform tt.deve_falhar($q$insert into storage.objects (bucket_id, name) values ('obra-fotos', 'pasta-inexistente/x.jpg')$q$, 'row-level security');
  perform tt.deve_falhar(format($q$select registrar_foto('%s', '%s/nao-enviada.jpg')$q$, oa, oa), 'não foi encontrado');
  insert into storage.objects (bucket_id, name) values ('obra-fotos', oa || '/1.jpg'), ('obra-fotos', oa || '/2.jpg'), ('obra-fotos', oa || '/3.jpg'), ('obra-fotos', oa || '/4.jpg'), ('obra-fotos', oa || '/5.jpg'), ('obra-fotos', ob || '/b1.jpg');
  perform tt.deve_falhar(format($q$select registrar_foto('%s', '%s/b1.jpg')$q$, oa, ob), 'Caminho da foto inválido');
  perform tt.deve_falhar(format($q$select registrar_foto('%s', '%s/b1.jpg', '%s')$q$, ob, ob, vis), 'Visita não pertence');
  f1 := (registrar_foto(oa, oa || '/1.jpg', vis, 'Fachada', 'Fachada com infiltração')).id;
  f2 := (registrar_foto(oa, oa || '/2.jpg', vis, 'Salão', 'Piso trincado')).id;
  f3 := (registrar_foto(oa, oa || '/3.jpg', vis, 'Banheiro', null)).id;
  f4 := (registrar_foto(oa, oa || '/4.jpg')).id;
  perform tt.deve_falhar(format($q$select registrar_foto('%s', '%s/1.jpg')$q$, oa, oa), 'duplicate key');
  perform atualizar_foto(f3, 'Banheiro masculino', 'Azulejo solto');
  assert (select ambiente from obra_fotos where id = f3) = 'Banheiro masculino', 'foto atualizada';
  perform tt.eu(u_cmp);
  assert (select count(*) from obra_fotos where obra_id = oa) = 4, 'todos os ativos veem as fotos';
  perform tt.deve_falhar(format($q$select descartar_foto('%s', 'tentativa')$q$, f4), 'Somente Campo ou Comercial');
  perform tt.eu(u_off);
  assert (select count(*) from obra_fotos) = 0, 'usuário inativo não vê fotos';
  assert (select count(*) from storage.objects) = 0, 'usuário inativo não lê o storage';
  perform tt.eu(u_cam);
  perform descartar_foto(f4, 'Foto tremida, sem utilidade');
  perform tt.deve_falhar(format($q$select descartar_foto('%s', 'de novo')$q$, f4), 'não encontrada');

  -- ===== Relatório fotográfico =====
  perform tt.deve_falhar(format($q$select salvar_relatorio('%s', 'Resumo', '[{"ambiente":"","observacao":"Piso trincado"}]')$q$, oa), 'precisa de ambiente');
  perform tt.deve_falhar(format($q$select salvar_relatorio('%s', 'Resumo', '[{"ambiente":"Salão","observacao":"ok"}]')$q$, oa), 'observação');
  perform tt.deve_falhar(format($q$select salvar_relatorio('%s', 'Resumo', '[{"ambiente":"Salão","observacao":"Piso trincado","gravidade":"horrivel"}]')$q$, oa), 'Gravidade inválida');
  perform tt.deve_falhar(format($q$select salvar_relatorio('%s', 'Resumo', '[{"ambiente":"Salão","observacao":"Piso trincado","foto_ids":["%s"]}]')$q$, oa, f4), 'foi descartada');
  perform tt.deve_falhar(format($q$select salvar_relatorio('%s', 'Resumo', '{"a":1}')$q$, oa), 'Itens do relatório inválidos');
  r1 := (salvar_relatorio(oa,
    'Loja com infiltração na fachada e piso trincado em três ambientes; sugerida troca de revestimento.',
    format('[{"ambiente":"Fachada","observacao":"Infiltração na junta superior","gravidade":"critico","foto_ids":["%s"]},{"ambiente":"Salão","observacao":"Piso trincado em placas","gravidade":"atencao","foto_ids":["%s"]}]', f1, f2)::jsonb,
    'ia', 'modelo-teste')).id;
  assert (select origem from relatorios_foto where id = r1) = 'ia', 'origem IA registrada';
  assert (select count(*) from relatorios_foto where obra_id = oa and status = 'rascunho') = 1, 'um rascunho por obra';
  perform salvar_relatorio(oa, 'Resumo atualizado com mais de vinte caracteres úteis.', (select itens from relatorios_foto where id = r1), 'manual');
  assert (select count(*) from relatorios_foto where obra_id = oa) = 1, 'salvar de novo atualiza o rascunho';
  assert (select origem from relatorios_foto where id = r1) = 'ia', 'origem IA não é apagada por edição manual';
  -- quem editou por último não aprova; campo não aprova; precisa de 3 fotos válidas.
  perform tt.deve_falhar(format($q$select aprovar_relatorio('%s')$q$, r1), 'Somente Comercial');
  perform tt.eu(u_com);
  perform salvar_relatorio(oa, 'Resumo atualizado com mais de vinte caracteres úteis.', (select itens from relatorios_foto where id = r1), 'manual');
  perform tt.deve_falhar(format($q$select aprovar_relatorio('%s')$q$, r1), 'Quem escreveu');
  perform tt.eu(u_cam);
  perform salvar_relatorio(oa, 'Resumo atualizado com mais de vinte caracteres úteis.', (select itens from relatorios_foto where id = r1), 'manual');
  perform descartar_foto(f3, 'Foto duplicada do banheiro');
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select aprovar_relatorio('%s')$q$, r1), 'ao menos 3 fotos');
  perform tt.eu(u_cam);
  f3 := (registrar_foto(oa, oa || '/5.jpg', vis, 'Vestiário', 'Rodapé solto')).id;   -- 3ª foto válida
  perform tt.eu(u_com);
  -- Obra B: visita ainda pendente → relatório não pode ser aprovado.
  perform tt.eu(u_cam);
  r2 := (salvar_relatorio(ob, 'Resumo da obra B com mais de vinte caracteres.', '[{"ambiente":"Salão","observacao":"Piso em bom estado"}]')).id;
  perform tt.eu(u_com);
  perform tt.deve_falhar(format($q$select aprovar_relatorio('%s')$q$, r2), 'Conclua a visita técnica');
  perform tt.eu(u_cam);
  perform descartar_rascunho_relatorio(ob);
  assert (select count(*) from relatorios_foto where obra_id = ob) = 0, 'rascunho descartado';

  -- Aprovação válida (Comercial ≠ último editor).
  perform tt.eu(u_com);
  perform aprovar_relatorio(r1);
  assert (select status from relatorios_foto where id = r1) = 'aprovado', 'relatório aprovado';
  assert (select status from obra_marcos where obra_id = oa and tipo = 'relatorio_fotografico') = 'concluido', 'marco do relatório concluído pelo módulo';
  perform tt.deve_falhar(format($q$select aprovar_relatorio('%s')$q$, r1), 'já foi aprovado');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select descartar_foto('%s', 'quero tirar')$q$, f1), 'sustenta um relatório aprovado');
  -- Revisão: novo rascunho, diretoria aprova (mesmo editando), o anterior vira "substituído".
  perform salvar_relatorio(oa, 'Revisão do relatório com mais de vinte caracteres úteis.', (select itens from relatorios_foto where id = r1), 'manual');
  perform tt.eu(u_dir);
  perform aprovar_relatorio((select id from relatorios_foto where obra_id = oa and status = 'rascunho'));
  assert (select count(*) from relatorios_foto where obra_id = oa and status = 'aprovado') = 1, 'um aprovado por obra';
  assert (select status from relatorios_foto where id = r1) = 'substituido', 'anterior substituído';

  -- ===== Ferramentas alugadas =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select registrar_locacao('%s','Loc Andaimes','Andaime tubular',2,current_date - 4,current_date + 10,null,45)$q$, oa), 'Somente Compras ou Financeiro');
  perform tt.deve_falhar(format($q$select registrar_locacao('%s','Loc Andaimes','Andaime tubular',0,current_date - 4,current_date + 10)$q$, oa), 'Quantidade inválida');
  perform tt.deve_falhar(format($q$select registrar_locacao('%s','Loc Andaimes','Andaime tubular',2,current_date + 1,current_date + 10)$q$, oa), 'não pode ser futura');
  perform tt.deve_falhar(format($q$select registrar_locacao('%s','Loc Andaimes','Andaime tubular',2,current_date - 4,current_date - 6)$q$, oa), 'anterior à retirada');
  l1 := (registrar_locacao(oa, 'Loc Andaimes', 'Andaime tubular', 2, current_date - 4, current_date + 10, 'Retirado pela equipe')).id;
  l2 := (registrar_locacao(oa, 'Loc Escadas', 'Escada extensível', 1, current_date - 9, current_date - 1)).id;
  assert (select diaria from v_locacoes where id = l1) is null, 'campo não vê a diária';
  assert (select count(*) from locacao_valores) = 0, 'campo não lê a tabela de valores';
  assert (select atrasada from v_locacoes where id = l2) and not (select atrasada from v_locacoes where id = l1), 'atraso sinalizado';
  perform tt.deve_falhar(format($q$select definir_diaria_locacao('%s', 45)$q$, l1), 'Somente Compras ou Financeiro');
  perform tt.eu(u_cmp);
  perform definir_diaria_locacao(l1, 45);
  perform definir_diaria_locacao(l2, 30);
  perform tt.deve_falhar(format($q$select definir_diaria_locacao('%s', 0)$q$, l1), 'inválido');
  assert (select diaria from v_locacoes where id = l1) = 45, 'compras vê a diária';
  assert (select dias_uso from v_locacoes where id = l1) = 5, 'retirada e hoje contam: 5 dias';
  assert (select custo from v_locacoes where id = l1) = 450, 'custo = 2 x 45 x 5';
  assert (select custo from v_locacoes where id = l2) = 300, 'custo da escada = 1 x 30 x 10';
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select prorrogar_locacao('%s', current_date - 1, 'Obra atrasou por chuva')$q$, l2), 'posterior à devolução prevista');
  perform tt.deve_falhar(format($q$select prorrogar_locacao('%s', current_date + 5, 'chuva')$q$, l2), 'mínimo 10');
  perform prorrogar_locacao(l2, current_date + 5, 'Obra atrasou por chuva forte na semana');
  assert not (select atrasada from v_locacoes where id = l2), 'prorrogada não está atrasada';
  perform tt.deve_falhar(format($q$select devolver_locacao('%s', current_date + 1, 'ok')$q$, l1), 'Data de devolução inválida');
  perform tt.deve_falhar(format($q$select devolver_locacao('%s', current_date - 30, 'ok, sem avarias')$q$, l1), 'Data de devolução inválida');
  perform tt.deve_falhar(format($q$select devolver_locacao('%s', current_date - 1, '')$q$, l1), 'condição');
  perform devolver_locacao(l1, current_date - 1, 'Sem avarias');
  assert (select custo from v_locacoes where id = l1) is null, 'campo não vê o custo da locação';
  perform tt.eu(u_cmp);
  assert (select custo from v_locacoes where id = l1) = 360, 'custo congela na devolução: 2 x 45 x 4';
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select devolver_locacao('%s', current_date, 'ok')$q$, l1), 'não está ativa');
  perform tt.deve_falhar(format($q$select cancelar_locacao('%s', 'lançamento por engano feito')$q$, l2), 'Somente Compras ou Financeiro');
  perform tt.eu(u_cmp);
  l3 := (registrar_locacao(oa, 'Loc Andaimes', 'Andaime fachadeiro', 1, current_date, current_date + 3, null, 80)).id;
  perform cancelar_locacao(l3, 'Lançado na obra errada, refazer na obra B');
  assert (select custo from v_locacoes where id = l3) = 0, 'cancelada não custa';
  perform tt.deve_falhar(format($q$select cancelar_locacao('%s', 'tentar de novo aqui')$q$, l1), 'Só locações ativas');
  -- Ferramenta sem diária definida é avisada.
  perform tt.eu(u_cam);
  perform registrar_locacao(oa, 'Loc Escadas', 'Escada de abrir', 1, current_date, current_date + 2);

  -- ===== Viagens =====
  perform tt.deve_falhar(format($q$select solicitar_viagem('%s','%s','Goiânia','Uberlândia','MG', current_date - 1, current_date + 2, 'Levantamento da loja nova', 300, 150, 80)$q$, oa, u_cam), 'antes da ida');
  perform tt.deve_falhar(format($q$select solicitar_viagem('%s','%s','Goiânia','Uberlândia','MG', current_date + 2, current_date + 4, 'Levantamento da loja nova', 0, 0, 0)$q$, oa, u_cam), 'estimativa de custo');
  perform tt.deve_falhar(format($q$select solicitar_viagem('%s','%s','Goiânia','Uberlândia','MG', current_date + 4, current_date + 2, 'Levantamento da loja nova', 300, 150, 80)$q$, oa, u_cam), 'Datas da viagem');
  perform tt.deve_falhar(format($q$select solicitar_viagem('%s','%s','Goiânia','Uberlândia','MG', current_date + 2, current_date + 4, 'curto', 300, 150, 80)$q$, oa, u_cam), 'motivo');
  vg := (solicitar_viagem(oa, u_cam, 'Goiânia', 'Uberlândia', 'mg', current_date + 2, current_date + 4, 'Levantamento da loja nova', 300, 150, 80)).id;
  assert (select estimado_total from viagens where id = vg) = 300 + 150 * 2 + 80 * 3, 'estimativa = passagem + 2 noites + 3 dias de alimentação (840)';
  assert (select destino_uf from viagens where id = vg) = 'MG', 'UF normalizada';
  perform tt.eu(u_cam2);
  assert (select count(*) from viagens) = 0, 'outro campo não vê a viagem';
  perform tt.eu(u_cmp);
  assert (select count(*) from viagens) = 0, 'compras não vê viagens';
  perform tt.eu(u_cam);
  assert (select count(*) from viagens) = 1, 'o viajante vê a própria viagem';
  perform tt.deve_falhar(format($q$select decidir_viagem('%s', true)$q$, vg), 'Somente Financeiro');
  perform tt.deve_falhar(format($q$select lancar_custo_viagem('%s','passagem',300,current_date,'Ônibus de ida','BI 1',null)$q$, vg), 'Só viagens aprovadas');
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select decidir_viagem('%s', false, 'curto')$q$, vg), 'motivo');
  perform decidir_viagem(vg, true);
  assert (select status from viagens where id = vg) = 'aprovada', 'viagem aprovada';
  perform tt.deve_falhar(format($q$select decidir_viagem('%s', true)$q$, vg), 'não está aguardando');
  -- Financeiro que solicita não aprova a própria; viajante não decide a própria.
  vg2 := (solicitar_viagem(oa, u_fin, 'Goiânia', 'Palmas', 'TO', current_date + 7, current_date + 8, 'Reunião com o cliente na obra', 400, 200, 100)).id;
  perform tt.deve_falhar(format($q$select decidir_viagem('%s', true)$q$, vg2), 'não pode decidir a própria viagem');
  perform tt.eu(u_fin2);
  perform decidir_viagem(vg2, false, 'Reunião pode ser feita por videoconferência');
  assert (select status from viagens where id = vg2) = 'negada', 'viagem negada';
  perform tt.deve_falhar(format($q$select cancelar_viagem('%s', 'não vai mais ocorrer a viagem')$q$, vg2), 'não pode mais ser cancelada');

  -- Custos: viajante lança; outro campo não; conferência por quem não lançou.
  perform tt.eu(u_cam2);
  perform tt.deve_falhar(format($q$select lancar_custo_viagem('%s','passagem',300,current_date,'Ônibus de ida','BI 1',null)$q$, vg), 'Viagem não encontrada');
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select lancar_custo_viagem('%s','taxi',300,current_date,'Ônibus de ida','BI 1',null)$q$, vg), 'Tipo de custo inválido');
  perform tt.deve_falhar(format($q$select lancar_custo_viagem('%s','passagem',300,current_date,'Ônibus de ida',null,null)$q$, vg), 'comprovante');
  cv1 := (lancar_custo_viagem(vg, 'passagem', 320, current_date, 'Ônibus de ida e volta', 'Bilhete 5521', null)).id;
  cv2 := (lancar_custo_viagem(vg, 'alimentacao', 90, current_date, 'Refeições no trajeto', null, 'Comida de beira de estrada sem nota')).id;
  cv3 := (lancar_custo_viagem(vg, 'outros', 40, current_date, 'Táxi até a loja', 'Recibo 12', null)).id;
  perform tt.deve_falhar(format($q$select conferir_custo_viagem('%s', true)$q$, cv1), 'Somente Financeiro');
  perform tt.eu(u_fin);
  perform conferir_custo_viagem(cv1, true);
  perform conferir_custo_viagem(cv2, true);
  perform conferir_custo_viagem(cv3, false, 'Táxi não previsto e sem aprovação prévia');
  perform tt.deve_falhar(format($q$select conferir_custo_viagem('%s', true)$q$, cv1), 'já foi conferido');
  perform tt.deve_falhar(format($q$select cancelar_viagem('%s', 'cancelando mesmo com custos')$q$, vg), 'já há custos');
  -- Quem lançou não confere: financeiro lança custo próprio.
  cv3 := (lancar_custo_viagem(vg, 'hospedagem', 300, current_date, 'Hotel 2 noites', 'NF hotel 889', null)).id;
  perform tt.deve_falhar(format($q$select conferir_custo_viagem('%s', true)$q$, cv3), 'não pode conferi-lo');
  perform tt.eu(u_fin2);
  perform conferir_custo_viagem(cv3, true);
  -- Prestação de contas: ainda não voltou; depois de voltar, gasto 320+90+300 = 710 ≤ 840 não exige justificativa.
  perform tt.deve_falhar(format($q$select encerrar_viagem('%s')$q$, vg), 'ainda não terminou');
  execute 'reset role';
  update viagens set ida_em = current_date - 3, volta_em = current_date - 1 where id = vg;
  execute 'set local role authenticated';
  perform tt.eu(u_fin2);
  j := (select to_jsonb(v) from v_viagens v where id = vg);
  assert (j ->> 'real_total')::numeric = 710, 'real = conferidos + a conferir, sem glosa (710)';
  perform encerrar_viagem(vg);
  assert (select status from viagens where id = vg) = 'encerrada', 'viagem encerrada';
  perform tt.deve_falhar(format($q$select lancar_custo_viagem('%s','outros',10,current_date,'Depois de encerrar','R1',null)$q$, vg), 'Só viagens aprovadas');

  -- Excesso exige justificativa.
  perform tt.eu(u_fin);
  vg2 := (solicitar_viagem(ob, u_cam, 'Goiânia', 'Cuiabá', 'MT', current_date + 1, current_date + 2, 'Visita técnica na loja de Cuiabá', 200, 100, 50)).id;   -- estimado 200+100+100=400
  perform tt.eu(u_fin2);
  perform decidir_viagem(vg2, true);
  perform tt.eu(u_cam);
  cv1 := (lancar_custo_viagem(vg2, 'passagem', 450, current_date, 'Passagem mais cara por ser em cima da hora', 'Bilhete 9')).id;
  perform tt.eu(u_fin);
  perform conferir_custo_viagem(cv1, true);
  execute 'reset role';
  update viagens set ida_em = current_date - 2, volta_em = current_date - 1 where id = vg2;
  execute 'set local role authenticated';
  perform tt.eu(u_fin);
  perform tt.deve_falhar(format($q$select encerrar_viagem('%s')$q$, vg2), 'passou do estimado');
  perform encerrar_viagem(vg2, 'Passagem comprada em cima da hora pelo cliente exigir presença');
  assert (select justificativa_excesso from viagens where id = vg2) is not null, 'justificativa do excesso guardada';

  -- ===== Custos da obra incluem ferramentas e viagens =====
  perform tt.eu(u_cam);
  perform tt.deve_falhar(format($q$select custos_obra('%s')$q$, oa), 'não pode ver custos');
  perform tt.eu(u_fin);
  j := custos_obra(oa);
  assert (j ->> 'locacoes')::numeric = 360 + 300, 'locações no custo (andaime devolvido 360 + escada ativa 300)';
  assert (j ->> 'locacoes_sem_diaria')::int = 1, 'uma locação sem diária avisada';
  assert (j ->> 'viagens')::numeric = 710, 'viagens (glosado não conta)';
  assert (j ->> 'comprometido')::numeric = 360 + 300 + 710, 'comprometido soma ferramentas e viagens';
  j := custos_obra(ob);
  assert (j ->> 'viagens')::numeric = 450, 'viagens da obra B';

  -- ===== Escrita direta e anon =====
  perform tt.deve_falhar($q$insert into locacoes (obra_id, locadora, descricao, quantidade, retirada_em, devolucao_prevista) values (gen_random_uuid(),'x','y',1,current_date,current_date)$q$, 'permission denied');
  perform tt.deve_falhar($q$update viagens set status = 'aprovada'$q$, 'permission denied');
  perform tt.deve_falhar($q$delete from obra_fotos$q$, 'permission denied');
  execute 'set local role anon';
  begin
    perform count(*) from viagens;
    raise exception 'anon leu viagens';
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from obra_fotos;
    raise exception 'anon leu fotos';
  exception when insufficient_privilege then null;
  end;

  execute 'reset role';
  raise notice 'TODOS OS TESTES DE CAMPO PASSARAM';
end $$;

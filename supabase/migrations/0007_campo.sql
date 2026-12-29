-- Fase 5 · Campo: visita técnica, fotos e relatório fotográfico, ferramentas alugadas, viagens.
--
-- Princípios (mesmos das fases anteriores):
--  * escrita só por funções (RPC); o front nunca grava direto nas tabelas;
--  * quem lança não confere/aprova (a diretoria é a exceção);
--  * Campo não vê custo: valores de diária e de viagem ficam fora do alcance de quem só opera;
--  * os marcos "Visita técnica" e "Relatório fotográfico" passam a ser concluídos SÓ por este módulo
--    (a diretoria continua podendo dispensar, com justificativa auditada).

-- ============================================================================
-- Marcos controlados pelo módulo
-- ============================================================================
update public.marco_regras
   set conclusao_manual = false, modulo = 'Campo (visita)'
 where tipo = 'visita_tecnica';
update public.marco_regras
   set conclusao_manual = false, modulo = 'Campo (relatório fotográfico)'
 where tipo = 'relatorio_fotografico';

-- ============================================================================
-- Visita técnica
-- ============================================================================
create table public.visitas (
  id             uuid primary key default gen_random_uuid(),
  obra_id        uuid not null references public.obras (id),
  data           date not null,
  responsavel_id uuid not null references public.perfis (id),
  observacoes    text,
  status         text not null default 'aberta' check (status in ('aberta', 'concluida')),
  resumo         text,
  concluida_em   timestamptz,
  concluida_por  uuid references public.perfis (id),
  criado_por     uuid references public.perfis (id),
  criado_em      timestamptz not null default now()
);
create unique index visitas_uma_aberta on public.visitas (obra_id) where status = 'aberta';
create index visitas_obra_idx on public.visitas (obra_id, data desc);

create function public.iniciar_visita(p_obra uuid, p_data date, p_responsavel uuid default null, p_obs text default null)
returns public.visitas
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; v public.visitas; v_resp uuid := coalesce(p_responsavel, auth.uid());
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial registra visita técnica.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'A visita técnica é registrada com a obra em preparação ou execução.';
  end if;
  if p_data is null or p_data > current_date then raise exception 'Data da visita inválida (não pode ser futura).'; end if;
  if not exists (select 1 from public.perfis where id = v_resp and ativo) then
    raise exception 'Informe um responsável ativo pela visita.';
  end if;
  if exists (select 1 from public.visitas where obra_id = p_obra and status = 'aberta') then
    raise exception 'Já existe uma visita aberta nesta obra. Conclua-a antes de abrir outra.';
  end if;
  insert into public.visitas (obra_id, data, responsavel_id, observacoes, criado_por)
  values (p_obra, p_data, v_resp, nullif(trim(p_obs), ''), auth.uid()) returning * into v;
  perform public.registrar_evento(p_obra, 'visita', null, null, 'Visita técnica iniciada', jsonb_build_object('visita_id', v.id));
  return v;
end $$;

-- Concluir a visita exige resumo e o levantamento de materiais; conclui o marco "Visita técnica".
create function public.concluir_visita(p_visita uuid, p_resumo text) returns public.visitas
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.visitas; v_mats int;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial conclui a visita técnica.' using errcode = '42501';
  end if;
  select * into v from public.visitas where id = p_visita for update;
  if not found then raise exception 'Visita não encontrada.'; end if;
  if v.status <> 'aberta' then raise exception 'Esta visita já foi concluída.'; end if;
  if length(trim(coalesce(p_resumo, ''))) < 20 then
    raise exception 'Descreva o que foi constatado na visita (mínimo 20 caracteres).';
  end if;
  select count(*) into v_mats from public.obra_materiais where obra_id = v.obra_id;
  if v_mats = 0 then
    raise exception 'Faça o levantamento de materiais (aba Compras) antes de concluir a visita.';
  end if;
  update public.visitas set status = 'concluida', resumo = trim(p_resumo), concluida_em = now(), concluida_por = auth.uid()
   where id = p_visita returning * into v;
  perform public._marco_auto(v.obra_id, 'visita_tecnica', 'Visita de ' || to_char(v.data, 'DD/MM/YYYY') || ' concluída');
  perform public.registrar_evento(v.obra_id, 'visita', null, null, 'Visita técnica concluída', jsonb_build_object('visita_id', v.id));
  return v;
end $$;

-- ============================================================================
-- Fotos da obra (arquivos no Storage, bucket privado "obra-fotos")
-- ============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('obra-fotos', 'obra-fotos', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create table public.obra_fotos (
  id            uuid primary key default gen_random_uuid(),
  obra_id       uuid not null references public.obras (id),
  visita_id     uuid references public.visitas (id),
  caminho       text not null unique,
  ambiente      text,
  legenda       text,
  tirada_em     timestamptz not null default now(),
  enviada_por   uuid references public.perfis (id),
  criado_em     timestamptz not null default now(),
  descartada_em timestamptz,
  descartada_motivo text
);
create index obra_fotos_obra_idx on public.obra_fotos (obra_id, tirada_em);

-- O arquivo precisa estar no Storage, dentro da pasta da própria obra: "<obra_id>/<nome>".
create function public.registrar_foto(
  p_obra uuid, p_caminho text, p_visita uuid default null, p_ambiente text default null,
  p_legenda text default null, p_tirada_em timestamptz default null
) returns public.obra_fotos
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; f public.obra_fotos;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial registra fotos.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao', 'concluida') then
    raise exception 'Fotos só são registradas com a obra em preparação, execução ou concluída.';
  end if;
  if split_part(coalesce(p_caminho, ''), '/', 1) <> p_obra::text or split_part(p_caminho, '/', 2) = '' then
    raise exception 'Caminho da foto inválido (deve ficar na pasta da obra).';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'obra-fotos' and name = p_caminho) then
    raise exception 'O arquivo da foto não foi encontrado no armazenamento. Envie o arquivo antes de registrar.';
  end if;
  if p_visita is not null and not exists (select 1 from public.visitas where id = p_visita and obra_id = p_obra) then
    raise exception 'Visita não pertence a esta obra.';
  end if;
  if p_tirada_em is not null and p_tirada_em > now() + interval '1 day' then
    raise exception 'Data da foto inválida.';
  end if;
  insert into public.obra_fotos (obra_id, visita_id, caminho, ambiente, legenda, tirada_em, enviada_por)
  values (p_obra, p_visita, p_caminho, nullif(trim(p_ambiente), ''), nullif(trim(p_legenda), ''), coalesce(p_tirada_em, now()), auth.uid())
  returning * into f;
  return f;
end $$;

create function public.atualizar_foto(p_foto uuid, p_ambiente text, p_legenda text) returns public.obra_fotos
language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.obra_fotos;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial altera fotos.' using errcode = '42501';
  end if;
  update public.obra_fotos set ambiente = nullif(trim(p_ambiente), ''), legenda = nullif(trim(p_legenda), '')
   where id = p_foto and descartada_em is null returning * into f;
  if not found then raise exception 'Foto não encontrada.'; end if;
  return f;
end $$;

-- Foto nunca é apagada: é descartada com motivo (o arquivo fica guardado), a menos que sustente um relatório aprovado.
create function public.descartar_foto(p_foto uuid, p_motivo text) returns public.obra_fotos
language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.obra_fotos;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial descarta fotos.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 5 then raise exception 'Informe o motivo do descarte (mínimo 5 caracteres).'; end if;
  select * into f from public.obra_fotos where id = p_foto for update;
  if not found or f.descartada_em is not null then raise exception 'Foto não encontrada.'; end if;
  if exists (select 1 from public.relatorios_foto r where r.obra_id = f.obra_id and r.status = 'aprovado' and r.itens::text like '%' || f.id::text || '%') then
    raise exception 'Esta foto sustenta um relatório aprovado e não pode ser descartada.';
  end if;
  update public.obra_fotos set descartada_em = now(), descartada_motivo = trim(p_motivo) where id = p_foto returning * into f;
  perform public.registrar_evento(f.obra_id, 'foto', null, null, 'Foto descartada: ' || trim(p_motivo), jsonb_build_object('foto_id', f.id));
  return f;
end $$;

-- ============================================================================
-- Relatório fotográfico (rascunho manual ou sugerido pela IA → revisão humana → aprovação)
-- ============================================================================
create table public.relatorios_foto (
  id          uuid primary key default gen_random_uuid(),
  obra_id     uuid not null references public.obras (id),
  visita_id   uuid references public.visitas (id),
  status      text not null default 'rascunho' check (status in ('rascunho', 'aprovado', 'substituido')),
  origem      text not null default 'manual' check (origem in ('manual', 'ia')),
  modelo      text,
  resumo      text,
  itens       jsonb not null default '[]',
  criado_por  uuid references public.perfis (id),
  criado_em   timestamptz not null default now(),
  editado_por uuid references public.perfis (id),
  editado_em  timestamptz not null default now(),
  aprovado_por uuid references public.perfis (id),
  aprovado_em timestamptz
);
create unique index relatorios_um_rascunho on public.relatorios_foto (obra_id) where status = 'rascunho';
create unique index relatorios_um_aprovado on public.relatorios_foto (obra_id) where status = 'aprovado';

-- Cada item: {ambiente, observacao, gravidade? ('ok'|'atencao'|'critico'), foto_ids?: [uuid]}
create function public._validar_itens_relatorio(p_obra uuid, p_itens jsonb) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare el jsonb; fid text;
begin
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' then raise exception 'Itens do relatório inválidos.'; end if;
  if jsonb_array_length(p_itens) > 200 then raise exception 'Itens demais no relatório (máximo 200).'; end if;
  for el in select value from jsonb_array_elements(p_itens) loop
    if jsonb_typeof(el) <> 'object' then raise exception 'Item de relatório inválido.'; end if;
    if length(trim(coalesce(el ->> 'ambiente', ''))) = 0 then raise exception 'Todo item do relatório precisa de ambiente.'; end if;
    if length(trim(coalesce(el ->> 'observacao', ''))) < 5 then raise exception 'Todo item do relatório precisa de observação (mínimo 5 caracteres).'; end if;
    if coalesce(el ->> 'gravidade', 'ok') not in ('ok', 'atencao', 'critico') then raise exception 'Gravidade inválida no relatório.'; end if;
    if el ? 'foto_ids' then
      if jsonb_typeof(el -> 'foto_ids') <> 'array' then raise exception 'Fotos do item inválidas.'; end if;
      for fid in select value #>> '{}' from jsonb_array_elements(el -> 'foto_ids') loop
        if not exists (select 1 from public.obra_fotos where id::text = fid and obra_id = p_obra and descartada_em is null) then
          raise exception 'Uma foto citada no relatório não pertence a esta obra ou foi descartada.';
        end if;
      end loop;
    end if;
  end loop;
end $$;

create function public.salvar_relatorio(
  p_obra uuid, p_resumo text, p_itens jsonb, p_origem text default 'manual', p_modelo text default null
) returns public.relatorios_foto
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; r public.relatorios_foto; v_visita uuid;
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial escreve o relatório fotográfico.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra for update;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'O relatório fotográfico é feito com a obra em preparação ou execução.';
  end if;
  if p_origem not in ('manual', 'ia') then raise exception 'Origem inválida.'; end if;
  perform public._validar_itens_relatorio(p_obra, coalesce(p_itens, '[]'));
  select id into v_visita from public.visitas where obra_id = p_obra order by data desc, criado_em desc limit 1;

  select * into r from public.relatorios_foto where obra_id = p_obra and status = 'rascunho' for update;
  if found then
    update public.relatorios_foto
       set resumo = nullif(trim(p_resumo), ''), itens = coalesce(p_itens, '[]'),
           origem = case when p_origem = 'ia' then 'ia' else origem end, modelo = coalesce(p_modelo, modelo),
           editado_por = auth.uid(), editado_em = now()
     where id = r.id returning * into r;
  else
    insert into public.relatorios_foto (obra_id, visita_id, origem, modelo, resumo, itens, criado_por, editado_por)
    values (p_obra, v_visita, p_origem, p_modelo, nullif(trim(p_resumo), ''), coalesce(p_itens, '[]'), auth.uid(), auth.uid())
    returning * into r;
  end if;
  return r;
end $$;

create function public.descartar_rascunho_relatorio(p_obra uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.tem_papel('campo', 'comercial') then
    raise exception 'Somente Campo ou Comercial descarta o rascunho.' using errcode = '42501';
  end if;
  delete from public.relatorios_foto where obra_id = p_obra and status = 'rascunho';
end $$;

-- Aprovação: pessoa diferente de quem editou por último (diretoria exceto). Conclui o marco.
-- v_min_fotos (3): mínimo de fotos válidas para o relatório ter valor como prova.
create function public.aprovar_relatorio(p_relatorio uuid) returns public.relatorios_foto
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.relatorios_foto; ob public.obras; v_fotos int; v_visita public.marco_status;
        v_min_fotos constant int := 3;
begin
  if not public.tem_papel('comercial') then
    raise exception 'Somente Comercial ou Diretoria aprova o relatório fotográfico.' using errcode = '42501';
  end if;
  select * into r from public.relatorios_foto where id = p_relatorio for update;
  if not found then raise exception 'Relatório não encontrado.'; end if;
  if r.status <> 'rascunho' then raise exception 'Este relatório já foi aprovado ou substituído.'; end if;
  select * into ob from public.obras where id = r.obra_id for update;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'O relatório só é aprovado com a obra em preparação ou execução.';
  end if;
  if r.editado_por = auth.uid() and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem escreveu o relatório não pode aprová-lo (separação de funções).' using errcode = '42501';
  end if;
  select status into v_visita from public.obra_marcos where obra_id = r.obra_id and tipo = 'visita_tecnica';
  if v_visita is null or v_visita = 'pendente' then raise exception 'Conclua a visita técnica antes de aprovar o relatório.'; end if;
  if length(trim(coalesce(r.resumo, ''))) < 20 then raise exception 'O relatório precisa de um resumo (mínimo 20 caracteres).'; end if;
  if jsonb_array_length(r.itens) = 0 then raise exception 'O relatório precisa de ao menos 1 item.'; end if;
  perform public._validar_itens_relatorio(r.obra_id, r.itens);
  select count(*) into v_fotos from public.obra_fotos where obra_id = r.obra_id and descartada_em is null;
  if v_fotos < v_min_fotos then
    raise exception 'O relatório precisa de ao menos % fotos válidas na obra (há %).', v_min_fotos, v_fotos;
  end if;
  update public.relatorios_foto set status = 'substituido' where obra_id = r.obra_id and status = 'aprovado';
  update public.relatorios_foto set status = 'aprovado', aprovado_por = auth.uid(), aprovado_em = now()
   where id = p_relatorio returning * into r;
  perform public._marco_auto(r.obra_id, 'relatorio_fotografico', 'Relatório aprovado (' || v_fotos || ' fotos)');
  perform public.registrar_evento(r.obra_id, 'relatorio', null, null,
    'Relatório fotográfico aprovado' || case when r.origem = 'ia' then ' (rascunho sugerido por IA, revisado)' else '' end,
    jsonb_build_object('relatorio_id', r.id));
  return r;
end $$;

-- ============================================================================
-- Ferramentas alugadas (andaimes, escadas, etc.)
-- ============================================================================
create table public.locacoes (
  id                  uuid primary key default gen_random_uuid(),
  obra_id             uuid not null references public.obras (id),
  locadora            text not null,
  descricao           text not null,
  quantidade          int not null check (quantidade > 0),
  retirada_em         date not null,
  devolucao_prevista  date not null,
  devolvida_em        date,
  condicao_devolucao  text,
  status              text not null default 'ativa' check (status in ('ativa', 'devolvida', 'cancelada')),
  cancelado_motivo    text,
  observacoes         text,
  registrado_por      uuid references public.perfis (id),
  criado_em           timestamptz not null default now(),
  check (devolucao_prevista >= retirada_em),
  check (devolvida_em is null or devolvida_em >= retirada_em)
);
create index locacoes_obra_idx on public.locacoes (obra_id, status);

-- Valor da diária fica separado: quem só opera (Campo) não o vê.
create table public.locacao_valores (
  locacao_id  uuid primary key references public.locacoes (id) on delete cascade,
  diaria      numeric(14,2) not null check (diaria > 0),
  definido_por uuid references public.perfis (id),
  definido_em timestamptz not null default now()
);

create function public.registrar_locacao(
  p_obra uuid, p_locadora text, p_descricao text, p_qtd int, p_retirada date, p_prevista date,
  p_obs text default null, p_diaria numeric default null
) returns public.locacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; l public.locacoes;
begin
  if not public.tem_papel('campo', 'compras', 'financeiro') then
    raise exception 'Seu perfil não pode registrar locação de ferramentas.' using errcode = '42501';
  end if;
  if p_diaria is not null and not public.tem_papel('compras', 'financeiro') then
    raise exception 'Somente Compras ou Financeiro informa o valor da diária.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'Locações são registradas com a obra em preparação ou execução.';
  end if;
  if length(trim(coalesce(p_locadora, ''))) < 2 then raise exception 'Informe a locadora.'; end if;
  if length(trim(coalesce(p_descricao, ''))) < 3 then raise exception 'Descreva a ferramenta/equipamento.'; end if;
  if p_qtd is null or p_qtd <= 0 then raise exception 'Quantidade inválida.'; end if;
  if p_retirada is null or p_retirada > current_date then raise exception 'Data de retirada inválida (não pode ser futura).'; end if;
  if p_prevista is null or p_prevista < p_retirada then raise exception 'A devolução prevista não pode ser anterior à retirada.'; end if;
  if p_diaria is not null and p_diaria <= 0 then raise exception 'Valor da diária inválido.'; end if;
  insert into public.locacoes (obra_id, locadora, descricao, quantidade, retirada_em, devolucao_prevista, observacoes, registrado_por)
  values (p_obra, trim(p_locadora), trim(p_descricao), p_qtd, p_retirada, p_prevista, nullif(trim(p_obs), ''), auth.uid())
  returning * into l;
  if p_diaria is not null then
    insert into public.locacao_valores (locacao_id, diaria, definido_por) values (l.id, p_diaria, auth.uid());
  end if;
  perform public.registrar_evento(p_obra, 'locacao', null, null,
    'Ferramenta alugada: ' || p_qtd || 'x ' || trim(p_descricao) || ' (' || trim(p_locadora) || ')', jsonb_build_object('locacao_id', l.id));
  return l;
end $$;

create function public.definir_diaria_locacao(p_locacao uuid, p_diaria numeric) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locacoes;
begin
  if not public.tem_papel('compras', 'financeiro') then
    raise exception 'Somente Compras ou Financeiro informa o valor da diária.' using errcode = '42501';
  end if;
  if p_diaria is null or p_diaria <= 0 then raise exception 'Valor da diária inválido.'; end if;
  select * into l from public.locacoes where id = p_locacao for update;
  if not found then raise exception 'Locação não encontrada.'; end if;
  if l.status = 'cancelada' then raise exception 'Locação cancelada.'; end if;
  insert into public.locacao_valores (locacao_id, diaria, definido_por) values (p_locacao, p_diaria, auth.uid())
  on conflict (locacao_id) do update set diaria = excluded.diaria, definido_por = excluded.definido_por, definido_em = now();
  perform public.registrar_evento(l.obra_id, 'locacao', null, null,
    'Diária definida: R$ ' || to_char(p_diaria, 'FM999G999G990D00') || ' (' || l.descricao || ')', jsonb_build_object('locacao_id', l.id));
end $$;

create function public.prorrogar_locacao(p_locacao uuid, p_nova_data date, p_motivo text) returns public.locacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locacoes;
begin
  if not public.tem_papel('campo', 'compras', 'financeiro') then
    raise exception 'Seu perfil não pode prorrogar locações.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo da prorrogação (mínimo 10 caracteres).'; end if;
  select * into l from public.locacoes where id = p_locacao for update;
  if not found then raise exception 'Locação não encontrada.'; end if;
  if l.status <> 'ativa' then raise exception 'Só locações ativas podem ser prorrogadas.'; end if;
  if p_nova_data is null or p_nova_data <= l.devolucao_prevista then
    raise exception 'A nova data deve ser posterior à devolução prevista atual (%).', to_char(l.devolucao_prevista, 'DD/MM/YYYY');
  end if;
  update public.locacoes set devolucao_prevista = p_nova_data where id = p_locacao returning * into l;
  perform public.registrar_evento(l.obra_id, 'locacao', null, null,
    'Locação prorrogada até ' || to_char(p_nova_data, 'DD/MM/YYYY') || ': ' || trim(p_motivo), jsonb_build_object('locacao_id', l.id));
  return l;
end $$;

create function public.devolver_locacao(p_locacao uuid, p_data date, p_condicao text) returns public.locacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locacoes;
begin
  if not public.tem_papel('campo', 'compras', 'financeiro') then
    raise exception 'Seu perfil não pode registrar devolução.' using errcode = '42501';
  end if;
  select * into l from public.locacoes where id = p_locacao for update;
  if not found then raise exception 'Locação não encontrada.'; end if;
  if l.status <> 'ativa' then raise exception 'Esta locação não está ativa.'; end if;
  if p_data is null or p_data > current_date or p_data < l.retirada_em then
    raise exception 'Data de devolução inválida (entre a retirada e hoje).';
  end if;
  if length(trim(coalesce(p_condicao, ''))) < 3 then raise exception 'Informe a condição na devolução (ex.: "sem avarias").'; end if;
  update public.locacoes set status = 'devolvida', devolvida_em = p_data, condicao_devolucao = trim(p_condicao)
   where id = p_locacao returning * into l;
  perform public.registrar_evento(l.obra_id, 'locacao', null, null,
    'Devolvida: ' || l.descricao || ' — ' || trim(p_condicao), jsonb_build_object('locacao_id', l.id));
  return l;
end $$;

create function public.cancelar_locacao(p_locacao uuid, p_motivo text) returns public.locacoes
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locacoes;
begin
  if not public.tem_papel('compras', 'financeiro') then
    raise exception 'Somente Compras ou Financeiro cancela locação.' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into l from public.locacoes where id = p_locacao for update;
  if not found then raise exception 'Locação não encontrada.'; end if;
  if l.status <> 'ativa' then raise exception 'Só locações ativas podem ser canceladas (registro lançado por engano).'; end if;
  update public.locacoes set status = 'cancelada', cancelado_motivo = trim(p_motivo) where id = p_locacao returning * into l;
  perform public.registrar_evento(l.obra_id, 'locacao', null, null, 'Locação cancelada: ' || trim(p_motivo), jsonb_build_object('locacao_id', l.id));
  return l;
end $$;

-- Dias cobrados: retirada e devolução contam (mínimo 1). Ativa: conta até hoje, então o custo "anda" sozinho.
create view public.v_locacoes with (security_invoker = true) as
select l.*, o.codigo as obra_codigo, o.titulo as obra_titulo, v.diaria,
       greatest((coalesce(l.devolvida_em, current_date) - l.retirada_em) + 1, 1) as dias_uso,
       (l.status = 'ativa' and l.devolucao_prevista < current_date) as atrasada,
       case when l.status = 'ativa' then l.devolucao_prevista - current_date end as dias_para_devolver,
       case when l.status = 'cancelada' then 0
            else v.diaria * l.quantidade * greatest((coalesce(l.devolvida_em, current_date) - l.retirada_em) + 1, 1) end as custo
  from public.locacoes l
  join public.obras o on o.id = l.obra_id
  left join public.locacao_valores v on v.locacao_id = l.id;

-- ============================================================================
-- Viagens (fora do estado): solicitar → aprovar → lançar custos → prestar contas
-- O sistema NÃO compra passagem: solicita, aprova e registra o que foi gasto.
-- ============================================================================
create table public.viagens (
  id                 uuid primary key default gen_random_uuid(),
  obra_id            uuid not null references public.obras (id),
  viajante_id        uuid not null references public.perfis (id),
  origem             text,
  destino_cidade     text not null,
  destino_uf         char(2) not null,
  ida_em             date not null,
  volta_em           date not null,
  motivo             text not null,
  passagem_estimada  numeric(14,2) not null default 0 check (passagem_estimada >= 0),
  hospedagem_diaria  numeric(14,2) not null default 0 check (hospedagem_diaria >= 0),
  alimentacao_diaria numeric(14,2) not null default 0 check (alimentacao_diaria >= 0),
  estimado_total     numeric(14,2) not null check (estimado_total > 0),
  status             text not null default 'solicitada' check (status in ('solicitada', 'aprovada', 'negada', 'cancelada', 'encerrada')),
  solicitado_por     uuid references public.perfis (id),
  solicitado_em      timestamptz not null default now(),
  decidido_por       uuid references public.perfis (id),
  decidido_em        timestamptz,
  motivo_decisao     text,
  encerrada_em       timestamptz,
  encerrada_por      uuid references public.perfis (id),
  justificativa_excesso text,
  check (volta_em >= ida_em)
);
create index viagens_obra_idx on public.viagens (obra_id, status);

create table public.viagem_custos (
  id           uuid primary key default gen_random_uuid(),
  viagem_id    uuid not null references public.viagens (id),
  obra_id      uuid not null references public.obras (id),
  tipo         text not null check (tipo in ('passagem', 'hospedagem', 'alimentacao', 'outros')),
  valor        numeric(14,2) not null check (valor > 0),
  data         date not null,
  descricao    text not null,
  comprovante  text,
  justificativa text,
  status       text not null default 'lancada' check (status in ('lancada', 'conferida', 'glosada')),
  lancado_por  uuid references public.perfis (id),
  conferido_por uuid references public.perfis (id),
  conferido_em timestamptz,
  motivo_glosa text,
  criado_em    timestamptz not null default now()
);
create index viagem_custos_viagem_idx on public.viagem_custos (viagem_id);

-- Quem pode ver/operar uma viagem: financeiro/comercial (e diretoria) ou o próprio viajante/solicitante.
create function public._viagem_visivel(p_viajante uuid, p_solicitante uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select public.usuario_ativo()
     and (public.tem_papel('financeiro', 'comercial') or p_viajante = auth.uid() or p_solicitante = auth.uid())
$$;

-- Estimativa: passagem + hospedagem × noites (dias − 1) + alimentação × dias.
create function public.solicitar_viagem(
  p_obra uuid, p_viajante uuid, p_origem text, p_destino_cidade text, p_destino_uf text,
  p_ida date, p_volta date, p_motivo text,
  p_passagem numeric default 0, p_hospedagem_diaria numeric default 0, p_alimentacao_diaria numeric default 0
) returns public.viagens
language plpgsql security definer set search_path = public, pg_temp as $$
declare ob public.obras; v public.viagens; v_dias int; v_total numeric;
begin
  if not public.tem_papel('campo', 'comercial', 'financeiro') then
    raise exception 'Seu perfil não pode solicitar viagem.' using errcode = '42501';
  end if;
  select * into ob from public.obras where id = p_obra;
  if not found then raise exception 'Obra não encontrada.'; end if;
  if ob.etapa not in ('preparacao', 'em_execucao') then
    raise exception 'Viagens são solicitadas com a obra em preparação ou execução.';
  end if;
  if not exists (select 1 from public.perfis where id = p_viajante and ativo) then raise exception 'Informe um viajante ativo.'; end if;
  if length(trim(coalesce(p_destino_cidade, ''))) < 2 or length(trim(coalesce(p_destino_uf, ''))) <> 2 then
    raise exception 'Informe cidade e UF de destino.';
  end if;
  if p_ida is null or p_volta is null or p_volta < p_ida then raise exception 'Datas da viagem inválidas.'; end if;
  if p_ida < current_date then raise exception 'A viagem deve ser solicitada antes da ida.'; end if;
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo da viagem (mínimo 10 caracteres).'; end if;
  if coalesce(p_passagem, 0) < 0 or coalesce(p_hospedagem_diaria, 0) < 0 or coalesce(p_alimentacao_diaria, 0) < 0 then
    raise exception 'Valores estimados inválidos.';
  end if;
  v_dias := (p_volta - p_ida) + 1;
  v_total := coalesce(p_passagem, 0) + coalesce(p_hospedagem_diaria, 0) * (v_dias - 1) + coalesce(p_alimentacao_diaria, 0) * v_dias;
  if v_total <= 0 then raise exception 'Informe a estimativa de custo da viagem.'; end if;
  insert into public.viagens (obra_id, viajante_id, origem, destino_cidade, destino_uf, ida_em, volta_em, motivo,
                              passagem_estimada, hospedagem_diaria, alimentacao_diaria, estimado_total, solicitado_por)
  values (p_obra, p_viajante, nullif(trim(p_origem), ''), trim(p_destino_cidade), upper(trim(p_destino_uf)), p_ida, p_volta, trim(p_motivo),
          coalesce(p_passagem, 0), coalesce(p_hospedagem_diaria, 0), coalesce(p_alimentacao_diaria, 0), v_total, auth.uid())
  returning * into v;
  perform public.registrar_evento(p_obra, 'viagem', null, null,
    'Viagem solicitada para ' || trim(p_destino_cidade) || '/' || upper(trim(p_destino_uf)), jsonb_build_object('viagem_id', v.id));
  return v;
end $$;

create function public.decidir_viagem(p_viagem uuid, p_aprovar boolean, p_motivo text default null) returns public.viagens
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.viagens;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria decide sobre viagens.' using errcode = '42501';
  end if;
  select * into v from public.viagens where id = p_viagem for update;
  if not found then raise exception 'Viagem não encontrada.'; end if;
  if v.status <> 'solicitada' then raise exception 'A viagem não está aguardando decisão.'; end if;
  if (v.solicitado_por = auth.uid() or v.viajante_id = auth.uid()) and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem solicitou ou vai viajar não pode decidir a própria viagem (separação de funções).' using errcode = '42501';
  end if;
  if not p_aprovar and length(trim(coalesce(p_motivo, ''))) < 10 then
    raise exception 'Para negar, informe o motivo (mínimo 10 caracteres).';
  end if;
  update public.viagens
     set status = case when p_aprovar then 'aprovada' else 'negada' end, decidido_por = auth.uid(), decidido_em = now(),
         motivo_decisao = nullif(trim(p_motivo), '')
   where id = p_viagem returning * into v;
  perform public.registrar_evento(v.obra_id, 'viagem', null, null,
    case when p_aprovar then 'Viagem aprovada' else 'Viagem negada: ' || trim(p_motivo) end || ' (' || v.destino_cidade || '/' || v.destino_uf || ')',
    jsonb_build_object('viagem_id', v.id));
  return v;
end $$;

create function public.cancelar_viagem(p_viagem uuid, p_motivo text) returns public.viagens
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.viagens;
begin
  if length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo (mínimo 10 caracteres).'; end if;
  select * into v from public.viagens where id = p_viagem for update;
  if not found or not public._viagem_visivel(v.viajante_id, v.solicitado_por) then raise exception 'Viagem não encontrada.'; end if;
  if not (public.tem_papel('financeiro') or v.solicitado_por = auth.uid()) then
    raise exception 'Somente quem solicitou ou o Financeiro cancela a viagem.' using errcode = '42501';
  end if;
  if v.status not in ('solicitada', 'aprovada') then raise exception 'Esta viagem não pode mais ser cancelada.'; end if;
  if exists (select 1 from public.viagem_custos where viagem_id = p_viagem and status <> 'glosada') then
    raise exception 'Já há custos lançados nesta viagem; encerre a prestação de contas em vez de cancelar.';
  end if;
  update public.viagens set status = 'cancelada', motivo_decisao = trim(p_motivo) where id = p_viagem returning * into v;
  perform public.registrar_evento(v.obra_id, 'viagem', null, null, 'Viagem cancelada: ' || trim(p_motivo), jsonb_build_object('viagem_id', v.id));
  return v;
end $$;

create function public.lancar_custo_viagem(
  p_viagem uuid, p_tipo text, p_valor numeric, p_data date, p_descricao text,
  p_comprovante text default null, p_justificativa text default null
) returns public.viagem_custos
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.viagens; c public.viagem_custos;
begin
  select * into v from public.viagens where id = p_viagem for update;
  if not found or not public._viagem_visivel(v.viajante_id, v.solicitado_por) then raise exception 'Viagem não encontrada.'; end if;
  if not (public.tem_papel('financeiro') or v.viajante_id = auth.uid() or v.solicitado_por = auth.uid()) then
    raise exception 'Seu perfil não pode lançar custos desta viagem.' using errcode = '42501';
  end if;
  if v.status <> 'aprovada' then raise exception 'Só viagens aprovadas recebem custos.'; end if;
  if p_tipo not in ('passagem', 'hospedagem', 'alimentacao', 'outros') then raise exception 'Tipo de custo inválido.'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Informe o valor.'; end if;
  if p_data is null or p_data > current_date then raise exception 'Data inválida (não pode ser futura).'; end if;
  if length(trim(coalesce(p_descricao, ''))) < 5 then raise exception 'Descreva o custo (mínimo 5 caracteres).'; end if;
  if length(trim(coalesce(p_comprovante, ''))) = 0 and length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'Informe o comprovante ou justifique a falta (mínimo 10 caracteres).';
  end if;
  insert into public.viagem_custos (viagem_id, obra_id, tipo, valor, data, descricao, comprovante, justificativa, lancado_por)
  values (p_viagem, v.obra_id, p_tipo, p_valor, p_data, trim(p_descricao), nullif(trim(p_comprovante), ''), nullif(trim(p_justificativa), ''), auth.uid())
  returning * into c;
  perform public.registrar_evento(v.obra_id, 'viagem', null, null,
    'Custo de viagem (' || p_tipo || '): R$ ' || to_char(p_valor, 'FM999G999G990D00') ||
      case when c.comprovante is null then ' — SEM comprovante' else '' end, jsonb_build_object('viagem_id', v.id, 'custo_id', c.id));
  return c;
end $$;

create function public.conferir_custo_viagem(p_custo uuid, p_aceitar boolean, p_motivo text default null) returns public.viagem_custos
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.viagem_custos;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria confere custos de viagem.' using errcode = '42501';
  end if;
  select * into c from public.viagem_custos where id = p_custo for update;
  if not found then raise exception 'Custo não encontrado.'; end if;
  if c.status <> 'lancada' then raise exception 'Este custo já foi conferido.'; end if;
  if c.lancado_por = auth.uid() and public.papel_atual() <> 'diretoria' then
    raise exception 'Quem lançou o custo não pode conferi-lo (separação de funções).' using errcode = '42501';
  end if;
  if not p_aceitar and length(trim(coalesce(p_motivo, ''))) < 10 then raise exception 'Para glosar, informe o motivo (mínimo 10 caracteres).'; end if;
  update public.viagem_custos
     set status = case when p_aceitar then 'conferida' else 'glosada' end, conferido_por = auth.uid(), conferido_em = now(),
         motivo_glosa = case when p_aceitar then null else trim(p_motivo) end
   where id = p_custo returning * into c;
  perform public.registrar_evento(c.obra_id, 'viagem', null, null,
    case when p_aceitar then 'Custo de viagem conferido: R$ ' else 'Custo de viagem GLOSADO (' || trim(p_motivo) || '): R$ ' end || to_char(c.valor, 'FM999G999G990D00'),
    jsonb_build_object('viagem_id', c.viagem_id, 'custo_id', c.id));
  return c;
end $$;

-- Prestação de contas: fecha a viagem. Gasto acima do estimado exige justificativa.
create function public.encerrar_viagem(p_viagem uuid, p_justificativa text default null) returns public.viagens
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.viagens; v_real numeric;
begin
  if not public.tem_papel('financeiro') then
    raise exception 'Somente Financeiro ou Diretoria encerra a prestação de contas.' using errcode = '42501';
  end if;
  select * into v from public.viagens where id = p_viagem for update;
  if not found then raise exception 'Viagem não encontrada.'; end if;
  if v.status <> 'aprovada' then raise exception 'Só viagens aprovadas são encerradas.'; end if;
  if v.volta_em > current_date then raise exception 'A viagem ainda não terminou (volta prevista em %).', to_char(v.volta_em, 'DD/MM/YYYY'); end if;
  if exists (select 1 from public.viagem_custos where viagem_id = p_viagem and status = 'lancada') then
    raise exception 'Há custos ainda não conferidos nesta viagem.';
  end if;
  select coalesce(sum(valor), 0) into v_real from public.viagem_custos where viagem_id = p_viagem and status <> 'glosada';
  if v_real > v.estimado_total + 0.005 and length(trim(coalesce(p_justificativa, ''))) < 10 then
    raise exception 'O gasto (R$ %) passou do estimado (R$ %). Justifique (mínimo 10 caracteres).',
      to_char(v_real, 'FM999G999G990D00'), to_char(v.estimado_total, 'FM999G999G990D00');
  end if;
  update public.viagens set status = 'encerrada', encerrada_em = now(), encerrada_por = auth.uid(),
         justificativa_excesso = case when v_real > v.estimado_total + 0.005 then trim(p_justificativa) end
   where id = p_viagem returning * into v;
  perform public.registrar_evento(v.obra_id, 'viagem', null, null,
    'Prestação de contas encerrada: R$ ' || to_char(v_real, 'FM999G999G990D00') || ' de R$ ' || to_char(v.estimado_total, 'FM999G999G990D00'),
    jsonb_build_object('viagem_id', v.id));
  return v;
end $$;

create view public.v_viagens with (security_invoker = true) as
select v.*, o.codigo as obra_codigo, o.titulo as obra_titulo, p.nome as viajante_nome,
       coalesce((select sum(c.valor) from public.viagem_custos c where c.viagem_id = v.id and c.status <> 'glosada'), 0) as real_total,
       (select count(*) from public.viagem_custos c where c.viagem_id = v.id and c.status = 'lancada') as a_conferir
  from public.viagens v
  join public.obras o on o.id = v.obra_id
  join public.perfis p on p.id = v.viajante_id;

-- ============================================================================
-- Custos da obra: agora inclui ferramentas alugadas e viagens
-- ============================================================================
create or replace function public.custos_obra(p_obra uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_orc_custo numeric; v_orc_preco numeric; v_compras numeric; v_frete numeric; v_contr numeric; v_contr_pago numeric;
        v_contr_aprov numeric; v_caixa_gasto numeric; v_caixa_saldo numeric; v_comp numeric;
        v_loc numeric; v_loc_sem int; v_viag numeric;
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
  v_comp := v_compras + v_frete + v_contr + v_caixa_gasto + v_loc + v_viag;
  return jsonb_build_object(
    'orcado_custo', v_orc_custo, 'orcado_preco', v_orc_preco,
    'compras', v_compras, 'frete', v_frete, 'contratos', v_contr, 'contratos_pago', v_contr_pago,
    'contratos_aprovado_a_pagar', v_contr_aprov, 'caixa_gasto', v_caixa_gasto, 'caixa_saldo', v_caixa_saldo,
    'locacoes', v_loc, 'locacoes_sem_diaria', v_loc_sem, 'viagens', v_viag,
    'comprometido', v_comp, 'saldo_orcado', v_orc_custo - v_comp,
    'margem_prevista', case when v_orc_preco > 0 then round((v_orc_preco - v_comp) / v_orc_preco * 100, 1) end);
end $$;

-- ============================================================================
-- RLS e permissões
-- ============================================================================
alter table public.visitas          enable row level security;
alter table public.obra_fotos       enable row level security;
alter table public.relatorios_foto  enable row level security;
alter table public.locacoes         enable row level security;
alter table public.locacao_valores  enable row level security;
alter table public.viagens          enable row level security;
alter table public.viagem_custos    enable row level security;

create policy visitas_select   on public.visitas         for select to authenticated using (public.usuario_ativo());
create policy fotos_select     on public.obra_fotos      for select to authenticated using (public.usuario_ativo());
create policy relatorios_select on public.relatorios_foto for select to authenticated using (public.usuario_ativo());
create policy locacoes_select  on public.locacoes        for select to authenticated using (public.usuario_ativo());
create policy locacao_valores_select on public.locacao_valores for select to authenticated
  using (public.tem_papel('compras', 'financeiro', 'comercial'));
create policy viagens_select   on public.viagens         for select to authenticated using (public._viagem_visivel(viajante_id, solicitado_por));
create policy viagem_custos_select on public.viagem_custos for select to authenticated
  using (exists (select 1 from public.viagens v where v.id = viagem_id and public._viagem_visivel(v.viajante_id, v.solicitado_por)));

-- Storage: só gente ativa lê; só Campo/Comercial envia, e só para a pasta de uma obra existente. Sem update/delete.
create policy obra_fotos_ler on storage.objects for select to authenticated
  using (bucket_id = 'obra-fotos' and public.usuario_ativo());
create policy obra_fotos_enviar on storage.objects for insert to authenticated
  with check (bucket_id = 'obra-fotos' and public.tem_papel('campo', 'comercial')
              and exists (select 1 from public.obras o where o.id::text = split_part(name, '/', 1)));

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete on
  public.visitas, public.obra_fotos, public.relatorios_foto, public.locacoes, public.locacao_valores,
  public.viagens, public.viagem_custos from authenticated;

revoke execute on function public._validar_itens_relatorio(uuid, jsonb), public._viagem_visivel(uuid, uuid)
  from public, anon;
grant execute on function public._viagem_visivel(uuid, uuid) to authenticated;  -- usada pelas políticas de RLS
revoke execute on function public._validar_itens_relatorio(uuid, jsonb) from authenticated;

revoke execute on function
  public.iniciar_visita(uuid, date, uuid, text), public.concluir_visita(uuid, text),
  public.registrar_foto(uuid, text, uuid, text, text, timestamptz), public.atualizar_foto(uuid, text, text),
  public.descartar_foto(uuid, text),
  public.salvar_relatorio(uuid, text, jsonb, text, text), public.descartar_rascunho_relatorio(uuid), public.aprovar_relatorio(uuid),
  public.registrar_locacao(uuid, text, text, int, date, date, text, numeric), public.definir_diaria_locacao(uuid, numeric),
  public.prorrogar_locacao(uuid, date, text), public.devolver_locacao(uuid, date, text), public.cancelar_locacao(uuid, text),
  public.solicitar_viagem(uuid, uuid, text, text, text, date, date, text, numeric, numeric, numeric),
  public.decidir_viagem(uuid, boolean, text), public.cancelar_viagem(uuid, text),
  public.lancar_custo_viagem(uuid, text, numeric, date, text, text, text), public.conferir_custo_viagem(uuid, boolean, text),
  public.encerrar_viagem(uuid, text), public.custos_obra(uuid)
  from public, anon;
grant execute on function
  public.iniciar_visita(uuid, date, uuid, text), public.concluir_visita(uuid, text),
  public.registrar_foto(uuid, text, uuid, text, text, timestamptz), public.atualizar_foto(uuid, text, text),
  public.descartar_foto(uuid, text),
  public.salvar_relatorio(uuid, text, jsonb, text, text), public.descartar_rascunho_relatorio(uuid), public.aprovar_relatorio(uuid),
  public.registrar_locacao(uuid, text, text, int, date, date, text, numeric), public.definir_diaria_locacao(uuid, numeric),
  public.prorrogar_locacao(uuid, date, text), public.devolver_locacao(uuid, date, text), public.cancelar_locacao(uuid, text),
  public.solicitar_viagem(uuid, uuid, text, text, text, date, date, text, numeric, numeric, numeric),
  public.decidir_viagem(uuid, boolean, text), public.cancelar_viagem(uuid, text),
  public.lancar_custo_viagem(uuid, text, numeric, date, text, text, text), public.conferir_custo_viagem(uuid, boolean, text),
  public.encerrar_viagem(uuid, text), public.custos_obra(uuid)
  to authenticated;

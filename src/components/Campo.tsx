import { useCallback, useEffect, useRef, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { dataBR, dataHoraBR, hojeISO } from '../lib/format'
import { reduzirImagem } from '../lib/imagem'
import { enfileirar, ehErroDeRede, listarPendentes, marcarErro, remover, type FotoPendente } from '../lib/offline'
import type { Gravidade, ItemRelatorio, ObraFoto, RelatorioFoto, Visita } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const MIN_FOTOS = 3 // o mesmo mínimo que o banco exige para aprovar o relatório
const GRAV: Record<Gravidade, string> = { ok: 'Sem problema', atencao: 'Atenção', critico: 'Crítico' }

async function enviarFoto(f: FotoPendente) {
  const up = await supabase.storage.from('obra-fotos').upload(f.caminho, f.blob, { contentType: 'image/jpeg', upsert: false })
  if (up.error && !/already exists|duplicate/i.test(up.error.message)) throw up.error
  const { error } = await supabase.rpc('registrar_foto', {
    p_obra: f.obraId, p_caminho: f.caminho, p_visita: f.visitaId, p_ambiente: f.ambiente || null,
    p_legenda: f.legenda || null, p_tirada_em: f.tiradaEm,
  })
  if (error && error.code !== '23505') throw error // 23505: já registrada numa tentativa anterior
}

export default function CampoObra({ obra, marcos, recarregar, setErro }: ObraCtx) {
  const { pode, perfil } = useAuth()
  const opera = pode('campo', 'comercial')
  const [visitas, setVisitas] = useState<Visita[]>([])
  const [fotos, setFotos] = useState<ObraFoto[]>([])
  const [urls, setUrls] = useState<Record<string, string>>({})
  const [rascunho, setRascunho] = useState<RelatorioFoto | null>(null)
  const [aprovado, setAprovado] = useState<RelatorioFoto | null>(null)
  const [nMateriais, setNMateriais] = useState(0)
  const [pend, setPend] = useState<FotoPendente[]>([])
  const [enviando, setEnviando] = useState<string | null>(null)
  const [novaVisita, setNovaVisita] = useState({ data: hojeISO(), obs: '' })
  const [resumoVisita, setResumoVisita] = useState('')
  const [ambienteNovo, setAmbienteNovo] = useState('')
  const [edit, setEdit] = useState<{ resumo: string; itens: ItemRelatorio[] }>({ resumo: '', itens: [] })
  const [gerando, setGerando] = useState(false)
  const entrada = useRef<HTMLInputElement>(null)

  const visitaAberta = visitas.find((v) => v.status === 'aberta') ?? null
  const marcoVisita = marcos.find((m) => m.tipo === 'visita_tecnica')?.status
  const ativa = obra.etapa === 'preparacao' || obra.etapa === 'em_execucao'

  const carregar = useCallback(async () => {
    const [v, f, r, m] = await Promise.all([
      supabase.from('visitas').select('*').eq('obra_id', obra.id).order('data', { ascending: false }),
      supabase.from('obra_fotos').select('*').eq('obra_id', obra.id).is('descartada_em', null).order('tirada_em'),
      supabase.from('relatorios_foto').select('*').eq('obra_id', obra.id).in('status', ['rascunho', 'aprovado']),
      supabase.from('obra_materiais').select('id', { count: 'exact', head: true }).eq('obra_id', obra.id),
    ])
    const falha = [v, f, r, m].find((x) => x.error)
    if (falha?.error) { setErro(msgErro(falha.error)); return }
    setVisitas((v.data ?? []) as Visita[])
    const fs = (f.data ?? []) as ObraFoto[]
    setFotos(fs)
    const rels = (r.data ?? []) as RelatorioFoto[]
    setRascunho(rels.find((x) => x.status === 'rascunho') ?? null)
    setAprovado(rels.find((x) => x.status === 'aprovado') ?? null)
    setNMateriais(m.count ?? 0)
    if (fs.length) {
      const { data } = await supabase.storage.from('obra-fotos').createSignedUrls(fs.map((x) => x.caminho), 3600)
      setUrls(Object.fromEntries((data ?? []).flatMap((x) => (x.signedUrl && x.path ? [[x.path, x.signedUrl] as [string, string]] : []))))
    }
    setPend(await listarPendentes(obra.id).catch(() => []))
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])
  useEffect(() => { setEdit({ resumo: rascunho?.resumo ?? '', itens: rascunho?.itens ?? [] }) }, [rascunho?.id, rascunho?.editado_em]) // eslint-disable-line react-hooks/exhaustive-deps

  const enviarPendentes = useCallback(async () => {
    const lista = await listarPendentes(obra.id).catch(() => [])
    let enviou = false
    for (const f of lista) {
      if (f.erro) continue
      try { await enviarFoto(f); await remover(f.id); enviou = true } catch (e) {
        if (ehErroDeRede(e)) break
        await marcarErro(f.id, msgErro(e))
      }
    }
    if (enviou) await carregar(); else setPend(await listarPendentes(obra.id).catch(() => []))
  }, [obra.id, carregar])
  useEffect(() => {
    const aoVoltar = () => { void enviarPendentes() }
    window.addEventListener('online', aoVoltar)
    void enviarPendentes()
    return () => window.removeEventListener('online', aoVoltar)
  }, [enviarPendentes])

  async function rodar(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }

  async function adicionar(lista: FileList | null) {
    if (!lista || lista.length === 0) return
    setErro(null)
    const arquivos = Array.from(lista)
    for (let i = 0; i < arquivos.length; i++) {
      setEnviando(`Enviando ${i + 1} de ${arquivos.length}…`)
      try {
        const item: FotoPendente = {
          id: crypto.randomUUID(), obraId: obra.id, visitaId: visitaAberta?.id ?? null, caminho: `${obra.id}/${crypto.randomUUID()}.jpg`,
          blob: await reduzirImagem(arquivos[i]), ambiente: ambienteNovo.trim(), legenda: '',
          tiradaEm: new Date(arquivos[i].lastModified || Date.now()).toISOString(),
        }
        try {
          if (typeof navigator !== 'undefined' && navigator.onLine === false) throw new Error('failed to fetch')
          await enviarFoto(item)
        } catch (e) {
          if (!ehErroDeRede(e)) throw e
          await enfileirar(item)
        }
      } catch (e) { setErro(msgErro(e)) }
    }
    setEnviando(null)
    if (entrada.current) entrada.current.value = ''
    await carregar()
  }

  async function gerarIA() {
    setGerando(true); setErro(null)
    try {
      const { data, error } = await supabase.functions.invoke('analisar-fotos', { body: { obra_id: obra.id } })
      if (error) {
        let msg = error.message
        try { const j = await (error as { context?: Response }).context?.json(); if (j?.erro) msg = j.erro } catch { /* mantém a mensagem padrão */ }
        throw new Error(msg)
      }
      const r = data as { resumo: string; itens: ItemRelatorio[]; modelo: string }
      await rpc('salvar_relatorio', { p_obra: obra.id, p_resumo: r.resumo, p_itens: r.itens, p_origem: 'ia', p_modelo: r.modelo })
      await carregar()
    } catch (e) { setErro(msgErro(e)) } finally { setGerando(false) }
  }

  const salvar = () => rodar(() => rpc('salvar_relatorio', { p_obra: obra.id, p_resumo: edit.resumo, p_itens: edit.itens, p_origem: 'manual' })).catch(() => undefined)
  const setItem = (i: number, p: Partial<ItemRelatorio>) => setEdit({ ...edit, itens: edit.itens.map((x, k) => (k === i ? { ...x, ...p } : x)) })
  const alternaFoto = (i: number, id: string) => {
    const atual = edit.itens[i].foto_ids ?? []
    setItem(i, { foto_ids: atual.includes(id) ? atual.filter((x) => x !== id) : [...atual, id] })
  }
  const requisitos = [
    { ok: marcoVisita === 'concluido' || marcoVisita === 'dispensado', txt: 'Visita técnica concluída' },
    { ok: fotos.length >= MIN_FOTOS, txt: `Ao menos ${MIN_FOTOS} fotos válidas (${fotos.length})` },
    { ok: edit.resumo.trim().length >= 20, txt: 'Resumo com ao menos 20 caracteres' },
    { ok: edit.itens.length > 0, txt: 'Ao menos 1 item' },
  ]
  const propria = rascunho?.editado_por === perfil?.id && perfil?.papel !== 'diretoria'

  return (
    <div className="card">
      <h3>Visita técnica e relatório fotográfico</h3>
      <p className="muted">A visita e o relatório são <strong>pré-requisitos para iniciar a obra</strong> e só se concluem por aqui. O relatório precisa ser revisado e aprovado por uma pessoa — a IA apenas sugere o rascunho.</p>

      {/* ---- Visita ---- */}
      <h4>1. Visita técnica</h4>
      {visitas.length === 0 && <p className="muted">Nenhuma visita registrada.</p>}
      {visitas.map((v) => (
        <div key={v.id} className="pgto">
          <span><strong>{dataBR(v.data)}</strong> — {v.status === 'concluida' ? v.resumo : (v.observacoes || 'Visita em andamento')}</span>
          <span className={`tag ${v.status === 'concluida' ? 'ok' : 'atencao'}`}>{v.status === 'concluida' ? 'Concluída' : 'Aberta'}</span>
        </div>
      ))}
      {opera && ativa && !visitaAberta && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodar(() => rpc('iniciar_visita', { p_obra: obra.id, p_data: novaVisita.data, p_obs: novaVisita.obs.trim() || null })).then(() => setNovaVisita({ data: hojeISO(), obs: '' })).catch(() => undefined) }}>
          <div className="grade2">
            <Campo label="Data da visita"><input type="date" required max={hojeISO()} value={novaVisita.data} onChange={(e) => setNovaVisita({ ...novaVisita, data: e.target.value })} /></Campo>
            <Campo label="Observações (opcional)"><input value={novaVisita.obs} onChange={(e) => setNovaVisita({ ...novaVisita, obs: e.target.value })} /></Campo>
          </div>
          <button className="btn primary">Iniciar visita</button>
        </form>
      )}
      {opera && visitaAberta && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodar(() => rpc('concluir_visita', { p_visita: visitaAberta.id, p_resumo: resumoVisita.trim() })).then(() => setResumoVisita('')).catch(() => undefined) }}>
          <Campo label="O que foi constatado na visita" dica={`Levantamento de materiais: ${nMateriais} item(ns) — é obrigatório ter ao menos 1 (aba Compras).`}>
            <textarea required rows={3} minLength={20} value={resumoVisita} onChange={(e) => setResumoVisita(e.target.value)} />
          </Campo>
          <button className="btn primary" disabled={nMateriais === 0}>Concluir visita</button>
        </form>
      )}

      {/* ---- Fotos ---- */}
      <h4>2. Fotos da obra</h4>
      {opera && ['preparacao', 'em_execucao', 'concluida'].includes(obra.etapa) && (
        <div className="form-nf">
          <div className="grade2">
            <Campo label="Ambiente das próximas fotos (opcional)"><input value={ambienteNovo} onChange={(e) => setAmbienteNovo(e.target.value)} placeholder="Ex.: Fachada, Salão, Banheiro" /></Campo>
            <Campo label="Tirar ou escolher fotos">
              <input ref={entrada} type="file" accept="image/*" multiple capture="environment" onChange={(e) => void adicionar(e.target.files)} />
            </Campo>
          </div>
          {enviando && <small className="muted">{enviando}</small>}
          <small className="muted">Sem sinal? A foto fica guardada no aparelho e sobe sozinha quando a conexão voltar. Mantenha o aplicativo aberto.</small>
        </div>
      )}
      {pend.length > 0 && (
        <div className="alert aviso">
          <strong>{pend.length} foto(s) aguardando envio.</strong>
          {pend.map((p) => (
            <div key={p.id} className="linha entre">
              <small>{p.ambiente || 'Sem ambiente'} · {dataHoraBR(p.tiradaEm)}{p.erro ? ` — recusada: ${p.erro}` : ''}</small>
              {p.erro && <button className="btn perigo" onClick={() => remover(p.id).then(carregar)}>Descartar</button>}
            </div>
          ))}
          <button className="btn" onClick={() => void enviarPendentes()}>Tentar enviar agora</button>
        </div>
      )}
      {fotos.length === 0 && pend.length === 0 && <p className="muted">Nenhuma foto enviada.</p>}
      <div className="fotos">
        {fotos.map((f) => (
          <div key={f.id} className="foto">
            {urls[f.caminho] ? <img src={urls[f.caminho]} alt={f.legenda ?? f.ambiente ?? 'Foto da obra'} loading="lazy" /> : <div className="foto-vazia">…</div>}
            {opera ? (
              <>
                <input defaultValue={f.ambiente ?? ''} placeholder="Ambiente" onBlur={(e) => e.target.value.trim() !== (f.ambiente ?? '') && void rodar(() => rpc('atualizar_foto', { p_foto: f.id, p_ambiente: e.target.value, p_legenda: f.legenda })).catch(() => undefined)} />
                <input defaultValue={f.legenda ?? ''} placeholder="Legenda" onBlur={(e) => e.target.value.trim() !== (f.legenda ?? '') && void rodar(() => rpc('atualizar_foto', { p_foto: f.id, p_ambiente: f.ambiente, p_legenda: e.target.value })).catch(() => undefined)} />
                <AcaoComTexto rotulo="Descartar" perigo placeholder="Motivo" minimo={5} confirmar="Descartar" onConfirmar={(t) => rodar(() => rpc('descartar_foto', { p_foto: f.id, p_motivo: t })).catch(() => undefined)} />
              </>
            ) : <small>{f.ambiente}{f.legenda ? ` — ${f.legenda}` : ''}</small>}
          </div>
        ))}
      </div>

      {/* ---- Relatório ---- */}
      <h4>3. Relatório fotográfico</h4>
      {aprovado && (
        <div className="contrato">
          <div className="linha entre"><strong>Relatório aprovado</strong><span className="tag ok">{aprovado.aprovado_em ? dataBR(aprovado.aprovado_em) : ''}{aprovado.origem === 'ia' ? ' · rascunho de IA, revisado' : ''}</span></div>
          <p>{aprovado.resumo}</p>
          {aprovado.itens.map((it, i) => (
            <div key={i} className="item-rel">
              <strong>{it.ambiente}</strong> <span className={`tag ${it.gravidade === 'critico' ? 'ruim' : it.gravidade === 'atencao' ? 'atencao' : ''}`}>{GRAV[it.gravidade ?? 'ok']}</span>
              <div>{it.observacao}</div>
              <div className="miniaturas">{(it.foto_ids ?? []).map((id) => { const f = fotos.find((x) => x.id === id); return f && urls[f.caminho] ? <img key={id} src={urls[f.caminho]} alt={f.ambiente ?? ''} /> : null })}</div>
            </div>
          ))}
        </div>
      )}
      {opera && ativa && (
        <div className="form-nf">
          <div className="linha entre">
            <strong>{aprovado ? 'Revisar o relatório (gera nova versão)' : 'Rascunho'}</strong>
            {rascunho?.origem === 'ia' && <span className="tag atencao">Sugerido por IA — revise cada item</span>}
          </div>
          <div className="linha" style={{ margin: '.5rem 0' }}>
            <button className="btn" disabled={gerando || fotos.length === 0} onClick={() => { if (edit.itens.length === 0 || confirm('Isto substitui o rascunho atual pela sugestão da IA. Continuar?')) void gerarIA() }}>
              {gerando ? 'Analisando as fotos…' : 'Sugerir rascunho com IA'}
            </button>
            <small className="muted">As fotos são enviadas ao serviço de IA para a análise. Depende de configuração (chave) no servidor.</small>
          </div>
          <Campo label="Resumo"><textarea rows={3} value={edit.resumo} onChange={(e) => setEdit({ ...edit, resumo: e.target.value })} /></Campo>
          {edit.itens.map((it, i) => (
            <div key={i} className="item-rel">
              <div className="grade2">
                <Campo label="Ambiente"><input value={it.ambiente} onChange={(e) => setItem(i, { ambiente: e.target.value })} /></Campo>
                <Campo label="Gravidade"><select value={it.gravidade ?? 'ok'} onChange={(e) => setItem(i, { gravidade: e.target.value as Gravidade })}>{(Object.keys(GRAV) as Gravidade[]).map((g) => <option key={g} value={g}>{GRAV[g]}</option>)}</select></Campo>
              </div>
              <Campo label="Observação"><textarea rows={2} value={it.observacao} onChange={(e) => setItem(i, { observacao: e.target.value })} /></Campo>
              <div className="miniaturas">
                {fotos.map((f) => urls[f.caminho] && (
                  <label key={f.id} className={(it.foto_ids ?? []).includes(f.id) ? 'sel' : ''}>
                    <input type="checkbox" checked={(it.foto_ids ?? []).includes(f.id)} onChange={() => alternaFoto(i, f.id)} />
                    <img src={urls[f.caminho]} alt={f.ambiente ?? ''} />
                  </label>
                ))}
              </div>
              <button type="button" className="btn perigo" onClick={() => setEdit({ ...edit, itens: edit.itens.filter((_, k) => k !== i) })}>Remover item</button>
            </div>
          ))}
          <div className="linha">
            <button type="button" className="btn" onClick={() => setEdit({ ...edit, itens: [...edit.itens, { ambiente: ambienteNovo, observacao: '', gravidade: 'ok', foto_ids: [] }] })}>+ Item</button>
            <button type="button" className="btn primary" onClick={() => void salvar()}>Salvar rascunho</button>
            {rascunho && <AcaoComTexto rotulo="Descartar rascunho" perigo placeholder="Confirme (qualquer texto)" minimo={1} confirmar="Descartar" onConfirmar={() => rodar(() => rpc('descartar_rascunho_relatorio', { p_obra: obra.id })).catch(() => undefined)} />}
          </div>
          <ul className="requisitos">{requisitos.map((r) => <li key={r.txt} className={r.ok ? 'ok' : ''}>{r.ok ? '✓' : '○'} {r.txt}</li>)}</ul>
          {rascunho && pode('comercial') && (propria
            ? <small className="muted">Quem escreveu por último não aprova: outra pessoa (Comercial/Diretoria) precisa revisar e aprovar.</small>
            : <button className="btn primary" onClick={() => rodar(() => rpc('aprovar_relatorio', { p_relatorio: rascunho.id })).catch(() => undefined)}>Aprovar relatório</button>)}
          {rascunho && !pode('comercial') && <small className="muted">A aprovação é do Comercial ou da Diretoria.</small>}
        </div>
      )}
    </div>
  )
}

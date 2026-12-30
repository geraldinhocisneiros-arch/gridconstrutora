import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dinheiro as num, hojeISO } from '../lib/format'
import type { Contrato, ContratoCampo, CustosObra, PagamentoTerceiro, Terceiro } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const TAG_CONTRATO = { rascunho: ['', 'Rascunho'], vigente: ['ok', 'Vigente'], encerrado: ['', 'Encerrado'], rescindido: ['ruim', 'Rescindido'] } as const
const TAG_PGTO = { solicitado: ['atencao', 'Aguardando aprovação'], aprovado: ['atencao', 'Aprovado, a pagar'], pago: ['ok', 'Pago'], cancelado: ['', 'Cancelado'] } as const
const pct = (n: number) => `${Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`

export default function TerceirosObra(ctx: ObraCtx) {
  const { obra, recarregar, setErro } = ctx
  const { pode } = useAuth()
  const fin = pode('financeiro')
  const verValores = pode('financeiro', 'comercial')
  const [contratos, setContratos] = useState<Contrato[]>([])
  const [campo, setCampo] = useState<ContratoCampo[]>([])
  const [pagtos, setPagtos] = useState<PagamentoTerceiro[]>([])
  const [avancos, setAvancos] = useState<Record<string, number>>({})
  const [terceiros, setTerceiros] = useState<Terceiro[]>([])
  const [custos, setCustos] = useState<CustosObra | null>(null)

  const carregar = useCallback(async () => {
    if (!verValores) {
      const { data, error } = await supabase.rpc('contratos_campo', { p_obra: obra.id })
      if (error) { setErro(msgErro(error)); return }
      setCampo((data ?? []) as ContratoCampo[]); return
    }
    const [c, p, a, t] = await Promise.all([
      supabase.from('contratos').select('*, terceiros(nome)').eq('obra_id', obra.id).order('criado_em'),
      supabase.from('pagamentos_terceiros').select('*').eq('obra_id', obra.id).order('solicitado_em'),
      supabase.from('avancos_contrato').select('contrato_id, avanco_pct'),
      supabase.from('terceiros').select('*').eq('ativo', true).order('nome'),
    ])
    const falha = [c, p, a, t].find((r) => r.error)
    if (falha?.error) { setErro(msgErro(falha.error)); return }
    setContratos((c.data ?? []) as unknown as Contrato[]); setPagtos((p.data ?? []) as PagamentoTerceiro[])
    setTerceiros((t.data ?? []) as Terceiro[])
    const m: Record<string, number> = {}
    for (const x of (a.data ?? []) as { contrato_id: string; avanco_pct: number }[]) m[x.contrato_id] = Math.max(m[x.contrato_id] ?? 0, x.avanco_pct)
    setAvancos(m)
    try { setCustos(await rpc<CustosObra>('custos_obra', { p_obra: obra.id })) } catch (e) { setErro(msgErro(e)) }
  }, [obra.id, verValores, setErro])
  useEffect(() => { void carregar() }, [carregar])

  async function rodar(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }

  // ----- Visão do campo: só avanço físico, sem valores -----
  if (!verValores) {
    return (
      <div className="card">
        <h3>Contratos de empreitada</h3>
        <p className="muted">Você informa o <strong>avanço físico</strong> de cada empreiteiro. Valores e pagamentos ficam com o Financeiro, e o pagamento só é liberado até o avanço que você registrar — por isso o número precisa ser honesto.</p>
        {campo.length === 0 && <p className="muted">Nenhum contrato vigente nesta obra.</p>}
        {campo.map((c) => <ContratoCampoCard key={c.id} c={c} rodar={rodar} />)}
      </div>
    )
  }

  const ativosPag = (id: string) => pagtos.filter((p) => p.contrato_id === id)
  const aberto = ['preparacao', 'em_execucao'].includes(obra.etapa)
  const excedeu = custos != null && custos.orcado_custo > 0 && custos.comprometido > custos.orcado_custo

  return (
    <div className="card">
      <h3>Terceiros: mão de obra por empreitada</h3>
      {custos && (
        <>
          <div className="kpis">
            <div className="kpi"><small className="muted">Custo orçado (aprovado)</small><strong>{brl(custos.orcado_custo)}</strong></div>
            <div className={`kpi ${excedeu ? 'alerta' : ''}`}><small className="muted">Comprometido (compras + frete + contratos + caixa)</small><strong>{brl(custos.comprometido)}</strong></div>
            <div className={`kpi ${custos.saldo_orcado < 0 ? 'alerta' : ''}`}><small className="muted">Saldo do orçado</small><strong>{brl(custos.saldo_orcado)}</strong></div>
            <div className="kpi"><small className="muted">Margem prevista</small><strong>{custos.margem_prevista == null ? '—' : pct(custos.margem_prevista)}</strong></div>
          </div>
          <p className="muted">Compras {brl(custos.compras)} · Frete {brl(custos.frete)} · Contratos {brl(custos.contratos)} (pago {brl(custos.contratos_pago)}) · Caixa de obra gasto {brl(custos.caixa_gasto)} · Ferramentas {brl(custos.locacoes ?? 0)} · Viagens {brl(custos.viagens ?? 0)}.
            {custos.fornecedores_cobrado != null && <> Fornecedores: cobrado {brl(custos.fornecedores_cobrado)}, pago {brl(custos.fornecedores_pago ?? 0)}.</>}
            {(custos.fornecedores_vencido ?? 0) > 0 && <strong className="estouro"> {brl(custos.fornecedores_vencido)} em contas de fornecedor vencidas.</strong>}
            {(custos.fornecedores_excesso ?? 0) > 0 && <strong className="estouro"> Fornecedores cobraram {brl(custos.fornecedores_excesso)} acima do liberado.</strong>}
            {(custos.locacoes_sem_diaria ?? 0) > 0 && <strong className="estouro"> {custos.locacoes_sem_diaria} locação(ões) sem diária definida: custo subestimado.</strong>}
            {excedeu && <strong className="estouro"> Atenção: o comprometido já passa do custo orçado.</strong>}</p>
        </>
      )}

      {contratos.length === 0 && <p className="muted">Nenhum contrato nesta obra.</p>}
      {contratos.map((c) => (
        <ContratoCard key={c.id} c={c} avanco={avancos[c.id] ?? 0} pagtos={ativosPag(c.id)} fin={fin} diretoria={pode()} rodar={rodar} />
      ))}

      {fin && aberto && <NovoContrato obraId={obra.id} terceiros={terceiros} rodar={rodar} />}
      {!fin && <p className="muted">Somente o Financeiro cria contratos e pagamentos. O avanço é informado por quem acompanha a obra (Campo/Comercial).</p>}
    </div>
  )
}

function ContratoCampoCard({ c, rodar }: { c: ContratoCampo; rodar: (fn: () => Promise<unknown>) => Promise<void> }) {
  const [novo, setNovo] = useState('')
  const [obs, setObs] = useState('')
  const vigente = c.status === 'vigente'
  return (
    <div className={`contrato ${c.status}`}>
      <div className="linha entre"><h4>{c.terceiro}</h4><span className={`tag ${TAG_CONTRATO[c.status][0]}`}>{TAG_CONTRATO[c.status][1]}</span></div>
      <p className="muted" style={{ margin: '.3rem 0' }}>{c.objeto}</p>
      <div className="sublinha"><span>Avanço</span><div className="barra"><span style={{ width: `${c.avanco}%` }} /></div><strong>{pct(c.avanco)}</strong></div>
      {vigente && c.avanco < 100 && (
        <form className="linha" onSubmit={(e) => { e.preventDefault(); void rodar(async () => { await rpc('registrar_avanco', { p_contrato: c.id, p_pct: num(novo), p_obs: obs.trim() || null }); setNovo(''); setObs('') }).catch(() => undefined) }}>
          <input required inputMode="decimal" placeholder="Avanço total (%)" value={novo} onChange={(e) => setNovo(e.target.value)} style={{ maxWidth: 220 }} />
          <input placeholder="Observação (opcional)" value={obs} onChange={(e) => setObs(e.target.value)} />
          <button className="btn primary">Registrar avanço</button>
        </form>
      )}
    </div>
  )
}

function ContratoCard({ c, avanco, pagtos, fin, diretoria, rodar }: {
  c: Contrato; avanco: number; pagtos: PagamentoTerceiro[]; fin: boolean; diretoria: boolean; rodar: (fn: () => Promise<unknown>) => Promise<void>
}) {
  const { pode } = useAuth()
  const [modo, setModo] = useState<'ativar' | 'pagto' | 'avanco' | 'aditivo' | null>(null)
  const [ativ, setAtiv] = useState({ data: hojeISO(), docs: false })
  const [pg, setPg] = useState({ tipo: 'medicao', valor: '', desc: '' })
  const [av, setAv] = useState({ pct: '', obs: '' })
  const [ad, setAd] = useState({ valor: '', motivo: '' })
  const fechar = () => setModo(null)
  const rodarEFechar = (fn: () => Promise<unknown>) => rodar(fn).then(fechar).catch(() => undefined)

  const ativos = pagtos.filter((p) => p.status !== 'cancelado')
  const comprometido = ativos.reduce((s, p) => s + p.valor, 0)
  const pago = pagtos.filter((p) => p.status === 'pago').reduce((s, p) => s + p.valor, 0)
  const liberado = c.valor_global * avanco / 100
  const tetoAdiant = c.valor_global * c.adiantamento_max_pct / 100
  const adiantJa = ativos.filter((p) => p.tipo === 'adiantamento').reduce((s, p) => s + p.valor, 0)
  const vigente = c.status === 'vigente'
  const pendentes = pagtos.some((p) => p.status === 'solicitado' || p.status === 'aprovado')
  const [cls, rot] = TAG_CONTRATO[c.status]

  return (
    <div className={`contrato ${c.status}`}>
      <div className="linha entre">
        <h4>{c.terceiros?.nome ?? 'Terceiro'}</h4>
        <span className={`tag ${cls}`}>{rot}</span>
      </div>
      <p className="muted" style={{ margin: '.3rem 0' }}>{c.objeto}</p>
      <div className="nf" style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="dados">
          <div><small className="muted">Valor global</small><strong>{brl(c.valor_global)}</strong></div>
          <div><small className="muted">Vigência</small>{dataBR(c.vigencia_inicio)} a {dataBR(c.vigencia_fim)}</div>
          <div><small className="muted">Assinado em</small>{c.assinado_em ? dataBR(c.assinado_em) : '—'}</div>
          <div><small className="muted">Adiantamento máx.</small>{pct(c.adiantamento_max_pct)} ({brl(tetoAdiant)})</div>
        </div>
      </div>

      {c.status !== 'rascunho' && (
        <>
          <div className="sublinha"><span>Avanço medido</span><div className="barra"><span style={{ width: `${avanco}%` }} /></div><strong>{pct(avanco)}</strong></div>
          <div className="sublinha"><span>Pago</span><div className="barra pago"><span style={{ width: `${Math.min(pago / c.valor_global * 100, 100)}%` }} /></div><strong>{brl(pago)}</strong></div>
          <small className="muted">Liberável pelo avanço: {brl(liberado)} · já solicitado/pago: {brl(comprometido)} · adiantamento usado: {brl(adiantJa)} de {brl(tetoAdiant)}</small>
        </>
      )}

      {pagtos.length > 0 && (
        <div style={{ marginTop: '.5rem' }}>
          {pagtos.map((p) => <PagamentoLinha key={p.id} p={p} fin={fin} rodar={rodar} />)}
        </div>
      )}

      <div className="linha" style={{ marginTop: '.6rem' }}>
        {fin && c.status === 'rascunho' && <button className="btn primary" onClick={() => setModo('ativar')}>Ativar contrato…</button>}
        {fin && c.status === 'rascunho' && <button className="btn perigo" onClick={() => rodar(() => rpc('descartar_contrato', { p_contrato: c.id })).catch(() => undefined)}>Descartar rascunho</button>}
        {vigente && pode('campo', 'comercial') && avanco < 100 && <button className="btn" onClick={() => setModo('avanco')}>Registrar avanço</button>}
        {vigente && fin && <button className="btn" onClick={() => setModo('pagto')}>Solicitar pagamento</button>}
        {vigente && diretoria && <button className="btn" onClick={() => setModo('aditivo')}>Aditivo de valor</button>}
        {vigente && fin && avanco >= 100 && !pendentes && <button className="btn primary" onClick={() => rodar(() => rpc('encerrar_contrato', { p_contrato: c.id })).catch(() => undefined)}>Encerrar contrato</button>}
        {vigente && diretoria && <AcaoComTexto rotulo="Rescindir" perigo placeholder="Motivo da rescisão" minimo={10} confirmar="Rescindir" onConfirmar={(t) => rodar(() => rpc('rescindir_contrato', { p_contrato: c.id, p_motivo: t })).catch(() => undefined)} />}
      </div>

      {modo === 'ativar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('ativar_contrato', { p_contrato: c.id, p_assinado_em: ativ.data, p_docs_conferidos: ativ.docs })) }}>
          <Campo label="Data de assinatura"><input type="date" required max={hojeISO()} value={ativ.data} onChange={(e) => setAtiv({ ...ativ, data: e.target.value })} /></Campo>
          <label className="linha"><input type="checkbox" checked={ativ.docs} onChange={(e) => setAtiv({ ...ativ, docs: e.target.checked })} />
            <span>Conferi os documentos do terceiro (identificação, certidões, seguro/ASO) e o contrato está assinado.</span></label>
          <div className="linha"><button className="btn primary" disabled={!ativ.docs}>Ativar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'avanco' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('registrar_avanco', { p_contrato: c.id, p_pct: num(av.pct), p_obs: av.obs.trim() || null })) }}>
          <div className="grade2">
            <Campo label="Avanço acumulado (%)" dica={`Atual: ${pct(avanco)}`}><input required inputMode="decimal" value={av.pct} onChange={(e) => setAv({ ...av, pct: e.target.value })} /></Campo>
            <Campo label="Observação"><input value={av.obs} onChange={(e) => setAv({ ...av, obs: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Registrar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'pagto' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('solicitar_pagamento_terceiro', { p_contrato: c.id, p_tipo: pg.tipo, p_valor: num(pg.valor), p_descricao: pg.desc.trim() })) }}>
          <div className="grade2">
            <Campo label="Tipo"><select value={pg.tipo} onChange={(e) => setPg({ ...pg, tipo: e.target.value })}><option value="medicao">Medição (pelo avanço)</option><option value="adiantamento">Adiantamento</option></select></Campo>
            <Campo label="Valor (R$)" dica={pg.tipo === 'medicao' ? `Ainda liberável: ${brl(Math.max(liberado - comprometido, 0))}` : `Adiantamento ainda possível: ${brl(Math.max(tetoAdiant - adiantJa, 0))}`}>
              <input required inputMode="decimal" value={pg.valor} onChange={(e) => setPg({ ...pg, valor: e.target.value })} /></Campo>
          </div>
          <Campo label="Descrição"><input required minLength={5} value={pg.desc} onChange={(e) => setPg({ ...pg, desc: e.target.value })} placeholder="Ex.: Medição 2 — alvenaria do bloco B" /></Campo>
          <div className="linha"><button className="btn primary">Solicitar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'aditivo' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('aditar_contrato', { p_contrato: c.id, p_novo_valor: num(ad.valor), p_motivo: ad.motivo.trim() })) }}>
          <div className="grade2">
            <Campo label="Novo valor global (R$)" dica={`Atual: ${brl(c.valor_global)}`}><input required inputMode="decimal" value={ad.valor} onChange={(e) => setAd({ ...ad, valor: e.target.value })} /></Campo>
            <Campo label="Motivo do aditivo"><input required minLength={10} value={ad.motivo} onChange={(e) => setAd({ ...ad, motivo: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Aplicar aditivo</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
    </div>
  )
}

function PagamentoLinha({ p, fin, rodar }: { p: PagamentoTerceiro; fin: boolean; rodar: (fn: () => Promise<unknown>) => Promise<void> }) {
  const { perfil } = useAuth()
  const [baixa, setBaixa] = useState(false)
  const [f, setF] = useState({ data: hojeISO(), forma: 'PIX', comp: '' })
  const [cls, rot] = TAG_PGTO[p.status]
  const propria = p.solicitado_por === perfil?.id && perfil?.papel !== 'diretoria'
  return (
    <div>
      <div className="pgto">
        <span><strong>{brl(p.valor)}</strong> · {p.tipo === 'medicao' ? 'Medição' : 'Adiantamento'} — {p.descricao}
          {p.status === 'pago' && <small className="muted"> · {dataBR(p.data_pagamento ?? '')} · {p.forma} · {p.comprovante}</small>}
          {p.status === 'cancelado' && <small className="muted"> · {p.cancelado_motivo}</small>}</span>
        <span className="linha">
          <span className={`tag ${cls}`}>{rot}</span>
          {fin && p.status === 'solicitado' && !propria && <button className="btn primary" onClick={() => rodar(() => rpc('aprovar_pagamento_terceiro', { p_pagamento: p.id })).catch(() => undefined)}>Aprovar</button>}
          {fin && p.status === 'solicitado' && propria && <small className="muted">outra pessoa deve aprovar</small>}
          {fin && p.status === 'aprovado' && <button className="btn primary" onClick={() => setBaixa(!baixa)}>Registrar pagamento</button>}
          {fin && (p.status === 'solicitado' || p.status === 'aprovado') && (
            <AcaoComTexto rotulo="Cancelar" perigo placeholder="Motivo" minimo={10} confirmar="Cancelar pagamento" onConfirmar={(t) => rodar(() => rpc('cancelar_pagamento_terceiro', { p_pagamento: p.id, p_motivo: t })).catch(() => undefined)} />
          )}
        </span>
      </div>
      {baixa && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodar(() => rpc('registrar_pagamento_terceiro', { p_pagamento: p.id, p_data: f.data, p_forma: f.forma.trim(), p_comprovante: f.comp.trim() })).then(() => setBaixa(false)).catch(() => undefined) }}>
          <div className="grade2">
            <Campo label="Data"><input type="date" required max={hojeISO()} value={f.data} onChange={(e) => setF({ ...f, data: e.target.value })} /></Campo>
            <Campo label="Forma"><input required value={f.forma} onChange={(e) => setF({ ...f, forma: e.target.value })} /></Campo>
          </div>
          <Campo label="Comprovante" dica="Nº da transação/autenticação (o arquivo do comprovante ainda não é anexado no sistema)"><input required value={f.comp} onChange={(e) => setF({ ...f, comp: e.target.value })} /></Campo>
          <div className="linha"><button className="btn primary">Confirmar pagamento</button><button type="button" className="btn" onClick={() => setBaixa(false)}>Cancelar</button></div>
        </form>
      )}
    </div>
  )
}

function NovoContrato({ obraId, terceiros, rodar }: { obraId: string; terceiros: Terceiro[]; rodar: (fn: () => Promise<unknown>) => Promise<void> }) {
  const vazio = { terceiro: '', objeto: '', valor: '', adiant: '20', ini: hojeISO(), fim: '' }
  const [f, setF] = useState(vazio)
  const [aberto, setAberto] = useState(false)
  if (!aberto) return <div className="linha" style={{ marginTop: '.6rem' }}><button className="btn primary" onClick={() => setAberto(true)}>Novo contrato</button></div>
  return (
    <form className="form-nf" onSubmit={(e) => {
      e.preventDefault()
      void rodar(() => rpc('criar_contrato', { p_obra: obraId, p_terceiro: f.terceiro, p_objeto: f.objeto.trim(), p_valor: num(f.valor), p_adiant_pct: num(f.adiant), p_inicio: f.ini, p_fim: f.fim }))
        .then(() => { setF(vazio); setAberto(false) }).catch(() => undefined)
    }}>
      <h4>Novo contrato de empreitada</h4>
      <Campo label="Terceiro" dica={terceiros.length === 0 ? 'Cadastre primeiro em Terceiros (menu superior).' : undefined}>
        <select required value={f.terceiro} onChange={(e) => setF({ ...f, terceiro: e.target.value })}>
          <option value="">Selecione…</option>{terceiros.map((t) => <option key={t.id} value={t.id}>{t.nome}</option>)}
        </select>
      </Campo>
      <Campo label="Objeto (escopo da empreitada)"><textarea required rows={2} minLength={10} value={f.objeto} onChange={(e) => setF({ ...f, objeto: e.target.value })} /></Campo>
      <div className="grade2">
        <Campo label="Valor global (R$)"><input required inputMode="decimal" value={f.valor} onChange={(e) => setF({ ...f, valor: e.target.value })} /></Campo>
        <Campo label="Adiantamento máximo (%)" dica="Teto de adiantamento sobre o valor do contrato"><input required inputMode="decimal" value={f.adiant} onChange={(e) => setF({ ...f, adiant: e.target.value })} /></Campo>
        <Campo label="Início"><input type="date" required value={f.ini} onChange={(e) => setF({ ...f, ini: e.target.value })} /></Campo>
        <Campo label="Fim previsto"><input type="date" required min={f.ini} value={f.fim} onChange={(e) => setF({ ...f, fim: e.target.value })} /></Campo>
      </div>
      <div className="linha"><button className="btn primary">Criar rascunho</button><button type="button" className="btn" onClick={() => setAberto(false)}>Cancelar</button></div>
    </form>
  )
}

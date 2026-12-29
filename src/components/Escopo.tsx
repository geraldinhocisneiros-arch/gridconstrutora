import { useEffect, useMemo, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dinheiro } from '../lib/format'
import { valorDoItem, type EscopoItem, type Orcamento, type OrcStatus } from '../lib/types'
import { AcaoComTexto } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const STATUS: Record<OrcStatus, string> = { rascunho: 'Rascunho', enviado: 'Enviado', aprovado: 'Aprovado', recusado: 'Recusado', substituido: 'Substituído' }
const TIPO = { original: 'Orçamento', revisao: 'Revisão', aditivo: 'Aditivo' } as const
const num = (v: string) => { const n = Number(String(v).replace(',', '.')); return Number.isFinite(n) ? n : 0 }

export default function Escopo({ obra, orcs, recarregar, setErro }: ObraCtx) {
  const { pode } = useAuth()
  const verValores = pode('comercial', 'financeiro')
  const podeEditar = pode('comercial')
  const encerrada = ['perdida', 'cancelada', 'faturada', 'recebida'].includes(obra.etapa)

  const padrao = useMemo(
    () => (orcs.find((o) => o.status === 'rascunho') ?? orcs.find((o) => o.id === obra.orcamento_vigente_id) ?? orcs[orcs.length - 1])?.id ?? null,
    [orcs, obra.orcamento_vigente_id],
  )
  const [selId, setSelId] = useState<string | null>(padrao)
  useEffect(() => { if (!orcs.some((o) => o.id === selId)) setSelId(padrao) }, [orcs, selId, padrao])
  const sel = orcs.find((o) => o.id === selId) ?? null
  const editavel = podeEditar && sel?.status === 'rascunho'

  const [novo, setNovo] = useState({ descricao: '', unidade: 'un', quantidade: '1', custo: '0', preco: '0' })

  async function acao(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await recarregar() } catch (e) { setErro(msgErro(e)) }
  }
  const criarPrimeiro = () => acao(async () => {
    const { error } = await supabase.from('orcamentos').insert({ obra_id: obra.id })
    if (error) throw error
  })
  const novaVersao = (tipo: 'revisao' | 'aditivo') => acao(() => rpc('nova_versao_orcamento', { p_obra: obra.id, p_tipo: tipo }))

  async function adicionar(e: React.FormEvent) {
    e.preventDefault()
    if (!sel) return
    await acao(async () => {
      const ordem = (sel.escopo_itens[sel.escopo_itens.length - 1]?.ordem ?? 0) + 1
      const { data, error } = await supabase.from('escopo_itens')
        .insert({ orcamento_id: sel.id, ordem, descricao: novo.descricao.trim(), unidade: novo.unidade.trim() || 'un', quantidade: num(novo.quantidade) })
        .select('id').single()
      if (error) throw error
      const { error: e2 } = await supabase.from('escopo_valores').insert({ item_id: data.id, custo_unitario: dinheiro(novo.custo), preco_unitario: dinheiro(novo.preco) })
      if (e2) throw e2
      setNovo({ descricao: '', unidade: 'un', quantidade: '1', custo: '0', preco: '0' })
    })
  }
  const salvarItem = (i: EscopoItem, p: Partial<Pick<EscopoItem, 'descricao' | 'unidade' | 'quantidade'>>) => acao(async () => {
    const { error } = await supabase.from('escopo_itens').update(p).eq('id', i.id)
    if (error) throw error
  })
  const salvarValor = (i: EscopoItem, p: { custo_unitario?: number; preco_unitario?: number }) => acao(async () => {
    const v = valorDoItem(i)
    const { error } = await supabase.from('escopo_valores')
      .upsert({ item_id: i.id, custo_unitario: v?.custo_unitario ?? 0, preco_unitario: v?.preco_unitario ?? 0, ...p })
    if (error) throw error
  })
  const remover = (i: EscopoItem) => acao(async () => {
    const { error } = await supabase.from('escopo_itens').delete().eq('id', i.id)
    if (error) throw error
  })

  const totais = (o: Orcamento) => o.escopo_itens.reduce((t, i) => {
    const v = valorDoItem(i)
    return { preco: t.preco + i.quantidade * (v?.preco_unitario ?? 0), custo: t.custo + i.quantidade * (v?.custo_unitario ?? 0) }
  }, { preco: 0, custo: 0 })

  if (orcs.length === 0) {
    return (
      <div className="card">
        <h3>Escopo e orçamento</h3>
        <p>Ainda não há orçamento para esta obra.</p>
        {podeEditar && !encerrada && <button className="btn primary" onClick={criarPrimeiro}>Criar orçamento</button>}
      </div>
    )
  }

  const t = sel ? totais(sel) : { preco: 0, custo: 0 }
  return (
    <div className="card">
      <div className="linha entre">
        <h3>Escopo e orçamento</h3>
        {podeEditar && !encerrada && !orcs.some((o) => o.status === 'rascunho') && (
          <div className="linha">
            <button className="btn" onClick={() => novaVersao('revisao')}>Nova revisão</button>
            <button className="btn" onClick={() => novaVersao('aditivo')}>Novo aditivo</button>
          </div>
        )}
      </div>
      <div className="chips">
        {orcs.map((o) => (
          <button key={o.id} className={`chip ${o.id === selId ? 'ativa' : ''} st-${o.status}`} onClick={() => setSelId(o.id)}>
            {TIPO[o.tipo]} v{o.versao} · {STATUS[o.status]}{o.id === obra.orcamento_vigente_id ? ' ★' : ''}
          </button>
        ))}
      </div>

      {sel && <>
        <p className="muted">
          {sel.enviado_em && <>Enviado em {dataBR(sel.enviado_em)}. </>}{sel.aprovado_em && <>Aprovado em {dataBR(sel.aprovado_em)}. </>}
          {sel.id === obra.orcamento_vigente_id && 'Este é o escopo vigente da obra (★). '}
          {sel.status !== 'rascunho' && 'Versões enviadas não são editadas: gere uma revisão ou aditivo.'}
        </p>
        <div className="tabela-rolavel">
          <table className="escopo">
            <thead><tr><th>#</th><th>Descrição</th><th>Un</th><th>Qtd</th>{verValores && <><th>Custo un.</th><th>Preço un.</th><th>Subtotal</th></>}<th /></tr></thead>
            <tbody>
              {sel.escopo_itens.map((i, n) => {
                const v = valorDoItem(i)
                const k = `${i.id}-${i.descricao}-${i.quantidade}-${v?.custo_unitario}-${v?.preco_unitario}`
                return editavel ? (
                  <tr key={k}>
                    <td>{n + 1}</td>
                    <td><input defaultValue={i.descricao} onBlur={(e) => e.target.value.trim() && e.target.value !== i.descricao && salvarItem(i, { descricao: e.target.value.trim() })} /></td>
                    <td><input className="peq" defaultValue={i.unidade} onBlur={(e) => e.target.value !== i.unidade && salvarItem(i, { unidade: e.target.value })} /></td>
                    <td><input className="peq" defaultValue={i.quantidade} onBlur={(e) => num(e.target.value) > 0 && num(e.target.value) !== i.quantidade && salvarItem(i, { quantidade: num(e.target.value) })} /></td>
                    <td><input className="med" defaultValue={v?.custo_unitario ?? 0} onBlur={(e) => dinheiro(e.target.value) !== (v?.custo_unitario ?? 0) && salvarValor(i, { custo_unitario: dinheiro(e.target.value) })} /></td>
                    <td><input className="med" defaultValue={v?.preco_unitario ?? 0} onBlur={(e) => dinheiro(e.target.value) !== (v?.preco_unitario ?? 0) && salvarValor(i, { preco_unitario: dinheiro(e.target.value) })} /></td>
                    <td>{brl(i.quantidade * (v?.preco_unitario ?? 0))}</td>
                    <td><button className="link" onClick={() => remover(i)}>remover</button></td>
                  </tr>
                ) : (
                  <tr key={k}>
                    <td>{n + 1}</td><td>{i.descricao}</td><td>{i.unidade}</td><td>{i.quantidade}</td>
                    {verValores && <><td>{brl(v?.custo_unitario)}</td><td>{brl(v?.preco_unitario)}</td><td>{brl(i.quantidade * (v?.preco_unitario ?? 0))}</td></>}
                    <td />
                  </tr>
                )
              })}
              {sel.escopo_itens.length === 0 && <tr><td colSpan={8} className="muted">Nenhum item de escopo.</td></tr>}
            </tbody>
            {verValores && sel.escopo_itens.length > 0 && (
              <tfoot><tr>
                <td colSpan={4}>Total</td><td>{brl(t.custo)}</td><td /><td><strong>{brl(t.preco)}</strong></td>
                <td>{t.preco > 0 ? `margem ${(((t.preco - t.custo) / t.preco) * 100).toFixed(1)}%` : ''}</td>
              </tr></tfoot>
            )}
          </table>
        </div>

        {editavel && (
          <form className="linha adicionar" onSubmit={adicionar}>
            <input required placeholder="Novo item (descrição)" value={novo.descricao} onChange={(e) => setNovo({ ...novo, descricao: e.target.value })} />
            <input className="peq" placeholder="un" value={novo.unidade} onChange={(e) => setNovo({ ...novo, unidade: e.target.value })} />
            <input className="peq" placeholder="qtd" value={novo.quantidade} onChange={(e) => setNovo({ ...novo, quantidade: e.target.value })} />
            <input className="med" placeholder="custo un." value={novo.custo} onChange={(e) => setNovo({ ...novo, custo: e.target.value })} />
            <input className="med" placeholder="preço un." value={novo.preco} onChange={(e) => setNovo({ ...novo, preco: e.target.value })} />
            <button className="btn">Adicionar item</button>
          </form>
        )}

        {podeEditar && sel.status === 'rascunho' && <button className="btn primary" onClick={() => acao(() => rpc('enviar_orcamento', { p_orcamento: sel.id }))}>Enviar orçamento ao cliente</button>}
        {podeEditar && sel.status === 'enviado' && !encerrada && (
          <div className="linha">
            <button className="btn primary" onClick={() => acao(() => rpc('aprovar_orcamento', { p_orcamento: sel.id }))}>Cliente aprovou</button>
            <AcaoComTexto perigo rotulo="Cliente recusou" placeholder="Motivo da recusa" minimo={5} onConfirmar={(m) => acao(() => rpc('recusar_orcamento', { p_orcamento: sel.id, p_motivo: m }))} />
          </div>
        )}
      </>}
    </div>
  )
}

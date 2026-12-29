import { Fragment, useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dinheiro } from '../lib/format'
import {
  nomeFornecedor, valorDoItem,
  type AnaliseCompra, type CompraRow, type Cotacao, type Entrega, type Fornecedor, type Frete, type Material, type MaterialResumo,
} from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import Logistica from './Logistica'
import type { ObraCtx } from '../pages/ObraDetalhe'

const num = (v: string) => { const n = Number(String(v).replace(',', '.')); return Number.isFinite(n) ? n : 0 }
const ROTULO = { em_cotacao: 'Em cotação', em_aprovacao: 'Aguardando aprovação', liberada: 'Compra liberada' } as const
type R<T> = PromiseLike<{ data: T[] | null; error: { message: string } | null }>
const vazio = <T,>(): R<T> => Promise.resolve({ data: [] as T[], error: null })

export default function Compras(ctx: ObraCtx) {
  const { obra, orcs, recarregar, setErro } = ctx
  const { pode } = useAuth()
  const verPrecos = pode('compras', 'financeiro')
  const podeCompras = pode('compras')
  const podeLiberar = pode('financeiro')
  const podeMateriais = pode('campo', 'compras', 'comercial')

  const [mats, setMats] = useState<Material[]>([])
  const [resumo, setResumo] = useState<MaterialResumo[]>([])
  const [compra, setCompra] = useState<CompraRow | null>(null)
  const [cots, setCots] = useState<Cotacao[]>([])
  const [forns, setForns] = useState<Fornecedor[]>([])
  const [fretes, setFretes] = useState<Frete[]>([])
  const [entregas, setEntregas] = useState<Entrega[]>([])
  const [analise, setAnalise] = useState<AnaliseCompra | null>(null)
  const [novoMat, setNovoMat] = useState({ descricao: '', unidade: 'un', quantidade: '1' })
  const [novaCot, setNovaCot] = useState({ fornecedor_id: '', prazo: '', cond: '' })

  const status = compra?.status ?? 'em_cotacao'
  const emPrep = obra.etapa === 'preparacao'
  const editavel = emPrep && status === 'em_cotacao'

  const carregar = useCallback(async () => {
    const q = <T,>(x: unknown) => x as R<T>
    const [m, rs, c, e, ct, fo, fr] = await Promise.all([
      q<Material>(supabase.from('obra_materiais').select('*').eq('obra_id', obra.id).order('ordem').order('criado_em')),
      q<MaterialResumo>(supabase.from('v_materiais_resumo').select('material_id,recebido').eq('obra_id', obra.id)),
      q<CompraRow>(supabase.from('compras').select('*').eq('obra_id', obra.id)),
      q<Entrega>(supabase.from('entregas').select('*').eq('obra_id', obra.id).order('criado_em', { ascending: false })),
      verPrecos ? q<Cotacao>(supabase.from('cotacoes').select('*, cotacao_itens(*)').eq('obra_id', obra.id).order('criado_em')) : vazio<Cotacao>(),
      verPrecos ? q<Fornecedor>(supabase.from('fornecedores').select('*').order('razao_social')) : vazio<Fornecedor>(),
      verPrecos ? q<Frete>(supabase.from('fretes').select('*').eq('obra_id', obra.id).order('criado_em')) : vazio<Frete>(),
    ])
    const falha = [m, rs, c, e, ct, fo, fr].find((r) => r.error)
    if (falha?.error) { setErro(falha.error.message); return }
    setMats(m.data ?? []); setResumo(rs.data ?? []); setCompra((c.data ?? [])[0] ?? null); setEntregas(e.data ?? [])
    setCots(ct.data ?? []); setForns(fo.data ?? []); setFretes(fr.data ?? [])
    if (verPrecos && emPrep) {
      try { setAnalise(await rpc<AnaliseCompra>('analisar_compra', { p_obra: obra.id })) } catch { setAnalise(null) }
    } else setAnalise(null)
  }, [obra.id, verPrecos, emPrep, setErro])
  useEffect(() => { void carregar() }, [carregar])

  async function rodar(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)) }
  }
  const ok = <T,>(r: { error: { message: string } | null; data?: T }) => { if (r.error) throw new Error(r.error.message) }

  const nome = (id: string) => nomeFornecedor(forns.find((f) => f.id === id))
  const fornDisponiveis = forns.filter((f) => f.ativo && f.tipo !== 'frete' && !cots.some((c) => c.fornecedor_id === f.id))
  const custoPrev = orcs.filter((o) => o.status === 'aprovado')
    .reduce((t, o) => t + o.escopo_itens.reduce((s, i) => s + i.quantidade * (valorDoItem(i)?.custo_unitario ?? 0), 0), 0)
  const totalFrete = fretes.reduce((t, f) => t + f.valor, 0)
  const totalCompra = (analise?.total ?? 0) + totalFrete

  const addMaterial = (e: React.FormEvent) => {
    e.preventDefault()
    return rodar(async () => {
      const ordem = (mats[mats.length - 1]?.ordem ?? 0) + 1
      ok(await supabase.from('obra_materiais').insert({ obra_id: obra.id, ordem, descricao: novoMat.descricao.trim(), unidade: novoMat.unidade.trim() || 'un', quantidade: num(novoMat.quantidade) }))
      setNovoMat({ descricao: '', unidade: 'un', quantidade: '1' })
    })
  }
  const delMaterial = (m: Material) => rodar(async () => ok(await supabase.from('obra_materiais').delete().eq('id', m.id)))
  const setMat = (m: Material, patch: Partial<Material>) => rodar(async () => ok(await supabase.from('obra_materiais').update(patch).eq('id', m.id)))

  const novaCotacao = (e: React.FormEvent) => {
    e.preventDefault()
    return rodar(async () => {
      ok(await supabase.from('cotacoes').insert({
        obra_id: obra.id, fornecedor_id: novaCot.fornecedor_id,
        prazo_entrega_dias: novaCot.prazo ? Math.round(num(novaCot.prazo)) : null, condicao_pagamento: novaCot.cond.trim() || null,
      }))
      setNovaCot({ fornecedor_id: '', prazo: '', cond: '' })
    })
  }
  const delCotacao = (c: Cotacao) => rodar(async () => ok(await supabase.from('cotacoes').delete().eq('id', c.id)))
  const salvarPreco = (c: Cotacao, m: Material, valor: string) => rodar(async () => {
    const n = dinheiro(valor)
    const it = c.cotacao_itens.find((i) => i.material_id === m.id)
    if (n <= 0) { if (it) ok(await supabase.from('cotacao_itens').delete().eq('id', it.id)) }
    else if (it) { if (it.preco_unitario !== n) ok(await supabase.from('cotacao_itens').update({ preco_unitario: n }).eq('id', it.id)) }
    else ok(await supabase.from('cotacao_itens').insert({ cotacao_id: c.id, material_id: m.id, preco_unitario: n }))
  })

  const recebidoDe = (m: Material) => resumo.find((r) => r.material_id === m.id)?.recebido ?? 0

  return (
    <div className="card">
      <div className="linha entre">
        <h3>Compras</h3>
        <span className={`status-compra ${status}`}>{ROTULO[status]}</span>
      </div>
      {!emPrep && <p className="muted">A obra não está mais em preparação: materiais e cotações estão somente para consulta.</p>}

      {/* 1. Materiais */}
      <div className="etapa-titulo"><h3>1. Materiais levantados</h3></div>
      <div className="tabela-rolavel">
        <table>
          <thead><tr><th>#</th><th>Material</th><th>Un</th><th>Qtd</th>{status === 'liberada' && <th>Recebido</th>}<th /></tr></thead>
          <tbody>
            {mats.map((m, n) => (
              <tr key={m.id}>
                <td>{n + 1}</td><td>{m.descricao}</td><td>{m.unidade}</td><td>{m.quantidade}</td>
                {status === 'liberada' && <td>{recebidoDe(m)} / {m.quantidade}</td>}
                <td>{editavel && podeMateriais && <button className="link" onClick={() => delMaterial(m)}>remover</button>}</td>
              </tr>
            ))}
            {mats.length === 0 && <tr><td colSpan={6} className="muted">Nenhum material. O campo registra aqui o levantamento feito na visita técnica.</td></tr>}
          </tbody>
        </table>
      </div>
      {editavel && podeMateriais && (
        <form className="linha adicionar" onSubmit={addMaterial}>
          <input required placeholder="Material" value={novoMat.descricao} onChange={(e) => setNovoMat({ ...novoMat, descricao: e.target.value })} />
          <input className="peq" placeholder="un" value={novoMat.unidade} onChange={(e) => setNovoMat({ ...novoMat, unidade: e.target.value })} />
          <input className="peq" placeholder="qtd" value={novoMat.quantidade} onChange={(e) => setNovoMat({ ...novoMat, quantidade: e.target.value })} />
          <button className="btn">Adicionar material</button>
        </form>
      )}

      {/* 2. Mapa de cotações */}
      {verPrecos && <>
        <div className="etapa-titulo"><h3>2. Mapa de cotações</h3><small className="muted">mínimo de 3 fornecedores por material · o mais barato fica em verde</small></div>
        {cots.length > 0 && mats.length > 0 && (
          <div className="tabela-rolavel">
            <table className="mapa">
              <thead><tr>
                <th>Material</th>
                {cots.map((c) => (
                  <th key={c.id}>
                    {nome(c.fornecedor_id)}
                    <small className="muted"><br />{c.prazo_entrega_dias != null ? `${c.prazo_entrega_dias} dia(s)` : 'prazo —'} · {c.condicao_pagamento ?? 'pgto —'}</small>
                    {editavel && podeCompras && <><br /><button className="link" onClick={() => delCotacao(c)}>remover</button></>}
                  </th>
                ))}
                <th>Cotações</th>
              </tr></thead>
              <tbody>
                {mats.map((m) => {
                  const itens = cots.map((c) => c.cotacao_itens.find((i) => i.material_id === m.id))
                  const precos = itens.flatMap((i) => (i ? [i.preco_unitario] : []))
                  const min = precos.length ? Math.min(...precos) : null
                  const n = precos.length
                  const esc = itens.find((i) => i && i.id === m.cotacao_item_escolhido_id)
                  const precisaJustPoucas = n < 3
                  const precisaJustEscolha = esc != null && min != null && esc.preco_unitario > min
                  return (
                    <Fragment key={m.id}>
                      <tr>
                        <td><strong>{m.descricao}</strong><small className="muted"><br />{m.quantidade} {m.unidade}</small></td>
                        {cots.map((c, k) => {
                          const it = itens[k]
                          const melhor = it != null && it.preco_unitario === min
                          const escolhido = it != null && it.id === m.cotacao_item_escolhido_id
                          return (
                            <td key={c.id} className={`${melhor ? 'melhor' : ''} ${escolhido ? 'escolhido' : ''}`}>
                              {editavel && podeCompras ? (
                                <div className="celula">
                                  <input type="radio" name={`esc-${m.id}`} checked={escolhido} disabled={!it} title="Escolher este fornecedor"
                                    onChange={() => it && setMat(m, { cotacao_item_escolhido_id: it.id })} />
                                  <input type="text" inputMode="decimal" placeholder="preço un." defaultValue={it?.preco_unitario ?? ''}
                                    key={`${c.id}-${m.id}-${it?.preco_unitario ?? ''}`} onBlur={(e) => salvarPreco(c, m, e.target.value)} />
                                </div>
                              ) : (it ? <span>{escolhido ? '● ' : ''}{brl(it.preco_unitario)}</span> : <span className="muted">—</span>)}
                            </td>
                          )
                        })}
                        <td><span className={n >= 3 ? 'badge-ok' : 'badge-ruim'}>{n} de 3</span></td>
                      </tr>
                      {(precisaJustPoucas || precisaJustEscolha) && cots.length > 0 && (
                        <tr className="just"><td colSpan={cots.length + 2}>
                          {precisaJustPoucas && (editavel && podeCompras
                            ? <Campo label={`Menos de 3 cotações para "${m.descricao}": justifique (só a diretoria libera)`}>
                                <textarea defaultValue={m.justificativa_poucas_cotacoes ?? ''} onBlur={(e) => e.target.value !== (m.justificativa_poucas_cotacoes ?? '') && setMat(m, { justificativa_poucas_cotacoes: e.target.value.trim() || null })} />
                              </Campo>
                            : <small>Justificativa (menos de 3 cotações): {m.justificativa_poucas_cotacoes ?? '—'}</small>)}
                          {precisaJustEscolha && (editavel && podeCompras
                            ? <Campo label={`Fornecedor escolhido não é o mais barato: justifique`}>
                                <textarea defaultValue={m.justificativa_escolha ?? ''} onBlur={(e) => e.target.value !== (m.justificativa_escolha ?? '') && setMat(m, { justificativa_escolha: e.target.value.trim() || null })} />
                              </Campo>
                            : <small>Justificativa da escolha: {m.justificativa_escolha ?? '—'}</small>)}
                        </td></tr>
                      )}
                    </Fragment>
                  )
                })}
              </tbody>
            </table>
          </div>
        )}
        {cots.length === 0 && <p className="muted">Nenhuma cotação lançada.</p>}
        {editavel && podeCompras && (
          <form className="linha adicionar" onSubmit={novaCotacao}>
            <select required value={novaCot.fornecedor_id} onChange={(e) => setNovaCot({ ...novaCot, fornecedor_id: e.target.value })}>
              <option value="">Fornecedor da cotação…</option>
              {fornDisponiveis.map((f) => <option key={f.id} value={f.id}>{nomeFornecedor(f)}</option>)}
            </select>
            <input className="med" placeholder="prazo (dias)" value={novaCot.prazo} onChange={(e) => setNovaCot({ ...novaCot, prazo: e.target.value })} />
            <input placeholder="condição de pagamento" value={novaCot.cond} onChange={(e) => setNovaCot({ ...novaCot, cond: e.target.value })} />
            <button className="btn" disabled={!novaCot.fornecedor_id}>Nova cotação</button>
          </form>
        )}
        {editavel && podeCompras && fornDisponiveis.length === 0 && <small className="muted">Cadastre fornecedores na aba <strong>Fornecedores</strong> para lançar cotações.</small>}

        {/* 3. Aprovação */}
        <div className="etapa-titulo"><h3>3. Aprovação e liberação</h3></div>
        <div className="resumo-valores">
          <div><small className="muted">Materiais escolhidos</small><strong>{brl(analise?.total ?? 0)}</strong></div>
          <div><small className="muted">Frete</small><strong>{brl(totalFrete)}</strong></div>
          <div><small className="muted">Total da compra</small><strong>{brl(totalCompra)}</strong></div>
          {pode('comercial', 'financeiro') && custoPrev > 0 && (
            <div><small className="muted">Custo previsto no orçamento</small>
              <strong className={totalCompra > custoPrev ? 'estouro' : ''}>{brl(custoPrev)}{totalCompra > custoPrev ? ' · compra acima do orçado' : ''}</strong></div>
          )}
        </div>
        {status === 'em_cotacao' && analise && analise.pendencias.length > 0 && (
          <div className="alert aviso"><div><strong>Falta para enviar à aprovação:</strong>
            <ul className="pendencias">{analise.pendencias.map((p) => <li key={p}>{p}</li>)}</ul></div></div>
        )}
        {status === 'em_aprovacao' && analise && analise.excecoes > 0 && (
          <div className="alert aviso">{analise.excecoes} material(is) com menos de 3 cotações: somente a diretoria pode liberar.</div>
        )}
        <div className="linha">
          {status === 'em_cotacao' && emPrep && podeCompras && (
            <button className="btn primary" onClick={() => rodar(() => rpc('enviar_compra_aprovacao', { p_obra: obra.id }))}>Enviar para aprovação</button>
          )}
          {status === 'em_aprovacao' && podeLiberar && <>
            <button className="btn primary" onClick={() => rodar(() => rpc('liberar_compra', { p_obra: obra.id }))}>Liberar compra</button>
            <AcaoComTexto perigo rotulo="Devolver para Compras" placeholder="O que precisa ser corrigido?" minimo={10}
              onConfirmar={(t) => rodar(() => rpc('devolver_compra', { p_obra: obra.id, p_motivo: t }))} />
          </>}
          {status === 'em_aprovacao' && !podeLiberar && <small className="muted">Aguardando Financeiro/Diretoria.</small>}
          {status === 'liberada' && <small className="muted">Liberada{compra?.liberado_em ? ` em ${new Date(compra.liberado_em).toLocaleDateString('pt-BR')}` : ''}.</small>}
        </div>
      </>}

      {/* 4 e 5. Frete e recebimento */}
      <Logistica obra={obra} status={status} mats={mats} fretes={fretes} forns={forns} entregas={entregas}
        recebidoDe={recebidoDe} verPrecos={verPrecos} podeCompras={podeCompras} rodar={rodar} />
    </div>
  )
}

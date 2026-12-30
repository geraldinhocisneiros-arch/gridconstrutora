import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import { brl } from '../lib/format'
import type { Compromisso, Titulo } from '../lib/types'
import TituloCard, { type Rodar } from './Titulos'
import LancarConta from './LancarConta'
import type { ObraCtx } from '../pages/ObraDetalhe'

/** Aba "A pagar" da obra: o que foi liberado × recebido × cobrado × pago, por fornecedor, e as contas. */
export default function PagarObra({ obra, recarregar, setErro }: ObraCtx) {
  const { pode } = useAuth()
  const fin = pode('financeiro')
  const [comp, setComp] = useState<Compromisso[]>([])
  const [titulos, setTitulos] = useState<Titulo[]>([])

  const carregar = useCallback(async () => {
    const [c, t] = await Promise.all([
      supabase.from('v_compromissos_fornecedor').select('*').eq('obra_id', obra.id).order('fornecedor_nome'),
      supabase.from('v_titulos').select('*').eq('obra_id', obra.id).order('vencimento'),
    ])
    if (c.error || t.error) { setErro(msgErro(c.error ?? t.error)); return }
    setComp((c.data ?? []) as Compromisso[]); setTitulos((t.data ?? []) as Titulo[])
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])

  const rodar: Rodar = async (fn) => {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }
  const ativos = titulos.filter((t) => t.status !== 'cancelado')
  const canceladas = titulos.filter((t) => t.status === 'cancelado')

  return (
    <div className="card">
      <h3>Contas a pagar da obra</h3>
      <p className="muted">Três pontas: o que a compra <strong>liberou</strong>, o que a obra <strong>recebeu e conferiu</strong> e o que o fornecedor <strong>cobrou</strong>. Cobrar mais do que foi recebido é pagamento antecipado; mais do que foi liberado só a Diretoria lança.</p>
      {comp.length === 0 ? <p className="muted">Nenhum fornecedor com compra liberada ou frete contratado nesta obra.</p> : (
        <div className="tabela-rolavel">
          <table className="tabela">
            <thead><tr><th>Fornecedor</th><th>Tipo</th><th className="num">Liberado</th><th className="num">Recebido</th><th className="num">Cobrado</th><th className="num">Pago</th><th className="num">Ainda cobrável</th></tr></thead>
            <tbody>
              {comp.map((c) => (
                <tr key={`${c.fornecedor_id}${c.origem}`}>
                  <td>{c.fornecedor_nome}{c.vencido > 0 && <span className="tag ruim" style={{ marginLeft: '.4rem' }}>vencido {brl(c.vencido)}</span>}</td>
                  <td>{c.origem === 'material' ? 'Material' : 'Frete'}</td>
                  <td className="num">{brl(c.liberado)}</td><td className="num">{c.recebido == null ? '—' : brl(c.recebido)}</td>
                  <td className={`num ${c.titulado > c.liberado + 0.005 ? 'estouro' : ''}`}>{brl(c.titulado)}</td>
                  <td className="num">{brl(c.pago)}</td>
                  <td className={`num ${c.a_lancar < -0.005 ? 'estouro' : ''}`}>{brl(c.a_lancar)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {ativos.length === 0 && <p className="muted">Nenhuma conta lançada.</p>}
      {ativos.map((t) => <TituloCard key={t.id} t={t} rodar={rodar} />)}
      {fin && comp.length > 0 && <LancarConta obraId={obra.id} compromissos={comp} aoLancar={async () => { await carregar(); await recarregar() }} setErro={setErro} />}
      {canceladas.length > 0 && (
        <details style={{ marginTop: '.8rem' }}><summary className="muted">{canceladas.length} conta(s) cancelada(s)</summary>
          {canceladas.map((t) => <TituloCard key={t.id} t={t} rodar={rodar} />)}</details>
      )}
    </div>
  )
}

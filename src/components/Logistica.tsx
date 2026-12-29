import { useState } from 'react'
import { useAuth } from '../auth'
import { rpc } from '../lib/supabase'
import { brl, dataBR, dinheiro } from '../lib/format'
import { nomeFornecedor, type CompraStatus, type Entrega, type Fornecedor, type Frete, type Material, type Obra } from '../lib/types'

const num = (v: string) => { const n = Number(String(v).replace(',', '.')); return Number.isFinite(n) ? n : 0 }

interface Props {
  obra: Obra; status: CompraStatus; mats: Material[]; fretes: Frete[]; forns: Fornecedor[]; entregas: Entrega[]
  recebidoDe: (m: Material) => number; verPrecos: boolean; podeCompras: boolean
  rodar: (fn: () => Promise<unknown>) => Promise<void>
}

export default function Logistica({ obra, status, mats, fretes, forns, entregas, recebidoDe, verPrecos, podeCompras, rodar }: Props) {
  const { pode } = useAuth()
  const [fr, setFr] = useState({ fornecedor_id: '', valor: '', descricao: '', origem: '', destino: '', data: '' })
  const [rec, setRec] = useState<Record<string, string>>({})
  const [nf, setNf] = useState('')
  const [obs, setObs] = useState('')

  if (status !== 'liberada') return null
  const ativa = obra.etapa === 'preparacao' || obra.etapa === 'em_execucao'
  const transportadores = forns.filter((f) => f.ativo && f.tipo !== 'material')

  const contratar = (e: React.FormEvent) => {
    e.preventDefault()
    return rodar(async () => {
      await rpc('contratar_frete', {
        p_obra: obra.id, p_fornecedor: fr.fornecedor_id, p_valor: dinheiro(fr.valor), p_descricao: fr.descricao.trim() || null,
        p_origem: fr.origem.trim() || null, p_destino: fr.destino.trim() || null, p_data_prevista: fr.data || null, p_obs: null,
      })
      setFr({ fornecedor_id: '', valor: '', descricao: '', origem: '', destino: '', data: '' })
    })
  }
  const itens = mats.flatMap((m) => (num(rec[m.id] ?? '') > 0 ? [{ material_id: m.id, quantidade: num(rec[m.id]) }] : []))
  const registrar = (e: React.FormEvent) => {
    e.preventDefault()
    return rodar(async () => {
      await rpc('registrar_recebimento', { p_obra: obra.id, p_itens: itens, p_nota_fiscal: nf.trim() || null, p_obs: obs.trim() || null })
      setRec({}); setNf(''); setObs('')
    })
  }

  return <>
    <div className="etapa-titulo"><h3>4. Frete</h3><small className="muted">buscar no fornecedor e levar à obra</small></div>
    {verPrecos && <>
      <ul className="marcos">
        {fretes.map((f) => (
          <li key={f.id} className="concluido">
            <div className="linha entre"><strong>{nomeFornecedor(forns.find((x) => x.id === f.fornecedor_id))}</strong><span>{brl(f.valor)}</span></div>
            <small className="muted">{[f.descricao, f.origem && `de ${f.origem}`, f.destino && `para ${f.destino}`, f.data_prevista && `previsto ${dataBR(f.data_prevista)}`].filter(Boolean).join(' · ')}</small>
          </li>
        ))}
        {fretes.length === 0 && <li className="muted">Nenhum frete contratado.</li>}
      </ul>
      {podeCompras && ativa && (
        <form className="adicionar" onSubmit={contratar}>
          <div className="linha">
            <select required value={fr.fornecedor_id} onChange={(e) => setFr({ ...fr, fornecedor_id: e.target.value })}>
              <option value="">Transportador…</option>
              {transportadores.map((f) => <option key={f.id} value={f.id}>{nomeFornecedor(f)}</option>)}
            </select>
            <input className="med" required placeholder="valor (R$)" value={fr.valor} onChange={(e) => setFr({ ...fr, valor: e.target.value })} />
            <input type="date" className="med" value={fr.data} onChange={(e) => setFr({ ...fr, data: e.target.value })} title="Data prevista" />
          </div>
          <div className="linha">
            <input placeholder="Descrição (ex.: coleta e entrega)" value={fr.descricao} onChange={(e) => setFr({ ...fr, descricao: e.target.value })} />
            <input placeholder="Origem" value={fr.origem} onChange={(e) => setFr({ ...fr, origem: e.target.value })} />
            <input placeholder="Destino (obra)" value={fr.destino} onChange={(e) => setFr({ ...fr, destino: e.target.value })} />
            <button className="btn">Contratar frete</button>
          </div>
        </form>
      )}
      {podeCompras && transportadores.length === 0 && <small className="muted">Cadastre um transportador em <strong>Fornecedores</strong> (tipo frete).</small>}
    </>}

    <div className="etapa-titulo"><h3>5. Recebimento na obra</h3><small className="muted">conferência de entrega</small></div>
    <div className="tabela-rolavel">
      <table>
        <thead><tr><th>Material</th><th>Recebido / pedido</th><th /><th>{ativa && pode('campo', 'compras') ? 'Receber agora' : ''}</th></tr></thead>
        <tbody>
          {mats.map((m) => {
            const r = recebidoDe(m); const pct = Math.min(100, Math.round((r / m.quantidade) * 100))
            return (
              <tr key={m.id}>
                <td>{m.descricao}</td><td>{r} / {m.quantidade} {m.unidade}</td>
                <td><div className="progresso"><span style={{ width: `${pct}%` }} /></div></td>
                <td>{ativa && pode('campo', 'compras') && <input className="med" placeholder="qtd" value={rec[m.id] ?? ''} onChange={(e) => setRec({ ...rec, [m.id]: e.target.value })} />}</td>
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
    {ativa && pode('campo', 'compras') && (
      <form className="linha adicionar" onSubmit={registrar}>
        <input className="med" placeholder="Nº da NF" value={nf} onChange={(e) => setNf(e.target.value)} />
        <input placeholder="Observação (avarias, divergências…)" value={obs} onChange={(e) => setObs(e.target.value)} />
        <button className="btn primary" disabled={itens.length === 0}>Registrar recebimento</button>
      </form>
    )}
    {entregas.length > 0 && (
      <small className="muted">Recebimentos: {entregas.map((e) => `${dataBR(e.recebido_em)}${e.nota_fiscal ? ` (NF ${e.nota_fiscal})` : ''}`).join(' · ')}</small>
    )}
  </>
}

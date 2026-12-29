import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase, msgErro } from '../lib/supabase'
import { brl, dataBR } from '../lib/format'
import type { Recebivel } from '../lib/types'
import { Erro } from '../components/ui'

type Filtro = 'abertas' | 'quitadas' | 'todas'

export default function Recebiveis() {
  const [rows, setRows] = useState<Recebivel[] | null>(null)
  const [erro, setErro] = useState<string | null>(null)
  const [filtro, setFiltro] = useState<Filtro>('abertas')

  useEffect(() => {
    supabase.from('v_recebiveis').select('*').neq('status', 'cancelada').order('vencimento').then(({ data, error }) => {
      if (error) setErro(msgErro(error)); else setRows((data ?? []) as Recebivel[])
    })
  }, [])

  if (!rows) return <section><h1>Recebíveis</h1><Erro msg={erro} /><p>Carregando…</p></section>
  const abertas = rows.filter((r) => r.status === 'emitida' || r.status === 'no_portal')
  const soma = (xs: Recebivel[], k: 'liquido_esperado' | 'valor_bruto') => xs.reduce((s, r) => s + r[k], 0)
  const vencidas = abertas.filter((r) => r.situacao === 'vencida')
  const decidir = abertas.filter((r) => r.antecip_status === 'pendente')
  const decidirAtrasadas = decidir.filter((r) => (r.dias_para_antecipar ?? 0) < 0)
  const foraPortal = abertas.filter((r) => r.status === 'emitida')
  const divergentes = rows.filter((r) => r.status === 'quitada' && ((r.diferenca != null && Math.abs(r.diferenca) > 0.01) || Math.abs((r.ret_aplicada ?? 0) - r.ret_esperada) > 0.01))
  const vis = filtro === 'abertas' ? abertas : filtro === 'quitadas' ? rows.filter((r) => r.status === 'quitada') : rows

  return (
    <section>
      <h1>Recebíveis</h1>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="kpis">
        <div className="kpi"><small className="muted">A receber (líquido)</small><strong>{brl(soma(abertas, 'liquido_esperado'))}</strong><small className="muted">{abertas.length} NF(s) em aberto</small></div>
        <div className={`kpi ${vencidas.length ? 'alerta' : ''}`}><small className="muted">Vencido</small><strong>{brl(soma(vencidas, 'liquido_esperado'))}</strong><small className="muted">{vencidas.length} NF(s)</small></div>
        <div className={`kpi ${decidirAtrasadas.length ? 'alerta' : decidir.length ? 'atencao' : ''}`}><small className="muted">Antecipação a decidir</small><strong>{decidir.length}</strong><small className="muted">{decidirAtrasadas.length ? `${decidirAtrasadas.length} com prazo estourado` : 'dentro do prazo de 7 dias'}</small></div>
        <div className={`kpi ${foraPortal.length ? 'atencao' : ''}`}><small className="muted">Fora do portal do cliente</small><strong>{foraPortal.length}</strong><small className="muted">sem lançar não costuma ser pago</small></div>
        <div className={`kpi ${divergentes.length ? 'alerta' : ''}`}><small className="muted">Pagas com divergência</small><strong>{divergentes.length}</strong><small className="muted">retenção ou valor diferente do esperado</small></div>
      </div>

      <div className="tabs">
        {(['abertas', 'quitadas', 'todas'] as Filtro[]).map((f) => (
          <button key={f} className={filtro === f ? 'ativa' : ''} onClick={() => setFiltro(f)}>{f === 'abertas' ? 'Em aberto' : f === 'quitadas' ? 'Quitadas' : 'Todas'}</button>
        ))}
      </div>
      <div className="card">
        <div className="tabela-rolavel"><table>
          <thead><tr><th>NF</th><th>Obra / cliente</th><th>Vencimento</th><th>Líquido esperado</th><th>Portal</th><th>Antecipação</th><th>Situação</th></tr></thead>
          <tbody>
            {vis.map((r) => (
              <tr key={r.nf_id}>
                <td><strong>{r.numero}</strong><small className="muted"><br />{dataBR(r.emissao)} · {brl(r.valor_bruto)}</small></td>
                <td><Link to={`/obras/${r.obra_id}`}>{r.codigo}</Link><small className="muted"><br />{r.cliente_nome} · {r.titulo}</small></td>
                <td>{dataBR(r.vencimento)}{(r.status === 'emitida' || r.status === 'no_portal') && <small className={r.dias_para_vencer < 0 ? 'estouro' : 'muted'}><br />{r.dias_para_vencer < 0 ? `${-r.dias_para_vencer} dia(s) em atraso` : `em ${r.dias_para_vencer} dia(s)`}</small>}</td>
                <td>{brl(r.liquido_esperado)}</td>
                <td><span className={`tag ${r.status === 'emitida' ? 'atencao' : 'ok'}`}>{r.status === 'emitida' ? 'Fora' : 'No portal'}</span></td>
                <td>{r.antecip_status === 'pendente'
                  ? <span className={`tag ${(r.dias_para_antecipar ?? 0) < 0 ? 'ruim' : 'atencao'}`}>{(r.dias_para_antecipar ?? 0) < 0 ? `estourou ${-(r.dias_para_antecipar ?? 0)}d` : `decidir em ${r.dias_para_antecipar}d`}</span>
                  : <span className="tag">{r.antecip_status ?? '—'}</span>}</td>
                <td><span className={`tag ${r.situacao === 'vencida' ? 'ruim' : r.situacao === 'quitada' ? 'ok' : ''}`}>{r.situacao === 'a_vencer' ? 'A vencer' : r.situacao === 'vencida' ? 'Vencida' : 'Quitada'}</span></td>
              </tr>
            ))}
            {vis.length === 0 && <tr><td colSpan={7} className="muted">Nenhuma NF neste filtro.</td></tr>}
          </tbody>
        </table></div>
      </div>
    </section>
  )
}

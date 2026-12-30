import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase, msgErro } from '../lib/supabase'
import { brl, dataBR, hojeISO } from '../lib/format'
import type { PainelPagar, Titulo } from '../lib/types'
import { Erro } from '../components/ui'
import TituloCard, { ORIGEM, type Rodar } from '../components/Titulos'
import LancarConta from '../components/LancarConta'

type Filtro = 'abertas' | 'aprovar' | 'aprovadas' | 'vencidas' | 'pagas' | 'canceladas' | 'todas'
const FILTROS: [Filtro, string][] = [['abertas', 'Em aberto'], ['aprovar', 'A aprovar'], ['aprovadas', 'Aprovadas'], ['vencidas', 'Vencidas'], ['pagas', 'Pagas'], ['canceladas', 'Canceladas'], ['todas', 'Todas']]
const LIMITE = 300

export default function Pagar() {
  const [painel, setPainel] = useState<PainelPagar | null>(null)
  const [lista, setLista] = useState<Titulo[]>([])
  const [filtro, setFiltro] = useState<Filtro>('abertas')
  const [origem, setOrigem] = useState<'todas' | Titulo['origem']>('todas')
  const [busca, setBusca] = useState('')
  const [novo, setNovo] = useState(false)
  const [erro, setErro] = useState<string | null>(null)

  const carregar = useCallback(async () => {
    let q = supabase.from('v_titulos').select('*')
    if (filtro === 'abertas') q = q.in('status', ['lancado', 'aprovado'])
    if (filtro === 'aprovar') q = q.eq('status', 'lancado')
    if (filtro === 'aprovadas') q = q.eq('status', 'aprovado')
    if (filtro === 'vencidas') q = q.in('status', ['lancado', 'aprovado']).lt('vencimento', hojeISO())
    if (filtro === 'pagas') q = q.eq('status', 'pago')
    if (filtro === 'canceladas') q = q.eq('status', 'cancelado')
    if (origem !== 'todas') q = q.eq('origem', origem)
    const asc = ['abertas', 'aprovar', 'aprovadas', 'vencidas'].includes(filtro)
    q = q.order(filtro === 'pagas' ? 'data_pagamento' : 'vencimento', { ascending: asc }).limit(LIMITE)
    const [t, p] = await Promise.all([q, supabase.rpc('painel_pagar', { p_semanas: 9 })])
    if (t.error || p.error) { setErro(msgErro(t.error ?? p.error)); return }
    setLista((t.data ?? []) as Titulo[]); setPainel(p.data as PainelPagar)
  }, [filtro, origem])
  useEffect(() => { void carregar() }, [carregar])

  const rodar: Rodar = async (fn) => {
    setErro(null)
    try { await fn(); await carregar() } catch (e) { setErro(msgErro(e)); throw e }
  }
  const vistas = useMemo(() => {
    const b = busca.trim().toLowerCase()
    return b ? lista.filter((t) => [t.beneficiario, t.descricao, t.numero_documento, t.obra_codigo, t.obra_titulo].some((x) => (x ?? '').toLowerCase().includes(b))) : lista
  }, [lista, busca])
  const semanas = painel?.semanas ?? []
  const totEnt = semanas.reduce((a, s) => a + s.entradas, 0) + (painel?.adiante_entradas ?? 0)
  const totSai = semanas.reduce((a, s) => a + s.saidas, 0) + (painel?.adiante_saidas ?? 0)

  return (
    <section>
      <h1>Contas a pagar</h1>
      <p className="muted">Fornecedores de materiais, fretes e despesas gerais da empresa. Quem lança não aprova; quem aprova não precisa pagar; estorno só da Diretoria. Pagamentos de empreiteiros ficam em <Link to="/terceiros">Terceiros</Link>.</p>
      <Erro msg={erro} onClose={() => setErro(null)} />

      {painel && (
        <div className="kpis">
          <button className={`kpi ${painel.vencido_qtd ? 'alerta' : ''}`} onClick={() => setFiltro('vencidas')}><small className="muted">Vencidas ({painel.vencido_qtd})</small><strong>{brl(painel.vencido_valor)}</strong></button>
          <div className="kpi"><small className="muted">Vencem em 7 dias ({painel.sete_dias_qtd})</small><strong>{brl(painel.sete_dias_valor)}</strong></div>
          <button className={`kpi ${painel.a_aprovar_qtd ? 'atencao' : ''}`} onClick={() => setFiltro('aprovar')}><small className="muted">A aprovar ({painel.a_aprovar_qtd})</small><strong>{brl(painel.a_aprovar_valor)}</strong></button>
          <button className="kpi" onClick={() => setFiltro('aprovadas')}><small className="muted">Aprovadas, a pagar ({painel.aprovado_qtd})</small><strong>{brl(painel.aprovado_valor)}</strong></button>
          <div className="kpi"><small className="muted">Pago nos últimos 30 dias</small><strong>{brl(painel.pago_30d)}</strong></div>
          <Link className={`kpi ${painel.terceiros_aprovados_qtd + painel.terceiros_solicitados_qtd ? 'atencao' : ''}`} to="/terceiros">
            <small className="muted">Empreiteiros aguardando ({painel.terceiros_aprovados_qtd + painel.terceiros_solicitados_qtd})</small>
            <strong>{brl(painel.terceiros_aprovados_valor + painel.terceiros_solicitados_valor)}</strong></Link>
        </div>
      )}
      {painel && (painel.antecipados_abertos > 0 || painel.acima_liberado_abertos > 0) && (
        <div className="alert aviso">
          {painel.antecipados_abertos > 0 && <span><strong>{painel.antecipados_abertos}</strong> conta(s) em aberto cobram material <strong>ainda não recebido</strong> (antecipado).</span>}
          {painel.acima_liberado_abertos > 0 && <span><strong>{painel.acima_liberado_abertos}</strong> conta(s) em aberto passam do valor liberado na compra.</span>}
        </div>
      )}

      <h3>Projeção das próximas semanas</h3>
      <div className="tabela-rolavel">
        <table className="tabela">
          <thead><tr><th>Período</th><th className="num">Entradas previstas</th><th className="num">Saídas</th><th className="num">Saldo</th><th className="num">Acumulado</th></tr></thead>
          <tbody>
            {semanas.map((s, i) => (
              <tr key={s.inicio}>
                <td>{i === 0 ? 'Esta semana (inclui vencidas)' : `${dataBR(s.inicio)} a ${dataBR(s.fim)}`}</td>
                <td className="num">{brl(s.entradas)}</td><td className="num">{brl(s.saidas)}</td>
                <td className={`num ${s.saldo < 0 ? 'estouro' : ''}`}>{brl(s.saldo)}</td>
                <td className={`num ${s.acumulado < 0 ? 'estouro' : ''}`}><strong>{brl(s.acumulado)}</strong></td>
              </tr>
            ))}
            {painel && (painel.adiante_entradas > 0 || painel.adiante_saidas > 0) && (
              <tr><td>Depois disso</td><td className="num">{brl(painel.adiante_entradas)}</td><td className="num">{brl(painel.adiante_saidas)}</td><td className="num">{brl(painel.adiante_entradas - painel.adiante_saidas)}</td><td /></tr>
            )}
            <tr><td><strong>Total</strong></td><td className="num"><strong>{brl(totEnt)}</strong></td><td className="num"><strong>{brl(totSai)}</strong></td><td className={`num ${totEnt - totSai < 0 ? 'estouro' : ''}`}><strong>{brl(totEnt - totSai)}</strong></td><td /></tr>
          </tbody>
        </table>
      </div>
      <p className="muted"><strong>É projeção, não previsão.</strong> As entradas são as NFs em aberto (líquidas das retenções esperadas) <em>no dia do vencimento</em>; cliente que atrasa empurra o dinheiro para depois e a conta continua vencendo. Não inclui folha, impostos nem empreiteiros que ainda não foram lançados aqui.</p>

      <div className="linha entre" style={{ marginTop: '1rem' }}>
        <h3 style={{ margin: 0 }}>Contas</h3>
        <button className="btn primary" onClick={() => setNovo(!novo)}>{novo ? 'Fechar' : '+ Despesa geral'}</button>
      </div>
      {novo && <LancarConta aoLancar={async () => { await carregar() }} setErro={setErro} />}

      <div className="filtros">
        {FILTROS.map(([k, n]) => <button key={k} className={filtro === k ? 'ativa' : ''} onClick={() => setFiltro(k)}>{n}</button>)}
      </div>
      <div className="grade2">
        <label className="campo"><span>Origem</span>
          <select value={origem} onChange={(e) => setOrigem(e.target.value as typeof origem)}>
            <option value="todas">Todas</option>{(Object.keys(ORIGEM) as Titulo['origem'][]).map((o) => <option key={o} value={o}>{ORIGEM[o]}</option>)}
          </select></label>
        <label className="campo"><span>Buscar</span><input placeholder="Favorecido, documento, obra…" value={busca} onChange={(e) => setBusca(e.target.value)} /></label>
      </div>

      {vistas.length === 0 && <p className="muted">Nenhuma conta neste filtro.</p>}
      {vistas.map((t) => (
        <div key={t.id}>
          <TituloCard t={t} rodar={rodar} mostrarObra />
          {t.obra_id && <small><Link to={`/obras/${t.obra_id}`}>Abrir a obra</Link></small>}
        </div>
      ))}
      {lista.length >= LIMITE && <p className="muted">Mostrando as {LIMITE} primeiras. Refine pelo filtro ou pela busca.</p>}
    </section>
  )
}

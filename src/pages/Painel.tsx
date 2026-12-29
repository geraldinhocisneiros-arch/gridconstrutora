import { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import { brl, textoPrazo } from '../lib/format'
import { ETAPAS, ETAPAS_ATIVAS, ETAPAS_ENCERRADAS, type ObraPainel } from '../lib/types'
import { Erro } from '../components/ui'

function Cartao({ o }: { o: ObraPainel }) {
  return (
    <Link to={`/obras/${o.id}`} className={`obra-card ${o.situacao_prazo ?? ''}`}>
      <div className="linha entre"><strong>{o.codigo}</strong>{o.situacao_prazo && <span className={`pill ${o.situacao_prazo}`}>{textoPrazo(o.dias_para_inicio)}</span>}</div>
      <div>{o.titulo}</div>
      <small className="muted">{o.cliente_nome}{o.cidade ? ` · ${o.cidade}${o.uf ? '/' + o.uf : ''}` : ''}</small>
      {o.etapa === 'preparacao' && <small>{o.marcos_pendentes} pendência(s) para iniciar</small>}
      {o.valor_aprovado != null && <small>{brl(o.valor_aprovado)}{o.margem_prevista_pct != null ? ` · margem prev. ${o.margem_prevista_pct}%` : ''}</small>}
    </Link>
  )
}

export default function Painel() {
  const { pode } = useAuth()
  const [obras, setObras] = useState<ObraPainel[]>([])
  const [erro, setErro] = useState<string | null>(null)
  const [carregando, setCarregando] = useState(true)
  const [encerradas, setEncerradas] = useState(false)

  useEffect(() => {
    supabase.from('v_obras_painel').select('*').order('solicitacao_recebida_em', { ascending: false })
      .then(({ data, error }) => { if (error) setErro(msgErro(error)); else setObras((data ?? []) as ObraPainel[]); setCarregando(false) })
  }, [])

  const alertas = useMemo(
    () => obras.filter((o) => o.etapa === 'preparacao' && (o.situacao_prazo === 'atrasada' || o.situacao_prazo === 'critica'))
      .sort((a, b) => (a.dias_para_inicio ?? 0) - (b.dias_para_inicio ?? 0)),
    [obras],
  )
  const colunas = encerradas ? ETAPAS_ENCERRADAS : ETAPAS_ATIVAS

  return (
    <section>
      <div className="linha entre">
        <h1>Obras</h1>
        {pode('comercial') && <Link className="btn primary" to="/obras/nova">+ Nova solicitação</Link>}
      </div>
      <Erro msg={erro} onClose={() => setErro(null)} />

      {alertas.length > 0 && (
        <div className="alert aviso">
          <strong>Atenção ao prazo de 7 dias para iniciar:</strong>
          <ul>{alertas.map((o) => (
            <li key={o.id}><Link to={`/obras/${o.id}`}>{o.codigo} · {o.titulo}</Link> — {textoPrazo(o.dias_para_inicio)} ({o.marcos_pendentes} pendência(s))</li>
          ))}</ul>
        </div>
      )}

      <div className="tabs">
        <button className={!encerradas ? 'ativa' : ''} onClick={() => setEncerradas(false)}>Em andamento</button>
        <button className={encerradas ? 'ativa' : ''} onClick={() => setEncerradas(true)}>Encerradas</button>
      </div>

      {carregando ? <p>Carregando…</p> : (
        <div className="board">
          {colunas.map((et) => {
            const lista = obras.filter((o) => o.etapa === et)
            return (
              <div className="col" key={et}>
                <h3 title={ETAPAS[et].ajuda}>{ETAPAS[et].label} <span className="contagem">{lista.length}</span></h3>
                {lista.length === 0 && <small className="muted">—</small>}
                {lista.map((o) => <Cartao key={o.id} o={o} />)}
              </div>
            )
          })}
        </div>
      )}
    </section>
  )
}

import { dataHoraBR } from '../lib/format'
import { ETAPAS } from '../lib/types'
import type { ObraCtx } from '../pages/ObraDetalhe'

export default function Historico({ eventos }: ObraCtx) {
  return (
    <div className="card">
      <h3>Histórico (auditoria)</h3>
      <ul className="historico">
        {eventos.map((e) => (
          <li key={e.id}>
            <small className="muted">{dataHoraBR(e.em)} · {e.perfis?.nome ?? 'sistema'}</small>
            <div>
              {e.tipo === 'etapa' && e.de && e.para ? <>Etapa: {ETAPAS[e.de].label} → <strong>{ETAPAS[e.para].label}</strong></> : e.tipo.replace(/_/g, ' ')}
              {e.texto ? ` — ${e.texto}` : ''}
              {typeof e.detalhe?.atraso_dias === 'number' && <span className="pill atrasada">iniciou com {String(e.detalhe.atraso_dias)} dia(s) de atraso</span>}
            </div>
          </li>
        ))}
        {eventos.length === 0 && <li className="muted">Sem eventos.</li>}
      </ul>
    </div>
  )
}

import { useAuth } from '../auth'
import { rpc, msgErro } from '../lib/supabase'
import { dataHoraBR } from '../lib/format'
import { PAPEIS } from '../lib/types'
import { AcaoComTexto } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

export default function Marcos({ obra, marcos, regras, recarregar, setErro }: ObraCtx) {
  const { perfil, pode } = useAuth()
  const ativa = obra.etapa === 'preparacao' || obra.etapa === 'em_execucao'

  async function concluir(tipo: string, obs: string) {
    setErro(null)
    try { await rpc('concluir_marco', { p_obra: obra.id, p_tipo: tipo, p_observacao: obs || null }); await recarregar() } catch (e) { setErro(msgErro(e)) }
  }
  async function dispensar(tipo: string, just: string) {
    setErro(null)
    try { await rpc('dispensar_marco', { p_obra: obra.id, p_tipo: tipo, p_justificativa: just }); await recarregar() } catch (e) { setErro(msgErro(e)) }
  }

  return (
    <div className="card">
      <h3>Preparação e marcos</h3>
      <p className="muted">Tudo o que precisa estar pronto para <strong>iniciar</strong> a obra (e o termo de aceite para <strong>concluir</strong>). Etapas controladas por módulo só se concluem pelo próprio módulo — ou são dispensadas pela diretoria, com justificativa auditada.</p>
      <ul className="marcos">
        {regras.map((r) => {
          const m = marcos.find((x) => x.tipo === r.tipo)
          if (!m) return null
          const meuPapelPode = perfil && (perfil.papel === 'diretoria' || r.papeis.includes(perfil.papel))
          return (
            <li key={r.tipo} className={m.status}>
              <div className="linha entre">
                <div>
                  <strong>{r.rotulo}</strong>
                  <small className="muted"> · {r.exigido_para === 'conclusao' ? 'exigido para concluir' : 'exigido para iniciar'} · responsável: {r.papeis.map((p) => PAPEIS[p]).join(', ')}</small>
                </div>
                <span className={`pill m-${m.status}`}>{m.status === 'concluido' ? 'Concluído' : m.status === 'dispensado' ? 'Dispensado' : 'Pendente'}</span>
              </div>
              {m.status !== 'pendente' && <small className="muted">{m.concluido_em && dataHoraBR(m.concluido_em)}{m.observacao ? ` — ${m.observacao}` : ''}</small>}
              {m.status === 'pendente' && ativa && (
                <div className="linha">
                  {!r.conclusao_manual
                    ? <small className="muted">Concluído automaticamente pelo módulo: {r.modulo}</small>
                    : meuPapelPode && <AcaoComTexto rotulo="Concluir" confirmar="Concluir" placeholder="Observação (opcional)" onConfirmar={(t) => concluir(r.tipo, t)} />}
                  {pode() && <AcaoComTexto perigo rotulo="Dispensar" confirmar="Dispensar" placeholder="Justificativa da dispensa (obrigatória)" minimo={10} onConfirmar={(t) => dispensar(r.tipo, t)} />}
                </div>
              )}
            </li>
          )
        })}
      </ul>
    </div>
  )
}

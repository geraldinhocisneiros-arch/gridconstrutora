import { useCallback, useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import type { Locacao, Viagem } from '../lib/types'
import { Erro } from '../components/ui'
import { LocacaoCard } from '../components/Ferramentas'
import { ViagemCard } from '../components/Viagens'

/** Painel único do que está na rua: ferramentas alugadas (atrasadas primeiro) e viagens que pedem uma ação. */
export default function EmCampo() {
  const { pode } = useAuth()
  const [locs, setLocs] = useState<Locacao[]>([])
  const [viagens, setViagens] = useState<Viagem[]>([])
  const [erro, setErro] = useState<string | null>(null)

  const carregar = useCallback(async () => {
    const [l, v] = await Promise.all([
      supabase.from('v_locacoes').select('*').eq('status', 'ativa').order('devolucao_prevista'),
      supabase.from('v_viagens').select('*').in('status', ['solicitada', 'aprovada']).order('ida_em'),
    ])
    if (l.error || v.error) { setErro(msgErro(l.error ?? v.error)); return }
    setLocs((l.data ?? []) as Locacao[]); setViagens((v.data ?? []) as Viagem[])
  }, [])
  useEffect(() => { void carregar() }, [carregar])

  const rodar = async (fn: () => Promise<unknown>) => {
    setErro(null)
    try { await fn(); await carregar() } catch (e) { setErro(msgErro(e)); throw e }
  }
  const atrasadas = locs.filter((x) => x.atrasada).length
  const aDecidir = viagens.filter((x) => x.status === 'solicitada').length

  return (
    <section>
      <h1>Em campo</h1>
      <p className="muted">O que está fora da empresa agora, em todas as obras. Para registrar algo novo, entre na obra.</p>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="kpis">
        <div className="kpi"><small className="muted">Ferramentas em uso</small><strong>{locs.length}</strong></div>
        <div className={`kpi ${atrasadas ? 'alerta' : ''}`}><small className="muted">Em atraso para devolver</small><strong>{atrasadas}</strong></div>
        {pode('financeiro') && <div className={`kpi ${aDecidir ? 'atencao' : ''}`}><small className="muted">Viagens aguardando aprovação</small><strong>{aDecidir}</strong></div>}
      </div>

      <h3>Ferramentas alugadas em uso</h3>
      {locs.length === 0 && <p className="muted">Nenhuma ferramenta alugada em uso.</p>}
      {[...locs].sort((a, b) => Number(b.atrasada) - Number(a.atrasada)).map((l) => (
        <div key={l.id}><LocacaoCard l={l} rodar={rodar} mostrarObra /><small><Link to={`/obras/${l.obra_id}`}>Abrir a obra</Link></small></div>
      ))}

      {(pode('campo', 'comercial', 'financeiro')) && (
        <>
          <h3>Viagens em andamento ou a decidir</h3>
          {viagens.length === 0 && <p className="muted">Nenhuma viagem pendente.</p>}
          {viagens.map((v) => (
            <div key={v.id}><ViagemCard v={v} rodar={rodar} mostrarObra /><small><Link to={`/obras/${v.obra_id}`}>Abrir a obra</Link></small></div>
          ))}
        </>
      )}
    </section>
  )
}

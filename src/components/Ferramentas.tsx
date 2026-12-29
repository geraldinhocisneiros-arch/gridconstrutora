import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dinheiro, hojeISO } from '../lib/format'
import type { Locacao } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

type Rodar = (fn: () => Promise<unknown>) => Promise<void>

export function LocacaoCard({ l, rodar, mostrarObra }: { l: Locacao; rodar: Rodar; mostrarObra?: boolean }) {
  const { pode } = useAuth()
  const opera = pode('campo', 'compras', 'financeiro')
  const valor = pode('compras', 'financeiro')
  const verCusto = pode('compras', 'financeiro', 'comercial')
  const [modo, setModo] = useState<'devolver' | 'prorrogar' | 'diaria' | null>(null)
  const [dev, setDev] = useState({ data: hojeISO(), cond: '' })
  const [pro, setPro] = useState({ data: '', motivo: '' })
  const [dia, setDia] = useState('')
  const fechar = () => setModo(null)
  const ativa = l.status === 'ativa'
  const acao = (fn: () => Promise<unknown>) => rodar(fn).then(fechar).catch(() => undefined)

  return (
    <div className={`contrato ${l.status === 'ativa' ? '' : 'encerrado'}`}>
      <div className="linha entre">
        <h4>{l.quantidade}× {l.descricao}</h4>
        <span className="linha">
          {l.atrasada && <span className="tag ruim">{-(l.dias_para_devolver ?? 0)} dia(s) em atraso</span>}
          <span className={`tag ${l.status === 'ativa' ? 'atencao' : l.status === 'devolvida' ? 'ok' : ''}`}>{l.status === 'ativa' ? 'Em uso' : l.status === 'devolvida' ? 'Devolvida' : 'Cancelada'}</span>
        </span>
      </div>
      <div className="nf" style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="dados">
          {mostrarObra && <div><small className="muted">Obra</small>{l.obra_codigo} · {l.obra_titulo}</div>}
          <div><small className="muted">Locadora</small>{l.locadora}</div>
          <div><small className="muted">Retirada</small>{dataBR(l.retirada_em)}</div>
          <div><small className="muted">Devolução prevista</small>{dataBR(l.devolucao_prevista)}</div>
          {l.devolvida_em && <div><small className="muted">Devolvida</small>{dataBR(l.devolvida_em)}{l.condicao_devolucao ? ` · ${l.condicao_devolucao}` : ''}</div>}
          <div><small className="muted">Dias cobrados</small>{l.dias_uso}</div>
          {verCusto && <div><small className="muted">Diária / custo</small>{l.diaria == null ? <span className="estouro">sem diária definida</span> : `${brl(l.diaria)} · ${brl(l.custo ?? 0)}`}</div>}
        </div>
      </div>
      {ativa && opera && (
        <div className="linha">
          <button className="btn primary" onClick={() => setModo('devolver')}>Registrar devolução</button>
          <button className="btn" onClick={() => setModo('prorrogar')}>Prorrogar</button>
          {valor && <button className="btn" onClick={() => setModo('diaria')}>{l.diaria == null ? 'Definir diária' : 'Alterar diária'}</button>}
          {valor && <AcaoComTexto rotulo="Cancelar (lançada por engano)" perigo placeholder="Motivo" minimo={10} confirmar="Cancelar locação" onConfirmar={(t) => rodar(() => rpc('cancelar_locacao', { p_locacao: l.id, p_motivo: t })).catch(() => undefined)} />}
        </div>
      )}
      {modo === 'devolver' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('devolver_locacao', { p_locacao: l.id, p_data: dev.data, p_condicao: dev.cond.trim() })) }}>
          <div className="grade2">
            <Campo label="Data da devolução"><input type="date" required max={hojeISO()} min={l.retirada_em} value={dev.data} onChange={(e) => setDev({ ...dev, data: e.target.value })} /></Campo>
            <Campo label="Condição" dica="Ex.: sem avarias; peça faltando; danificada"><input required value={dev.cond} onChange={(e) => setDev({ ...dev, cond: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Confirmar devolução</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'prorrogar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('prorrogar_locacao', { p_locacao: l.id, p_nova_data: pro.data, p_motivo: pro.motivo.trim() })) }}>
          <div className="grade2">
            <Campo label="Nova data de devolução"><input type="date" required min={l.devolucao_prevista} value={pro.data} onChange={(e) => setPro({ ...pro, data: e.target.value })} /></Campo>
            <Campo label="Motivo"><input required minLength={10} value={pro.motivo} onChange={(e) => setPro({ ...pro, motivo: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Prorrogar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'diaria' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('definir_diaria_locacao', { p_locacao: l.id, p_diaria: dinheiro(dia) })) }}>
          <Campo label="Valor da diária (R$, por unidade)"><input required inputMode="decimal" value={dia} onChange={(e) => setDia(e.target.value)} /></Campo>
          <div className="linha"><button className="btn primary">Salvar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
    </div>
  )
}

export default function FerramentasObra({ obra, recarregar, setErro }: ObraCtx) {
  const { pode } = useAuth()
  const opera = pode('campo', 'compras', 'financeiro')
  const valor = pode('compras', 'financeiro')
  const [lista, setLista] = useState<Locacao[]>([])
  const vazio = { locadora: '', descricao: '', qtd: '1', retirada: hojeISO(), prevista: '', diaria: '', obs: '' }
  const [f, setF] = useState(vazio)

  const carregar = useCallback(async () => {
    const { data, error } = await supabase.from('v_locacoes').select('*').eq('obra_id', obra.id).order('retirada_em', { ascending: false })
    if (error) { setErro(msgErro(error)); return }
    setLista((data ?? []) as Locacao[])
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])

  const rodar: Rodar = async (fn) => {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }
  const emUso = lista.filter((x) => x.status === 'ativa')

  return (
    <div className="card">
      <h3>Ferramentas alugadas</h3>
      <p className="muted">Andaimes, escadas e equipamentos: o que saiu, quando volta e quanto custa por dia parado na obra. Ferramenta esquecida na obra gera diária sem ninguém perceber — por isso o atraso aparece em vermelho.</p>
      <div className="kpis">
        <div className="kpi"><small className="muted">Em uso</small><strong>{emUso.length}</strong></div>
        <div className={`kpi ${emUso.some((x) => x.atrasada) ? 'alerta' : ''}`}><small className="muted">Em atraso</small><strong>{emUso.filter((x) => x.atrasada).length}</strong></div>
      </div>
      {lista.length === 0 && <p className="muted">Nenhuma locação registrada.</p>}
      {lista.map((l) => <LocacaoCard key={l.id} l={l} rodar={rodar} />)}
      {opera && ['preparacao', 'em_execucao'].includes(obra.etapa) && (
        <form className="form-nf" onSubmit={(e) => {
          e.preventDefault()
          void rodar(() => rpc('registrar_locacao', {
            p_obra: obra.id, p_locadora: f.locadora.trim(), p_descricao: f.descricao.trim(), p_qtd: Math.round(dinheiro(f.qtd)),
            p_retirada: f.retirada, p_prevista: f.prevista, p_obs: f.obs.trim() || null, p_diaria: valor && f.diaria ? dinheiro(f.diaria) : null,
          })).then(() => setF(vazio)).catch(() => undefined)
        }}>
          <h4>Registrar retirada</h4>
          <div className="grade2">
            <Campo label="Locadora"><input required value={f.locadora} onChange={(e) => setF({ ...f, locadora: e.target.value })} /></Campo>
            <Campo label="Ferramenta / equipamento"><input required value={f.descricao} onChange={(e) => setF({ ...f, descricao: e.target.value })} placeholder="Ex.: Andaime tubular 1,5 m" /></Campo>
            <Campo label="Quantidade"><input required inputMode="numeric" value={f.qtd} onChange={(e) => setF({ ...f, qtd: e.target.value })} /></Campo>
            <Campo label="Retirada"><input type="date" required max={hojeISO()} value={f.retirada} onChange={(e) => setF({ ...f, retirada: e.target.value })} /></Campo>
            <Campo label="Devolução prevista"><input type="date" required min={f.retirada} value={f.prevista} onChange={(e) => setF({ ...f, prevista: e.target.value })} /></Campo>
            {valor && <Campo label="Diária por unidade (R$)" dica="Pode ficar em branco e ser definida depois"><input inputMode="decimal" value={f.diaria} onChange={(e) => setF({ ...f, diaria: e.target.value })} /></Campo>}
          </div>
          <Campo label="Observações"><input value={f.obs} onChange={(e) => setF({ ...f, obs: e.target.value })} /></Campo>
          <button className="btn primary">Registrar</button>
        </form>
      )}
    </div>
  )
}

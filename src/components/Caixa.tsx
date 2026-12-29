import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dinheiro as num, hojeISO } from '../lib/format'
import { CATEGORIAS_CAIXA, type CaixaMov, type CategoriaCaixa, type Perfil } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const TAG = { lancada: ['atencao', 'A conferir'], conferida: ['ok', 'Conferida'], glosada: ['ruim', 'Glosada'] } as const

export default function Caixa({ obra, recarregar, setErro }: ObraCtx) {
  const { pode, perfil } = useAuth()
  const fin = pode('financeiro')
  const lanca = pode('campo', 'compras', 'financeiro')
  const [movs, setMovs] = useState<CaixaMov[]>([])
  const [pessoas, setPessoas] = useState<Perfil[]>([])
  const [ap, setAp] = useState({ valor: '', resp: '', desc: '' })
  const [dp, setDp] = useState({ cat: 'alimentacao' as CategoriaCaixa, valor: '', data: hojeISO(), desc: '', comp: '', just: '' })
  const [dev, setDev] = useState({ valor: '', obs: '' })

  const carregar = useCallback(async () => {
    const [m, p] = await Promise.all([
      supabase.from('caixa_movimentos').select('*').eq('obra_id', obra.id).order('criado_em', { ascending: false }),
      supabase.from('perfis').select('id, nome, papel, ativo').eq('ativo', true).order('nome'),
    ])
    if (m.error || p.error) { setErro(msgErro(m.error ?? p.error)); return }
    setMovs((m.data ?? []) as CaixaMov[]); setPessoas((p.data ?? []) as Perfil[])
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])

  async function rodar(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }
  const nome = (id: string | null) => pessoas.find((x) => x.id === id)?.nome ?? '—'

  const saldo = movs.reduce((s, m) => s + (m.tipo === 'aporte' ? m.valor : m.tipo === 'devolucao' ? -m.valor : m.status === 'glosada' ? 0 : -m.valor), 0)
  const aporte = movs.filter((m) => m.tipo === 'aporte').reduce((s, m) => s + m.valor, 0)
  const gasto = movs.filter((m) => m.tipo === 'despesa' && m.status !== 'glosada').reduce((s, m) => s + m.valor, 0)
  const semConferir = movs.filter((m) => m.tipo === 'despesa' && m.status === 'lancada').length
  const semComprovante = movs.filter((m) => m.tipo === 'despesa' && m.status !== 'glosada' && !m.comprovante).length
  const ativo = ['preparacao', 'em_execucao', 'concluida'].includes(obra.etapa)

  return (
    <div className="card">
      <h3>Caixa de obra</h3>
      <p className="muted">Adiantamento em dinheiro para despesas de campo (alimentação, hospedagem, passagens, ferramentas, avulsos). O livro é <strong>imutável</strong>: erros se corrigem com glosa ou novo lançamento, nunca apagando.</p>
      <div className="kpis">
        <div className="kpi"><small className="muted">Aportado</small><strong>{brl(aporte)}</strong></div>
        <div className="kpi"><small className="muted">Gasto (válido)</small><strong>{brl(gasto)}</strong></div>
        <div className={`kpi ${saldo < 0 ? 'alerta' : ''}`}><small className="muted">Saldo em mãos</small><strong>{brl(saldo)}</strong></div>
        <div className={`kpi ${semConferir ? 'atencao' : ''}`}><small className="muted">Despesas a conferir</small><strong>{semConferir}</strong>
          {semComprovante > 0 && <small className="estouro">{semComprovante} sem comprovante</small>}</div>
      </div>

      <div className="tabela-rolavel">
        <table>
          <thead><tr><th>Data</th><th>Tipo</th><th>Descrição</th><th>Valor</th><th>Situação</th><th></th></tr></thead>
          <tbody>
            {movs.map((m) => {
              const [cls, rot] = TAG[m.status]
              const propria = m.registrado_por === perfil?.id && perfil?.papel !== 'diretoria'
              return (
                <tr key={m.id} className={m.status === 'glosada' ? 'glosada' : ''}>
                  <td>{dataBR(m.data)}</td>
                  <td>{m.tipo === 'aporte' ? `Aporte → ${nome(m.responsavel_id)}` : m.tipo === 'devolucao' ? 'Devolução' : CATEGORIAS_CAIXA[m.categoria as CategoriaCaixa] ?? m.categoria}</td>
                  <td>{m.descricao}
                    <small className="muted"><br />{m.comprovante ? `Comprovante: ${m.comprovante}` : m.tipo === 'despesa' ? `SEM comprovante — ${m.justificativa ?? ''}` : ''}{m.motivo_glosa ? ` · Glosa: ${m.motivo_glosa}` : ''}</small></td>
                  <td>{m.tipo === 'aporte' ? '+' : '−'} {brl(m.valor)}</td>
                  <td>{m.tipo === 'despesa' ? <span className={`tag ${cls}`}>{rot}</span> : ''}</td>
                  <td>
                    {fin && m.tipo === 'despesa' && m.status === 'lancada' && (propria ? <small className="muted">outra pessoa confere</small> : (
                      <span className="linha">
                        <button className="btn primary" onClick={() => rodar(() => rpc('conferir_despesa_caixa', { p_mov: m.id, p_aceitar: true })).catch(() => undefined)}>Conferir</button>
                        <AcaoComTexto rotulo="Glosar" perigo placeholder="Motivo da glosa" minimo={10} confirmar="Glosar" onConfirmar={(t) => rodar(() => rpc('conferir_despesa_caixa', { p_mov: m.id, p_aceitar: false, p_motivo: t })).catch(() => undefined)} />
                      </span>
                    ))}
                  </td>
                </tr>
              )
            })}
            {movs.length === 0 && <tr><td colSpan={6} className="muted">Nenhum lançamento.</td></tr>}
          </tbody>
        </table>
      </div>

      {ativo && fin && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodar(() => rpc('aportar_caixa', { p_obra: obra.id, p_valor: num(ap.valor), p_responsavel: ap.resp, p_descricao: ap.desc.trim() })).then(() => setAp({ valor: '', resp: '', desc: '' })).catch(() => undefined) }}>
          <h4>Aporte no caixa</h4>
          <div className="grade2">
            <Campo label="Valor (R$)"><input required inputMode="decimal" value={ap.valor} onChange={(e) => setAp({ ...ap, valor: e.target.value })} /></Campo>
            <Campo label="Responsável pelo dinheiro"><select required value={ap.resp} onChange={(e) => setAp({ ...ap, resp: e.target.value })}><option value="">Selecione…</option>{pessoas.map((x) => <option key={x.id} value={x.id}>{x.nome}</option>)}</select></Campo>
          </div>
          <Campo label="Descrição"><input required minLength={3} value={ap.desc} onChange={(e) => setAp({ ...ap, desc: e.target.value })} placeholder="Ex.: Adiantamento para a 1ª quinzena" /></Campo>
          <div className="linha"><button className="btn primary">Aportar</button></div>
        </form>
      )}

      {ativo && lanca && (
        <form className="form-nf" onSubmit={(e) => {
          e.preventDefault()
          void rodar(() => rpc('registrar_despesa_caixa', { p_obra: obra.id, p_categoria: dp.cat, p_valor: num(dp.valor), p_data: dp.data, p_descricao: dp.desc.trim(), p_comprovante: dp.comp.trim() || null, p_justificativa: dp.just.trim() || null }))
            .then(() => setDp({ ...dp, valor: '', desc: '', comp: '', just: '' })).catch(() => undefined)
        }}>
          <h4>Lançar despesa</h4>
          <div className="grade2">
            <Campo label="Categoria"><select value={dp.cat} onChange={(e) => setDp({ ...dp, cat: e.target.value as CategoriaCaixa })}>{Object.entries(CATEGORIAS_CAIXA).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Campo>
            <Campo label="Valor (R$)" dica={`Saldo disponível: ${brl(saldo)}`}><input required inputMode="decimal" value={dp.valor} onChange={(e) => setDp({ ...dp, valor: e.target.value })} /></Campo>
            <Campo label="Data"><input type="date" required max={hojeISO()} value={dp.data} onChange={(e) => setDp({ ...dp, data: e.target.value })} /></Campo>
            <Campo label="Comprovante (nº da nota/recibo)"><input value={dp.comp} onChange={(e) => setDp({ ...dp, comp: e.target.value })} /></Campo>
          </div>
          <Campo label="Descrição"><input required minLength={5} value={dp.desc} onChange={(e) => setDp({ ...dp, desc: e.target.value })} /></Campo>
          {!dp.comp.trim() && <Campo label="Sem comprovante: justifique" dica="Obrigatório sem nº de comprovante (mín. 10 caracteres). A despesa vai marcada como SEM comprovante."><input value={dp.just} onChange={(e) => setDp({ ...dp, just: e.target.value })} /></Campo>}
          <div className="linha"><button className="btn primary">Lançar despesa</button></div>
        </form>
      )}

      {ativo && fin && saldo > 0.005 && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodar(() => rpc('devolver_saldo_caixa', { p_obra: obra.id, p_valor: num(dev.valor), p_obs: dev.obs.trim() || null })).then(() => setDev({ valor: '', obs: '' })).catch(() => undefined) }}>
          <h4>Devolver saldo</h4>
          <div className="grade2">
            <Campo label="Valor (R$)" dica={`Saldo: ${brl(saldo)}`}><input required inputMode="decimal" value={dev.valor} onChange={(e) => setDev({ ...dev, valor: e.target.value })} /></Campo>
            <Campo label="Observação"><input value={dev.obs} onChange={(e) => setDev({ ...dev, obs: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn">Registrar devolução</button></div>
        </form>
      )}
    </div>
  )
}

import { useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dataHoraBR, dinheiro, hojeISO } from '../lib/format'
import { CATEGORIAS_GERAIS, type Titulo, type TituloEvento } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'

export type Rodar = (fn: () => Promise<unknown>) => Promise<void>
export const ORIGEM: Record<Titulo['origem'], string> = { material: 'Material', frete: 'Frete', geral: 'Despesa geral' }
const FORMAS = ['PIX', 'Boleto', 'TED', 'Cartão', 'Dinheiro']

export function textoVenc(t: Titulo): string {
  if (t.status === 'pago') return `pago em ${dataBR(t.data_pagamento)}`
  if (t.status === 'cancelado') return 'cancelada'
  if (t.dias_para_vencer < 0) return `vencida há ${-t.dias_para_vencer} dia(s)`
  if (t.dias_para_vencer === 0) return 'vence hoje'
  return `vence em ${t.dias_para_vencer} dia(s)`
}

/** Uma conta a pagar com todas as ações que o perfil atual pode fazer. */
export default function TituloCard({ t, rodar, mostrarObra }: { t: Titulo; rodar: Rodar; mostrarObra?: boolean }) {
  const { pode, perfil } = useAuth()
  const fin = pode('financeiro')
  const dir = perfil?.papel === 'diretoria'
  const eu = perfil?.id
  const aberta = t.status === 'lancado' || t.status === 'aprovado'
  const [modo, setModo] = useState<'pagar' | 'ajustar' | 'cancelar' | null>(null)
  const [pg, setPg] = useState({ data: hojeISO(), forma: 'PIX', comp: '', juros: '', multa: '', desc: '' })
  const [aj, setAj] = useState({ venc: t.vencimento, cod: t.codigo_pagamento ?? '', motivo: '' })
  const [ca, setCa] = useState({ motivo: '', restantes: false })
  const [hist, setHist] = useState<TituloEvento[] | null>(null)
  const [copiado, setCopiado] = useState(false)
  const fechar = () => setModo(null)
  const acao = (fn: () => Promise<unknown>) => rodar(fn).then(fechar).catch(() => undefined)
  const totalPago = t.valor + dinheiro(pg.juros) + dinheiro(pg.multa) - dinheiro(pg.desc)

  async function abrirHist() {
    if (hist) { setHist(null); return }
    const { data, error } = await supabase.from('titulo_eventos').select('*').eq('titulo_id', t.id).order('em')
    if (error) { alert(msgErro(error)); return }
    setHist((data ?? []) as TituloEvento[])
  }
  async function copiar() {
    if (!t.codigo_pagamento) return
    try { await navigator.clipboard.writeText(t.codigo_pagamento); setCopiado(true); setTimeout(() => setCopiado(false), 1500) } catch { /* sem permissão de área de transferência */ }
  }

  return (
    <div className={`contrato ${t.status === 'cancelado' || t.status === 'pago' ? 'encerrado' : ''}`}>
      <div className="linha entre">
        <h4>{t.beneficiario}{t.parcelas > 1 ? ` · parcela ${t.parcela}/${t.parcelas}` : ''}</h4>
        <span className="linha">
          {t.situacao === 'vencida' && aberta && <span className="tag ruim">{textoVenc(t)}</span>}
          {t.antecipado && <span className="tag atencao" title={t.justificativa ?? ''}>Antecipado</span>}
          {t.excede_liberado && <span className="tag ruim" title={t.justificativa ?? ''}>Acima do liberado</span>}
          <span className={`tag ${t.status === 'pago' ? 'ok' : t.status === 'aprovado' ? 'atencao' : t.status === 'cancelado' ? '' : 'atencao'}`}>
            {t.status === 'lancado' ? 'A aprovar' : t.status === 'aprovado' ? 'Aprovada' : t.status === 'pago' ? 'Paga' : 'Cancelada'}
          </span>
        </span>
      </div>
      <p className="muted" style={{ margin: '.2rem 0' }}>
        {ORIGEM[t.origem]}{t.categoria ? ` · ${CATEGORIAS_GERAIS[t.categoria] ?? t.categoria}` : ''} — {t.descricao}
      </p>
      <div className="nf" style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="dados">
          <div><small className="muted">Valor</small><strong>{brl(t.valor)}</strong></div>
          <div><small className="muted">Vencimento</small>{dataBR(t.vencimento)}{aberta && t.situacao !== 'vencida' ? ` · ${textoVenc(t)}` : ''}</div>
          {t.numero_documento && <div><small className="muted">Documento</small>{t.numero_documento}</div>}
          {mostrarObra && t.obra_codigo && <div><small className="muted">Obra</small>{t.obra_codigo} · {t.obra_titulo}</div>}
          {t.status === 'pago' && <div><small className="muted">Pago</small>{brl(t.valor_pago)} ({t.pgto_forma}){(t.juros ?? 0) + (t.multa ?? 0) > 0 ? ` · encargos ${brl((t.juros ?? 0) + (t.multa ?? 0))}` : ''}{(t.desconto ?? 0) > 0 ? ` · desconto ${brl(t.desconto)}` : ''}</div>}
          {t.status === 'pago' && <div><small className="muted">Comprovante</small>{t.pgto_comprovante}</div>}
          {t.status === 'cancelado' && <div><small className="muted">Motivo do cancelamento</small>{t.cancelado_motivo}</div>}
        </div>
      </div>
      {(t.antecipado || t.excede_liberado) && t.justificativa && <p className="muted" style={{ margin: '.2rem 0' }}>Justificativa: {t.justificativa}</p>}
      {t.codigo_pagamento && aberta && (
        <p className="muted" style={{ margin: '.2rem 0', wordBreak: 'break-all' }}>Código/chave: <code>{t.codigo_pagamento}</code>{' '}
          <button className="link" onClick={() => void copiar()}>{copiado ? 'copiado ✓' : 'copiar'}</button></p>
      )}

      <div className="linha" style={{ marginTop: '.4rem' }}>
        {fin && t.status === 'lancado' && (t.lancado_por === eu && !dir
          ? <small className="muted">Outra pessoa do Financeiro precisa aprovar (quem lança não aprova).</small>
          : <button className="btn primary" onClick={() => void rodar(() => rpc('aprovar_titulo', { p_titulo: t.id })).catch(() => undefined)}>Aprovar</button>)}
        {fin && t.status === 'aprovado' && <button className="btn primary" onClick={() => setModo('pagar')}>Registrar pagamento</button>}
        {fin && aberta && <button className="btn" onClick={() => setModo('ajustar')}>Ajustar vencimento</button>}
        {fin && aberta && <button className="btn perigo" onClick={() => setModo('cancelar')}>Cancelar</button>}
        {dir && t.status === 'pago' && (
          <AcaoComTexto rotulo="Estornar pagamento" perigo placeholder="Motivo do estorno" minimo={10} confirmar="Estornar"
            onConfirmar={(m) => rodar(() => rpc('estornar_pagamento_titulo', { p_titulo: t.id, p_motivo: m })).catch(() => undefined)} />
        )}
        <button className="link" onClick={() => void abrirHist()}>{hist ? 'ocultar histórico' : 'histórico'}</button>
      </div>

      {modo === 'pagar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('pagar_titulo', { p_titulo: t.id, p_data: pg.data, p_forma: pg.forma, p_comprovante: pg.comp.trim(), p_juros: dinheiro(pg.juros), p_multa: dinheiro(pg.multa), p_desconto: dinheiro(pg.desc) })) }}>
          <div className="grade2">
            <Campo label="Data do pagamento"><input type="date" required max={hojeISO()} min={t.emissao} value={pg.data} onChange={(e) => setPg({ ...pg, data: e.target.value })} /></Campo>
            <Campo label="Forma"><select value={pg.forma} onChange={(e) => setPg({ ...pg, forma: e.target.value })}>{FORMAS.map((f) => <option key={f}>{f}</option>)}</select></Campo>
            <Campo label="Comprovante (autenticação/transação)"><input required value={pg.comp} onChange={(e) => setPg({ ...pg, comp: e.target.value })} /></Campo>
            <Campo label="Juros (R$)"><input inputMode="decimal" value={pg.juros} onChange={(e) => setPg({ ...pg, juros: e.target.value })} /></Campo>
            <Campo label="Multa (R$)"><input inputMode="decimal" value={pg.multa} onChange={(e) => setPg({ ...pg, multa: e.target.value })} /></Campo>
            <Campo label="Desconto (R$)"><input inputMode="decimal" value={pg.desc} onChange={(e) => setPg({ ...pg, desc: e.target.value })} /></Campo>
          </div>
          <p className="muted">Total a sair do caixa: <strong>{brl(totalPago)}</strong></p>
          <div className="linha"><button className="btn primary">Confirmar pagamento</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'ajustar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('ajustar_titulo', { p_titulo: t.id, p_vencimento: aj.venc, p_codigo: aj.cod.trim() || null, p_motivo: aj.motivo.trim() })) }}>
          <div className="grade2">
            <Campo label="Novo vencimento"><input type="date" required min={t.emissao} value={aj.venc} onChange={(e) => setAj({ ...aj, venc: e.target.value })} /></Campo>
            <Campo label="Linha digitável / chave PIX"><input value={aj.cod} onChange={(e) => setAj({ ...aj, cod: e.target.value })} /></Campo>
          </div>
          <Campo label="Motivo do ajuste" dica="Mínimo 10 caracteres. Fica no histórico."><input required minLength={10} value={aj.motivo} onChange={(e) => setAj({ ...aj, motivo: e.target.value })} /></Campo>
          <div className="linha"><button className="btn primary">Salvar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
      {modo === 'cancelar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('cancelar_titulo', { p_titulo: t.id, p_motivo: ca.motivo.trim(), p_restantes: ca.restantes })) }}>
          <Campo label="Motivo do cancelamento" dica="Mínimo 10 caracteres. Conta paga não se cancela: peça o estorno à Diretoria."><input required minLength={10} value={ca.motivo} onChange={(e) => setCa({ ...ca, motivo: e.target.value })} /></Campo>
          {t.parcela < t.parcelas && (
            <label className="linha"><input type="checkbox" checked={ca.restantes} onChange={(e) => setCa({ ...ca, restantes: e.target.checked })} /> Cancelar também as parcelas seguintes ainda abertas ({t.parcelas - t.parcela})</label>
          )}
          <div className="linha"><button className="btn perigo">Cancelar conta</button><button type="button" className="btn" onClick={fechar}>Voltar</button></div>
        </form>
      )}
      {hist && (
        <ul className="historico">
          {hist.map((h) => <li key={h.id}><small className="muted">{dataHoraBR(h.em)}</small> {h.texto}</li>)}
        </ul>
      )}
    </div>
  )
}

import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, hojeISO } from '../lib/format'
import { RETENCOES, type NfRetencao, type Recebivel, type RetencaoTipo } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const num = (v: string) => { const n = Number(String(v).replace(/\./g, '').replace(',', '.')); return Number.isFinite(n) ? n : 0 }
const TIPOS = Object.keys(RETENCOES) as RetencaoTipo[]
type Valores = Partial<Record<RetencaoTipo, string>>
const lista = (v: Valores) => TIPOS.flatMap((t) => (num(v[t] ?? '') > 0 ? [{ tipo: t, valor: num(v[t] ?? '') }] : []))
const soma = (v: Valores) => lista(v).reduce((s, x) => s + x.valor, 0)

function Retencoes({ valores, onChange }: { valores: Valores; onChange: (v: Valores) => void }) {
  return (
    <div className="retencoes">
      {TIPOS.map((t) => (
        <label key={t}>{RETENCOES[t]}
          <input inputMode="decimal" placeholder="0,00" value={valores[t] ?? ''} onChange={(e) => onChange({ ...valores, [t]: e.target.value })} />
        </label>
      ))}
    </div>
  )
}

const TAG_SIT = { quitada: ['ok', 'Quitada'], cancelada: ['', 'Cancelada'], vencida: ['ruim', 'Vencida'], a_vencer: ['', 'A vencer'] } as const
const ANT = { pendente: 'Antecipação a decidir', solicitada: 'Antecipação solicitada', realizada: 'Antecipada', dispensada: 'Antecipação dispensada' } as const

export default function Faturamento({ obra, painel, recarregar, setErro }: ObraCtx) {
  const { pode } = useAuth()
  const fin = pode('financeiro')
  const [nfs, setNfs] = useState<Recebivel[]>([])
  const [rets, setRets] = useState<NfRetencao[]>([])
  const [f, setF] = useState({ numero: '', emissao: hojeISO(), valor: '', venc: '', obs: '' })
  const [fRet, setFRet] = useState<Valores>({})

  const carregar = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('v_recebiveis').select('*').eq('obra_id', obra.id).order('emissao'),
      supabase.from('nf_retencoes').select('*'),
    ])
    if (a.error || b.error) { setErro(msgErro(a.error ?? b.error)); return }
    setNfs((a.data ?? []) as Recebivel[]); setRets((b.data ?? []) as NfRetencao[])
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])

  async function rodar(fn: () => Promise<unknown>) {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)); throw e }
  }

  const aprovado = painel.valor_aprovado ?? 0
  const ativas = nfs.filter((n) => n.status !== 'cancelada')
  const faturado = ativas.reduce((s, n) => s + n.valor_bruto, 0)
  const aFaturar = Math.max(aprovado - faturado, 0)
  const podeRegistrar = fin && (obra.etapa === 'concluida' || obra.etapa === 'faturada') && aFaturar > 0.005

  const registrar = (e: React.FormEvent) => {
    e.preventDefault()
    return rodar(async () => {
      await rpc('registrar_nota_fiscal', {
        p_obra: obra.id, p_numero: f.numero.trim(), p_emissao: f.emissao, p_valor: num(f.valor),
        p_retencoes: lista(fRet), p_vencimento: f.venc || null, p_obs: f.obs.trim() || null,
      })
      setF({ numero: '', emissao: hojeISO(), valor: '', venc: '', obs: '' }); setFRet({})
    }).catch(() => undefined)
  }

  return (
    <div className="card">
      <h3>Faturamento e recebimento</h3>
      <p className="muted">O sistema <strong>registra e controla</strong> a NF; a emissão continua no seu sistema fiscal. O prazo de pagamento vem do cadastro do cliente.</p>
      <div className="kpis">
        <div className="kpi"><small className="muted">Valor aprovado</small><strong>{brl(aprovado)}</strong></div>
        <div className="kpi"><small className="muted">Faturado</small><strong>{brl(faturado)}</strong></div>
        <div className="kpi"><small className="muted">A faturar</small><strong>{brl(aFaturar)}</strong></div>
      </div>

      {nfs.length === 0 && <p className="muted">Nenhuma NF registrada.{obra.etapa === 'concluida' ? '' : ' A NF só pode ser registrada com a obra concluída.'}</p>}
      {nfs.map((n) => <NfCard key={n.nf_id} n={n} rets={rets.filter((r) => r.nf_id === n.nf_id)} fin={fin} diretoria={pode()} rodar={rodar} />)}

      {podeRegistrar && (
        <form className="form-nf" onSubmit={registrar}>
          <h4>Registrar NF</h4>
          <div className="grade2">
            <Campo label="Nº da NF"><input required value={f.numero} onChange={(e) => setF({ ...f, numero: e.target.value })} /></Campo>
            <Campo label="Emissão"><input type="date" required value={f.emissao} onChange={(e) => setF({ ...f, emissao: e.target.value })} /></Campo>
            <Campo label="Valor bruto (R$)" dica={`Máximo ainda faturável: ${brl(aFaturar)}`}><input required inputMode="decimal" value={f.valor} onChange={(e) => setF({ ...f, valor: e.target.value })} /></Campo>
            <Campo label="Vencimento" dica="Vazio = emissão + prazo do cliente"><input type="date" value={f.venc} onChange={(e) => setF({ ...f, venc: e.target.value })} /></Campo>
          </div>
          <p className="muted" style={{ margin: '.6rem 0 .3rem' }}>Retenções que o cliente deve descontar (confirme com o contador):</p>
          <Retencoes valores={fRet} onChange={setFRet} />
          <small className="muted">Líquido esperado: <strong>{brl(Math.max(num(f.valor) - soma(fRet), 0))}</strong></small>
          <div className="linha" style={{ marginTop: '.6rem' }}><button className="btn primary">Registrar NF</button></div>
        </form>
      )}
      {!fin && <p className="muted">Somente o Financeiro registra NF e pagamentos; você acompanha o andamento aqui.</p>}
    </div>
  )
}

function NfCard({ n, rets, fin, diretoria, rodar }: {
  n: Recebivel; rets: NfRetencao[]; fin: boolean; diretoria: boolean; rodar: (fn: () => Promise<unknown>) => Promise<void>
}) {
  const [modo, setModo] = useState<'portal' | 'pagar' | 'antecipar' | 'concluir_ant' | 'vencimento' | null>(null)
  const [portal, setPortal] = useState({ data: hojeISO(), protocolo: '', venc: '', motivo: '' })
  const [pag, setPag] = useState({ data: hojeISO(), valor: '', just: '' })
  const [pagRet, setPagRet] = useState<Valores>(() => Object.fromEntries(rets.filter((r) => r.valor_esperado > 0).map((r) => [r.tipo, String(r.valor_esperado).replace('.', ',')])))
  const [inst, setInst] = useState('')
  const [ant, setAnt] = useState({ data: hojeISO(), liquido: '' })
  const [venc, setVenc] = useState({ data: n.vencimento, motivo: '' })
  const aberta = n.status === 'emitida' || n.status === 'no_portal'
  const [clsSit, rotSit] = TAG_SIT[n.situacao]
  const fechar = () => setModo(null)
  const rodarEFechar = (fn: () => Promise<unknown>) => rodar(fn).then(fechar).catch(() => undefined)

  const retApl = n.ret_aplicada ?? 0
  const retDiverge = n.status === 'quitada' && Math.abs(retApl - n.ret_esperada) > 0.01
  const difPag = n.valor_bruto - soma(pagRet) - num(pag.valor)

  return (
    <div className={`nf ${n.status}`}>
      <div className="linha entre">
        <h4>NF {n.numero}</h4>
        <div className="linha">
          <span className={`tag ${clsSit}`}>{rotSit}</span>
          <span className={`tag ${n.status === 'no_portal' || n.status === 'quitada' ? 'ok' : n.status === 'emitida' ? 'atencao' : ''}`}>
            {n.status === 'emitida' ? 'Fora do portal' : n.status === 'no_portal' ? `No portal${n.portal_em ? ' · ' + dataBR(n.portal_em) : ''}` : n.status === 'quitada' ? 'Paga' : 'Cancelada'}
          </span>
        </div>
      </div>
      <div className="dados">
        <div><small className="muted">Emissão</small>{dataBR(n.emissao)}</div>
        <div><small className="muted">Valor bruto</small>{brl(n.valor_bruto)}</div>
        <div><small className="muted">Retenções esperadas</small>{brl(n.ret_esperada)}</div>
        <div><small className="muted">Líquido esperado</small><strong>{brl(n.liquido_esperado)}</strong></div>
        <div><small className="muted">Vencimento</small>{dataBR(n.vencimento)}
          {aberta && <small className={n.dias_para_vencer < 0 ? 'estouro' : 'muted'}>{n.dias_para_vencer < 0 ? `${-n.dias_para_vencer} dia(s) em atraso` : `em ${n.dias_para_vencer} dia(s)`}</small>}</div>
      </div>

      {n.antecip_status && n.status !== 'cancelada' && (
        <p style={{ margin: '.3rem 0' }}>
          <span className={`tag ${n.antecip_status === 'pendente' && (n.dias_para_antecipar ?? 0) < 0 ? 'ruim' : n.antecip_status === 'pendente' ? 'atencao' : n.antecip_status === 'realizada' ? 'ok' : ''}`}>{ANT[n.antecip_status]}</span>{' '}
          {n.antecip_status === 'pendente' && n.dias_para_antecipar != null && (
            <small className={n.dias_para_antecipar < 0 ? 'estouro' : 'muted'}>
              {n.dias_para_antecipar < 0 ? `prazo estourou há ${-n.dias_para_antecipar} dia(s)` : `decidir até ${dataBR(n.antecip_prazo)} (${n.dias_para_antecipar} dia(s))`}
            </small>
          )}
          {n.antecip_status === 'realizada' && <small className="muted">custo {brl(n.antecip_custo)}</small>}
        </p>
      )}

      {n.status === 'quitada' && (
        <p className="muted" style={{ margin: '.3rem 0' }}>
          Pago em {dataBR(n.data_pagamento)}: {brl(n.valor_recebido)}
          {retDiverge && <> · <span className="estouro">retenção aplicada {brl(retApl)} × esperada {brl(n.ret_esperada)}</span></>}
          {n.diferenca != null && Math.abs(n.diferenca) > 0.01 && <> · <span className="estouro">diferença {brl(n.diferenca)}</span></>}
        </p>
      )}

      {fin && aberta && !modo && (
        <div className="linha">
          {n.status === 'emitida' && <button className="btn" onClick={() => setModo('portal')}>Lançada no portal</button>}
          {n.antecip_status === 'pendente' && <button className="btn" onClick={() => setModo('antecipar')}>Solicitar antecipação</button>}
          {n.antecip_status === 'solicitada' && <button className="btn" onClick={() => setModo('concluir_ant')}>Concluir antecipação</button>}
          {(n.antecip_status === 'pendente' || n.antecip_status === 'solicitada') && diretoria && (
            <AcaoComTexto rotulo="Dispensar antecipação" placeholder="Por que não antecipar?" minimo={10} confirmar="Dispensar"
              onConfirmar={(t) => rodar(() => rpc('dispensar_antecipacao', { p_nf: n.nf_id, p_justificativa: t })).catch(() => undefined)} />
          )}
          <button className="btn primary" onClick={() => setModo('pagar')}>Registrar pagamento</button>
          <button className="btn" onClick={() => setModo('vencimento')}>Ajustar vencimento</button>
          {n.antecip_status !== 'solicitada' && n.antecip_status !== 'realizada' && (
            <AcaoComTexto perigo rotulo="Cancelar NF" placeholder="Motivo do cancelamento" minimo={10}
              onConfirmar={(t) => rodar(() => rpc('cancelar_nota_fiscal', { p_nf: n.nf_id, p_motivo: t })).catch(() => undefined)} />
          )}
        </div>
      )}

      {modo === 'portal' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('lancar_nf_portal', { p_nf: n.nf_id, p_data: portal.data, p_protocolo: portal.protocolo || null, p_novo_vencimento: portal.venc || null, p_motivo: portal.motivo || null })) }}>
          <div className="grade2">
            <Campo label="Lançada em"><input type="date" value={portal.data} onChange={(e) => setPortal({ ...portal, data: e.target.value })} /></Campo>
            <Campo label="Protocolo do portal"><input value={portal.protocolo} onChange={(e) => setPortal({ ...portal, protocolo: e.target.value })} /></Campo>
            <Campo label="Novo vencimento (se o cliente conta do portal)"><input type="date" value={portal.venc} onChange={(e) => setPortal({ ...portal, venc: e.target.value })} /></Campo>
            <Campo label="Motivo da mudança"><input value={portal.motivo} onChange={(e) => setPortal({ ...portal, motivo: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Confirmar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}

      {modo === 'antecipar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('solicitar_antecipacao', { p_nf: n.nf_id, p_instituicao: inst })) }}>
          <Campo label="Banco / FIDC"><input required value={inst} onChange={(e) => setInst(e.target.value)} /></Campo>
          <div className="linha"><button className="btn primary">Solicitar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}

      {modo === 'concluir_ant' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('concluir_antecipacao', { p_nf: n.nf_id, p_data: ant.data, p_valor_liquido: num(ant.liquido) })) }}>
          <div className="grade2">
            <Campo label="Data do crédito"><input type="date" value={ant.data} onChange={(e) => setAnt({ ...ant, data: e.target.value })} /></Campo>
            <Campo label="Valor líquido recebido (R$)" dica={`Base: ${brl(n.liquido_esperado)}`}><input required inputMode="decimal" value={ant.liquido} onChange={(e) => setAnt({ ...ant, liquido: e.target.value })} /></Campo>
          </div>
          <small className="muted">Custo da antecipação: <strong>{brl(Math.max(n.liquido_esperado - num(ant.liquido), 0))}</strong></small>
          <div className="linha"><button className="btn primary">Concluir</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}

      {modo === 'vencimento' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('ajustar_vencimento', { p_nf: n.nf_id, p_novo: venc.data, p_motivo: venc.motivo })) }}>
          <div className="grade2">
            <Campo label="Novo vencimento"><input type="date" required value={venc.data} onChange={(e) => setVenc({ ...venc, data: e.target.value })} /></Campo>
            <Campo label="Motivo (mín. 10 caracteres)"><input required value={venc.motivo} onChange={(e) => setVenc({ ...venc, motivo: e.target.value })} /></Campo>
          </div>
          <div className="linha"><button className="btn primary">Ajustar</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}

      {modo === 'pagar' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void rodarEFechar(() => rpc('registrar_pagamento_nf', { p_nf: n.nf_id, p_data: pag.data, p_valor: num(pag.valor), p_retencoes: lista(pagRet), p_justificativa: pag.just || null })) }}>
          <div className="grade2">
            <Campo label="Data do pagamento"><input type="date" value={pag.data} onChange={(e) => setPag({ ...pag, data: e.target.value })} /></Campo>
            <Campo label="Valor que entrou (R$)" dica={`Esperado: ${brl(n.liquido_esperado)}`}><input required inputMode="decimal" value={pag.valor} onChange={(e) => setPag({ ...pag, valor: e.target.value })} /></Campo>
          </div>
          <p className="muted" style={{ margin: '.5rem 0 .3rem' }}>Retenções que o cliente <strong>realmente</strong> descontou:</p>
          <Retencoes valores={pagRet} onChange={setPagRet} />
          {pag.valor !== '' && Math.abs(difPag) > 0.01 && (
            <>
              <div className="alert aviso" style={{ marginTop: '.6rem' }}>Não fecha: bruto {brl(n.valor_bruto)} − retenções {brl(soma(pagRet))} − recebido {brl(num(pag.valor))} = <strong>{brl(difPag)}</strong>. Justifique (glosa, desconto, multa…).</div>
              <Campo label="Justificativa"><textarea value={pag.just} onChange={(e) => setPag({ ...pag, just: e.target.value })} /></Campo>
            </>
          )}
          <div className="linha"><button className="btn primary">Dar baixa</button><button type="button" className="btn" onClick={fechar}>Cancelar</button></div>
        </form>
      )}
    </div>
  )
}

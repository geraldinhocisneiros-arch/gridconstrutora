import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, rpc, msgErro } from '../lib/supabase'
import { brl, dataBR, dinheiro, hojeISO } from '../lib/format'
import type { Perfil, Viagem, ViagemCusto } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

type Rodar = (fn: () => Promise<unknown>) => Promise<void>
const TAG = { solicitada: ['atencao', 'Aguardando aprovação'], aprovada: ['ok', 'Aprovada'], negada: ['ruim', 'Negada'], cancelada: ['', 'Cancelada'], encerrada: ['', 'Prestação encerrada'] } as const
const TIPOS = { passagem: 'Passagem', hospedagem: 'Hospedagem', alimentacao: 'Alimentação', outros: 'Outros' } as const

export function ViagemCard({ v, rodar, mostrarObra }: { v: Viagem; rodar: Rodar; mostrarObra?: boolean }) {
  const { pode, perfil } = useAuth()
  const eu = perfil?.id
  const dir = perfil?.papel === 'diretoria'
  const fin = pode('financeiro')
  const meu = v.viajante_id === eu || v.solicitado_por === eu
  const [custos, setCustos] = useState<ViagemCusto[]>([])
  const [aberto, setAberto] = useState(false)
  const [f, setF] = useState({ tipo: 'passagem', valor: '', data: hojeISO(), desc: '', comp: '', just: '' })
  const [just, setJust] = useState('')
  const [tag, rot] = TAG[v.status]

  const carregar = useCallback(async () => {
    const { data } = await supabase.from('viagem_custos').select('*').eq('viagem_id', v.id).order('data')
    setCustos((data ?? []) as ViagemCusto[])
  }, [v.id])
  useEffect(() => { void carregar() }, [carregar, v.real_total, v.a_conferir, v.status])

  const acao = (fn: () => Promise<unknown>) => rodar(fn).then(carregar).catch(() => undefined)
  const excede = v.real_total > v.estimado_total + 0.005
  const terminou = v.volta_em <= hojeISO()

  return (
    <div className={`contrato ${v.status === 'encerrada' || v.status === 'cancelada' || v.status === 'negada' ? 'encerrado' : ''}`}>
      <div className="linha entre">
        <h4>{v.destino_cidade}/{v.destino_uf} — {v.viajante_nome}</h4>
        <span className={`tag ${tag}`}>{rot}</span>
      </div>
      <p className="muted" style={{ margin: '.3rem 0' }}>{v.motivo}</p>
      <div className="nf" style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="dados">
          {mostrarObra && <div><small className="muted">Obra</small>{v.obra_codigo} · {v.obra_titulo}</div>}
          <div><small className="muted">Período</small>{dataBR(v.ida_em)} a {dataBR(v.volta_em)}</div>
          <div><small className="muted">Estimado</small>{brl(v.estimado_total)}</div>
          <div><small className="muted">Gasto (sem glosa)</small><span className={excede ? 'estouro' : ''}>{brl(v.real_total)}</span></div>
          {v.motivo_decisao && <div><small className="muted">Decisão</small>{v.motivo_decisao}</div>}
          {v.justificativa_excesso && <div><small className="muted">Justificativa do excesso</small>{v.justificativa_excesso}</div>}
        </div>
      </div>

      {custos.length > 0 && custos.map((c) => (
        <div key={c.id} className={`pgto ${c.status === 'glosada' ? 'glosada' : ''}`}>
          <span><strong>{brl(c.valor)}</strong> · {TIPOS[c.tipo]} — {c.descricao}<small className="muted"> · {dataBR(c.data)} · {c.comprovante ? `comprovante ${c.comprovante}` : `SEM comprovante (${c.justificativa})`}{c.motivo_glosa ? ` · glosa: ${c.motivo_glosa}` : ''}</small></span>
          <span className="linha">
            <span className={`tag ${c.status === 'conferida' ? 'ok' : c.status === 'glosada' ? 'ruim' : 'atencao'}`}>{c.status === 'lancada' ? 'A conferir' : c.status === 'conferida' ? 'Conferido' : 'Glosado'}</span>
            {fin && c.status === 'lancada' && (c.lancado_por === eu && !dir
              ? <small className="muted">outra pessoa confere</small>
              : <>
                  <button className="btn primary" onClick={() => void acao(() => rpc('conferir_custo_viagem', { p_custo: c.id, p_aceitar: true }))}>Conferir</button>
                  <AcaoComTexto rotulo="Glosar" perigo placeholder="Motivo da glosa" minimo={10} confirmar="Glosar" onConfirmar={(t) => acao(() => rpc('conferir_custo_viagem', { p_custo: c.id, p_aceitar: false, p_motivo: t }))} />
                </>)}
          </span>
        </div>
      ))}

      <div className="linha" style={{ marginTop: '.5rem' }}>
        {fin && v.status === 'solicitada' && ((v.solicitado_por === eu || v.viajante_id === eu) && !dir
          ? <small className="muted">Outra pessoa do Financeiro precisa decidir esta viagem.</small>
          : fin && v.status === 'solicitada' && <>
              <button className="btn primary" onClick={() => void acao(() => rpc('decidir_viagem', { p_viagem: v.id, p_aprovar: true }))}>Aprovar</button>
              <AcaoComTexto rotulo="Negar" perigo placeholder="Motivo da negativa" minimo={10} confirmar="Negar" onConfirmar={(t) => acao(() => rpc('decidir_viagem', { p_viagem: v.id, p_aprovar: false, p_motivo: t }))} />
            </>)}
        {v.status === 'aprovada' && (fin || meu) && <button className="btn" onClick={() => setAberto(!aberto)}>Lançar custo</button>}
        {(v.status === 'solicitada' || v.status === 'aprovada') && (fin || v.solicitado_por === eu) && custos.every((c) => c.status === 'glosada') && (
          <AcaoComTexto rotulo="Cancelar viagem" perigo placeholder="Motivo" minimo={10} confirmar="Cancelar viagem" onConfirmar={(t) => acao(() => rpc('cancelar_viagem', { p_viagem: v.id, p_motivo: t }))} />
        )}
        {fin && v.status === 'aprovada' && terminou && v.a_conferir === 0 && (
          excede
            ? <div className="acao-texto"><input placeholder="Justifique o gasto acima do estimado" value={just} onChange={(e) => setJust(e.target.value)} />
                <button className="btn primary" disabled={just.trim().length < 10} onClick={() => void acao(() => rpc('encerrar_viagem', { p_viagem: v.id, p_justificativa: just.trim() }))}>Encerrar prestação de contas</button></div>
            : <button className="btn primary" onClick={() => void acao(() => rpc('encerrar_viagem', { p_viagem: v.id }))}>Encerrar prestação de contas</button>
        )}
      </div>

      {aberto && v.status === 'aprovada' && (
        <form className="form-nf" onSubmit={(e) => { e.preventDefault(); void acao(() => rpc('lancar_custo_viagem', { p_viagem: v.id, p_tipo: f.tipo, p_valor: dinheiro(f.valor), p_data: f.data, p_descricao: f.desc.trim(), p_comprovante: f.comp.trim() || null, p_justificativa: f.just.trim() || null })).then(() => { setF({ ...f, valor: '', desc: '', comp: '', just: '' }); setAberto(false) }) }}>
          <div className="grade2">
            <Campo label="Tipo"><select value={f.tipo} onChange={(e) => setF({ ...f, tipo: e.target.value })}>{Object.entries(TIPOS).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></Campo>
            <Campo label="Valor (R$)"><input required inputMode="decimal" value={f.valor} onChange={(e) => setF({ ...f, valor: e.target.value })} /></Campo>
            <Campo label="Data"><input type="date" required max={hojeISO()} value={f.data} onChange={(e) => setF({ ...f, data: e.target.value })} /></Campo>
            <Campo label="Comprovante (nº da nota/bilhete)"><input value={f.comp} onChange={(e) => setF({ ...f, comp: e.target.value })} /></Campo>
          </div>
          <Campo label="Descrição"><input required minLength={5} value={f.desc} onChange={(e) => setF({ ...f, desc: e.target.value })} /></Campo>
          {!f.comp.trim() && <Campo label="Sem comprovante: justifique" dica="Mínimo 10 caracteres"><input value={f.just} onChange={(e) => setF({ ...f, just: e.target.value })} /></Campo>}
          <div className="linha"><button className="btn primary">Lançar</button><button type="button" className="btn" onClick={() => setAberto(false)}>Cancelar</button></div>
        </form>
      )}
    </div>
  )
}

export default function ViagensObra({ obra, recarregar, setErro }: ObraCtx) {
  const { pode, perfil } = useAuth()
  const [lista, setLista] = useState<Viagem[]>([])
  const [pessoas, setPessoas] = useState<Perfil[]>([])
  const vazio = { viajante: perfil?.id ?? '', origem: '', cidade: '', uf: '', ida: '', volta: '', motivo: '', pass: '', hosp: '', alim: '' }
  const [f, setF] = useState(vazio)
  const [aberto, setAberto] = useState(false)

  const carregar = useCallback(async () => {
    const [v, p] = await Promise.all([
      supabase.from('v_viagens').select('*').eq('obra_id', obra.id).order('ida_em', { ascending: false }),
      supabase.from('perfis').select('id, nome, papel, ativo').eq('ativo', true).order('nome'),
    ])
    if (v.error || p.error) { setErro(msgErro(v.error ?? p.error)); return }
    setLista((v.data ?? []) as Viagem[]); setPessoas((p.data ?? []) as Perfil[])
  }, [obra.id, setErro])
  useEffect(() => { void carregar() }, [carregar])

  const rodar: Rodar = async (fn) => {
    setErro(null)
    try { await fn(); await carregar(); await recarregar() } catch (e) { setErro(msgErro(e)) ; throw e }
  }
  const noites = f.ida && f.volta && f.volta >= f.ida ? Math.round((Date.parse(f.volta) - Date.parse(f.ida)) / 86400000) : 0
  const estimado = dinheiro(f.pass) + dinheiro(f.hosp) * noites + dinheiro(f.alim) * (noites + 1)

  return (
    <div className="card">
      <h3>Viagens</h3>
      <p className="muted">Solicitação e aprovação <strong>antes</strong> da viagem; custos lançados com comprovante e conferidos por outra pessoa; prestação de contas no fim. O sistema <strong>não compra passagem</strong> — só controla.</p>
      {lista.length === 0 && <p className="muted">Nenhuma viagem nesta obra.</p>}
      {lista.map((v) => <ViagemCard key={v.id} v={v} rodar={rodar} />)}
      {pode('campo', 'comercial', 'financeiro') && ['preparacao', 'em_execucao'].includes(obra.etapa) && (
        aberto ? (
          <form className="form-nf" onSubmit={(e) => {
            e.preventDefault()
            void rodar(() => rpc('solicitar_viagem', {
              p_obra: obra.id, p_viajante: f.viajante, p_origem: f.origem.trim() || null, p_destino_cidade: f.cidade.trim(), p_destino_uf: f.uf.trim(),
              p_ida: f.ida, p_volta: f.volta, p_motivo: f.motivo.trim(), p_passagem: dinheiro(f.pass), p_hospedagem_diaria: dinheiro(f.hosp), p_alimentacao_diaria: dinheiro(f.alim),
            })).then(() => { setF(vazio); setAberto(false) }).catch(() => undefined)
          }}>
            <h4>Solicitar viagem</h4>
            <div className="grade2">
              <Campo label="Viajante"><select required value={f.viajante} onChange={(e) => setF({ ...f, viajante: e.target.value })}><option value="">Selecione…</option>{pessoas.map((p) => <option key={p.id} value={p.id}>{p.nome}</option>)}</select></Campo>
              <Campo label="Origem"><input value={f.origem} onChange={(e) => setF({ ...f, origem: e.target.value })} /></Campo>
              <Campo label="Cidade de destino"><input required value={f.cidade} onChange={(e) => setF({ ...f, cidade: e.target.value })} /></Campo>
              <Campo label="UF"><input required maxLength={2} value={f.uf} onChange={(e) => setF({ ...f, uf: e.target.value })} /></Campo>
              <Campo label="Ida"><input type="date" required min={hojeISO()} value={f.ida} onChange={(e) => setF({ ...f, ida: e.target.value })} /></Campo>
              <Campo label="Volta"><input type="date" required min={f.ida || hojeISO()} value={f.volta} onChange={(e) => setF({ ...f, volta: e.target.value })} /></Campo>
              <Campo label="Passagem estimada (R$)"><input inputMode="decimal" value={f.pass} onChange={(e) => setF({ ...f, pass: e.target.value })} /></Campo>
              <Campo label="Hospedagem por noite (R$)"><input inputMode="decimal" value={f.hosp} onChange={(e) => setF({ ...f, hosp: e.target.value })} /></Campo>
              <Campo label="Alimentação por dia (R$)"><input inputMode="decimal" value={f.alim} onChange={(e) => setF({ ...f, alim: e.target.value })} /></Campo>
            </div>
            <Campo label="Motivo" dica={`Estimativa total: ${brl(estimado)} (${noites} noite(s))`}><input required minLength={10} value={f.motivo} onChange={(e) => setF({ ...f, motivo: e.target.value })} /></Campo>
            <div className="linha"><button className="btn primary">Solicitar</button><button type="button" className="btn" onClick={() => setAberto(false)}>Cancelar</button></div>
          </form>
        ) : <div className="linha" style={{ marginTop: '.6rem' }}><button className="btn primary" onClick={() => setAberto(true)}>Solicitar viagem</button></div>
      )}
    </div>
  )
}

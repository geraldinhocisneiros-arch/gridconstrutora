import { useState } from 'react'
import { useAuth } from '../auth'
import { rpc, msgErro } from '../lib/supabase'
import { hojeISO } from '../lib/format'
import { ETAPAS, type EtapaObra } from '../lib/types'
import { AcaoComTexto, Campo } from './ui'
import type { ObraCtx } from '../pages/ObraDetalhe'

const PASSOS: EtapaObra[] = ['solicitacao', 'orcamento_enviado', 'aguardando_pedido', 'preparacao', 'em_execucao', 'concluida']

export default function FluxoAcoes({ obra, painel, recarregar, setErro }: ObraCtx) {
  const { pode } = useAuth()
  const [pedido, setPedido] = useState('')
  const [dataPedido, setDataPedido] = useState(hojeISO())
  const [inicio, setInicio] = useState(hojeISO())
  const [busy, setBusy] = useState(false)

  async function avancar(para: EtapaObra, justificativa: string | null = null, dados: Record<string, unknown> = {}) {
    setErro(null); setBusy(true)
    try {
      await rpc('avancar_etapa', { p_obra: obra.id, p_para: para, p_justificativa: justificativa, p_dados: dados })
      await recarregar()
    } catch (e) { setErro(msgErro(e)) } finally { setBusy(false) }
  }
  const idx = PASSOS.indexOf(obra.etapa)

  return (
    <div className="card">
      <h3>Linha do fluxo</h3>
      <ol className="passos">
        {PASSOS.map((p, i) => (
          <li key={p} className={i < idx ? 'feito' : i === idx ? 'atual' : ''}>{ETAPAS[p].label}</li>
        ))}
      </ol>

      <h3>Próximo passo</h3>
      {obra.etapa === 'solicitacao' && <>
        <p>Monte o escopo e o orçamento na aba <strong>Escopo e orçamento</strong> e envie ao cliente.</p>
        {pode('comercial') && <AcaoComTexto perigo rotulo="Cancelar solicitação" placeholder="Por que a solicitação foi cancelada?" minimo={10} onConfirmar={(t) => avancar('cancelada', t)} />}
      </>}

      {obra.etapa === 'orcamento_enviado' && <>
        <p>Aguardando o cliente. Quando aprovar, use <strong>Aprovar</strong> no orçamento enviado (aba Escopo e orçamento).</p>
        {pode('comercial') && <AcaoComTexto perigo rotulo="Marcar como perdida" placeholder="Motivo (preço, prazo, concorrente…)" minimo={10} onConfirmar={(t) => avancar('perdida', t)} />}
      </>}

      {obra.etapa === 'aguardando_pedido' && <>
        <p>Orçamento aprovado. Ao receber o <strong>pedido do cliente</strong>, registre-o: começa a contagem de {obra.prazo_inicio_dias} dias para iniciar a obra.</p>
        {pode('comercial') ? <>
          <div className="grade2">
            <Campo label="Nº do pedido (PO)"><input value={pedido} onChange={(e) => setPedido(e.target.value)} /></Campo>
            <Campo label="Pedido recebido em"><input type="date" value={dataPedido} onChange={(e) => setDataPedido(e.target.value)} /></Campo>
          </div>
          <div className="linha">
            <button className="btn primary" disabled={busy || !pedido.trim()} onClick={() => avancar('preparacao', null, { pedido_numero: pedido, pedido_recebido_em: dataPedido })}>Registrar pedido e iniciar preparação</button>
            <AcaoComTexto perigo rotulo="Marcar como perdida" placeholder="Por que o pedido não veio?" minimo={10} onConfirmar={(t) => avancar('perdida', t)} />
          </div>
        </> : <p className="muted">Somente o Comercial registra o pedido.</p>}
      </>}

      {obra.etapa === 'preparacao' && <>
        <p>Pedido <strong>{obra.pedido_numero}</strong>. Faltam <strong>{painel.marcos_pendentes}</strong> pendência(s) para liberar o início (aba <em>Preparação e marcos</em>).</p>
        {pode('comercial', 'campo') && <div className="linha">
          <Campo label="Início real"><input type="date" value={inicio} onChange={(e) => setInicio(e.target.value)} /></Campo>
          <button className="btn primary" disabled={busy} onClick={() => avancar('em_execucao', null, { inicio_real: inicio })}>Iniciar obra</button>
        </div>}
        {pode() && <AcaoComTexto perigo rotulo="Cancelar obra" placeholder="Motivo do cancelamento" minimo={10} onConfirmar={(t) => avancar('cancelada', t)} />}
      </>}

      {obra.etapa === 'em_execucao' && <>
        <p>Obra em execução. Para concluir é preciso o <strong>termo de aceite</strong> do cliente (aba <em>Preparação e marcos</em>).</p>
        {pode('comercial', 'campo') && <button className="btn primary" disabled={busy} onClick={() => avancar('concluida')}>Concluir obra</button>}
        {pode() && <AcaoComTexto perigo rotulo="Cancelar obra" placeholder="Motivo do cancelamento" minimo={10} onConfirmar={(t) => avancar('cancelada', t)} />}
      </>}

      {obra.etapa === 'concluida' && <p>Obra concluída e aceita. Próximo passo: o Financeiro registra a NF na aba <strong>Faturamento</strong>.</p>}
      {obra.etapa === 'faturada' && <p>NF registrada. Acompanhe portal do cliente, antecipação (decidir em 7 dias) e pagamento na aba <strong>Faturamento</strong>.</p>}
      {obra.etapa === 'recebida' && <p>Tudo faturado e recebido. Obra encerrada financeiramente.</p>}
      {(obra.etapa === 'perdida' || obra.etapa === 'cancelada') && <p>Obra encerrada: {obra.motivo_encerramento}</p>}
    </div>
  )
}

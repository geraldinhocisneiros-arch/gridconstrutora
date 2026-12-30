import { useCallback, useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { supabase, msgErro } from '../lib/supabase'
import { dataBR, textoPrazo } from '../lib/format'
import type { Evento, Marco, MarcoRegra, Obra, ObraPainel, Orcamento } from '../lib/types'
import { BadgeEtapa, Erro } from '../components/ui'
import FluxoAcoes from '../components/FluxoAcoes'
import Escopo from '../components/Escopo'
import Marcos from '../components/Marcos'
import { useAuth } from '../auth'
import Compras from '../components/Compras'
import Faturamento from '../components/Faturamento'
import TerceirosObra from '../components/Terceiros'
import Caixa from '../components/Caixa'
import CampoObra from '../components/Campo'
import FerramentasObra from '../components/Ferramentas'
import ViagensObra from '../components/Viagens'
import PagarObra from '../components/PagarObra'
import Historico from '../components/Historico'

export interface ObraCtx {
  obra: Obra
  painel: ObraPainel
  orcs: Orcamento[]
  marcos: Marco[]
  regras: MarcoRegra[]
  eventos: Evento[]
  recarregar: () => Promise<void>
  setErro: (m: string | null) => void
}
type Aba = 'resumo' | 'escopo' | 'preparacao' | 'compras' | 'terceiros' | 'caixa' | 'pagar' | 'campo' | 'ferramentas' | 'viagens' | 'faturamento' | 'historico'

export default function ObraDetalhe() {
  const { id } = useParams()
  const { pode } = useAuth()
  const [dados, setDados] = useState<Omit<ObraCtx, 'recarregar' | 'setErro'> | null>(null)
  const [erro, setErro] = useState<string | null>(null)
  const [aba, setAba] = useState<Aba>('resumo')

  const recarregar = useCallback(async () => {
    if (!id) return
    const [o, p, orcs, marcos, regras, eventos] = await Promise.all([
      supabase.from('obras').select('*').eq('id', id).single(),
      supabase.from('v_obras_painel').select('*').eq('id', id).single(),
      supabase.from('orcamentos').select('*, escopo_itens(*, escopo_valores(*))').eq('obra_id', id).order('versao'),
      supabase.from('obra_marcos').select('*').eq('obra_id', id),
      supabase.from('marco_regras').select('*').order('ordem'),
      supabase.from('obra_eventos').select('*, perfis(nome)').eq('obra_id', id).order('em', { ascending: false }),
    ])
    const falha = [o, p, orcs, marcos, regras, eventos].find((r) => r.error)
    if (falha?.error) { setErro(msgErro(falha.error)); return }
    setDados({
      obra: o.data as Obra, painel: p.data as ObraPainel,
      orcs: ((orcs.data ?? []) as Orcamento[]).map((x) => ({ ...x, escopo_itens: [...(x.escopo_itens ?? [])].sort((a, b) => a.ordem - b.ordem) })),
      marcos: (marcos.data ?? []) as Marco[], regras: (regras.data ?? []) as MarcoRegra[], eventos: (eventos.data ?? []) as unknown as Evento[],
    })
  }, [id])
  useEffect(() => { void recarregar() }, [recarregar])

  if (!dados) return <section><Link to="/">← Obras</Link><Erro msg={erro} /><p>Carregando…</p></section>
  const { obra, painel } = dados
  const ctx: ObraCtx = { ...dados, recarregar, setErro }
  const mostrarPrep = obra.etapa === 'preparacao' || dados.marcos.length > 0
  const mostrarTerc = ['preparacao', 'em_execucao', 'concluida', 'faturada', 'recebida'].includes(obra.etapa) && pode('campo', 'comercial', 'financeiro')
  const mostrarCaixa = ['preparacao', 'em_execucao', 'concluida', 'faturada', 'recebida'].includes(obra.etapa) && pode('campo', 'compras', 'comercial', 'financeiro')
  const mostrarViag = mostrarPrep && pode('campo', 'comercial', 'financeiro')
  const mostrarPagar = ['preparacao', 'em_execucao', 'concluida', 'faturada', 'recebida'].includes(obra.etapa) && pode('compras', 'financeiro')
  const mostrarFat = ['concluida', 'faturada', 'recebida'].includes(obra.etapa) && pode('comercial', 'financeiro')

  return (
    <section>
      <Link to="/">← Obras</Link>
      <div className="linha entre cabeca">
        <div>
          <small className="muted">{obra.codigo} · {painel.cliente_nome}</small>
          <h1>{obra.titulo}</h1>
        </div>
        <div className="coluna dir">
          <BadgeEtapa etapa={obra.etapa} />
          {painel.situacao_prazo && <span className={`pill ${painel.situacao_prazo}`}>{textoPrazo(painel.dias_para_inicio)}</span>}
        </div>
      </div>
      <Erro msg={erro} onClose={() => setErro(null)} />

      <div className="tabs">
        <button className={aba === 'resumo' ? 'ativa' : ''} onClick={() => setAba('resumo')}>Fluxo</button>
        <button className={aba === 'escopo' ? 'ativa' : ''} onClick={() => setAba('escopo')}>Escopo e orçamento</button>
        {mostrarPrep && <button className={aba === 'preparacao' ? 'ativa' : ''} onClick={() => setAba('preparacao')}>Preparação e marcos</button>}
        {mostrarPrep && <button className={aba === 'compras' ? 'ativa' : ''} onClick={() => setAba('compras')}>Compras</button>}
        {mostrarTerc && <button className={aba === 'terceiros' ? 'ativa' : ''} onClick={() => setAba('terceiros')}>Terceiros</button>}
        {mostrarPagar && <button className={aba === 'pagar' ? 'ativa' : ''} onClick={() => setAba('pagar')}>A pagar</button>}
        {mostrarCaixa && <button className={aba === 'caixa' ? 'ativa' : ''} onClick={() => setAba('caixa')}>Caixa</button>}
        {mostrarPrep && <button className={aba === 'campo' ? 'ativa' : ''} onClick={() => setAba('campo')}>Campo</button>}
        {mostrarPrep && <button className={aba === 'ferramentas' ? 'ativa' : ''} onClick={() => setAba('ferramentas')}>Ferramentas</button>}
        {mostrarViag && <button className={aba === 'viagens' ? 'ativa' : ''} onClick={() => setAba('viagens')}>Viagens</button>}
        {mostrarFat && <button className={aba === 'faturamento' ? 'ativa' : ''} onClick={() => setAba('faturamento')}>Faturamento</button>}
        <button className={aba === 'historico' ? 'ativa' : ''} onClick={() => setAba('historico')}>Histórico</button>
      </div>

      {aba === 'resumo' && (
        <div className="duas-colunas">
          <FluxoAcoes {...ctx} />
          <div className="card">
            <h3>Dados da obra</h3>
            <dl className="dados">
              <dt>Cliente</dt><dd>{painel.cliente_nome}</dd>
              <dt>Local</dt><dd>{[obra.loja, obra.endereco, obra.cidade && `${obra.cidade}${obra.uf ? '/' + obra.uf : ''}`].filter(Boolean).join(' · ') || '—'}</dd>
              <dt>Origem</dt><dd>{obra.origem} · {dataBR(obra.solicitacao_recebida_em)}</dd>
              <dt>Pedido do cliente</dt><dd>{obra.pedido_numero ?? '—'} {obra.pedido_recebido_em && `(${dataBR(obra.pedido_recebido_em)})`}</dd>
              <dt>Início previsto</dt><dd>{dataBR(obra.prazo_inicio)}</dd>
              <dt>Início real</dt><dd>{dataBR(obra.inicio_real)}</dd>
              <dt>Conclusão</dt><dd>{dataBR(obra.conclusao_real)}</dd>
              {obra.motivo_encerramento && <><dt>Motivo</dt><dd>{obra.motivo_encerramento}</dd></>}
            </dl>
            {obra.solicitacao_texto && <><h4>Solicitação do cliente</h4><pre className="texto">{obra.solicitacao_texto}</pre></>}
          </div>
        </div>
      )}
      {aba === 'escopo' && <Escopo {...ctx} />}
      {aba === 'preparacao' && mostrarPrep && <Marcos {...ctx} />}
      {aba === 'compras' && mostrarPrep && <Compras {...ctx} />}
      {aba === 'terceiros' && mostrarTerc && <TerceirosObra {...ctx} />}
      {aba === 'pagar' && mostrarPagar && <PagarObra {...ctx} />}
      {aba === 'caixa' && mostrarCaixa && <Caixa {...ctx} />}
      {aba === 'campo' && mostrarPrep && <CampoObra {...ctx} />}
      {aba === 'ferramentas' && mostrarPrep && <FerramentasObra {...ctx} />}
      {aba === 'viagens' && mostrarViag && <ViagensObra {...ctx} />}
      {aba === 'faturamento' && mostrarFat && <Faturamento {...ctx} />}
      {aba === 'historico' && <Historico {...ctx} />}
    </section>
  )
}

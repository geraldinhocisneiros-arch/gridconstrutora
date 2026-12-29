export type Papel = 'diretoria' | 'comercial' | 'compras' | 'financeiro' | 'campo'
export type EtapaObra =
  | 'solicitacao' | 'orcamento_enviado' | 'aguardando_pedido' | 'preparacao'
  | 'em_execucao' | 'concluida' | 'faturada' | 'recebida' | 'perdida' | 'cancelada'
export type MarcoTipo =
  | 'visita_tecnica' | 'relatorio_fotografico' | 'cotacoes' | 'compras_liberadas'
  | 'frete' | 'materiais_entregues' | 'contrato_empreitada' | 'termo_aceite'
export type MarcoStatus = 'pendente' | 'concluido' | 'dispensado'
export type OrcStatus = 'rascunho' | 'enviado' | 'aprovado' | 'recusado' | 'substituido'
export type OrcTipo = 'original' | 'revisao' | 'aditivo'

export const PAPEIS: Record<Papel, string> = {
  diretoria: 'Diretoria', comercial: 'Comercial', compras: 'Compras', financeiro: 'Financeiro', campo: 'Campo / Obra',
}

export const ETAPAS: Record<EtapaObra, { label: string; ajuda: string }> = {
  solicitacao: { label: 'Solicitação', ajuda: 'Pedido de orçamento recebido' },
  orcamento_enviado: { label: 'Orçamento enviado', ajuda: 'Aguardando aprovação do cliente' },
  aguardando_pedido: { label: 'Aguardando pedido', ajuda: 'Orçamento aprovado; falta o pedido (PO) do cliente' },
  preparacao: { label: 'Preparação', ajuda: 'Pedido recebido: visita, compras e contrato' },
  em_execucao: { label: 'Em execução', ajuda: 'Obra em andamento' },
  concluida: { label: 'Concluída', ajuda: 'Obra aceita pelo cliente' },
  faturada: { label: 'Faturada', ajuda: 'NF emitida' },
  recebida: { label: 'Recebida', ajuda: 'Pagamento recebido' },
  perdida: { label: 'Perdida', ajuda: 'Cliente não aprovou / não emitiu pedido' },
  cancelada: { label: 'Cancelada', ajuda: 'Obra cancelada' },
}
export const ETAPAS_ATIVAS: EtapaObra[] = ['solicitacao', 'orcamento_enviado', 'aguardando_pedido', 'preparacao', 'em_execucao', 'concluida']
export const ETAPAS_ENCERRADAS: EtapaObra[] = ['faturada', 'recebida', 'perdida', 'cancelada']

export interface Perfil { id: string; nome: string; papel: Papel; ativo: boolean }
export interface Cliente {
  id: string; razao_social: string; nome_fantasia: string | null; cnpj: string | null
  contato_nome: string | null; contato_email: string | null; contato_telefone: string | null
  prazo_pagamento_dias: number; observacoes: string | null
}
export interface ObraPainel {
  id: string; codigo: string; titulo: string; loja: string | null; cidade: string | null; uf: string | null
  etapa: EtapaObra; cliente_id: string; cliente_nome: string
  pedido_numero: string | null; pedido_recebido_em: string | null; prazo_inicio: string | null
  inicio_real: string | null; conclusao_real: string | null; solicitacao_recebida_em: string
  dias_para_inicio: number | null; situacao_prazo: 'no_prazo' | 'critica' | 'atrasada' | null
  marcos_pendentes: number; valor_aprovado: number | null; margem_prevista_pct: number | null
}
export interface Obra {
  id: string; codigo: string; cliente_id: string; titulo: string; loja: string | null; endereco: string | null
  cidade: string | null; uf: string | null; origem: string; solicitacao_texto: string | null
  solicitacao_recebida_em: string; etapa: EtapaObra; orcamento_vigente_id: string | null
  pedido_numero: string | null; pedido_recebido_em: string | null; prazo_inicio_dias: number
  prazo_inicio: string | null; inicio_real: string | null; conclusao_real: string | null
  motivo_encerramento: string | null
}
export interface EscopoValor { custo_unitario: number; preco_unitario: number }
export interface EscopoItem {
  id: string; orcamento_id: string; ordem: number; descricao: string; unidade: string; quantidade: number
  escopo_valores: EscopoValor | EscopoValor[] | null
}
export interface Orcamento {
  id: string; obra_id: string; versao: number; tipo: OrcTipo; status: OrcStatus
  observacoes: string | null; enviado_em: string | null; aprovado_em: string | null
  escopo_itens: EscopoItem[]
}
export interface MarcoRegra {
  tipo: MarcoTipo; rotulo: string; ordem: number; papeis: Papel[]; depende_de: MarcoTipo[]
  exigido_para: 'execucao' | 'conclusao'; conclusao_manual: boolean; modulo: string | null
}
export interface Marco {
  id: string; obra_id: string; tipo: MarcoTipo; status: MarcoStatus
  concluido_em: string | null; observacao: string | null
}
export interface Evento {
  id: number; em: string; tipo: string; de: EtapaObra | null; para: EtapaObra | null
  texto: string | null; detalhe: Record<string, unknown>; perfis: { nome: string } | null
}

export function valorDoItem(i: EscopoItem): EscopoValor | null {
  const v = i.escopo_valores
  return Array.isArray(v) ? (v[0] ?? null) : v
}

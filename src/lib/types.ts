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

// ---------- Fase 2: Compras ----------
export type CompraStatus = 'em_cotacao' | 'em_aprovacao' | 'liberada'
export interface Fornecedor {
  id: string; razao_social: string; nome_fantasia: string | null; cnpj: string | null
  tipo: 'material' | 'frete' | 'ambos'; contato_nome: string | null; telefone: string | null
  email: string | null; cidade: string | null; uf: string | null; ativo: boolean; observacoes: string | null
}
export const nomeFornecedor = (f: Pick<Fornecedor, 'razao_social' | 'nome_fantasia'> | undefined) =>
  f ? (f.nome_fantasia ?? f.razao_social) : '—'
export interface Material {
  id: string; obra_id: string; ordem: number; descricao: string; unidade: string; quantidade: number
  cotacao_item_escolhido_id: string | null; justificativa_escolha: string | null; justificativa_poucas_cotacoes: string | null
}
export interface MaterialResumo { material_id: string; recebido: number }
export interface CotacaoItem { id: string; cotacao_id: string; material_id: string; preco_unitario: number }
export interface Cotacao {
  id: string; fornecedor_id: string; prazo_entrega_dias: number | null; condicao_pagamento: string | null
  cotacao_itens: CotacaoItem[]
}
export interface Frete {
  id: string; fornecedor_id: string; descricao: string | null; origem: string | null; destino: string | null
  valor: number; data_prevista: string | null
}
export interface Entrega { id: string; recebido_em: string; nota_fiscal: string | null; observacao: string | null }
export interface CompraRow { obra_id: string; status: CompraStatus; enviado_em: string | null; liberado_em: string | null }
export interface AnaliseCompra { pendencias: string[]; excecoes: number; total: number }

// ---------- Fase 3: Recebimento ----------
export type NfStatus = 'emitida' | 'no_portal' | 'quitada' | 'cancelada'
export type RetencaoTipo = 'iss' | 'inss' | 'irrf' | 'pis' | 'cofins' | 'csll' | 'outras'
export const RETENCOES: Record<RetencaoTipo, string> = {
  iss: 'ISS', inss: 'INSS', irrf: 'IRRF', pis: 'PIS', cofins: 'COFINS', csll: 'CSLL', outras: 'Outras',
}
export type AntecipStatus = 'pendente' | 'solicitada' | 'realizada' | 'dispensada'
export interface Recebivel {
  nf_id: string; obra_id: string; codigo: string; titulo: string; cliente_nome: string
  numero: string; emissao: string; valor_bruto: number; vencimento: string; status: NfStatus; portal_em: string | null
  ret_esperada: number; ret_aplicada: number | null; liquido_esperado: number
  situacao: 'quitada' | 'cancelada' | 'vencida' | 'a_vencer'; dias_para_vencer: number
  antecip_status: AntecipStatus | null; antecip_prazo: string | null; dias_para_antecipar: number | null; antecip_custo: number | null
  data_pagamento: string | null; valor_recebido: number | null; diferenca: number | null
}
export interface NfRetencao { nf_id: string; tipo: RetencaoTipo; valor_esperado: number; valor_aplicado: number | null }

// ---------- Fase 4: Terceiros e caixa de obra ----------
export type ContratoStatus = 'rascunho' | 'vigente' | 'encerrado' | 'rescindido'
export interface Terceiro {
  id: string; nome: string; documento: string | null; tipo: 'pf' | 'pj'; contato_nome: string | null
  telefone: string | null; email: string | null; chave_pix: string | null; cidade: string | null; uf: string | null; ativo: boolean
}
export interface Contrato {
  id: string; obra_id: string; terceiro_id: string; objeto: string; valor_global: number; adiantamento_max_pct: number
  vigencia_inicio: string; vigencia_fim: string; status: ContratoStatus; assinado_em: string | null
  terceiros?: { nome: string } | null
}
export interface ContratoCampo { id: string; terceiro: string; objeto: string; status: ContratoStatus; avanco: number; vigencia_fim: string }
export interface AvancoContrato { id: string; contrato_id: string; avanco_pct: number; data: string; observacao: string | null }
export interface PagamentoTerceiro {
  id: string; contrato_id: string; obra_id: string; tipo: 'adiantamento' | 'medicao'; valor: number; descricao: string
  status: 'solicitado' | 'aprovado' | 'pago' | 'cancelado'; solicitado_por: string | null; data_pagamento: string | null
  forma: string | null; comprovante: string | null; cancelado_motivo: string | null
}
export const CATEGORIAS_CAIXA = {
  alimentacao: 'Alimentação', hospedagem: 'Hospedagem', passagem: 'Passagem', ferramenta: 'Ferramenta',
  material_avulso: 'Material avulso', combustivel: 'Combustível', outros: 'Outros',
} as const
export type CategoriaCaixa = keyof typeof CATEGORIAS_CAIXA
export interface CaixaMov {
  id: string; obra_id: string; tipo: 'aporte' | 'despesa' | 'devolucao'; categoria: CategoriaCaixa | null; valor: number
  data: string; descricao: string; comprovante: string | null; justificativa: string | null
  status: 'lancada' | 'conferida' | 'glosada'; responsavel_id: string | null; registrado_por: string | null; motivo_glosa: string | null
}
export interface CustosObra {
  orcado_custo: number; orcado_preco: number; compras: number; frete: number; contratos: number; contratos_pago: number
  contratos_aprovado_a_pagar: number; caixa_gasto: number; caixa_saldo: number; comprometido: number; saldo_orcado: number
  locacoes?: number; locacoes_sem_diaria?: number; viagens?: number
  fornecedores_cobrado?: number; fornecedores_pago?: number; fornecedores_vencido?: number; fornecedores_excesso?: number
  margem_prevista: number | null
}

// ---------- Fase 5: Campo ----------
export interface Visita {
  id: string; obra_id: string; data: string; responsavel_id: string; observacoes: string | null
  status: 'aberta' | 'concluida'; resumo: string | null; concluida_em: string | null
}
export interface ObraFoto {
  id: string; obra_id: string; visita_id: string | null; caminho: string; ambiente: string | null; legenda: string | null
  tirada_em: string; descartada_em: string | null
}
export type Gravidade = 'ok' | 'atencao' | 'critico'
export interface ItemRelatorio { ambiente: string; observacao: string; gravidade?: Gravidade; foto_ids?: string[] }
export interface RelatorioFoto {
  id: string; obra_id: string; status: 'rascunho' | 'aprovado' | 'substituido'; origem: 'manual' | 'ia'; modelo: string | null
  resumo: string | null; itens: ItemRelatorio[]; editado_por: string | null; editado_em: string; aprovado_em: string | null
}
export interface Locacao {
  id: string; obra_id: string; obra_codigo: string; obra_titulo: string; locadora: string; descricao: string; quantidade: number
  retirada_em: string; devolucao_prevista: string; devolvida_em: string | null; condicao_devolucao: string | null
  status: 'ativa' | 'devolvida' | 'cancelada'; observacoes: string | null
  diaria: number | null; dias_uso: number; atrasada: boolean; dias_para_devolver: number | null; custo: number | null
}
export interface Viagem {
  id: string; obra_id: string; obra_codigo: string; obra_titulo: string; viajante_id: string; viajante_nome: string
  origem: string | null; destino_cidade: string; destino_uf: string; ida_em: string; volta_em: string; motivo: string
  passagem_estimada: number; hospedagem_diaria: number; alimentacao_diaria: number; estimado_total: number
  status: 'solicitada' | 'aprovada' | 'negada' | 'cancelada' | 'encerrada'; solicitado_por: string | null
  motivo_decisao: string | null; justificativa_excesso: string | null; real_total: number; a_conferir: number
}
export interface ViagemCusto {
  id: string; viagem_id: string; tipo: 'passagem' | 'hospedagem' | 'alimentacao' | 'outros'; valor: number; data: string
  descricao: string; comprovante: string | null; justificativa: string | null; status: 'lancada' | 'conferida' | 'glosada'
  lancado_por: string | null; motivo_glosa: string | null
}

// ---------- Fase 4b: Contas a pagar ----------
export const CATEGORIAS_GERAIS: Record<string, string> = {
  aluguel: 'Aluguel', energia_agua: 'Energia / água', telefone_internet: 'Telefone / internet', contabilidade: 'Contabilidade',
  software: 'Software / sistemas', veiculos: 'Veículos / combustível', impostos_taxas: 'Impostos e taxas', pessoal: 'Pessoal',
  marketing: 'Marketing', manutencao: 'Manutenção', seguros: 'Seguros', outros: 'Outros',
}
export interface Titulo {
  id: string; origem: 'material' | 'frete' | 'geral'; obra_id: string | null; fornecedor_id: string | null; beneficiario: string
  categoria: string | null; descricao: string; numero_documento: string | null; emissao: string; vencimento: string; valor: number
  parcela: number; parcelas: number; grupo_id: string; codigo_pagamento: string | null; antecipado: boolean; excede_liberado: boolean
  justificativa: string | null; status: 'lancado' | 'aprovado' | 'pago' | 'cancelado'; lancado_por: string | null; lancado_em: string
  aprovado_por: string | null; aprovado_em: string | null; cancelado_motivo: string | null
  obra_codigo: string | null; obra_titulo: string | null; fornecedor_nome: string | null
  situacao: 'paga' | 'cancelada' | 'vencida' | 'a_vencer'; dias_para_vencer: number
  data_pagamento: string | null; valor_pago: number | null; juros: number | null; multa: number | null; desconto: number | null
  pgto_forma: string | null; pgto_comprovante: string | null
}
export interface TituloEvento { id: string; titulo_id: string; por: string | null; em: string; tipo: string; texto: string }
export interface Compromisso {
  obra_id: string; obra_codigo: string; obra_titulo: string; fornecedor_id: string; fornecedor_nome: string; origem: 'material' | 'frete'
  liberado: number; recebido: number | null; titulado: number; pago: number; a_lancar: number; vencido: number
}
export interface SemanaPagar { inicio: string; fim: string; entradas: number; saidas: number; saldo: number; acumulado: number }
export interface PainelPagar {
  vencido_valor: number; vencido_qtd: number; sete_dias_valor: number; sete_dias_qtd: number
  a_aprovar_valor: number; a_aprovar_qtd: number; aprovado_valor: number; aprovado_qtd: number; em_aberto_valor: number
  antecipados_abertos: number; acima_liberado_abertos: number; pago_30d: number
  terceiros_solicitados_valor: number; terceiros_solicitados_qtd: number; terceiros_aprovados_valor: number; terceiros_aprovados_qtd: number
  adiante_saidas: number; adiante_entradas: number; semanas: SemanaPagar[]
}

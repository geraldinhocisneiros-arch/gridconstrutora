export const brl = (n: number | null | undefined) =>
  n == null ? '—' : n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })

export const dataBR = (d: string | null | undefined) => {
  if (!d) return '—'
  // datas "YYYY-MM-DD" não podem passar por new Date() sem fuso (evita voltar 1 dia)
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(d)
  return m ? `${m[3]}/${m[2]}/${m[1]}` : new Date(d).toLocaleDateString('pt-BR')
}
export const dataHoraBR = (d: string) =>
  new Date(d).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })

export const hojeISO = () => {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

export function textoPrazo(dias: number | null): string {
  if (dias == null) return ''
  if (dias < 0) return `${-dias} dia(s) de atraso`
  if (dias === 0) return 'vence hoje'
  return `${dias} dia(s) para iniciar`
}

/**
 * Lê valor em reais digitado pelo usuário, aceitando "1.234,50", "1234,50" e "1234.50".
 * Nunca remove ponto decimal por engano: "1250.50" é 1250,50 (e não 125.050).
 * "1.234" ou "1.234.567" (grupos de 3 dígitos) são tratados como separador de milhar.
 */
export function dinheiro(v: string): number {
  let s = String(v).replace(/R\$|\s/g, '')
  if (!s) return 0
  if (s.includes(',')) s = s.replace(/\./g, '').replace(',', '.')
  else if (/^\d{1,3}(\.\d{3})+$/.test(s)) s = s.replace(/\./g, '')
  const n = Number(s)
  return Number.isFinite(n) ? n : 0
}

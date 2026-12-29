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

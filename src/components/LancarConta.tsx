import { useState } from 'react'
import { useAuth } from '../auth'
import { rpc, msgErro } from '../lib/supabase'
import { brl, dinheiro, hojeISO } from '../lib/format'
import { CATEGORIAS_GERAIS, type Compromisso } from '../lib/types'
import { Campo } from './ui'

/**
 * Formulário único para lançar conta a pagar: despesa geral (sem obra) ou material/frete de uma obra.
 * As travas de verdade estão no banco; aqui só avisamos antes, para o erro não ser surpresa.
 */
export default function LancarConta({ obraId, compromissos, aoLancar, setErro }: {
  obraId?: string; compromissos?: Compromisso[]; aoLancar: () => Promise<void>; setErro: (m: string | null) => void
}) {
  const { perfil } = useAuth()
  const dir = perfil?.papel === 'diretoria'
  const geral = !obraId
  const vazio = {
    comp: '', categoria: 'aluguel', favorecido: '', descricao: '', doc: '', emissao: hojeISO(), venc: '', valor: '',
    parcelas: '1', modo: 'dividir', intervalo: 'mensal', dias: '30', codigo: '', just: '',
  }
  const [f, setF] = useState(vazio)
  const [busy, setBusy] = useState(false)
  const c = compromissos?.find((x) => `${x.fornecedor_id}|${x.origem}` === f.comp)
  const n = Math.max(1, Math.min(36, Math.round(dinheiro(f.parcelas)) || 1))
  const valor = dinheiro(f.valor)
  const total = f.modo === 'repetir' ? valor * n : valor
  const acimaLib = !!c && c.titulado + total > c.liberado + 0.005
  const acimaRec = !!c && c.recebido != null && c.titulado + total > c.recebido + 0.005
  const precisaJust = acimaLib || acimaRec

  async function enviar(e: React.FormEvent) {
    e.preventDefault()
    setErro(null); setBusy(true)
    try {
      await rpc('lancar_titulo', {
        p_origem: geral ? 'geral' : c?.origem, p_obra: obraId ?? null, p_fornecedor: geral ? null : c?.fornecedor_id,
        p_beneficiario: geral ? f.favorecido.trim() : null, p_categoria: geral ? f.categoria : null,
        p_descricao: f.descricao.trim(), p_numero_doc: f.doc.trim() || null, p_emissao: f.emissao, p_vencimento: f.venc,
        p_valor: valor, p_parcelas: n, p_modo: f.modo, p_mensal: f.intervalo === 'mensal', p_intervalo_dias: Math.round(dinheiro(f.dias)) || 30,
        p_codigo: f.codigo.trim() || null, p_justificativa: f.just.trim() || null,
      })
      setF(vazio)
      await aoLancar()
    } catch (er) { setErro(msgErro(er)) } finally { setBusy(false) }
  }

  return (
    <form className="form-nf" onSubmit={(e) => void enviar(e)}>
      <h4>{geral ? 'Nova despesa geral da empresa' : 'Lançar conta de fornecedor'}</h4>
      <div className="grade2">
        {geral ? (
          <>
            <Campo label="Categoria"><select value={f.categoria} onChange={(e) => setF({ ...f, categoria: e.target.value })}>
              {Object.entries(CATEGORIAS_GERAIS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Campo>
            <Campo label="Favorecido (quem recebe)"><input required minLength={3} value={f.favorecido} onChange={(e) => setF({ ...f, favorecido: e.target.value })} /></Campo>
          </>
        ) : (
          <Campo label="Fornecedor / tipo" dica="Só aparecem fornecedores com compra liberada ou frete contratado nesta obra.">
            <select required value={f.comp} onChange={(e) => setF({ ...f, comp: e.target.value })}>
              <option value="">Selecione…</option>
              {(compromissos ?? []).map((x) => <option key={`${x.fornecedor_id}|${x.origem}`} value={`${x.fornecedor_id}|${x.origem}`}>{x.fornecedor_nome} — {x.origem === 'material' ? 'material' : 'frete'}</option>)}
            </select>
          </Campo>
        )}
        <Campo label={geral ? 'Nº do documento (opcional)' : 'Nº da nota fiscal / documento'}><input required={!geral} value={f.doc} onChange={(e) => setF({ ...f, doc: e.target.value })} /></Campo>
        <Campo label="Descrição"><input required minLength={5} value={f.descricao} onChange={(e) => setF({ ...f, descricao: e.target.value })} /></Campo>
        <Campo label="Emissão"><input type="date" required max={hojeISO()} value={f.emissao} onChange={(e) => setF({ ...f, emissao: e.target.value })} /></Campo>
        <Campo label="1º vencimento"><input type="date" required min={f.emissao} value={f.venc} onChange={(e) => setF({ ...f, venc: e.target.value })} /></Campo>
        <Campo label={f.modo === 'repetir' && n > 1 ? 'Valor de cada parcela (R$)' : 'Valor (R$)'}><input required inputMode="decimal" value={f.valor} onChange={(e) => setF({ ...f, valor: e.target.value })} /></Campo>
        <Campo label="Parcelas"><input inputMode="numeric" value={f.parcelas} onChange={(e) => setF({ ...f, parcelas: e.target.value })} /></Campo>
        {n > 1 && (
          <>
            <Campo label="Como parcelar"><select value={f.modo} onChange={(e) => setF({ ...f, modo: e.target.value })}>
              <option value="dividir">Dividir o valor total em {n} parcelas</option>
              <option value="repetir">Repetir o valor em cada parcela (ex.: aluguel)</option></select></Campo>
            <Campo label="Intervalo"><select value={f.intervalo} onChange={(e) => setF({ ...f, intervalo: e.target.value })}>
              <option value="mensal">Mensal (mesmo dia)</option><option value="dias">A cada N dias (ex.: 28/56/84)</option></select></Campo>
            {f.intervalo === 'dias' && <Campo label="Dias entre parcelas"><input inputMode="numeric" value={f.dias} onChange={(e) => setF({ ...f, dias: e.target.value })} /></Campo>}
          </>
        )}
        <Campo label="Linha digitável / chave PIX (opcional)"><input value={f.codigo} onChange={(e) => setF({ ...f, codigo: e.target.value })} /></Campo>
      </div>
      {valor > 0 && n > 1 && <p className="muted">{n} parcelas · total {brl(total)}{f.modo === 'dividir' ? ` (≈ ${brl(total / n)} cada)` : ''}</p>}
      {c && (
        <p className="muted">
          Liberado {brl(c.liberado)}{c.recebido != null ? ` · recebido e conferido ${brl(c.recebido)}` : ''} · já cobrado {brl(c.titulado)} · ainda cobrável {brl(Math.max(c.a_lancar, 0))}
        </p>
      )}
      {acimaLib && <p className="estouro">Passa do valor liberado: {dir ? 'como Diretoria você pode lançar, com justificativa.' : 'só a Diretoria pode lançar acima do liberado.'}</p>}
      {!acimaLib && acimaRec && <p className="estouro">Passa do que já foi recebido e conferido na obra: só como pagamento antecipado, com justificativa.</p>}
      {precisaJust && <Campo label="Justificativa" dica="Mínimo 10 caracteres. Fica visível na conta e no histórico."><input required minLength={10} value={f.just} onChange={(e) => setF({ ...f, just: e.target.value })} /></Campo>}
      <button className="btn primary" disabled={busy}>{busy ? 'Lançando…' : 'Lançar'}</button>
    </form>
  )
}

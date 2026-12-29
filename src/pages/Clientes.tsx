import { useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import type { Cliente } from '../lib/types'
import { Campo, Erro } from '../components/ui'

const vazio = { razao_social: '', nome_fantasia: '', cnpj: '', contato_nome: '', contato_email: '', contato_telefone: '', prazo_pagamento_dias: 60, observacoes: '' }

export default function Clientes() {
  const { pode } = useAuth()
  const [lista, setLista] = useState<Cliente[]>([])
  const [f, setF] = useState(vazio)
  const [erro, setErro] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const podeEditar = pode('comercial', 'financeiro')

  const carregar = () => supabase.from('clientes').select('*').order('razao_social').then(({ data, error }) => {
    if (error) setErro(msgErro(error)); else setLista((data ?? []) as Cliente[])
  })
  useEffect(() => { void carregar() }, [])

  async function salvar(e: React.FormEvent) {
    e.preventDefault()
    setErro(null); setBusy(true)
    const { error } = await supabase.from('clientes').insert({
      razao_social: f.razao_social.trim(), nome_fantasia: f.nome_fantasia.trim() || null,
      cnpj: f.cnpj.replace(/\D/g, '') || null, contato_nome: f.contato_nome.trim() || null,
      contato_email: f.contato_email.trim() || null, contato_telefone: f.contato_telefone.trim() || null,
      prazo_pagamento_dias: Number(f.prazo_pagamento_dias), observacoes: f.observacoes.trim() || null,
    })
    setBusy(false)
    if (error) return setErro(error.code === '23505' ? 'Já existe um cliente com esse CNPJ.' : msgErro(error))
    setF(vazio); void carregar()
  }
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value })

  return (
    <section>
      <h1>Clientes</h1>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="duas-colunas">
        <div className="card">
          <table>
            <thead><tr><th>Cliente</th><th>CNPJ</th><th>Contato</th><th>Prazo pgto</th></tr></thead>
            <tbody>
              {lista.map((c) => (
                <tr key={c.id}>
                  <td><strong>{c.nome_fantasia ?? c.razao_social}</strong>{c.nome_fantasia && <small className="muted"><br />{c.razao_social}</small>}</td>
                  <td>{c.cnpj ?? '—'}</td>
                  <td>{c.contato_nome ?? '—'}<small className="muted"><br />{c.contato_email ?? ''} {c.contato_telefone ?? ''}</small></td>
                  <td>{c.prazo_pagamento_dias} dias</td>
                </tr>
              ))}
              {lista.length === 0 && <tr><td colSpan={4} className="muted">Nenhum cliente cadastrado.</td></tr>}
            </tbody>
          </table>
        </div>
        {podeEditar && (
          <form className="card" onSubmit={salvar}>
            <h3>Novo cliente</h3>
            <Campo label="Razão social"><input required value={f.razao_social} onChange={set('razao_social')} /></Campo>
            <Campo label="Nome fantasia"><input value={f.nome_fantasia} onChange={set('nome_fantasia')} /></Campo>
            <Campo label="CNPJ"><input value={f.cnpj} onChange={set('cnpj')} /></Campo>
            <Campo label="Contato"><input value={f.contato_nome} onChange={set('contato_nome')} /></Campo>
            <div className="grade2">
              <Campo label="E-mail"><input type="email" value={f.contato_email} onChange={set('contato_email')} /></Campo>
              <Campo label="Telefone"><input value={f.contato_telefone} onChange={set('contato_telefone')} /></Campo>
            </div>
            <Campo label="Prazo de pagamento (dias)"><input type="number" min={1} value={f.prazo_pagamento_dias} onChange={set('prazo_pagamento_dias')} /></Campo>
            <Campo label="Observações"><textarea rows={2} value={f.observacoes} onChange={set('observacoes')} /></Campo>
            <button className="btn primary" disabled={busy}>Cadastrar</button>
          </form>
        )}
      </div>
    </section>
  )
}

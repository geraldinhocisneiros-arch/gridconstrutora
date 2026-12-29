import { useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import type { Fornecedor } from '../lib/types'
import { Campo, Erro } from '../components/ui'

const vazio = { razao_social: '', nome_fantasia: '', cnpj: '', tipo: 'material', contato_nome: '', telefone: '', email: '', cidade: '', uf: '' }
const TIPOS = { material: 'Material', frete: 'Frete / transporte', ambos: 'Material e frete' } as const

export default function Fornecedores() {
  const { pode } = useAuth()
  const [lista, setLista] = useState<Fornecedor[]>([])
  const [f, setF] = useState(vazio)
  const [erro, setErro] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const podeEditar = pode('compras')

  const carregar = () => supabase.from('fornecedores').select('*').order('razao_social').then(({ data, error }) => {
    if (error) setErro(msgErro(error)); else setLista((data ?? []) as Fornecedor[])
  })
  useEffect(() => { void carregar() }, [])

  async function salvar(e: React.FormEvent) {
    e.preventDefault()
    setErro(null); setBusy(true)
    const { error } = await supabase.from('fornecedores').insert({
      razao_social: f.razao_social.trim(), nome_fantasia: f.nome_fantasia.trim() || null, cnpj: f.cnpj.replace(/\D/g, '') || null,
      tipo: f.tipo, contato_nome: f.contato_nome.trim() || null, telefone: f.telefone.trim() || null, email: f.email.trim() || null,
      cidade: f.cidade.trim() || null, uf: f.uf.trim().toUpperCase() || null,
    })
    setBusy(false)
    if (error) return setErro(error.code === '23505' ? 'Já existe um fornecedor com esse CNPJ.' : msgErro(error))
    setF(vazio); void carregar()
  }
  async function alternar(x: Fornecedor) {
    const { error } = await supabase.from('fornecedores').update({ ativo: !x.ativo }).eq('id', x.id)
    if (error) setErro(msgErro(error))
    void carregar()
  }
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setF({ ...f, [k]: e.target.value })

  return (
    <section>
      <h1>Fornecedores</h1>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="duas-colunas">
        <div className="card">
          <table>
            <thead><tr><th>Fornecedor</th><th>Tipo</th><th>Contato</th><th>Local</th><th>Ativo</th></tr></thead>
            <tbody>
              {lista.map((x) => (
                <tr key={x.id} className={!x.ativo ? 'inativo' : ''}>
                  <td><strong>{x.nome_fantasia ?? x.razao_social}</strong>{x.nome_fantasia && <small className="muted"><br />{x.razao_social}</small>}</td>
                  <td>{TIPOS[x.tipo]}</td>
                  <td>{x.contato_nome ?? '—'}<small className="muted"><br />{x.telefone ?? ''} {x.email ?? ''}</small></td>
                  <td>{[x.cidade, x.uf].filter(Boolean).join('/') || '—'}</td>
                  <td>{podeEditar ? <input type="checkbox" checked={x.ativo} onChange={() => alternar(x)} /> : (x.ativo ? 'sim' : 'não')}</td>
                </tr>
              ))}
              {lista.length === 0 && <tr><td colSpan={5} className="muted">Nenhum fornecedor cadastrado.</td></tr>}
            </tbody>
          </table>
        </div>
        {podeEditar && (
          <form className="card" onSubmit={salvar}>
            <h3>Novo fornecedor</h3>
            <Campo label="Razão social"><input required value={f.razao_social} onChange={set('razao_social')} /></Campo>
            <Campo label="Nome fantasia"><input value={f.nome_fantasia} onChange={set('nome_fantasia')} /></Campo>
            <div className="grade2">
              <Campo label="CNPJ"><input value={f.cnpj} onChange={set('cnpj')} /></Campo>
              <Campo label="Tipo"><select value={f.tipo} onChange={set('tipo')}>
                {(Object.keys(TIPOS) as (keyof typeof TIPOS)[]).map((k) => <option key={k} value={k}>{TIPOS[k]}</option>)}
              </select></Campo>
            </div>
            <Campo label="Contato"><input value={f.contato_nome} onChange={set('contato_nome')} /></Campo>
            <div className="grade2">
              <Campo label="Telefone"><input value={f.telefone} onChange={set('telefone')} /></Campo>
              <Campo label="E-mail"><input type="email" value={f.email} onChange={set('email')} /></Campo>
            </div>
            <div className="grade2">
              <Campo label="Cidade"><input value={f.cidade} onChange={set('cidade')} /></Campo>
              <Campo label="UF"><input maxLength={2} value={f.uf} onChange={set('uf')} /></Campo>
            </div>
            <button className="btn primary" disabled={busy}>Cadastrar</button>
          </form>
        )}
      </div>
    </section>
  )
}

import { useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import type { Terceiro } from '../lib/types'
import { Campo, Erro } from '../components/ui'

const vazio = { nome: '', documento: '', tipo: 'pj', contato_nome: '', telefone: '', email: '', chave_pix: '', cidade: '', uf: '' }

export default function Terceiros() {
  const { pode } = useAuth()
  const [lista, setLista] = useState<Terceiro[]>([])
  const [f, setF] = useState(vazio)
  const [erro, setErro] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const podeEditar = pode('financeiro')

  const carregar = () => supabase.from('terceiros').select('*').order('nome').then(({ data, error }) => {
    if (error) setErro(msgErro(error)); else setLista((data ?? []) as Terceiro[])
  })
  useEffect(() => { void carregar() }, [])

  async function salvar(e: React.FormEvent) {
    e.preventDefault(); setErro(null); setBusy(true)
    const { error } = await supabase.from('terceiros').insert({
      nome: f.nome.trim(), documento: f.documento.replace(/\D/g, '') || null, tipo: f.tipo, contato_nome: f.contato_nome.trim() || null,
      telefone: f.telefone.trim() || null, email: f.email.trim() || null, chave_pix: f.chave_pix.trim() || null,
      cidade: f.cidade.trim() || null, uf: f.uf.trim().toUpperCase() || null,
    })
    setBusy(false)
    if (error) return setErro(error.code === '23505' ? 'Já existe um terceiro com esse CPF/CNPJ.' : msgErro(error))
    setF(vazio); void carregar()
  }
  async function alternar(x: Terceiro) {
    const { error } = await supabase.from('terceiros').update({ ativo: !x.ativo }).eq('id', x.id)
    if (error) setErro(msgErro(error)); void carregar()
  }
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setF({ ...f, [k]: e.target.value })

  return (
    <section>
      <h1>Terceiros</h1>
      <p className="muted">Empreiteiros e prestadores de mão de obra. Os contratos e pagamentos ficam dentro de cada obra.</p>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="duas-colunas">
        <div className="card"><div className="tabela-rolavel">
          <table>
            <thead><tr><th>Nome</th><th>Documento</th><th>Contato</th><th>PIX</th><th>Ativo</th></tr></thead>
            <tbody>
              {lista.map((x) => (
                <tr key={x.id} className={!x.ativo ? 'inativo' : ''}>
                  <td><strong>{x.nome}</strong><small className="muted"><br />{x.tipo === 'pf' ? 'Pessoa física' : 'Empresa'}{x.cidade ? ` · ${x.cidade}/${x.uf ?? ''}` : ''}</small></td>
                  <td>{x.documento ?? '—'}</td>
                  <td>{x.contato_nome ?? '—'}<small className="muted"><br />{x.telefone ?? ''} {x.email ?? ''}</small></td>
                  <td>{x.chave_pix ?? '—'}</td>
                  <td>{podeEditar ? <input type="checkbox" checked={x.ativo} onChange={() => alternar(x)} /> : (x.ativo ? 'sim' : 'não')}</td>
                </tr>
              ))}
              {lista.length === 0 && <tr><td colSpan={5} className="muted">Nenhum terceiro cadastrado.</td></tr>}
            </tbody>
          </table>
        </div></div>
        {podeEditar && (
          <form className="card" onSubmit={salvar}>
            <h3>Novo terceiro</h3>
            <Campo label="Nome / razão social"><input required value={f.nome} onChange={set('nome')} /></Campo>
            <div className="grade2">
              <Campo label="CPF / CNPJ"><input value={f.documento} onChange={set('documento')} /></Campo>
              <Campo label="Tipo"><select value={f.tipo} onChange={set('tipo')}><option value="pj">Empresa</option><option value="pf">Pessoa física</option></select></Campo>
            </div>
            <Campo label="Contato"><input value={f.contato_nome} onChange={set('contato_nome')} /></Campo>
            <div className="grade2">
              <Campo label="Telefone"><input value={f.telefone} onChange={set('telefone')} /></Campo>
              <Campo label="E-mail"><input type="email" value={f.email} onChange={set('email')} /></Campo>
            </div>
            <Campo label="Chave PIX"><input value={f.chave_pix} onChange={set('chave_pix')} /></Campo>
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

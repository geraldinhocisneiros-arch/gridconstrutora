import { useEffect, useState } from 'react'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import { PAPEIS, type Papel, type Perfil } from '../lib/types'
import { Erro } from '../components/ui'

export default function Equipe() {
  const { perfil: eu } = useAuth()
  const [lista, setLista] = useState<Perfil[]>([])
  const [erro, setErro] = useState<string | null>(null)

  const carregar = () => supabase.from('perfis').select('id,nome,papel,ativo').order('ativo').order('nome').then(({ data, error }) => {
    if (error) setErro(msgErro(error)); else setLista((data ?? []) as Perfil[])
  })
  useEffect(() => { void carregar() }, [])

  async function salvar(p: Perfil, patch: Partial<Perfil>) {
    setErro(null)
    const { error } = await supabase.from('perfis').update(patch).eq('id', p.id)
    if (error) setErro(msgErro(error))
    void carregar()
  }

  return (
    <section>
      <h1>Equipe e permissões</h1>
      <p className="muted">Quem pede acesso entra <strong>inativo</strong>. Ative e escolha o perfil. Campo e Compras não enxergam preço, custo nem margem.</p>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <div className="card">
        <table>
          <thead><tr><th>Nome</th><th>Perfil</th><th>Ativo</th></tr></thead>
          <tbody>
            {lista.map((p) => {
              const sou = p.id === eu?.id
              return (
                <tr key={p.id} className={!p.ativo ? 'inativo' : ''}>
                  <td>{p.nome}{sou && <small className="muted"> (você)</small>}</td>
                  <td>
                    <select value={p.papel} disabled={sou} onChange={(e) => salvar(p, { papel: e.target.value as Papel })}>
                      {(Object.keys(PAPEIS) as Papel[]).map((k) => <option key={k} value={k}>{PAPEIS[k]}</option>)}
                    </select>
                  </td>
                  <td><input type="checkbox" checked={p.ativo} disabled={sou} onChange={(e) => salvar(p, { ativo: e.target.checked })} /></td>
                </tr>
              )
            })}
          </tbody>
        </table>
      </div>
    </section>
  )
}

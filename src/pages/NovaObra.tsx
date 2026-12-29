import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { useAuth } from '../auth'
import { supabase, msgErro } from '../lib/supabase'
import type { Cliente } from '../lib/types'
import { Campo, Erro } from '../components/ui'

export default function NovaObra() {
  const { pode } = useAuth()
  const nav = useNavigate()
  const [clientes, setClientes] = useState<Cliente[]>([])
  const [f, setF] = useState({ cliente_id: '', titulo: '', loja: '', endereco: '', cidade: '', uf: '', origem: 'email', solicitacao_texto: '' })
  const [erro, setErro] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value })

  useEffect(() => {
    supabase.from('clientes').select('*').order('razao_social').then(({ data }) => setClientes((data ?? []) as Cliente[]))
  }, [])

  if (!pode('comercial')) return <p>Seu perfil não pode criar solicitações.</p>

  async function salvar(e: React.FormEvent) {
    e.preventDefault()
    setErro(null); setBusy(true)
    const { data, error } = await supabase.from('obras').insert({
      cliente_id: f.cliente_id, titulo: f.titulo.trim(), loja: f.loja.trim() || null, endereco: f.endereco.trim() || null,
      cidade: f.cidade.trim() || null, uf: f.uf.trim().toUpperCase() || null, origem: f.origem,
      solicitacao_texto: f.solicitacao_texto.trim() || null,
    }).select('id').single()
    setBusy(false)
    if (error) return setErro(msgErro(error))
    nav(`/obras/${data.id}`)
  }

  return (
    <section className="estreita">
      <h1>Nova solicitação de orçamento</h1>
      <Erro msg={erro} onClose={() => setErro(null)} />
      <form className="card" onSubmit={salvar}>
        <Campo label="Cliente" dica={clientes.length === 0 ? undefined : undefined}>
          <select required value={f.cliente_id} onChange={set('cliente_id')}>
            <option value="">Selecione…</option>
            {clientes.map((c) => <option key={c.id} value={c.id}>{c.nome_fantasia ?? c.razao_social}</option>)}
          </select>
        </Campo>
        {clientes.length === 0 && <p className="muted">Nenhum cliente cadastrado. <Link to="/clientes">Cadastre o primeiro cliente</Link>.</p>}
        <Campo label="Título da obra"><input required placeholder="Ex.: Reforma da fachada — Loja Centro" value={f.titulo} onChange={set('titulo')} /></Campo>
        <div className="grade2">
          <Campo label="Loja / unidade"><input value={f.loja} onChange={set('loja')} /></Campo>
          <Campo label="Como chegou"><select value={f.origem} onChange={set('origem')}>
            <option value="email">E-mail</option><option value="whatsapp">WhatsApp</option>
            <option value="telefone">Telefone</option><option value="outro">Outro</option>
          </select></Campo>
        </div>
        <Campo label="Endereço"><input value={f.endereco} onChange={set('endereco')} /></Campo>
        <div className="grade2">
          <Campo label="Cidade"><input value={f.cidade} onChange={set('cidade')} /></Campo>
          <Campo label="UF" dica="Define ISS e se a obra é fora do estado"><input maxLength={2} value={f.uf} onChange={set('uf')} /></Campo>
        </div>
        <Campo label="Texto da solicitação" dica="Cole aqui o e-mail ou mensagem do cliente">
          <textarea rows={6} value={f.solicitacao_texto} onChange={set('solicitacao_texto')} />
        </Campo>
        <button className="btn primary" disabled={busy}>Criar solicitação</button>
      </form>
    </section>
  )
}

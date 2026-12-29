import { useState } from 'react'
import { supabase, msgErro } from '../lib/supabase'
import { Campo, Erro } from '../components/ui'

export default function Login() {
  const [modo, setModo] = useState<'entrar' | 'criar'>('entrar')
  const [nome, setNome] = useState('')
  const [email, setEmail] = useState('')
  const [senha, setSenha] = useState('')
  const [erro, setErro] = useState<string | null>(null)
  const [info, setInfo] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  async function enviar(e: React.FormEvent) {
    e.preventDefault()
    setErro(null); setInfo(null); setBusy(true)
    try {
      if (modo === 'entrar') {
        const { error } = await supabase.auth.signInWithPassword({ email, password: senha })
        if (error) throw error
      } else {
        const { data, error } = await supabase.auth.signUp({ email, password: senha, options: { data: { nome } } })
        if (error) throw error
        if (!data.session) setInfo('Conta criada. Confirme o e-mail (se solicitado) e aguarde a diretoria ativar seu acesso.')
      }
    } catch (e) { setErro(msgErro(e)) } finally { setBusy(false) }
  }

  return (
    <div className="centro">
      <form className="card login" onSubmit={enviar}>
        <h1>▦ Grid Construtora</h1>
        <p className="muted">{modo === 'entrar' ? 'Acesse o sistema de obras' : 'Solicitar acesso'}</p>
        <Erro msg={erro} onClose={() => setErro(null)} />
        {info && <div className="alert info">{info}</div>}
        {modo === 'criar' && <Campo label="Nome"><input required value={nome} onChange={(e) => setNome(e.target.value)} /></Campo>}
        <Campo label="E-mail"><input type="email" required autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} /></Campo>
        <Campo label="Senha"><input type="password" required minLength={6} autoComplete={modo === 'entrar' ? 'current-password' : 'new-password'} value={senha} onChange={(e) => setSenha(e.target.value)} /></Campo>
        <button className="btn primary" disabled={busy}>{modo === 'entrar' ? 'Entrar' : 'Solicitar acesso'}</button>
        <button type="button" className="link" onClick={() => setModo(modo === 'entrar' ? 'criar' : 'entrar')}>
          {modo === 'entrar' ? 'Primeiro acesso? Solicitar conta' : 'Já tenho conta'}
        </button>
      </form>
    </div>
  )
}

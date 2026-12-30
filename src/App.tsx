import { NavLink, Navigate, Route, Routes } from 'react-router-dom'
import { useAuth } from './auth'
import { configurado } from './lib/supabase'
import { PAPEIS } from './lib/types'
import Login from './pages/Login'
import Painel from './pages/Painel'
import NovaObra from './pages/NovaObra'
import ObraDetalhe from './pages/ObraDetalhe'
import Clientes from './pages/Clientes'
import Equipe from './pages/Equipe'
import Fornecedores from './pages/Fornecedores'
import Recebiveis from './pages/Recebiveis'
import Terceiros from './pages/Terceiros'
import EmCampo from './pages/EmCampo'
import Pagar from './pages/Pagar'

export default function App() {
  const { session, perfil, carregando, pode, sair } = useAuth()

  if (!configurado) {
    return (
      <div className="centro"><div className="card">
        <h2>Configuração pendente</h2>
        <p>Defina <code>VITE_SUPABASE_URL</code> e <code>VITE_SUPABASE_ANON_KEY</code> (veja <code>.env.example</code> e o README).</p>
      </div></div>
    )
  }
  if (carregando) return <div className="centro"><p>Carregando…</p></div>
  if (!session) return <Login />
  if (!perfil?.ativo) {
    return (
      <div className="centro"><div className="card">
        <h2>Aguardando ativação</h2>
        <p>Seu acesso foi criado, mas a diretoria ainda precisa ativar sua conta e definir o seu perfil.</p>
        <button className="btn" onClick={sair}>Sair</button>
      </div></div>
    )
  }

  return (
    <div className="app">
      <header className="topo">
        <strong className="marca">▦ Grid Construtora</strong>
        <nav>
          <NavLink to="/" end>Obras</NavLink>
          <NavLink to="/clientes">Clientes</NavLink>
          {pode('compras', 'financeiro') && <NavLink to="/fornecedores">Fornecedores</NavLink>}
          {pode('financeiro') && <NavLink to="/pagar">A pagar</NavLink>}
          {pode('financeiro', 'comercial') && <NavLink to="/terceiros">Terceiros</NavLink>}
          <NavLink to="/em-campo">Em campo</NavLink>
          {pode('financeiro', 'comercial') && <NavLink to="/recebiveis">Recebíveis</NavLink>}
          {pode() && <NavLink to="/equipe">Equipe</NavLink>}
        </nav>
        <div className="usuario">
          <span>{perfil.nome} · {PAPEIS[perfil.papel]}</span>
          <button className="link" onClick={sair}>sair</button>
        </div>
      </header>
      <main>
        <Routes>
          <Route path="/" element={<Painel />} />
          <Route path="/obras/nova" element={<NovaObra />} />
          <Route path="/obras/:id" element={<ObraDetalhe />} />
          <Route path="/clientes" element={<Clientes />} />
          <Route path="/fornecedores" element={pode('compras', 'financeiro') ? <Fornecedores /> : <Navigate to="/" replace />} />
          <Route path="/em-campo" element={<EmCampo />} />
          <Route path="/pagar" element={pode('financeiro') ? <Pagar /> : <Navigate to="/" replace />} />
          <Route path="/terceiros" element={pode('financeiro', 'comercial') ? <Terceiros /> : <Navigate to="/" replace />} />
          <Route path="/recebiveis" element={pode('financeiro', 'comercial') ? <Recebiveis /> : <Navigate to="/" replace />} />
          <Route path="/equipe" element={pode() ? <Equipe /> : <Navigate to="/" replace />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </main>
    </div>
  )
}

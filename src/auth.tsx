import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { supabase } from './lib/supabase'
import type { Papel, Perfil } from './lib/types'

interface AuthState {
  session: Session | null
  perfil: Perfil | null
  carregando: boolean
  /** true se o usuário está ativo e é diretoria ou tem um dos papéis informados */
  pode: (...papeis: Papel[]) => boolean
  sair: () => Promise<void>
}
const Ctx = createContext<AuthState | null>(null)

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [perfil, setPerfil] = useState<Perfil | null>(null)
  const [carregando, setCarregando] = useState(true)

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session)
      if (!data.session) setCarregando(false)
    })
    const { data } = supabase.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => data.subscription.unsubscribe()
  }, [])

  const uid = session?.user.id
  useEffect(() => {
    if (!uid) { setPerfil(null); return }
    setCarregando(true)
    supabase.from('perfis').select('id,nome,papel,ativo').eq('id', uid).maybeSingle()
      .then(({ data }) => { setPerfil(data as Perfil | null); setCarregando(false) })
  }, [uid])

  const pode = (...papeis: Papel[]) =>
    Boolean(perfil?.ativo && (perfil.papel === 'diretoria' || papeis.includes(perfil.papel)))

  return (
    <Ctx.Provider value={{ session, perfil, carregando, pode, sair: async () => { await supabase.auth.signOut() } }}>
      {children}
    </Ctx.Provider>
  )
}

export function useAuth(): AuthState {
  const c = useContext(Ctx)
  if (!c) throw new Error('useAuth fora do AuthProvider')
  return c
}

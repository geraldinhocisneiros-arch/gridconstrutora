import { useState, type ReactNode } from 'react'
import { ETAPAS, type EtapaObra } from '../lib/types'

export function Erro({ msg, onClose }: { msg: string | null; onClose?: () => void }) {
  if (!msg) return null
  return (
    <div className="alert erro" role="alert">
      <span>{msg}</span>
      {onClose && <button className="link" onClick={onClose}>fechar</button>}
    </div>
  )
}

export function BadgeEtapa({ etapa }: { etapa: EtapaObra }) {
  return <span className={`badge etapa-${etapa}`}>{ETAPAS[etapa].label}</span>
}

export function Campo({ label, children, dica }: { label: string; children: ReactNode; dica?: string }) {
  return (
    <label className="campo">
      <span>{label}</span>
      {children}
      {dica && <small>{dica}</small>}
    </label>
  )
}

/** Botão que abre um campo de texto (justificativa/observação) antes de confirmar. */
export function AcaoComTexto(props: {
  rotulo: string; placeholder: string; confirmar?: string; minimo?: number; perigo?: boolean
  onConfirmar: (texto: string) => Promise<void> | void
}) {
  const [aberto, setAberto] = useState(false)
  const [texto, setTexto] = useState('')
  const [busy, setBusy] = useState(false)
  const min = props.minimo ?? 0
  if (!aberto) {
    return <button className={`btn ${props.perigo ? 'perigo' : ''}`} onClick={() => setAberto(true)}>{props.rotulo}</button>
  }
  return (
    <div className="acao-texto">
      <textarea rows={2} autoFocus placeholder={props.placeholder} value={texto} onChange={(e) => setTexto(e.target.value)} />
      <div className="linha">
        <button
          className={`btn ${props.perigo ? 'perigo' : 'primary'}`}
          disabled={busy || texto.trim().length < min}
          onClick={async () => {
            setBusy(true)
            try { await props.onConfirmar(texto.trim()); setAberto(false); setTexto('') } finally { setBusy(false) }
          }}
        >{props.confirmar ?? 'Confirmar'}</button>
        <button className="btn" onClick={() => { setAberto(false); setTexto('') }}>Cancelar</button>
        {min > 0 && <small>mín. {min} caracteres</small>}
      </div>
    </div>
  )
}

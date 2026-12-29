// Fila de fotos sem sinal: a foto fica guardada no aparelho (IndexedDB) e sobe quando a conexão voltar.
// Só fotos usam fila. Lançamentos com regra de negócio (saldo, limites, aprovações) exigem estar online.
const BANCO = 'grid-offline'
const LOJA = 'fotos'

export interface FotoPendente {
  id: string; obraId: string; visitaId: string | null; caminho: string; blob: Blob
  ambiente: string; legenda: string; tiradaEm: string; erro?: string
}

function abrir(): Promise<IDBDatabase> {
  return new Promise((ok, falha) => {
    const r = indexedDB.open(BANCO, 1)
    r.onupgradeneeded = () => { r.result.createObjectStore(LOJA, { keyPath: 'id' }) }
    r.onsuccess = () => ok(r.result)
    r.onerror = () => falha(r.error ?? new Error('Armazenamento local indisponível.'))
  })
}
async function tx<T>(modo: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const db = await abrir()
  return new Promise((ok, falha) => {
    const t = db.transaction(LOJA, modo)
    const req = fn(t.objectStore(LOJA))
    t.oncomplete = () => { db.close(); ok(req.result) }
    t.onerror = () => { db.close(); falha(t.error ?? new Error('Falha no armazenamento local.')) }
    t.onabort = () => { db.close(); falha(t.error ?? new Error('Armazenamento local cheio ou bloqueado.')) }
  })
}

export const enfileirar = (f: FotoPendente) => tx('readwrite', (s) => s.put(f)).then(() => undefined)
export const remover = (id: string) => tx('readwrite', (s) => s.delete(id)).then(() => undefined)
export const listarPendentes = (obraId?: string) =>
  tx<FotoPendente[]>('readonly', (s) => s.getAll() as IDBRequest<FotoPendente[]>)
    .then((l) => (obraId ? l.filter((x) => x.obraId === obraId) : l))
export const marcarErro = async (id: string, erro: string) => {
  const atual = await tx<FotoPendente | undefined>('readonly', (s) => s.get(id) as IDBRequest<FotoPendente | undefined>)
  if (atual) await enfileirar({ ...atual, erro })
}

/** Erro de conexão (vale tentar de novo depois) × erro de regra (o servidor recusou). */
export function ehErroDeRede(e: unknown): boolean {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return true
  const m = String((e as { message?: string })?.message ?? e).toLowerCase()
  return /failed to fetch|networkerror|network request failed|load failed|fetch failed|timeout/.test(m)
}

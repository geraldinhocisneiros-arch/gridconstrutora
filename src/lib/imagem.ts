/** Reduz a foto no próprio aparelho (lado maior 1600 px, JPEG): economiza o plano de dados e cabe no limite do armazenamento. */
export async function reduzirImagem(file: File, max = 1600, qualidade = 0.8): Promise<Blob> {
  const bmp = await createImageBitmap(file, { imageOrientation: 'from-image' })
  const esc = Math.min(1, max / Math.max(bmp.width, bmp.height))
  const w = Math.max(1, Math.round(bmp.width * esc))
  const h = Math.max(1, Math.round(bmp.height * esc))
  const canvas = document.createElement('canvas')
  canvas.width = w; canvas.height = h
  const ctx = canvas.getContext('2d')
  if (!ctx) throw new Error('Não foi possível processar a imagem neste aparelho.')
  ctx.drawImage(bmp, 0, 0, w, h)
  bmp.close()
  return new Promise((ok, falha) =>
    canvas.toBlob((b) => (b ? ok(b) : falha(new Error('Não foi possível processar a imagem.'))), 'image/jpeg', qualidade))
}

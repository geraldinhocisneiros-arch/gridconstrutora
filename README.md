# Grid Construtora — sistema de gestão de obras

Do e-mail de orçamento até o recebimento da nota, com **travas** que impedem pular etapa.

## O que já existe (Fase 1 · Núcleo)

- Clientes, obras e solicitações de orçamento
- Orçamento com escopo (itens) e **versões**: original → revisão → aditivo; o escopo vigente é visível a todos
- Fluxo da obra com travas aplicadas **no banco** (não dá para burlar pela tela ou por API):

| Trava | Regra |
|---|---|
| Orçamento | Só envia com ao menos 1 item e todos com preço de venda |
| Pedido do cliente | Sem nº do pedido (PO), a obra não entra em preparação. Registrar o pedido inicia a contagem de **7 dias** |
| Início da obra | Só inicia com todos os marcos concluídos ou **dispensados pela diretoria com justificativa** |
| Conclusão | Só conclui com **termo de aceite** do cliente |
| Contrato de empreitada | Marco controlado pela Fase 4: até lá, só a diretoria pode dispensar, com justificativa auditada |

- Alerta de prazo (no prazo / crítica / atrasada) e painel por etapa
- Histórico (auditoria) imutável de cada obra
- Perfis: **diretoria, comercial, compras, financeiro, campo**. Campo e compras **não veem custo, preço nem margem**
- Instalável no celular (PWA: ícone e tela cheia). **Ainda não funciona offline** — isso vem com o módulo de campo.

## Fase 2 · Compras

Aba **Compras** dentro da obra e tela **Fornecedores**. Tudo validado no banco:

| Trava | Regra |
|---|---|
| Cotações | **3 fornecedores distintos por material.** Com menos, só com justificativa, e então **somente a diretoria libera** (o marco fica "dispensado" com o texto registrado) |
| Escolha | Escolher fornecedor mais caro que o menor preço exige justificativa |
| Visita técnica | Compras só são enviadas depois da visita à obra |
| Separação de funções | Quem envia a compra não a libera (exceto diretoria). Financeiro/diretoria liberam ou **devolvem com motivo** |
| Congelamento | Enviada para aprovação, a compra não pode mais ser editada |
| Frete | Só com compra liberada; fornecedor precisa ser transportador |
| Recebimento | Campo/compras conferem por item e por NF; o marco "materiais entregues" fecha sozinho quando tudo chegou |
| Sigilo | O campo levanta materiais e confere entrega, mas **não vê preço, cotação nem frete** |

## Roadmap

1. ✅ Núcleo
2. ✅ Compras: mapa de cotações (mín. 3), aprovação, frete, conferência de entrega
3. Recebimento: NF, 60 dias, antecipação (7 dias), retenções esperadas × recebidas, status no portal do cliente
4. Terceiros e caixa de obra: contratos de empreitada, pagamentos, adiantamentos e prestação de contas
5. Campo: visita e relatório fotográfico com IA, ferramentas alugadas, alimentação/hospedagem, viagens

## Stack (a mais barata possível)

App estático (Vite + React + TypeScript) falando direto com o **Supabase** (Postgres, login, arquivos). Não há servidor próprio:
as regras vivem no banco (`supabase/migrations`). O `dist/` pode ser hospedado em qualquer lugar (Vercel, Cloudflare Pages, Netlify…).

## Como colocar no ar

O projeto Supabase **Grid Construtora** (`gvrokmxsjumndxmbacte`, região São Paulo) já existe e as migrações
`0001` a `0004` já foram aplicadas nele. Em um projeto novo, aplique os quatro arquivos de `supabase/migrations/`, em ordem
(SQL Editor → colar → Run).

1. **Variáveis**: copie `.env.example` para `.env` (ou configure na hospedagem) com `VITE_SUPABASE_URL` e
   `VITE_SUPABASE_ANON_KEY` (a chave pública *publishable/anon*; nunca a `service_role`).
2. **Publicar**: `npm install && npm run build` e hospede a pasta `dist/` (Vercel, Cloudflare Pages, Netlify…).
3. **Primeiro acesso — faça logo após publicar**: cadastre-se pela tela de login. **O primeiro usuário vira diretoria.**
   Em seguida desative cadastros abertos (Supabase → Authentication → Sign In / Providers → *Allow new users to sign up*)
   e convide as pessoas por *Authentication → Users → Invite*. Quem entrar depois nasce **inativo** até a diretoria ativar em *Equipe*.
4. Desenvolvimento local: `npm run dev`.

## Testes das regras do banco

Rodam num Postgres comum, simulando o `auth` do Supabase:

```bash
createdb gridtest
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/00_stub_supabase.sql
for f in supabase/migrations/000*.sql; do psql -v ON_ERROR_STOP=1 -d gridtest -f $f; done
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/01_nucleo.test.sql   # deve terminar com "TODOS OS TESTES PASSARAM"
# 02 exige banco novo (recrie o gridtest antes):
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/02_compras.test.sql  # "TODOS OS TESTES DE COMPRAS PASSARAM"
```

## Pontos a validar com o contador (antes da Fase 3)

Retenções (INSS, ISS, federais), local de recolhimento do ISS em obra fora do estado e emissão de NF (NFS-e). O sistema não terá percentuais fixos no código: as regras serão configuráveis por cliente/obra.

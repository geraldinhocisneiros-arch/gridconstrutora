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
| Cotações / compras / contrato | Marcos controlados por módulo (Fases 2 e 4): hoje só a diretoria pode dispensar, com justificativa auditada |

- Alerta de prazo (no prazo / crítica / atrasada) e painel por etapa
- Histórico (auditoria) imutável de cada obra
- Perfis: **diretoria, comercial, compras, financeiro, campo**. Campo e compras **não veem custo, preço nem margem**
- Instalável no celular (PWA: ícone e tela cheia). **Ainda não funciona offline** — isso vem com o módulo de campo.

## Roadmap

1. ✅ Núcleo
2. Compras: mapa de cotações (mín. 3), aprovação, frete, conferência de entrega
3. Recebimento: NF, 60 dias, antecipação (7 dias), retenções esperadas × recebidas, status no portal do cliente
4. Terceiros e caixa de obra: contratos de empreitada, pagamentos, adiantamentos e prestação de contas
5. Campo: visita e relatório fotográfico com IA, ferramentas alugadas, alimentação/hospedagem, viagens

## Stack (a mais barata possível)

App estático (Vite + React + TypeScript) falando direto com o **Supabase** (Postgres, login, arquivos). Não há servidor próprio:
as regras vivem no banco (`supabase/migrations`). O `dist/` pode ser hospedado em qualquer lugar (Vercel, Cloudflare Pages, Netlify…).

## Como colocar no ar

1. **Supabase**: crie um projeto e aplique `supabase/migrations/0001_nucleo.sql` (SQL Editor → colar → Run).
2. **Primeiro acesso**: cadastre-se pela tela de login — o **primeiro usuário vira diretoria**. Faça isso logo,
   e em seguida desative novos cadastros abertos (Authentication → Sign In / Providers → *Allow new users to sign up*)
   ou convide as pessoas por *Authentication → Users → Invite*. Quem entrar depois nasce **inativo** até a diretoria ativar em *Equipe*.
3. Copie `.env.example` para `.env` e preencha `VITE_SUPABASE_URL` e `VITE_SUPABASE_ANON_KEY` (a chave pública *anon/publishable*; nunca a `service_role`).
4. `npm install && npm run dev` (desenvolvimento) ou `npm run build` e publique a pasta `dist/`. Na hospedagem, defina as mesmas duas variáveis.

## Testes das regras do banco

Rodam num Postgres comum, simulando o `auth` do Supabase:

```bash
createdb gridtest
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/00_stub_supabase.sql
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/migrations/0001_nucleo.sql
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/01_nucleo.test.sql   # deve terminar com "TODOS OS TESTES PASSARAM"
```

## Pontos a validar com o contador (antes da Fase 3)

Retenções (INSS, ISS, federais), local de recolhimento do ISS em obra fora do estado e emissão de NF (NFS-e). O sistema não terá percentuais fixos no código: as regras serão configuráveis por cliente/obra.

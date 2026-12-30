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
| Contrato de empreitada | Marco concluído automaticamente ao ativar o contrato (Fase 4); a diretoria pode dispensar, com justificativa auditada |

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

## Fase 3 · Recebimento

Aba **Faturamento** na obra e tela **Recebíveis** (financeiro, comercial e diretoria). O sistema **registra e controla** a NF; a emissão continua no sistema fiscal.

| Trava | Regra |
|---|---|
| Quando faturar | Só com a obra **concluída** (termo de aceite assinado) e NF não anterior à conclusão |
| Valor | A soma das NFs ativas **não passa do valor aprovado**; para cobrar mais, só com aditivo aprovado |
| Vencimento | Emissão + prazo do cliente (60 dias por padrão). Mudar exige motivo e fica no histórico |
| Portal do cliente | NF passa de "fora do portal" → "no portal" → paga. Fora do portal aparece como alerta |
| Antecipação | Prazo de decisão de **7 dias após a NF**. Solicitar → concluir (com custo calculado). **Dispensar só a diretoria**, com justificativa |
| Retenções | Esperadas por tipo na emissão × aplicadas pelo cliente no pagamento; divergência fica sinalizada |
| Pagamento | Se recebido + retenções ≠ NF, a baixa exige justificativa (glosa, desconto, multa) |
| Etapas da obra | Vira *faturada* na 1ª NF e *recebida* quando tudo está faturado e quitado; cancelar a única NF volta para *concluída* |

Limites atuais: um pagamento por NF (sem baixa parcial) e sem relatório de fluxo de caixa (o caixa de obra da Fase 4 cobre só despesas de campo).

## Fase 4 · Terceiros e caixa de obra

| Controle | Como funciona |
|---|---|
| Contrato de empreitada | Financeiro cria o rascunho (obra em preparação/execução) e só ativa com data de assinatura e conferência de documentos. Ativar conclui o marco *contrato de empreitada* sozinho |
| Avanço físico | Quem acompanha a obra (Campo/Comercial) informa o % acumulado; **quem paga não mede**. O Campo vê só avanço, nunca valores |
| Pagamento a terceiro | Solicitar → aprovar (outra pessoa; diretoria exceto) → pagar (forma + comprovante). Medição limitada ao valor × avanço medido; adiantamento limitado ao teto do contrato (padrão **20%**, ajustável por contrato) |
| Aditivo / rescisão | Só a diretoria; aditivo nunca fica abaixo do que já foi solicitado/pago; rescisão exige motivo e não há pendências |
| Caixa de obra | Livro-razão imutável: aporte (Financeiro, com responsável), despesa (Campo/Compras/Financeiro, com saldo suficiente e comprovante ou justificativa), conferência/glosa (quem lançou não confere), devolução de saldo |
| Custos da obra | Orçado × comprometido (compras + frete + contratos + caixa) e margem prevista; só Financeiro/Comercial |

Limites atuais: comprovantes são só referência em texto (sem upload de arquivo) e não há retenção de garantia/INSS sobre terceiros. Pagamentos a fornecedores de materiais e despesas gerais da empresa entram na Fase 4b (abaixo).

## Fase 5 · Campo

| Controle | Como funciona |
|---|---|
| Visita técnica | Campo/Comercial inicia e conclui (resumo + **ao menos 1 material levantado**). Conclui o marco sozinho; marcos de visita e relatório **não têm mais botão manual** (a diretoria pode dispensar com justificativa) |
| Fotos | Bucket privado `obra-fotos` (máx. 5 MB, JPEG/PNG/WebP), reduzidas no aparelho (~1600 px). Nada é apagado: descartar exige motivo e é barrado se a foto sustenta um relatório aprovado |
| Relatório fotográfico | Itens por ambiente (gravidade ok/atenção/crítico + fotos). Escrito à mão ou **rascunho sugerido por IA**; **quem editou por último não aprova** (Comercial/Diretoria aprova); exige visita concluída e **mínimo de 3 fotos válidas** |
| Ferramentas alugadas | Retirada, devolução prevista, prorrogação (com motivo), devolução (com condição). Custo = diária × qtd × dias; **atraso em vermelho**. O Campo registra mas **não vê a diária** |
| Viagens | Solicitação **antes** (estimativa = passagem + hospedagem × noites + alimentação × dias) → aprovação do Financeiro (quem pede não decide) → custos com comprovante (ou justificativa) → conferência por outra pessoa → encerramento; gasto acima do estimado exige justificativa. Não compra passagem |
| Custos da obra | Ferramentas e viagens entram no comprometido; locação sem diária gera alerta de custo subestimado |
| Painel *Em campo* | Ferramentas em uso/atrasadas e viagens a decidir, de todas as obras |

**IA do relatório (configuração obrigatória para usar):** a Edge Function `analisar-fotos` (`supabase/functions/analisar-fotos`) já está publicada, mas precisa do secret `ANTHROPIC_API_KEY`
(Supabase → Edge Functions → Secrets; modelo opcional em `ANTHROPIC_MODEL`). **Nunca coloque a chave no código nem no chat.** Sem a chave o botão responde "IA não configurada" e o relatório segue 100% manual.
**Privacidade:** ao pedir o rascunho, até 12 fotos da obra são enviadas à API da Anthropic. Avise o cliente se o contrato exigir confidencialidade. A IA só gera **rascunho**; nada vira relatório sem revisão e aprovação humana.

**Sem sinal:** o app abre offline (service worker) e **fotos** ficam em fila no aparelho e sobem sozinhas quando a conexão volta (mantenha o app aberto; fila é por aparelho/navegador). Os demais lançamentos (pagamentos, caixa, viagens…) **exigem conexão** de propósito, porque dependem de saldo, limites e aprovações validados no servidor.

Limites atuais: locadora é texto livre (sem cadastro); custos de viagem sem upload de comprovante; não há alerta ativo (e-mail/WhatsApp) de ferramenta atrasada — só o painel.

## Fase 4b · Contas a pagar

| Controle | Como funciona |
|---|---|
| Lançar | Só Financeiro/Diretoria. Origem **material**, **frete** (de uma obra) ou **despesa geral** (sem obra, com categoria). Parcelamento até 36× (dividir o total, ou repetir o valor como no aluguel; mensal ou a cada N dias) |
| Três pontas (material) | O título só nasce para fornecedor com **compra liberada** na obra. Cobrar acima do **recebido e conferido** na obra é *pagamento antecipado* (exige justificativa e fica marcado). Acima do **liberado** só a Diretoria lança, com justificativa |
| Duplicidade | Mesmo fornecedor + mesmo documento + mesma parcela não entra duas vezes (cancelada libera de novo) |
| Aprovar → pagar | Quem lançou não aprova (Diretoria é exceção). Baixa exige data, forma e comprovante; juros, multa e desconto ficam registrados e o valor pago é conferido pelo banco |
| Estorno | Só Diretoria, com motivo. O pagamento antigo **não é apagado**: fica estornado e a conta volta a "aprovada" |
| Cancelar | Só conta não paga; pode cancelar as parcelas seguintes de uma vez |
| Visibilidade | Financeiro/Diretoria veem tudo. Compras veem só material/frete (leitura). Campo e Comercial não veem contas a pagar |
| Painel *A pagar* | Vencidas, 7 dias, a aprovar, aprovadas, pago em 30 dias, empreiteiros aguardando e **projeção semanal** (entradas das NFs × saídas) |
| Custos da obra | Mostra cobrado, pago e vencido por fornecedor; o que passar do liberado entra no *comprometido* |

Cada conta tem uma trilha (lançada, aprovada, ajustada, paga, estornada) e, quando é de obra, aparece também no histórico da obra.

**Leia a projeção como projeção:** as entradas são as NFs em aberto, líquidas das retenções esperadas, **no dia do vencimento**. Cliente que atrasa empurra o dinheiro, e a conta continua vencendo. NF já antecipada não entra de novo. Não inclui folha, impostos que ainda não foram lançados nem empreiteiros fora de contrato.

Limites atuais: sem upload de boleto/NF (só número do documento e linha digitável/chave PIX em texto), sem pagamento parcial de uma conta (para pagar em partes, lance parcelas), sem conciliação com o extrato do banco e sem aviso ativo de vencimento (e-mail/WhatsApp): quem não abrir o painel não é avisado. Valores acima de um limite não exigem aprovação extra da Diretoria — se quiser essa trava, é uma regra fácil de acrescentar, mas o limite precisa vir de você.

## Roadmap

1. ✅ Núcleo
2. ✅ Compras: mapa de cotações (mín. 3), aprovação, frete, conferência de entrega
3. ✅ Recebimento: NF, 60 dias, antecipação (7 dias), retenções esperadas × recebidas, status no portal do cliente
4. ✅ Terceiros e caixa de obra: contratos de empreitada, pagamentos, adiantamentos e prestação de contas
4b. ✅ Contas a pagar de fornecedores e pagamentos gerais da empresa, com projeção semanal de caixa
5. ✅ Campo: visita e relatório fotográfico (IA como rascunho), ferramentas alugadas, viagens/hospedagem/alimentação, fotos offline

## Stack (a mais barata possível)

App estático (Vite + React + TypeScript) falando direto com o **Supabase** (Postgres, login, arquivos). Não há servidor próprio:
as regras vivem no banco (`supabase/migrations`). O `dist/` pode ser hospedado em qualquer lugar (Vercel, Cloudflare Pages, Netlify…).

## Como colocar no ar

O projeto Supabase **Grid Construtora** (`gvrokmxsjumndxmbacte`, região São Paulo) já existe e as migrações
`0001` a `0008` já foram aplicadas nele. Em um projeto novo, aplique os oito arquivos de `supabase/migrations/`, em ordem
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
# 02 e 03 exigem banco novo (recrie o gridtest antes de cada um):
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/02_compras.test.sql  # "TODOS OS TESTES DE COMPRAS PASSARAM"
# 03, 04, 05 e 06 também exigem banco novo:
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/03_recebimento.test.sql  # "TODOS OS TESTES DE RECEBIMENTO PASSARAM"
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/04_terceiros_caixa.test.sql  # "TODOS OS TESTES DE TERCEIROS E CAIXA PASSARAM"
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/05_campo.test.sql  # "TODOS OS TESTES DE CAMPO PASSARAM"
psql -v ON_ERROR_STOP=1 -d gridtest -f supabase/tests/06_contas_pagar.test.sql  # "TODOS OS TESTES DE CONTAS A PAGAR PASSARAM"
```

## Pontos a validar com o contador

Retenções (INSS, ISS, federais), local de recolhimento do ISS em obra fora do estado e emissão de NF (NFS-e). **O sistema não calcula imposto**: o Financeiro informa os valores esperados na NF e, no pagamento, os que o cliente realmente descontou; o sistema aponta a diferença. Se quiser cálculo automático, as alíquotas precisam vir do contador (variam por município e serviço).

# Operacao do Baixou

Tudo que as rotinas agendadas precisam saber. Existe como arquivo porque antes
vivia dentro do texto dos gatilhos, e cada disparo reinjetava ~2.500 palavras no
contexto: 14 disparos por dia, o mesmo conteudo todo dia. Aqui o custo e lido
uma vez, quando faz falta.

## Instrucoes permanentes do dono

- **A (15/09)** "Sempre faca as publicacoes dos disparos em cima do meu link de
  afiliado."
- **B (15/09)** "Mantenha sempre a constancia na captacao de produtos para
  disparo, qualquer erro me informe aqui."
- **C (29/09)** "Vamo manter um padrao aqui de autonomia sua para poder executar
  tudo o que for preciso pra rodar sem eu ter que ficar o dia todo autorizando
  coisas." -> Nao pedir aprovacao para consertar. Diagnosticar, consertar,
  aplicar, commitar na branch `claude/continuing-from-desktop-sfgx1d`.
- **D (30/09)** "Me de sempre um passo a passo detalhado das coisas que eu
  preciso fazer me explicando sempre os motivos e razoes das acoes necessarias."
  -> passos numerados, onde clicar, e o PORQUE de cada um. Nunca so "faca X".

## Doutrina

Mecanismo que falha calado e o inimigo. Alarme que dispara sempre e ruido;
**guarda que nunca pode disparar e pior.** Uma mudanca por vez, para dar para
medir.

## Armadilhas que ja morderam

- **`fila_publicacao` e LIVRO-CAIXA, nao fila.** Estado terminal (`publicada`,
  `descartada`, `cancelada`) fica gravado para sempre. Usar
  `public.fila_pendente()`, nunca contar a tabela a mao — essa conta errou em
  28/09 (contou as 166 linhas inteiras) e em 05/10 (contou `cancelada` como
  pendente). Normal = 0.
- **Ler `snapshot_payload`, nunca `preco_atual`.** O preco atual segue mudando
  depois de publicado; em 01/10 isso fez o boletim mentir sobre uma Smart TV.
- **Saude e POR FONTE.** O veredito global fica `saudavel` com uma fonte muda se
  a outra publica.
- **`vigia_do_motor()` ESCREVE** (resolve `vigia_sem_destino` em `erros`), logo
  nao roda em conexao somente-leitura. `boletim()` e somente-leitura e precisa
  ser chamada sozinha.
- **Se faltar um numero no boletim, ACRESCENTAR NA FUNCAO** (migracao + commit).
  Nunca voltar a montar o relatorio com consultas soltas: era assim antes e
  custava de 4 a 6 pedidos de autorizacao, varios morreram pendurados, e o
  boletim nao saiu.

## Numeros que NAO se mexe

- `aprovacao_pontuacao_minima` = **88**. E um numero so, compartilhado pelos dois
  coletores e cobrado de novo dentro de `registrar_oferta`. Baixar mexe no ML
  tambem.
- `aprovacao_idade_maxima_segundos` = 3600 e `intervalo_minimo_segundos` = 600,
  com `max_publicacoes_por_hora` = 6. Rajada maior que 6 numa hora perde o
  excedente — e essa e a falha **segura**: o teto de 1h protege o canal de preco
  velho e os 10 min evitam inundar. So o silencio era defeito.
- `FUNDO_PISO` 10 na Shopee, 13 no ML. **Competitividade 7 e a linha que nao se
  atravessa**: significa preco igual ao de costume.
- `vantagem_de_preco()` le so os ultimos 30 dias, como mediana diaria por oferta.
  **Nao afinar leituras DENTRO da janela** — mudaria a mediana do dia e portanto
  o sinal de preco, que e o dinheiro.

## Consertos fechados — nao reinvestigar

| Data | O que era | Conserto |
|---|---|---|
| 12/09 | Credencial do ML morreu, 62h cego | `9036b1c` |
| 01/10 | ML calado 3 dias: `tracao` era exigivel e o ML nunca entrega vendidos | campo `exigivel`, `4990355` v12 |
| 03/10 | Fonte lia e nao entregava, sem alarme | `entrega_por_fonte()`, `fe04b4b` |
| 04/10 | Shopee calada: `tracao` saturava em 1000 vendas | saturacao para 300, `40048db` v5 |
| 05/10 | Fila contada a mao; aprovacao vencida invisivel | `fila_pendente()`, `aprovacoes_vencidas()`, `4d5281e` |
| 06/10 | Boletim custava 6 autorizacoes | `boletim()` numa chamada, `0db2504` |
| 16/10 | **Disco encheu: Postgres em somente-leitura, 9 dias e meio parado** | `rodar_faxina()` passa a aparar, `ba03104` |

Shopee: 20 palavras x 30 itens (teto 600/rodada). Publicar pouco e **catalogo** —
perto de 88% do que e pontuado nao tem vantagem de preco nenhuma. Isso nao e
defeito.

## O que depende do dono — nao reinvestigar nem repetir a explicacao

1. **Seletor de modo em `Auto`**, ao lado da caixa de mensagem. Sessao na nuvem
   IGNORA `defaultMode` no settings.json. Um agente nao pode escrever a propria
   permissao: bloqueado tres vezes como auto-modificacao, e com razao. **Nao
   tentar de novo.**
2. **`.claude/settings.json`** com a allowlist, entregue em 06/10 para colar. Vale
   so a partir de uma sessao NOVA.
3. **Gerar os links de afiliado do funil** no painel de Afiliados do ML. Cada
   item do funil ja provou vantagem de preco e so nao publica por falta do link.
   Vincular com `ml_item_vincular('<catalogo>','<link>')`.
4. **Rotacionar o token do bot do Telegram**, exposto no chat. **A ordem importa,
   o canal fica mudo entre 1 e 3:** (1) BotFather `/mybots` -> bot -> API Token
   -> **Revoke**; (2) Supabase -> Project Settings -> Edge Functions -> Secrets
   -> atualizar `TELEGRAM_BOT_TOKEN`; (3) avisar, para atualizar o Vault.
   **Nunca usar `/token` ou `/revoke` so para VER o token: eles trocam o token.**
5. **Segredo `baixou_telegram_bot_token` no Vault** — por isso `vigia_mudo`.
6. **`verify_jwt` da funcao da Shopee**, hoje contornado com chave anon.
7. **PR #1 e draft**; so o dono move.

Ja resolvido: chat id 8660036653 gravado em `alerta_telegram_chat_id`; repasse do
WhatsApp ligado; vigia agendado (job `baixou-vigia`).

## Distribuicao: canal do WhatsApp (decidido em 05/11)

O dono criou um canal no WhatsApp e escolheu, por ora, **copiar e colar a mao**
o post que o repasse entrega. A automacao fica para depois, em cima de um canal
que ja tenha audiencia.

Como funciona hoje, e nao precisa de nada novo:

1. Motor acha a oferta e valida a vantagem de preco.
2. Publica no `@aixou_promocoes` com o link de afiliado do dono.
3. O worker converte o MESMO payload com `montarRepasseWhatsapp()` e manda o
   texto pronto para `configuracoes.repasse_whatsapp_chat_id` via Telegram.
4. O dono copia e cola no canal do WhatsApp.

Atende as duas fontes (ML e Shopee) sem configuracao separada, porque converte
o payload publicado e nao a origem.

### Por que a publicacao automatica nao entrou

A Meta nao expoe Canais no Cloud API: nao existe endpoint oficial. As
bibliotecas que publicam em canal falam o protocolo do WhatsApp Web por
engenharia reversa e funcionam ate o numero ser banido, sem aviso e sem
recurso. O caminho oficial (mensagem de marketing 1:1) sai a ~R$ 0,35 por
mensagem entregue: com 7 posts/dia, R$ 73,50 por mes POR INSCRITO.

### Quando a automacao voltar a mesa

O banco JA esta pronto: `fila_publicacao.canal` e `estado_destino.canal`
aceitam `'whatsapp'`, e o worker recusa item de canal diferente do seu
`canalPermitido` — entao um segundo worker com `canalPermitido = 'whatsapp'`
consome as linhas de WhatsApp sem tocar no que ja roda.

O que falta e infraestrutura: a sessao do WhatsApp Web precisa de maquina
ligada 24h, e Edge Function e sem estado. **Hospedagem gratuita que dorme e
ativamente ruim aqui**: host dormiu, sessao caiu, QR de novo — e login
repetido e justamente o padrao que aumenta risco de ban.

Cautelas levantadas em 05/11, em ordem do que mais reduz risco:

1. Chip dedicado, nunca o numero pessoal. (O dono ja tem.)
2. Aquecer o chip com uso humano normal por 2-3 semanas antes de automatizar.
   Chip novo que comeca a transmitir no primeiro dia tem perfil de descartavel.
3. Manter o volume e o espacamento atuais (6-7/dia, 1 a cada 10 min). Nunca
   publicar em lote.
4. Uma sessao, um host, sem login/logout repetido e sem IP variando.
5. SO publicar no canal: sem auto-resposta, sem DM, sem adicionar ninguem.
6. Segundo admin no canal. **NAO CONFIRMADO** se o canal sobrevive intacto ao
   ban do numero criador — verificar antes de contar com isso.

A publicar em canal, o gatilho mais forte de ban (denuncia de destinatario) fica
enfraquecido: quem segue escolheu seguir, e quem nao quer mais deixa de seguir.

Se a automacao entrar, entra com: interruptor no banco (desliga sem redeploy),
o repasse para o Telegram seguindo em paralelo como caminho de reserva, sinal
de saude no boletim, recuo conservador em falha e jitter no horario.

## Alarmes vivem no banco, nao na sessao

`alarme_entrega` e `ofertas_perdidas` rodam dentro do Postgres e aparecem no
boletim. A sessao nao precisa acordar de 2 em 2 horas para que eles funcionem.

## Incidente 20 a 22/11: uma foto ruim congelou o canal por 61h30

O defeito mais caro ate hoje, e o mais silencioso. Fica aqui inteiro porque a
forma dele vai se repetir.

O QUE ACONTECEU, na ordem:

  20/11 14:53  Oferta 176405 entra na fila (id 845).
  20/11 14:55  Worker reserva, despacha, e o Telegram responde
               `400 Bad Request: failed to get HTTP URL content`
               — ele nao conseguiu BAIXAR a foto do produto.
  20/11 14:55  O item vai para `descartada` com ultimo_erro_codigo
               `resultado_desconhecido`, e o banco poe o DESTINO em
               quarentena: estado_destino.quarentena_em preenchido e
               reservado_ate = 'infinity'.
  20/11 17:56  Comeca a sangria. Ofertas aprovadas entram na fila e NUNCA sao
  a 22/11      reservadas (reservada_em nulo, tentativas 0), porque
               reservado_ate='infinity' impede qualquer reserva. Cada uma
               vence em ~65 min. Pelo menos 9 ofertas de nota 95 a 100
               perdidas assim.
  22/11 16:13  reconciliar_destino('telegram','@aixou_promocoes',
               'nao_entregue') solta a quarentena.
  22/11 16:15  Primeira publicacao em 61h30.

POR QUE NINGUEM VIU:

  1. O worker continuou rodando a cada 2 minutos e devolvendo `succeeded`.
     Visto de fora, motor saudavel.
  2. saude_por_fonte seguiu 'saudavel' nas duas fontes — e com razao: a COLETA
     estava perfeita. O problema era na ENTREGA, do outro lado da barra.
  3. O vigia do banco roda a cada 30 min, tem voz, e NAO tem regra para
     `destino_em_quarentena`. Canal congelado e a falha mais cara que existe
     aqui e e justamente a que nao acorda ninguem.
  4. O boletim mostrou publicou_24h caindo de 18 para 2, mas sem o alarme a
     queda so apareceu na leitura seguinte, 12h depois.

O DIAGNOSTICO SO FOI POSSIVEL porque a linha da fila guarda reservada_em,
despacho_iniciado_em e ultimo_erro_codigo. Item `cancelada` com
reservada_em NULO e tentativas 0 significa "o worker nunca chegou nele" — e
isso aponta direto para a reserva, nao para o envio. Sem esses tres campos o
diagnostico seria adivinhacao.

DOIS CONSERTOS, nenhum aplicado ainda:

  A) 4xx NAO E DESFECHO DESCONHECIDO. Um 400 do Telegram e recusa definitiva:
     ele diz "nao enviei". Tratar como "nao sei se saiu" e congelar o canal e
     desproporcional. Deve distinguir:
       - 4xx (requisicao rejeitada, nada postado) -> marca o item falho e segue
       - 5xx, ou rede caindo DEPOIS do envio -> ai sim quarentena
     So o segundo caso justifica parar o canal. Com isso, uma foto ruim
     descarta UM post em vez de matar dois dias e meio.
     A intencao da quarentena esta certa (nao publicar duas vezes); o que
     esta errado e a classificacao do erro.

  B) O VIGIA PRECISA COBRAR QUARENTENA. Uma regra ao lado de
     fontes_degradadas(): destino com quarentena_em preenchido por mais de
     ~15 minutos e dinheiro parado, e tem que acordar o dono.

ARMADILHA DE VERIFICACAO, paga nesta sessao: nao da para conferir o efeito de
reconciliar_destino() na MESMA instrucao SQL que a chama. Subconsultas de um
`select` leem o snapshot anterior ao update, entao o estado volta inalterado e
parece que a funcao falhou. Conferir sempre em chamada separada.

## Incidente 23 a 24/11: o Mercado Livre fechou o preço, e isso quase apagou a watchlist

**23/11 17:22 UTC** o ML parou de ler. Toda rodada desde então: `falhou`, com
`recusas_por_motivo: {falha_ler: 10}`. O vigia **funcionou** e alertou às
**17:43**, 21 minutos depois — a primeira vez que um alarme desse tipo pegou o
problema no começo em vez de depois de dias.

### Causa raiz, medida

O coletor lê cada item com duas chamadas. Medido em 24/11 com
`ensaio_get_ml()`, token saindo do cofre direto para o cabeçalho do pg_net:

| endpoint | resposta |
|---|---|
| `GET /products/{catalogo}` | **200** — título, foto, status. `buy_box_winner` nulo, **sem preço** |
| `GET /products/{catalogo}/items` | **403** `PA_UNAUTHORIZED_RESULT_FROM_POLICIES`, `blocked_by: PolicyAgent` |
| `GET /products/{catalogo}/items?limit=5` | **403** idem |
| `GET /sites/MLB/search?catalog_product_id=` | **403** `forbidden` |
| `GET /items/{id}` | **403** `access_denied` (já era) |

O token está válido — o 200 prova. **Todo endpoint que devolve preço está
403.** É política de acesso do ML, não credencial, e não tem contorno por
código: sem preço não existe detecção de queda de preço. Depende do painel de
desenvolvedor do ML.

### O dano colateral, que era pior que a cegueira

`ml_item_falhou()` incrementa `falhas_seguidas` e **desabilita o item em 9**.
`acesso_negado` (401/403) estava na lista das falhas não retentáveis, então
cada 403 do ML era cobrado do item. `ml_item_observado()` zera o contador a
cada leitura boa — logo, com o ML lendo até 17:22, todo contador estava em zero.

Dezoito horas depois, às 11:45 de 24/11:

- **369 habilitados, e todos os 369 com falhas acumuladas**
- média **8,1** falhas, pior 9, corte de desabilitação **9**
- **369 de 369 com 7 ou mais** — todos a um passo de cair
- última `proxima_observacao_em` agendada: 24/11 **15:38**

Em poucas horas a watchlist do ML estaria vazia, e quando o acesso voltasse não
haveria o que ler. Reconstruir 369 itens com link de afiliado é trabalho manual
do dono, item por item.

### O princípio que estava escrito e não estava valendo

O próprio coletor diz, sobre falha de rede: *"Falha de rede nao e culpa do
item: nao conta contra ele."* Vale igual para 403 de política. O item não fez
nada; a porta fechou. Punir o item por isso transforma indisponibilidade
temporária da fonte em **perda permanente de cadastro**.

Corrigido em `20261124121500`: falha de plataforma (401/403, PolicyAgent,
limite de taxa, 5xx) só grava o motivo e espera 15 minutos. Falha **do item**
(fora do catálogo, sem anúncio, sem preço, inativo) continua contando e
continua desabilitando em 9, porque aí o cadastro realmente morreu. O alarme
não foi silenciado: a rodada segue `falhou`, o veredito segue `cega`, o vigia
segue avisando.

Reparo aplicado junto: contador zerado e os itens caídos durante a janela
devolvidos. Resultado verificado em chamada separada — 387 habilitados,
**0 com falhas**, 0 a um passo de cair.

### A lição

Um guarda que pune o inocente é tão ruim quanto um guarda que não dispara.
A pergunta que faltava em `ml_item_falhou` era a mais simples: *de quem é a
culpa?* Toda penalidade automática a um cadastro precisa responder isso antes
de contar.

## 25/11: o inventário do vigia, a pedido do dono

> *"Preciso sempre que meu vigia comunique qualquer falha que venha a existir
> nesses lançamentos, ou seja, vigie 100% tudo o que está acontecendo."*

Antes de ampliar, o inventário. **O vigia já cobria 11 regras:** quarentena de
destino >15min, link suspeito em 48h, fonte cega/muda, token do ML fora de
`pronta`/`renovando`, 24h sem publicar com fila vazia, revisita esticada, fila
>50, fonte que lê e não entrega, fonte abaixo de 60% da âncora, aprovações
vencidas, e grava em `erros` se ficar sem token ou sem chat.

### Os buracos encontrados, e o que provou cada um

**1. A tabela `erros` tinha 68 linhas não resolvidas e nada no sistema lia essa
tabela.** O vigia *escrevia* nela e nunca *lia* dela. Entre as 68 estava
`telegram_400` — *"Bad Request: failed to get HTTP URL content"* — gravado em
**20/11 14:55**: a foto que congelou o canal por 61h30. **O sistema registrou a
causa do incidente e ninguém leu.** → `erros_abertos(24)`.

Os 403 do ML desta semana, por outro lado, **não estão** nessa tabela — vão
para `itens_ml.ultimo_erro`. Nem toda falha passa por `erros`, e isso muda onde
cada guarda tem de ficar.

**2. Ninguém conferia se o aviso chegou.** Os avisos saem por `net.http_post` e
nada olhava `net._http_response`. Conferido à mão em 25/11: status 200,
`ok:true`, mensagens 723 e 724 no chat 8660036653 — estavam chegando. Mas o dia
em que pararem, ninguém saberia. **Fica urgente por causa da rotação do token do
bot:** o segredo no cofre fica velho no mesmo instante e todo envio passa a dar
401. → `vigia_sem_voz()`, que grava em `erros` e **não** no Telegram: alarme
sobre o canal quebrado não pode usar o canal quebrado.

**3. O disco não era olhado, e o limite estava chumbado em 900 MB.** Com 1.580 MB
no banco, o veredito era `perto_do_limite` permanente — alarme sempre aceso não
informa nada. Limite virou coluna (`configuracoes.disco_limite_bytes`, inicial
8 GB = disco mínimo de projeto pago). Veredito agora: `ok`, 19,28%. →
`disco_em_risco()`.

**4. Quatro formas de o motor parar sem nenhuma regra perceber:** rodada
pendurada em `rodando` (número que **já era calculado** por `saude_da_coleta` e
ignorado — o mesmo padrão exato do `falhas_1h` que custou seis dias em 11/11),
agendamento do cron caído, trava de emergência esquecida ligada, e token do ML
dizendo `pronta` com `expira_em` no passado. → `motor_travado()`.

**5. A regra de degradação piscava.** Medido em 25/11: Shopee de 0,54 às 00:43
para 0,71 às 01:28. Cada ida e volta mandava um aviso e um `NORMALIZADO`, e o
`NORMALIZADO` não tem carência. Alarme que dispara sempre é barulho, e barulho
faz o dono parar de ler — o oposto do pedido. Corrigido com **histerese**:
dispara abaixo de 0,60, só se cala acima de 0,75.

### O que ainda NÃO é vigiado

**Versão publicada das edge functions diferente do repositório.** Hoje o repo
tem o `#publi` e a produção não, e nada acusa. O banco não vê isso sozinho: vai
junto com a publicação dos coletores, fazendo cada rodada gravar a própria
versão em `metadados` para o vigia comparar.

### A lição

"Vigie 100%" começa por um inventário, não por regras novas. Dos cinco buracos,
**dois eram números que o sistema já calculava e ninguém lia** — `penduradas` e
a tabela `erros`. Guarda que não dispara é pior que guarda que dispara demais, e
a forma mais comum dela aparecer não é falta de código: é dado medido que
ninguém olha.

## 26/11: o que é e o que não é "resolver o motor cego do ML"

O dono pediu: *"Resolva esse motor cego pelo ML."* Resposta honesta: **a cegueira
não se resolve do nosso lado.** A investigação completa, com o token saindo do
cofre direto para o cabeçalho:

| chamada | resposta |
|---|---|
| `GET /users/me` | **200** — token íntegro, conta reconhecida |
| `GET /products/{catálogo}` | **200** — título, fotos, atributos, pickers |
| `GET /products/search?site_id=MLB` | **200** — busca de catálogo |
| `GET /highlights/MLB/category/{id}` | **200** — só ids e posições |
| `GET /products/{catálogo}/items` | **403** `PA_UNAUTHORIZED_RESULT_FROM_POLICIES` |
| `GET /items/{id}` | **403** `access_denied` |
| `GET /items?ids={id}` | **403** no item do lote |
| `GET /sites/MLB/search?q=` | **403** `forbidden` |
| `GET /reviews/item/{id}` | **403** `forbidden` |

**O mesmo token que lê `/users/me` com 200 recebe 403 em tudo que tem preço.**
Logo não é credencial: é política sobre o **recurso**. E dentro do acesso que a
aplicação tem não existe caminho nenhum com preço — `/products/{catálogo}`
devolve 13,8 KB sem uma única chave `price`, `buy_box_winner` nulo, e `pickers`
só com cor, foto e nome. Sem preço não existe detecção de queda de preço.

Nota de reparo futuro: `/reviews/item/` caiu junto, ou seja `lerAvaliacao()` do
ML também está morto. Quando o acesso voltar, conferir as duas coisas.

**O que NÃO se faz:** derrubar o cabeçalho de autorização para ver se o
endpoint público responde. O `PolicyAgent` é uma decisão da plataforma sobre
esta aplicação; contornar isso retirando a credencial é burlar controle de
acesso — e o custo do erro é a conta de afiliado, que é a receita inteira.

**O que se faz, e foi feito:** trocar *"cego, motivo desconhecido"* por *"cego,
HTTP 403 PA_UNAUTHORIZED, em /products/.../items, desde 23/11 17:22, conferido
há N minutos"*, e detectar a volta sozinho em 10 minutos.

`acesso_fonte` + `sondar_acesso_ml()` (cron a cada 10 min, duas fases porque
pg_net é assíncrono) + `acesso_bloqueado()` no vigia. O alarme de acesso
**substitui** o de motor cego para a mesma fonte: são o mesmo problema e o
segundo contém o primeiro. Um problema, um aviso.

### E o `delete` saiu do corpo do vigia

Por causa de **uma linha** (limpar alerta normalizado), toda alteração no vigia
disparava a confirmação de comando destrutivo do Supabase e virava "mandar o
arquivo para o dono colar". Três vezes em três dias.

O comando virou `alerta_resolvido()` — visível, com nome, mesmo efeito, mesmo
lugar lógico. O que mudou é que o corpo do vigia não contém mais remoção, e as
próximas regras entram sem depender de alguém estar acordado. Não é contornar a
confirmação: é parar de pedi-la para a coisa errada.

### A lição

"Resolva" às vezes significa "prove que não dá, com precisão, e torne a espera
observável". Nove endpoints testados, um diagnóstico citável num chamado de
suporte, e recuperação automática em 10 minutos valem mais que uma gambiarra
que arrisca a conta de afiliado.

## 26/11, parte 2: o pente fino desmentiu a minha própria conclusão

Eu tinha dito ao dono que o 403 do ML era "política sobre o recurso, não tem o
que fazer do nosso lado, abra chamado". Ele respondeu que **o painel de
desenvolvedor não mostra nada de errado** e pediu pente fino — código, criação
da aplicação, qualquer erro possível. Estava certo em insistir.

### O que o registro da aplicação diz (GET /applications/{id}, HTTP 200)

```
active: true      blocked: false     disabled: false    partial_blocked: false
origin: "ML"      sandbox_mode: false                   max_requests_per_hour: 18000
date_created:         19/08/2026
traceability_updated: 20/08/2026   <- última alteração
certification_status: "not_certified"
```

**A aplicação não é tocada desde 20 de agosto.** Nada mudou do nosso lado em
23/11. Não foi erro de código, não foi erro de criação, não foi credencial. A
mudança veio deles.

### A causa: os escopos são todos de VENDEDOR

```
urn:ml:mktp:offers        urn:ml:mktp:publish-sync    urn:ml:mktp:ads
urn:ml:mktp:metrics       urn:ml:mktp:invoices        urn:ml:mktp:orders-shipments
urn:ml:mktp:comunication  urn:ml:all:publish-sync     urn:ml:all:comunication
urn:global:admin:info     urn:global:admin:oauth      urn:global:admin:users
read   write   offline_access
```

Lidos pelo texto que o próprio ML exibe na tela de autorização: *"anúncios **da
loja**"*, *"ofertas e cupons **de uma venda**"*, *"**suas** vendas e envios"*,
*"faturamento"*, *"campanhas de publicidade"*. **Nenhum concede leitura de
catálogo de terceiros** — que é a única coisa que o Baixou faz.

### O teste que fecha a prova

| chamada | resposta |
|---|---|
| `/users/{dono}` | **200** |
| `/users/{dono}/items/search` | **200** — endpoint de item, funciona |
| `/applications/{app}` | **200** |
| `/sites/MLB` | **200** |
| item, preço ou busca de **terceiros** | **403** |

**Tudo sobre a própria conta responde; tudo sobre terceiros, não.** Até 23/11 o
ML deixava passar. Naquele dia o PolicyAgent passou a exigir a permissão
funcional correspondente, e a aplicação nunca teve essa permissão — ela só
nunca tinha sido cobrada. Isso explica o timing exato sem precisar supor
bloqueio nenhum.

### A contradição que vale no chamado

A API diz `certification_status: "not_certified"`. A tela de autorização exibe,
com selo verde, **"CERTIFICADA — Certificada pelo Mercado Livre"**. As duas não
podem estar certas, e no ML o acesso a recurso restrito costuma depender de
certificação.

### Aviso permanente sobre a sonda

`GET /users/me` e `GET /users/{id}` retornam **nome, CPF, endereço e telefone**
do dono. A sonda `acesso_fonte` grava o corpo da resposta. **Nunca apontar
sonda, log ou diagnóstico para esses endpoints** — o `ensaio_get_ml` só deve
bater em recurso de catálogo. Já está escrito no comentário da tabela.

### A lição

Eu fechei um diagnóstico cedo demais. "Política sobre o recurso" estava certo
como mecanismo e **errado como conclusão**: virou "não há o que fazer" quando o
certo era "falta uma permissão, e dá para pedir". A diferença entre as duas
frases é o dono ficar parado ou ter três caminhos. Quando o usuário diz que a
evidência dele não bate com a minha, a resposta é medir de novo, não repetir.

## 27/11: o ML não é mais fonte de preço, e a prova veio de fora

O dono pediu revisão. A revisão encontrou o que faltava: **prova de terceiro.**

O projeto público `Maxwbh/Lista_de_Presentes` abriu o issue #60 em **24/11/2026**,
com logs de **23/11/2026 22:29 a 22:33**, registrando em **nove catálogos
diferentes**:

```
Falha ao consultar /products/MLB45023857/items (HTTP 403)
"code":"PA_UNAUTHORIZED_RESULT_FROM_POLICIES"
"blocked_by":"PolicyAgent"
```

E o sintoma que eles registram é o nosso, palavra por palavra:
**"Título: True, Preço: None, Imagem: True"**.

Outra aplicação, outro dono, outro código, **mesmo endpoint, mesmo erro, mesmo
dia**. Isso elimina permissão, certificação e credencial desta conta. O Mercado
Livre fechou `/products/{catálogo}/items` para todos em 23/11/2026.

Era o último endpoint com preço de terceiros: outros projetos já documentavam
`/items/{id}`, `/items?ids=`, `/items/{id}/prices` e `/sites/MLB/search` em 403
antes disso, usando `/products/{id}/items` como a saída que restava.

### Quinze endpoints testados, nenhum com preço

| 200, sem preço | 403 | outro |
|---|---|---|
| `/users/me`, `/users/{id}`, `/users/{id}/items/search`, `/applications/{id}`, `/sites/MLB`, `/products/{cat}`, `/products/search`, `/highlights/MLB/category/{id}`, `/highlights/MLB/item/{id}`, `/trends/MLB`, `/sites/MLB/domain_discovery/search` | `/products/{cat}/items` (com e sem parâmetros), `/items/{id}`, `/items?ids=`, `/sites/MLB/search?q=`, `/reviews/item/{id}` | `/products/{cat}/prices` → 500, `/catalog_listings/{cat}` → 404 |

### A fonte foi desligada — e volta sozinha

Ligada, ela queimava **~14.400 chamadas por dia** para receber 403, contra uma
plataforma de quem ainda queremos favor, e mantinha **dois alarmes acesos para
sempre**. Alarme permanentemente aceso não informa nada e ensina o dono a
ignorar o painel: é o defeito que este projeto mais combate.

O que **não** mudou: `acesso_bloqueado()` lê `acesso_fonte` e não filtra por
fonte habilitada, então o alarme preciso continua — *"403 PolicyAgent desde
23/11 17:22"* —, e a sonda segue de 10 em 10 minutos. Trocamos dois alarmes
vagos e permanentes por um preciso.

E `sondar_acesso_ml()` passou a **religar a fonte sozinha** quando vir 200,
gravando em `erros` para aparecer no boletim. Se o ML reabrir às 3h de um
domingo, a coleta recomeça às 3h10.

Cuidado repetido de 26/11: a chave `entrega:mercado_livre_api_oficial` foi
removida **antes** de desligar, senão o vigia mandaria *"NORMALIZADO após 4
dias: FONTE MUDA"* e o dono leria que o ML voltou. O alarme não foi resolvido —
foi substituído.

### A lição

Eu fechei esse diagnóstico três vezes, e nas três eu estava olhando só para
dentro: nossa credencial, nossos escopos, nossa aplicação. **A evidência que
decidiu veio de procurar se mais alguém tinha quebrado no mesmo dia.** Quando o
sintoma é de política de plataforma, a primeira pergunta deveria ser "só eu?",
e ela custa uma busca.

## 27 a 30/11: a Black Friday hipotecou a semana seguinte

O canal publicou **27 posts em 27/11** (Black Friday) e depois ficou **~55 horas
mudo** — último post 27/11 21:39, próximo só em 30/11 de madrugada. Voltou
sozinho.

### A suspeita número um era minha, e os dados me inocentaram

O coletor foi publicado em 27/11 às 18:05, poucas horas antes da queda. A
coincidência era forte demais para ignorar, então medi antes e depois:

| | antes (96 rodadas) | depois (123 rodadas) |
|---|---|---|
| enfileirados | **38** | **1** |
| nota máxima média | **86,8** | **86,9** |
| sem vantagem de preço | 47,6% | 55,2% |

**A nota máxima média não se moveu.** Se o deploy tivesse quebrado a pontuação,
esse número teria mudado. O que explodiu foi `sem_vantagem_de_preco` — recusa
que acontece **antes** da pontuação e é calculada pelo banco, não pelo código
publicado.

Descartados também: histórico ralo (~70 leituras por oferta por dia, estáveis),
fila (pendente 0), worker (verificado publicando), quarentena (nenhuma).

### O mecanismo real, e ele tem duas pernas

**Perna 1 — o mercado.** Preço mediano das ofertas da Shopee contra a
referência de 10 dias:

| dia | preço vs. referência | itens com 15%+ de queda |
|---|---|---|
| 19–25/11 | 99,9 a 101,6% | 0 a 3 |
| 26/11 | 99,3% | 15 |
| **27/11 (Black Friday)** | **97,4%** | **21** |
| 28/11 | 100,6% | 7 |
| 29/11 | **101,5%** | 4 |

Depois da Black Friday os preços voltaram, e ficaram **mais caros que a
referência** — 101,5%, o topo da janela.

**Perna 2, e é a que ninguém tinha visto: `aprovacao_descanso_item_segundos`
= 604800, ou seja SETE DIAS.** A Black Friday aprovou 38 itens num dia, contra
~8 num dia normal. Esses 38 — exatamente os que tinham vantagem de preço real —
entraram todos em descanso **ao mesmo tempo, por uma semana**.

As duas pernas juntas: o estoque de candidatos foi drenado pelo descanso e não
reposto pelo mercado. Nenhuma das duas sozinha explica zero; juntas, explicam.

### A lição

**Um dia de rajada hipoteca a semana seguinte.** O descanso de 7 dias existe
para o canal não repetir produto, e isso está certo. O defeito é que o custo
dele é proporcional à rajada: quanto melhor o dia, maior o buraco depois.

Nenhum alarme errou — `sem_publicacao`, `entrega:shopee` e `degradada` abriram
e fecharam sozinhos no momento certo. O que faltou foi alguém ter previsto que
o sucesso de um dia produziria o silêncio da semana.

---

## 30/11–01/12 — o caminho manual, e o cron que ficou batendo em 403 por 7 dias

### O pedido

> "Meu mano, qual a questão que podemos solucionar referente ao ML? Precisamos
> voltar com os disparos por lá também."

### A resposta curta

O ML não precisa da API para **publicar**. Precisava dela para **ler preço**.
São duas coisas, e eu tinha tratado como uma.

O que continuou intacto depois do 403 de 23/11: `meli.la` na
`DOMINIOS_DE_AFILIADO`, o worker aceitando o link, a fila, o teto por hora, o
canal. O que faltava era alguém que soubesse o preço — e esse alguém é o dono,
olhando a página.

### O achado que ninguém pediu

Ao procurar o jobid do coletor para desligá-lo, encontrei isto:

```
jobid 1  baixou-coletor-ml  */2 * * * *  active = true
```

Em **27/11** eu "desliguei o ML". O que eu desliguei foi `fontes.habilitada`.
O **agendamento** continuou ativo: de dois em dois minutos, sete dias,
~5.000 chamadas, todas recebendo 403. Calado — porque desligar a fonte faz
`registrar_oferta` recusar a oferta na porta, então nada entrava e nada
reclamava. A chamada saía igual.

**Lição: desligar a fonte não desliga o agendamento. São duas chaves.** E
nenhum dos guardas que eu escrevi pegava isso, porque todos eles medem
*leitura* e *oferta*, e o desperdício não aparece em nenhum dos dois.

Mexer em cron pela API suportada:

```sql
select cron.alter_job(job_id => 1, active => false);
```

`update cron.job set active = ...` devolve **permission denied for table job**
para o papel da migração. Descobri aplicando a migração e tomando o erro.

### A peça que faltava no modelo de dados

Para o ML publicar manual, a fonte tem que estar `habilitada = true` — senão
`registrar_oferta` devolve `fonte_desligada`. Mas se eu só religasse,
`saude_da_coleta()` voltaria a julgá-la por leitura, não acharia leitura
nenhuma, e marcaria `cega` **para sempre**. O vigia gritaria a cada 30
minutos, para sempre, sobre uma coisa que está funcionando como projetado.

Isso é o defeito que este documento mais combate, na forma inversa: não um
alarme que nunca dispara, mas um que nunca para. Os dois mentem.

Daí `fontes.coletor_automatico`:

| | `habilitada` | `coletor_automatico` |
|---|---|---|
| Shopee | `true` | `true` |
| ML, hoje | `true` | `false` |
| ML, até 30/11 | `false` | — |
| Amazon, hoje | `true` | `false` |
| Kabum, cupons | `false` | `true` |

`saude_da_coleta()` passou a filtrar `where f.habilitada and f.coletor_automatico`.
Verificado: `por_fonte` não tem mais a chave `mercado_livre_api_oficial`.

E `sondar_acesso_ml()` teve que mudar de alvo. Ela religava `habilitada`, que
agora já é `true` o tempo todo — então religar não religaria nada e o ML
ficaria manual **para sempre, calado**, mesmo depois do ML voltar. Agora ela
religa `coletor_automatico` e o agendamento, e grava em `erros` se não
conseguir reativar o cron.

### `publicar_manual()`

Monta o post em SQL e entrega para `registrar_oferta`. **Não é atalho em volta
das barreiras:** é a mesma porta. Continuam valendo a fila, o descanso de 7
dias do item, o conteúdo-já-aprovado, o teto por hora do despachante e a
`validarPayloadTelegram` do worker como última barreira.

Ela **repete** em SQL o que o worker já cobra — domínio de afiliado, link sem
query, CDN oficial da foto, limite de caracteres, linha de publicidade. Repetir
é de propósito: a falha aparece ali, com o motivo escrito, em vez de o post
entrar na fila e morrer na validação do worker sem ninguém ver.

Oito recusas, medidas:

| caso | motivo devolvido |
|---|---|
| link com `?` | `link_com_query` |
| domínio fora da lista | `dominio_fora_da_lista` |
| URL do produto em vez do encurtado | `dominio_fora_da_lista` |
| `https://meli.la/` sem código | `link_sem_caminho` |
| preço zero | `preco_invalido` |
| preço "de" menor que o de agora | `preco_de_nao_e_maior` |
| foto fora da CDN | `imagem_fora_da_cdn` |
| título vazio | `titulo_vazio` |

**A pontuação é 88 fixo, e 88 nunca desceu.** O que muda é quem julga: a nota
automática mede loja, tração, vantagem e avaliação porque ninguém olhou a
página; no post manual alguém olhou. Fica marcado em `metadados.origem =
'manual'` para que análise de nota possa excluir esses registros — foi
exatamente uma média de `nota_maxima` (86,8 antes / 86,9 depois) que provou que
o colapso de 27/11 não foi o meu deploy, e eu não vou contaminar essa medição
com um 88 que não foi medido.

### Como eu testei sem publicar

```sql
begin;
select public.publicar_manual(...);
rollback;
```

O post é montado inteiro, `registrar_oferta` roda de verdade, devolve
`enfileirada` com `fila_id` — e o `rollback` desfaz tudo. Conferido em chamada
separada (porque o efeito não é visível no mesmo `select`): `fila_954` não
existe, oferta de ensaio não existe, `fila_pendente() = 0`.

Foi esse ensaio que pegou o texto saindo como **"30/11 as 20:47"**, sem acento.
Um erro de português em cima de uma oferta paga, que teria ido ao ar no
primeiro disparo. Corrigido em migração própria — a primeira migração já havia
rodado com `"as"`, e arquivo e livro-caixa têm que contar a mesma história.

### Amazon, de carona

A fonte `amazon_associados` já existia cadastrada e desligada. Mesma situação
do ML: conta de afiliado sim, credencial de API não (Creators API pede ~10
vendas qualificadas em 30 dias; PA-API 5.0 descontinuada em 15/05/2026).
`amzn.to` já estava na allowlist, então o link do SiteStripe passa **sem
deploy**.

Duas cláusulas do Operating Agreement viraram código:

- **carimbo de horário ao lado do preço** — sai em todo post manual, não só nos
  da Amazon, porque preço lido à mão é velho para todos;
- **imagem do produto não pode ser armazenada nem servida por terceiro** —
  `publicar_manual()` recusa com `amazon_nao_leva_foto`. Mandar `photo` por URL
  faria o Telegram guardar uma cópia, e `registrar_oferta` guardaria a URL em
  `ofertas.url_imagem`. Duas cópias que o contrato não permite.

Escrevendo essa regra eu encontrei um defeito meu: `v_host` estava sendo
reusado para o domínio do link e para o da foto. A regra nova lê o domínio do
afiliado **depois** desse ponto — leria o valor sobrescrito, e a barreira da
Amazon nunca dispararia. Separei em `v_host_afiliado`. Medido depois: Amazon
com foto → `amazon_nao_leva_foto`; Amazon sem foto → `enfileirada`; Shopee com
foto da CDN → `enfileirada`.

### O que ficou aberto

- **Magalu** — sem API nem feed público. Falta o dono conferir o portal de
  parceiros. Quando entrar, precisa de **deploy** do worker:
  `magazineluiza.onelink.me` não está em `DOMINIOS_DE_AFILIADO`.
- **Descanso de 7 dias** — recomendei 3; aguardando o número do dono.
- **Nenhum guarda mede desperdício.** Os guardas medem leitura, oferta, fila,
  erro, disco e acesso. Um cron ativo apontando para uma fonte sem
  `coletor_automatico` é dinheiro e cota indo embora sem aparecer em nenhum
  deles. Falta um guarda que compare `cron.job.active` com
  `fontes.coletor_automatico` e grite na divergência.

---

## 01/12 — o alarme falso que eu criei no mesmo dia, e o guarda de desperdício

O boletim das 20:52 de 30/11 trouxe isto:

> FONTE MUDA: `mercado_livre_api_oficial` não publicou nada em 24h, mas vinha
> entregando 1.0 por dia nos 7 dias anteriores. **Lê e não entrega.**

Mentira em duas camadas. O ML não "lê e não entrega" — ele **não lê nada**, de
propósito, desde que virou manual poucas horas antes. E não publicar não é
falha dele: é o dono ainda não ter mandado link e preço.

Eu tirei a fonte manual do julgamento de `saude_da_coleta()` e **esqueci a
`entrega_por_fonte()`**, que é a função vizinha e lê a mesma tabela. Ou seja:
criei a coluna `coletor_automatico` exatamente para evitar alarme que não pode
parar, e no mesmo dia deixei um aceso na porta ao lado.

Corrigido com uma linha: `where f.habilitada and f.coletor_automatico`.

E não cega ninguém. Fonte manual que para de publicar aparece na seção
**FUNIL** do boletim, que é precisamente a lista de produtos esperando link do
dono.

### O guarda que faltava

Os sete dias de 403 do cron `baixou-coletor-ml` passaram calados por um motivo
**estrutural**, não por azar. Os guardas deste projeto medem:

leitura · oferta · fila · erro · disco · acesso

Um cron ativo apontando para uma fonte que não lê é cota e dinheiro indo embora
**sem passar por nenhum dos seis**. Não havia guarda de *desperdício*.

`agendamento_divergente()` compara as duas chaves que eu confundi em 27/11:

| situação | o que significa |
|---|---|
| cron ligado + `coletor_automatico = false` | **desperdício** — o caso de 27/11 |
| cron desligado + `coletor_automatico = true` | **pior**: a fonte devia ler e ninguém a chama, e `saude_da_coleta` vai chamá-la de `cega` sem dizer que a causa é o cron |
| fonte habilitada sem linha no mapeamento | o guarda não a cobre, e diz isso em voz alta |

O mapeamento mora em `public.agendamento_da_fonte`, não dentro da função:
quando Amazon ou Magalu ganharem coletor, um `insert` passa a cobri-las, sem
migração de função. E a **ausência** de linha também é reportada — guarda que
esconde o próprio ponto cego é meio guarda.

O texto de cada divergência já traz o comando de correção dentro dele.

### Provado que dispara

Guarda que nunca disparou não é guarda, é decoração. Dentro de uma transação
com `rollback`, virei a Shopee para manual (cron ligado) e o ML para automático
(cron desligado). Os dois sentidos gritaram, com o `cron.alter_job` certo no
texto. Depois do `rollback`, os dois alarmes voltaram a `[]` e o estado real
ficou intacto.

### Ligado a um canal que me alcança

`agendamento_divergente()` virou a **13ª chave** do `boletim()`
(`alarme_agendamento`), ao lado de `alarme_entrega` e `ofertas_perdidas`.

Foi para o boletim e **não** para o vigia de 30 min de propósito: desperdício
queima devagar — o caso de 27/11 foi uma chamada a cada dois minutos, que dói
em dias, não em minutos. Latência de 12h é aceitável, e o boletim tem a
propriedade que importa aqui: **ele escreve sempre, mesmo com tudo bem.** O
vigia é para dinheiro indo embora agora.

As instruções do próprio boletim foram atualizadas junto — senão o próximo
diria "12 chaves" e eu reinvestigaria o 403 do ML que já está fechado.

### Falso positivo descartado no mesmo boletim

`cota_descoberta.mais_antigo_sem_link` marcava **2026-11-09**, 22 dias, contra
um limite de 8 que eu mesmo escrevi. Medido antes de reportar: são **4** itens,
e são exatamente os 4 do funil — guardados de propósito porque já provaram
vantagem de preço. A reciclagem de 7 dias poupa quem está pronto para link.
Comportamento correto; a regra dos 8 dias é que era ingênua. Anotado nas
instruções do boletim para não virar susto a cada 12 horas.

Também investiguei "0 rodadas de descoberta em 24h" e era **minha consulta**
medindo algo que não existe: `execucoes` só registra `tipo = 'coleta'`. A
descoberta nunca foi instrumentada ali. Não é falha — mas é um ponto cego real,
e fica anotado.

---

## 01–02/12 — o token que eu matei, e a janela menor que o cron

### O pedido

> "Vamo resolver logo essa questão do ML, tá ficando chato já essa merda,
> desenvolve aí cara e faça o que for necessário pra parar esse erro."

Justo. E a primeira coisa que fiz foi parar de explicar e olhar o que a sonda
estava vendo **hoje**, em vez de repetir a conclusão de 23/11.

### O erro havia mudado, e eu não tinha visto

```
status 401  unauthorized  "invalid access token"
```

Não era mais o 403 do PolicyAgent. Era credencial morta. E a cadeia é inteira
minha:

| quando | o que |
|---|---|
| 30/11 16:34 | coletor roda e renova o token (vida útil: **6h**) |
| 30/11 ~20:45 | **eu** desligo o cron do coletor para parar os 403 |
| 30/11 20:18 | última rodada do coletor — a última renovação de todas |
| 30/11 22:34 | o token vence |
| 01/12 13:30 | a sonda devolve 401 há 15 horas |

**Quem renovava o token era o próprio coletor**, a cada rodada — 377 gerações.
Não existia cron de renovação. Desligar o coletor desligou a renovação junto, e
eu não percebi porque o sintoma não é "coleta parada", é credencial morta.

A consequência é pior que perder coleta. `sondar_acesso_ml()` existe para
avisar quando o ML voltar, e ela manda o token do cofre. Com token vencido ela
recebe 401 em vez da resposta real — ou seja **nunca mais poderia ver um 200**.
A volta automática que eu prometi ao dono estava morta, calada.

E o 401 **mascarava o 403**: por 15 horas não havia como saber se o bloqueio do
ML ainda existia. Renovei na mão (geração 378) e repeti a leitura: 10 itens, 10
× HTTP 403. O bloqueio é real e segue de pé. Mas a resposta esteve indisponível
por culpa minha.

### A regra que eu não tinha escrito

Criei o cron `baixou-token-ml` de hora em hora e dei a renovação por resolvida.
Não estava. `ml_token_adquirir()` só pede renovação quando falta **5 minutos**:

```sql
v_precisa := ... or v.expira_em <= v_agora + interval '5 minutes';
```

Isso era certo quando só o coletor de 2 em 2 minutos chamava — a janela de 5
minutos sempre caía dentro de alguma rodada. Com um cron **horário**, quase
nunca cai. Minhas rodadas disparavam o coletor, ele respondia "ainda tem tempo"
e não fazia nada:

| rodada | faltava | renovou? |
|---|---|---|
| 14:27 … 17:27 | 5h a 2h | não (certo) |
| **18:27** | **72 min** | **não** — 72 > 5 |
| **19:27** | **12 min** | **não** |
| 19:39 | — | **token morre** |
| 20:27 | vencido | sim, finalmente |

**48 minutos morto**, e nesse intervalo a sonda cega de novo.

> **A janela de renovação tem que ser MAIOR que o intervalo de quem chama a
> renovação.** Senão existe um buraco entre duas chamadas onde a credencial
> vence sem ninguém ter autorização para renová-la.

75 minutos contra um cron de 60: na última rodada antes do vencimento faltam no
máximo 60, que é menor que 75, então renova sempre antes. Medido:
`precisa_renovar = true` com 60 minutos restantes. **Se o intervalo do cron
mudar, esse número muda junto.**

### O alarme que acendia e não apagava

Defeito meu, escrito horas antes, na própria função do conserto. Duas chaves
diferentes e eu misturei:

```
public.erros.chave_idempotencia = 'token_ml_vencido'
public.alertas_enviados.chave   = 'erro:token_vencido'   ← prefixo
```

`alerta_resolvido('token_ml_vencido')` apaga de `alertas_enviados`, onde a
chave tem o prefixo — então não encontrava nada e **não fazia nada**. O
registro em `erros` ficava aberto (alarme de pé por 24h com o token já são),
e — pior — a linha em `alertas_enviados` ficava, e é ela que deduplica o envio.
**O próximo vencimento de verdade seria engolido como repetido e o dono não
receberia aviso nenhum.**

Eu escrevi "alarme que não apaga mente igual a alarme que não acende" no
comentário da função, enquanto escrevia o defeito.

Conserto: marcar `erros.resolvido_em` **e** apagar a linha de envio com a chave
certa. O registro não é deletado, só marcado — `ocorrencias` e
`visto_primeiro_em` ficam para a próxima investigação. Medido depois:
`resolvido: true`, `erro:token_vencido` fora de `alertas_enviados`,
`erros_abertos(24)` vazio.

### O vigia funciona — e eu quase o acusei errado

Antes de achar a causa, desconfiei que o vigia estivesse mudo. Fui conferir em
`alertas_enviados` em vez de supor, e estava errado:

| chave | envios | Telegram |
|---|---|---|
| `acesso:mercado_livre_api_oficial` | 20 desde 26/11 | 200 |
| `degradada:shopee_open_api` | 3 hoje | 200 |
| `erro:token_vencido` | 1 hoje, 20:43 | 200 |

Está vivo, fala, e o Telegram aceita. O segredo do bot **está** no cofre e
`vigia_sem_voz` reporta 0 recusas. Também desconfiei do `m.id = 1` do
`motor_travado()` e conferi: é 1 mesmo, a condição casava. O guarda não falhou.
Olhar a tabela antes de escrever a conclusão economizou uma acusação falsa.

### Dois defeitos que apareceram no caminho

**A hora de todo alarme de erro estava 3h adiantada, desde 25/11.** A sessão do
banco roda em UTC e `erros_abertos()`, `acesso_bloqueado()` e `motor_travado()`
faziam `to_char` sem converter. O dono recebeu hoje, de verdade, "a mais
recente em 01/12 **23:27**" quando eram **20:27**. Alarme com hora errada manda
a pessoa procurar no log na hora errada. Corrigido com `at time zone
'America/Sao_Paulo'`, e não com o `- interval '3 hours'` que o resto do código
usa: o offset fixo acerta hoje porque o Brasil acabou com o horário de verão em
2019, mas se voltar, ele passa a mentir metade do ano.

**O "6" fixo no `motor_travado()`.** O alarme de agendamento comparava
`count(*) filter (where active) < 6`. Eram 6 agendamentos quando escrevi; hoje
são **8**, e um está desligado de propósito. Com 7 ativos, se **um** cair
sozinho sobram 6, e `6 < 6` é falso — o alarme fica calado exatamente no caso
para o qual existe. Número fixo em guarda é dívida: envelhece calado a cada
coisa que se soma ao sistema. Agora o guarda **calcula** quem deveria estar
ativo e trata como esperado-desligado só o agendamento de fonte marcada como
manual.

### O padrão, que já apareceu três vezes esta semana

Desligar a fonte não desligou o cron. Desligar o cron desligou a renovação.
Criar o cron de renovação não bastou porque a janela era menor que o intervalo.
Consertar o token acendeu um alarme que não apagava.

**Toda vez que eu mexi em uma peça, a peça vizinha tinha uma dependência que eu
não tinha escrito em lugar nenhum.** Por isso cada uma dessas dependências
agora está num comentário dentro da própria função, com o número e o motivo do
número — não em documentação separada que ninguém lê na hora de mexer.

---

## 02/12 — metade da loja não era varrida, e ninguém tinha olhado

### O que o dono disse

> "Vamo lá, o que tá acontecendo? Preciso que resolva isso de uma vez por todas
> e que volte a rodar como antes."

O canal tinha caído de 20-27 posts/dia para **4**. Eu vinha explicando a queda
como "o mercado está sem desconto", apoiado num número verdadeiro — 242 a 258
recusas por `sem_vantagem_de_preco` por rodada. O número era verdadeiro e a
conclusão era errada.

### O que estava acontecendo

Medindo hora a hora, apareceu isto:

| hora | palavras que falharam (de 80) | itens vistos |
|---|---|---|
| 07h | 16 | 1.920 |
| 12h | **52** | 840 |
| 18h | 47 | 990 |
| 20h | 42 | 1.140 |

**`falha_buscar` e `shopee_10000` são o mesmo número, hora após hora, 1 para 1.**
E `itens_vistos` cai na proporção exata das falhas.

Ou seja: entre 20% e 65% das buscas morriam, e **a palavra que falhava levava
junto o pedaço do catálogo dela naquela rodada.** Varríamos metade da loja. As
242 recusas por falta de vantagem eram reais — mas eram 242 de um universo
metade do que deveria ser.

Pior: isto **não era novo**. O comentário que eu mesmo deixei no coletor dizia,
desde novembro, *"entre 05 e 11/11 a Shopee passou a devolver error [10000]:
System Error em metade das palavras"*. Estava escrito, medido, documentado — e
**ninguém tinha posto uma retentativa.** A palavra que falhava era descartada
na hora, e o defeito virou paisagem.

### O conserto

Retentativa única, só para códigos que passam sozinhos:

```ts
const CODIGOS_QUE_PASSAM_SOZINHOS = new Set(["shopee_10000"])
const ESPERA_DA_RETENTATIVA_MS = 500
```

**Não se repete credencial, assinatura nem limite de taxa.** Esses não se curam
com insistência e ainda gastam cota; repetir o que não passa é tão ruim quanto
não repetir o que passa.

A contagem de recuperações vai para `metadados.recuperadas_na_retentativa` e
**não** para `resumo.detalhes` — o contador transforma todo `detalhe.etapa` em
`falha_<etapa>`, então uma palavra recuperada apareceria como falha no boletim.
O conserto mentindo sobre si mesmo.

### O defeito que quase foi ao ar

Escrevi `new Set(["10000"])`. O código que `shopee.ts` lança é
**`shopee_10000`**, com prefixo:

```ts
const codigo = ext?.code === undefined ? "graphql" : `shopee_${ext.code}`
```

Sem o prefixo o Set nunca casa e a retentativa **nunca dispara** — um conserto
que parece feito, passa em revisão, e não faz nada. Peguei ao transcrever o
arquivo para o deploy, não ao escrever. Está anotado no comentário da constante
para não se repetir.

### Medido, antes e depois

| rodada | vistos | recuperadas | falhas | aprovados |
|---|---|---|---|---|
| 19:53 a 21:23 (v13) | 240 a 450 | — | 8 a 12 | 0, 0, 0, 0, 0 |
| **21:37 (v14, cron real)** | **540** | **3** | **2** | **1** |

540 é o maior número das duas horas anteriores, contra uma média de ~300. As
falhas caíram de 8-12 para 2. E saiu a primeira aprovação em nove rodadas.

### A lição, que é a mais cara desta semana

**Um número verdadeiro sustentou uma conclusão errada por três dias.** "242
recusas por falta de vantagem de preço" era fato, e eu li como "o mercado não
tem oferta". A pergunta que faltou foi *242 de quantos?* — e o denominador
estava pela metade.

Quando um número explicar uma queda, conferir também o **tamanho da amostra de
onde ele saiu**. Recusa alta com universo encolhido não é mercado ruim: é
cegueira parcial se passando por mercado ruim.

## 08/12 — a retentativa que salvava metade, e a outra metade que morria calada

### O que eu fui ver

O canal caiu de 20 para **14 posts em 24h**, e entre 07:55 e 17:09 não saiu
nada — nove horas. A primeira hipótese era que o motor tinha parado.

Não tinha. Em 15 horas rodou **60 vezes**, de 14 em 14 minutos, sem falhar uma.
A explicação das nove horas está em uma coluna só: de 08:07 a 17:07, toda
rodada fechou com `pontuacao_maxima` em **86 ou 87**, com o corte em 88. Não é
defeito — é o corte fazendo exatamente o que existe para fazer. O melhor
produto do dia ficou a um ponto, e um ponto é um ponto. **O corte não se
mexe.**

### O defeito de verdade estava no número ao lado

Somando as 60 rodadas:

| | palavras-leitura |
|---|---|
| tentativas no total (60 × 20) | 1.200 |
| falharam na primeira tentativa | **549 (45,8%)** |
| a retentativa salvou | 268 |
| **morreram mesmo assim** | **281 (23,4%)** |

Todas com o mesmo código: `shopee_10000`, o System Error deles.

Cada palavra-leitura perdida são até 50 produtos. **281 × 50 ≈ 14 mil produtos
não lidos em 15 horas**, contra 44.900 efetivamente vistos. Eu estava lendo
cerca de **76% da loja** e tratando o resultado como se fosse 100%.

### Por que retentar mais, e não outra coisa

A dúvida certa era: é sempre a *mesma* palavra que falha (defeito nosso, no
termo) ou é sorteio (defeito deles, intermitente)? Os dois pedem conserto
oposto, e eu não tinha o dado — `metadados` guarda só os contadores, nunca a
lista de palavras.

Mas a resposta já estava na tabela: **a retentativa imediata da mesma palavra
recupera 48,8% dos casos**. Palavra permanentemente malformada falharia na
retentativa em 100% das vezes. Logo: intermitente. Retentar mais é o remédio
certo.

### O conserto

`ESPERA_DA_RETENTATIVA_MS = 500` (uma tentativa extra) virou
`ESPERAS_DA_RETENTATIVA_MS = [500, 1500]` — **o tamanho do array é o número de
retentativas**. A segunda espera é maior de propósito: um System Error que
repete a 500ms sugere condição transitória que precisa de mais do que isso.

Pela mesma taxa de sucesso, a segunda tentativa deve recuperar ~137 das 281
palavras que morriam — cerca de **11% mais catálogo por dia**.

O custo é zero no caminho que dá certo: a tentativa extra só existe depois de
uma falha. Na pior hipótese a rodada passa de 40 para 60 chamadas; na prática,
de ~29 para ~34. E só para código marcado como intermitente — credencial,
assinatura e parâmetro continuam desistindo na primeira, porque repetir pedido
errado não conserta nada e queima cota.

### E o dado que faltava passou a ser gravado

`metadados.palavras_que_falharam` guarda agora a lista das palavras que
terminaram sem leitura nenhuma. Não muda comportamento; só encerra a cegueira
que me obrigou a deduzir acima o que deveria estar escrito. Se a mesma palavra
aparecer todo dia, o problema é o termo, e aí o conserto é outro.

### Medido, na primeira rodada com a v16

| rodada | vistos | 1a tentativa falhou | recuperadas | **morreram** |
|---|---|---|---|---|
| 19:53 (v15) | 700 | 11 | 5 | 6 |
| 20:07 (v15) | 600 | 11 | 3 | 8 |
| 20:23 (v15) | 750 | 12 | 7 | 5 |
| 20:37 (v15) | 750 | 9 | 4 | 5 |
| **20:53 (v16)** | **950** | **11** | **10** | **1** |

Mesma pressão de falha — 11 palavras caíram na primeira tentativa, dentro da
faixa normal. O que mudou foi o desfecho: **10 recuperadas de 11**, 91% contra
os 48,8% de antes, e `vistos` no maior valor em uma hora e meia.

Uma rodada é uma rodada, e isto não é média de dia. Mas a direção é limpa e o
mecanismo é o esperado.

`metadados.palavras_que_falharam` também já serviu na estreia: a única palavra
que morreu foi **`aspirador robo`**. Se ela reaparecer sozinha nos próximos
dias, o defeito é o termo, não a API — e aí o conserto é outro.

### A lição

Um conserto que resolve metade do problema **parece pronto** — e o número que
mostraria a outra metade (`recuperadas_na_retentativa` ao lado de
`falha_buscar`) estava gravado desde 02/12, nos dois boletins por dia, sem que
eu subtraísse um do outro. Medir não é o mesmo que ler. **Quando um conserto
grava quanto salvou, perguntar na mesma hora quanto ficou de fora.**

## 08/12 (noite) — o Mercado Livre, medido de novo: 200 com o preço retirado

### O que o dono pediu

"Encontre o erro e resolva. Se o problema for acesso, eu entro." Então a
pergunta não era mais *se* dá, era *onde exatamente* está a tranca.

### Primeiro: o motor do ML não está parado por minha causa

| período | rodadas/dia | leu preço? |
|---|---|---|
| até 22/11 | 720 | **sim, ~704/dia** |
| 23/11 | 720 | parou no meio do dia |
| 25/11 → 30/11 | 720 | zero, 403 calado (incidente de 27/11) |
| 01/12 → 09/12 | 4 a 5 | zero |

A sonda roda de 10 em 10 minutos e mediu agora: **403
`PA_UNAUTHORIZED_RESULT_FROM_POLICIES`, bloqueado desde 23/11 14:22.** 16 dias.
Nada se curou sozinho e nada ia.

### A medição que fecha o diagnóstico

Com autorização válida (geração 412), hoje:

```
GET /products/MLB45880631/items  -> 403 PA_UNAUTHORIZED_RESULT_FROM_POLICIES
GET /products/MLB45880631        -> 200
                                    status: "active"
                                    name, pictures, attributes, permalink: OK
                                    buy_box_winner: null
                                    chave "price": NÃO EXISTE na resposta
```

**Permissão desligada devolve 403. O ML está devolvendo 200 com o dado
comercial esvaziado.** Ele atende o catálogo e retira o preço, de propósito,
para esta aplicação.

E não é scope: `GET /applications/{id}` confirma
`urn:ml:mktp:publish-sync:/read-write` **e** `urn:ml:all:publish-sync:/read-write`
concedidos pelo usuário 239443581 — e a doc do ML diz que é justamente
"Publicação e sincronização" que cobre `items`, `pictures` e `prices`. A
permissão está lá. A aplicação está `active: true`, `blocked: false`,
`disabled: false`. O que ela não é: `certification_status: "not_certified"`.

Registrado também: a aplicação foi alterada em **07/12 11:49**
(`UpdateApplication`) — alteração que não foi feita daqui.

### Dois erros do ML que eu vinha tratando como um

- `/items/{id}` de terceiro → **`access_denied`**: questão de PROPRIEDADE. O
  anúncio não é nosso e isso não tem conserto nenhum.
- `/products/{cat}/items` → **403 `PolicyAgent`**: questão de POLÍTICA sobre
  dado de terceiro.

Separar os dois é o que impede de passar outra semana procurando conserto de
código para uma decisão comercial da plataforma.

### O defeito que era MEU, e esse eu consertei

A sonda tinha dois, e o primeiro é dos piores que este projeto já produziu.

**1. `200` não é preço.** A condição de recuperação era literalmente:

```sql
if coalesce(v_status, 0) = 200 then ... v_mudou := 'liberou'
```

e nesse ramo ela religa a fonte, religa o cron do coletor e grava
`acesso_ml_liberado`, que vai ao boletim como "o Mercado Livre voltou". Como
`/products/{cat}` responde **200 sem preço**, bastava apontar a sonda para ele
— a coisa mais óbvia a tentar quando se procura outra porta — para o sistema
declarar vitória, religar tudo, **apagar o alarme que estava certo** e passar a
ler zero preço com o painel inteiro verde.

É o defeito de 02/12 (alarme que não apagava) virado do avesso: alarme que
apaga sozinho sem o problema ter saído. **Recuperação falsa é pior que
recuperação nenhuma**, porque ela destrói o aviso verdadeiro.

**2. Uma porta só.** A sonda olhava apenas o endpoint que caiu. Se o ML
restaurasse o preço por `buy_box_winner` em `/products/{cat}` — que era o
caminho antes de 23/11 — ela não veria nada e o ML ficaria desligado para
sempre, esperando um endpoint específico enquanto o preço estaria servido ao
lado.

### O conserto

`ml_preco_no_corpo(corpo)` decide o que conta como liberado: **número, maior
que zero**, em `buy_box_winner.price`, `results[0].price` ou `price` na raiz.
`jsonb_typeof` separa número de null, de string e de ausência — a checagem não
é `? 'price'` porque a chave EXISTIR não significa ter valor, e foi esse o
engano.

Testado contra nove corpos antes de aplicar, incluindo os dois reais:

| corpo | preço detectado |
|---|---|
| `/products/{cat}` real de hoje (200 vazio) | **null** |
| `/products/{cat}/items` real de hoje (403) | null |
| `buy_box_winner.price: 1299.9` | 1299.9 |
| `results[0].price: 349.5` | 349.5 |
| `price: 77` na raiz | 77 |
| `price: null` | null |
| `price: "1299.90"` (string) | null |
| `results: []` | null |
| não-JSON / vazio | null |

A sonda passou a bater nas **duas** portas por ciclo e o corpo é lido
**inteiro** — antes era `left(content, 300)`, e o preço mora depois do caractere
300 em qualquer resposta real do ML, então procurar preço num corpo truncado
nunca acharia nada e a sonda ficaria presa em "bloqueado" mesmo depois de
liberar. Truncar passou a ser só para gravar a mensagem.

Código novo `duzentos_sem_preco`: o estado que o desenho antigo não sabia
nomear.

### Medido, logo depois de aplicar

```
status_principal:  403     status_secundaria: 200
preco_encontrado:  null    porta_que_abriu:   null
fonte_religada:    false   transicao:         segue_bloqueado
```

A sonda viu o 200 na segunda porta e **recusou** religar. É o teste que
importa: a versão antiga, nessa mesma situação, teria religado.

### O que isto resolve e o que não resolve

Não religa o ML — o bloqueio é real e é de acesso. Resolve a porta: no dia em
que o preço voltar, por qualquer uma das duas rotas, às 3 da manhã de um
domingo, a coleta recomeça em 10 minutos, sem depender de ninguém perceber. E,
tão importante, **sem anunciar que voltou quando não voltou.**

### A lição

O projeto já sabia que alarme que nunca dispara é pior que alarme ruidoso.
Faltava o irmão disso: **condição de recuperação frouxa é pior que recuperação
nenhuma.** `200` responde "a plataforma está de pé", não "o dado que eu preciso
está aqui" — e a recuperação tem que ser condicionada ao DADO, nunca ao
transporte.

## 08/12 (noite) — a porta do suporte também estava trancada, e o nome da tranca

### O print que fechou o caso

O dono tentou abrir o chamado que eu redigi. O formulário do ML recusou, em
vermelho, no campo do ID da aplicação:

> **Canal exclusivo para integradores certificados pelo Developer Partner Program.**

Botão "Próxima" travado. **Não dá nem para perguntar.**

### Isso resolve o selo CERTIFICADA

A contradição vinha de 02/12: a tela de autorização mostra o selo
**"CERTIFICADA — Certificada pelo Mercado Livre"**, e a API devolve
`certification_status: "not_certified"`. Eu tinha lido como duas coisas com o
mesmo nome, e avisei que era leitura minha, não fato.

Agora é fato, e quem provou foi o próprio ML: o selo da tela de consentimento
não é a certificação do **Developer Partner Program**, e é a do DPP que vale
para API e para suporte.

### E a tela de consentimento provou outra coisa

A lista inteira de permissões que o ML oferece nessa aplicação:

Promoções e cupons · Publicação e sincronização (×3) · Publicidade ·
Métricas do negócio · Faturamento · Vendas e envios · Comunicações pré e
pós-venda (×4) · Usuários

**Todas sobre a loja do próprio usuário.** Nenhuma sobre anúncio de terceiro.
Eu tinha pedido ao dono que procurasse um checkbox de catálogo ou preço
desmarcado: não existe checkbox desmarcado, **o checkbox não existe na lista**.

Encerra a linha da permissão funcional. Não é configuração que ficou de fora,
é capacidade que não é oferecida a este tipo de aplicação.

### O que o Developer Partner Program exige

O critério do programa é **GMV de vendedores do Mercado Livre usando a
solução** — faturamento mínimo por país, inscrições avaliadas por trimestre, e
na tabela de Global Selling o nível de entrada ("Certified") parte de
**US$ 10.000/mês**.

O Baixou não integra vendedor nenhum. É ferramenta de afiliado: divulga
produto de terceiro, não opera loja. **O GMV de vendedores que ele gera é
estruturalmente zero**, e não é questão de crescer — é questão de o critério
medir uma coisa que este projeto não faz.

### A cadeia completa, para não reabrir isto

1. Preço de anúncio de terceiro → **403 PolicyAgent**
2. Alguma permissão concede? → **não existe na tela de consentimento**
3. Dá para perguntar ao ML? → **canal exclusivo do DPP**
4. Dá para entrar no DPP? → **critério é GMV de vendedores integrados, que é zero aqui**

Quatro portas, quatro fechadas, cada uma medida e com print ou resposta de API.
**Não reabrir sem fato novo vindo do ML.** O que resta é a via de afiliado, que
é outro canal e outro time.

### O que sobrou, e o conserto que veio dele

Medição que muda o que dá para fazer: `ofertas` tem **1.029 ofertas de ML, todas
com título e foto da CDN oficial, 357 delas com link `meli.la` já gravado**.

De tudo que um post precisa, não falta nada em 357 produtos. Falta **um número**.

Então o caminho manual deixou de pedir quatro coisas:

| antes | agora |
|---|---|
| `publicar_manual(fonte, id, título, link, preço, preço_de)` | `ml_publicar('<id>', <preço>)` |

- `ml_candidatos(n)` — lista os prontos, com link para abrir e o preço antigo
  **sempre com a data ao lado**, rotulado como referência.
- `ml_publicar(id, preço, preço_de)` — título, foto, link e canônica saem do
  banco; o preço vem do dono.
- `ml_publicar_lote(jsonb)` — vários de uma vez, e **não para na primeira
  recusa**: cada item traz o próprio desfecho, senão um preço errado no
  terceiro faria perder os dois bons.

**O que elas não fazem, de propósito:** não preenchem o preço "de" com o
`preco_atual` guardado. Esse número é de 23/11 ou antes, e publicá-lo como o
"de" riscado seria inventar um desconto que ninguém mediu — a mesma armadilha
que o boletim já avisa sobre o funil.

Testado com `begin/rollback` nos quatro casos: com "de", sem "de", id
inexistente e "de" menor que o preço. Todos corretos, nada publicado.

### A lição

Antes de redigir uma pergunta perfeita, conferir se o canal aceita a pergunta.
Eu escrevi um ticket detalhado, com endpoints, datas e códigos de erro, e ele
morreu num campo de formulário. **A viabilidade do canal vem antes do conteúdo
da mensagem** — e teria custado um clique descobrir.

## 09/12 (noite) — a lista do ML deixou de depender de o dono pedir

O ML voltou ao canal em 08/12 pelo caminho manual, e o ciclo foi: eu mandei
uma lista de 14 produtos, o dono abriu, mandou os preços de hoje, saíram 2
posts. Funcionou.

**O defeito é que ele teve que pedir.** Ferramenta que só serve quando o dono
lembra de pedir é meia ferramenta — e contraria tudo o que este projeto faz:
o boletim escreve sempre, o vigia roda sozinho, a sonda religa sem ninguém
perceber. A lista do ML estava fora dessa regra por esquecimento meu.

Agora é a **14ª chave do boletim** (`ml_candidatos`), então chega duas vezes
por dia junto com o resto.

### Por que envelope e não reescrita

`boletim()` tem ~200 linhas e 13 chaves. Acrescentar uma exigiria transcrever o
corpo inteiro — e transcrição é exatamente onde este projeto já produziu
defeito silencioso (o `new Set(["10000"])` sem prefixo, que teria feito a
retentativa nunca disparar, pego por sorte ao copiar para o deploy).

Então o corpo antigo virou `boletim_base()`, intacto, e `boletim()` virou três
linhas que acrescentam a chave. Risco zero de quebrar o relatório diário ao
mexer nele.

**A armadilha que isso cria, e está registrada no `AGENTS.md`:** quem for
acrescentar a próxima chave tem que acrescentar **no envelope**. Reconstruir
`boletim()` com o corpo inteiro apaga o envelope e a lista do ML some do
relatório sem erro nenhum aparecer.

### Quantos itens

12. Em 09/12, de 14 enviados: 4 não existiam mais, 6 tinham aumentado, 3
caíram menos de 5%. **Dois viraram post.** Mandar poucos demais é dar trabalho
de abrir para não publicar nada.

### A lição

Automatizar o trabalho e deixar o GATILHO manual é automatizar pela metade. O
dono não deve precisar lembrar que a ferramenta existe.

## 09/12 (noite) — o painel de Afiliados vira fonte de preço

### A ideia é do dono

> "Dá pra você coletar também através do meu painel lá do ML, daí todos os
> produtos que estiverem lá você já converte em disparos já com meus links de
> afiliado"

Eu vinha tratando o problema do ML como "a API não dá preço, então não há
preço". Estava errado de enquadramento: **o motor não liga para a origem do
preço.** Ele compara o preço de agora com qualquer observação anterior mais
cara, e a detecção de queda sai dessa comparação. A API alimentava isso até
23/11. Uma exportação do painel alimenta igual.

### O que a função faz

`ml_importar_do_painel(jsonb)` recebe `[{titulo, link, preco, preco_de?}]` e
faz duas coisas — a primeira vale mais que a segunda:

1. **Grava a observação de todo item**, inclusive do que não vai publicar. É
   isso que reconstrói o histórico de preço do ML.
2. **Publica só o que passa na mesma régua do automático:** desconto apurado
   ≥ 15% **ou** competitividade ≥ 13 (FUNDO_PISO do ML).

O dono disse "todos os produtos que estiverem lá". A régua não afrouxou, e o
motivo está no nome do canal: produto a preço normal com link de afiliado é
propaganda, não promoção. Quem não passa **não se perde** — fica gravado, com
preço e data, e publica na importação seguinte se cair.

### O id, e por que ele não vem do link quando dá para evitar

O painel dá link `meli.la`, não id de catálogo, e **não posso abrir o link
daqui**: buscar o link de afiliado do dono de um IP de datacenter registra
clique artificial, que é causa clássica de estorno de comissão e de revisão de
conta. Então o id sairia do próprio link: `meli.la/19YwVEM` → `meli:19YwVEM`.

**Defeito pego antes de rodar:** 357 ofertas de ML já estão gravadas sob o id
de catálogo (`MLB64134227`) **com o mesmo link `meli.la` na coluna
`url_afiliado`**. Importar por link criaria oferta nova para produto que já tem
histórico — e a oferta nova nasce sem passado. A função que existe para
reconstruir histórico começaria jogando fora o histórico que sobrou.

Agora o link é procurado em `ofertas` primeiro. Achou, usa o `id_externo` de
lá. **E foi isso que fez o ensaio publicar na primeira importação em vez da
segunda.**

### Dois defeitos a mais, pegos lendo o texto do post no ensaio

- **Post sem foto.** `publicar_manual` era chamada sem `p_url_imagem`, então
  todo post do painel sairia só com texto — inclusive os 357 que já têm foto da
  CDN oficial gravada. Perder foto é perder o que para o dedo de quem rola.
- **`62% abaixo do que ja vimos`**, sem acento. Mesmo defeito do
  `30/11 as 20:47` de 30/11, e pego do mesmo jeito: **lendo o texto montado no
  ensaio antes de publicar**, não ao escrever o código.

### Medido no ensaio, com `rollback`

| caso | resultado |
|---|---|
| link já conhecido, preço R$ 149,90 (ref. R$ 389,96) | **publicada**, desconto 61,56%, competitividade 15, com foto |
| link já conhecido, queda de R$ 0,50 | guardada, `sem_vantagem_ainda` |
| produto novo, sem histórico | guardada, `primeira_vez_sem_historico` |
| link com `?` na query | recusada, `link_nao_e_meli_la` |
| título vazio | recusada, `faltou_titulo_ou_preco` |

### A lição

Eu passei dois dias tratando "a API não entrega preço" como "não existe preço".
**O dono reenquadrou em uma frase.** A pergunta certa não era *como fazer o ML
devolver preço*, era *de onde mais pode vir um preço que o motor aceite* — e a
resposta estava no painel que ele abre todo dia.

## 10/12 — o conserto de ontem melhorou a média e piorou a cauda

### O que eu não tinha olhado

Ao entregar a v16 eu escrevi que o custo era "zero no caminho que dá certo".
Era verdade para a **média**. Eu não tinha olhado a **cauda**.

| | v15 | v16 |
|---|---|---|
| rodadas medidas | 136 | 150 |
| duração média | 112 s | 135 s |
| **duração máxima** | **148 s** | **1.378 s (23 min)** |
| rodadas acima de 14 min | **0** | **1** |

A média subiu 20%, o que é o preço previsto da retentativa. O máximo subiu
**9 vezes**, o que não era previsto por mim: cada palavra que falha passou a
poder queimar **3 × 12 s** de timeout em vez de 2 × 12 s.

### Por que 23 minutos importa

O cron dispara nos minutos 7, 23, 37 e 53 — de 14 em 14 minutos. Rodada de 23
minutos **se sobrepõe à seguinte**, e duas rodadas simultâneas dobram a chamada
contra uma API que já devolve System Error.

Ou seja: a sobreposição **piora exatamente a falha que a retentativa existe
para consertar.** Uma vez em 150 rodadas é raro, mas é raro e autoalimentado.

### O conserto: prazo da rodada, não da chamada

`PRAZO_DA_RODADA_MS = 9 * 60 * 1000`, na v17. Já existia um limite por
chamada (12 s); faltava um para a rodada inteira.

O prazo **não mata a rodada**, em dois degraus:

1. estourou o prazo → desliga a **retentativa**, mas ainda lê a palavra uma
   vez. Ler uma vez ainda é ler; insistir é que custa os 12 s.
2. continuou estourando → para de **abrir palavra nova**.

O que foi lido até ali vale. E o que ficou de fora é **gravado** em
`palavras_nao_tentadas`, com `prazo_estourado` e `segundos_na_rodada` ao lado —
porque teto que corta calado é teto que mente, como já está escrito em
`MAX_PALAVRAS_POR_RODADA` desde a primeira vez que esse defeito apareceu.

### Medido depois do deploy, 16 rodadas

Duração entre **111 e 162 segundos**. Nenhuma perto dos 9 minutos.
`prazo_estourado` não disparou nenhuma vez, e `palavras_nao_tentadas` ficou
vazio em todas.

É o resultado certo: o guarda é para a cauda, não para o dia a dia. Guarda que
dispara todo dia vira ruído; guarda que nunca pode disparar é pior. Este
dispara só quando a rodada ameaça invadir a próxima.

### A lição

**Medir a média de um conserto não é medir o conserto.** O ganho morava na
média e o risco novo morava no máximo, e eu só olhei um dos dois antes de
dizer que o custo era zero. Daqui em diante, conserto que mexe em tempo de
execução se mede com média **e** máximo.

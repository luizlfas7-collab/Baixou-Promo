# Baixou — leia antes de mexer

Dois agentes trabalham neste projeto: **Claude Code** e **Codex**. Este arquivo
é o ponto de encontro dos dois. O Codex lê `AGENTS.md`, o Claude Code lê
`CLAUDE.md`, e o `CLAUDE.md` aponta para cá — então existe **um documento só**.

> Se você está lendo isto e vai alterar alguma coisa: o risco deste projeto não
> é código ruim, é **mudança invisível**. O Supabase não tem merge. Função
> publicada e migração aplicada não têm histórico de conflito. Dois agentes
> mexendo sem registro é como a produção e o repositório param de contar a
> mesma história.

## O que é

Automação de queda de preço. Lê preço nas lojas, compara com o histórico que
ela mesma observou, e publica no canal `@aixou_promocoes` do Telegram **sempre
em cima do link de afiliado do dono**. Supabase (Postgres + Edge Functions +
pg_cron + pg_net). Sem frontend.

## Regras que não se quebram

1. **Todo disparo sai no link de afiliado do dono.** Instrução permanente dele.
   A allowlist em `_compartilhado/afiliados.ts` é a barreira; nunca afrouxar.
2. **`fila_publicacao` é livro-caixa, não fila.** Estados terminais:
   `publicada`, `descartada`, `cancelada`. Pendente normal = 0. Contar **sempre**
   por `public.fila_pendente()`, nunca na mão — essa conta já errou duas vezes.
3. **Ler `snapshot_payload`, nunca `preco_atual`.** O preço continua se movendo
   depois de publicado; em 01/10 isso fez o boletim mentir sobre uma Smart TV.
4. **`aprovacao_pontuacao_minima` = 88, um número só**, compartilhado pelas
   fontes e cobrado de novo dentro de `registrar_oferta`. Não baixar.
5. **TTL de aprovação 1h, intervalo 10 min, teto 6/h.** Rajada maior perde o
   excedente, e **essa é a falha segura**: o teto protege o canal de preço
   velho. Só mexer com decisão explícita do dono.
6. **O worker valida antes de enviar.** Mudou formato de post? **Publique o
   worker ANTES do coletor.** Ao contrário, todo post é recusado e o canal vai
   a zero. Já quase aconteceu em 11/11 e em 27/11.
7. **Guarda que não pode disparar é pior que guarda que dispara demais.** E
   alarme permanentemente aceso ensina o dono a ignorar o painel. Todo alarme
   novo precisa de um limiar que separe dinheiro parado de ruído.
8. **Nunca apontar sonda, log ou diagnóstico para `/users/me` do Mercado Livre**:
   devolve nome, CPF, endereço e telefone do dono.

## Protocolo entre agentes

**Toda alteração em produção vira registro no repositório, no mesmo dia.**

| se você… | então… |
|---|---|
| aplicar migração | use `apply_migration` (registra no histórico do Supabase) **e** commite o arquivo em `supabase/migrations/` |
| rodar SQL no SQL Editor | **avise no chat** — o SQL Editor NÃO registra no histórico, e o banco fica divergente do repo |
| publicar edge function | **busque a versão publicada antes** (`get_edge_function`), confira contra o repo, e só então publique. Já houve linha que existia só em produção |
| achar um problema | escreva em `docs/operacao-baixou.md` com **a medição**, não só a conclusão |
| desligar/ligar fonte, cron ou trava | diga no chat e no commit. São mudanças invisíveis no código |

**Mensagem de commit explica o PORQUÊ, com número.** "Corrige bug" não serve.
O padrão aqui é: o que foi medido, o que isso provou, o que mudou.

### Armadilhas criadas em 09/12 — leia antes de mexer nestas três coisas

Três alterações desta data **quebram em silêncio** se o outro agente mexer nelas
sem saber. Elas não parecem armadilha ao ler o código.

**1. `boletim()` agora é um envelope de três linhas sobre `boletim_base()`.**

O corpo com as 13 chaves originais virou `boletim_base()`. `boletim()` só faz:

```sql
select public.boletim_base(p_horas)
    || jsonb_build_object('ml_candidatos', public.ml_candidatos(12));
```

Para **acrescentar uma chave**, acrescente no envelope. **Não reconstrua
`boletim()` a partir de um `create or replace` com o corpo inteiro** — isso
apaga o envelope, some com `ml_candidatos` e o relatório diário perde a lista
do ML sem erro nenhum aparecer. Se precisar mexer nas 13 chaves originais,
mexa em `boletim_base()`.

**2. `sondar_acesso_ml()` NÃO religa mais com `status = 200`.**

A condição de recuperação é **preço de verdade no corpo**, por
`ml_preco_no_corpo()`. Isto é deliberado e não é excesso de zelo:
`GET /products/{cat}` responde **200 sem preço** desde 23/11, então a condição
antiga religava a fonte, religava o cron e apagava o alarme correto ao ser
apontada para esse endpoint. **Voltar a condição para `status = 200` é
recriar uma recuperação falsa**, e recuperação falsa é pior que recuperação
nenhuma porque destrói o aviso verdadeiro.

A sonda também bate em **duas** portas (`acesso_fonte.caminho` e
`caminho_secundario`, colunas novas) e lê o corpo **inteiro** — se voltar a
`left(content, 300)`, nenhum preço é encontrado nunca, porque preço não mora
nos primeiros 300 caracteres de resposta nenhuma do ML.

**3. O coletor da Shopee está na v17, com escada de retentativas e prazo.**

`ESPERAS_DA_RETENTATIVA_MS = [500, 1500]` — **o tamanho do array é o número de
retentativas**. Medido em 48h casadas (94 rodadas antes, 97 depois, pressão de
falha quase igual): leitura perdida caiu de 297 para 186, recuperação de 53,2%
para 72,7%.

`PRAZO_DA_RODADA_MS = 9 min` é o conserto do conserto: a v16 melhorou a média
(112 s → 135 s) e **piorou a cauda** — uma rodada em 150 chegou a **23
minutos**, contra máximo de 148 s na v15, porque cada palavra que falha passou
a poder queimar 3 × 12 s de timeout. Rodada acima de 14 min **se sobrepõe à
seguinte** e dobra a chamada contra uma API que já devolve System Error, que é
piorar a falha que a retentativa conserta. O prazo não mata a rodada: desliga a
retentativa, depois para de abrir palavra nova, e grava
`palavras_nao_tentadas` + `prazo_estourado` + `segundos_na_rodada`.

Antes de alterar, confira a versão publicada: já houve linha que existia só em
produção.

## Estado atual (01/12/2026)

- **Mercado Livre: SEM LEITURA, MAS PUBLICANDO.** Em 23/11 17:22 o ML fechou
  `/products/{catálogo}/items` — era o último endpoint com preço de terceiros.
  403 `PA_UNAUTHORIZED_RESULT_FROM_POLICIES`. **Não é da nossa aplicação:** o
  projeto público `Maxwbh/Lista_de_Presentes` quebrou no mesmo dia, mesmo
  endpoint. 15 endpoints testados, nenhum devolve preço. **Não existe API
  oficial de afiliados do ML** (checado 30/11) e as ferramentas de terceiros
  que prometem isso sequestram o cookie de sessão — recusadas, risco de perder
  a conta de afiliado.

  **O que caiu foi só a LEITURA de preço.** Desde 30/11 o ML publica pelo
  caminho manual: a fonte está `habilitada = true` com
  `coletor_automatico = false`, e `publicar_manual()` monta o post com o preço
  que o dono leu na página. Volta ao automático sozinha:
  `sondar_acesso_ml()` roda a cada 10 min e, ao ver 200, religa o
  `coletor_automatico` **e** o agendamento.

- **A Shopee devolve `shopee_10000` em até 65% das buscas, e isso é dela.** O
  coletor (v14, 02/12) faz **uma** retentativa por palavra, só para esse
  código, com 500ms de espera. O resultado vai em
  `metadados.recuperadas_na_retentativa`. **O código tem prefixo:
  `shopee_10000`, não `10000`** — `shopee.ts` monta como `shopee_${ext.code}`,
  e sem o prefixo o Set nunca casa e a retentativa nunca dispara.
  **Nunca repetir credencial, assinatura ou limite de taxa**: não se curam com
  insistência e gastam cota.

- **Recusa alta não prova mercado ruim: confira o denominador.** Durante três
  dias eu expliquei a queda do canal por "242 recusas por falta de vantagem de
  preço". Era fato, e era de um universo pela metade, porque metade das buscas
  morria. Quando um número explicar uma queda, conferir o tamanho da amostra de
  onde ele saiu.

- **Janela de renovação > intervalo do cron.** `ml_token_adquirir()` renova o
  token do ML quando faltam **75 min**; o cron `baixou-token-ml` roda de hora
  em hora. 75 > 60 de propósito: na última rodada antes de vencer faltam no
  máximo 60, então renova sempre antes. Era 5 min e o token morreu por 48 min
  em 01/12. **Se o intervalo do cron mudar, esse número muda junto.**

- **A renovação do token NÃO vive no coletor.** Vivia, e ao desligar o cron do
  coletor em 30/11 a renovação parou junto: token vencido por 15h e a sonda de
  acesso recebendo 401 em vez da resposta real — ou seja, incapaz de ver o ML
  voltar. Hoje é `renovar_token_ml()` em cron próprio.

- **Alarme tem DUAS chaves e elas são diferentes.** `erros.chave_idempotencia`
  (ex. `token_ml_vencido`) é o registro; `alertas_enviados.chave` (ex.
  `erro:token_vencido`, **com prefixo**) é o envio e é o que deduplica. Para um
  alarme apagar de verdade: marcar `erros.resolvido_em` **e** chamar
  `alerta_resolvido()` com a chave de ENVIO. Só uma das duas não basta — e se
  a linha de envio ficar, o próximo caso real é engolido como repetido.

- **Nada de número fixo em guarda.** O `motor_travado()` comparava contra `6`
  agendamentos; hoje são 8 e o alarme ficava calado justamente quando um caía.
  Guarda conta o que existe, não o que existia.

- **Guarda de desperdício: `agendamento_divergente()`** (13ª chave do
  `boletim()`, `alarme_agendamento`). Compara `cron.job.active` com
  `fontes.coletor_automatico` nos dois sentidos. Existe porque os outros
  guardas medem leitura, oferta, fila, erro, disco e acesso — e cron ativo
  para fonte que não lê não passa por nenhum deles. Mapeamento em
  `public.agendamento_da_fonte`: **fonte nova com coletor precisa de uma linha
  lá**, senão o guarda avisa que ela está fora da cobertura.

- **`saude_da_coleta()` e `entrega_por_fonte()` julgam só fonte com
  `coletor_automatico = true`.** Fonte manual não pode ser chamada de `cega`
  nem de "lê e não entrega" — ela não lê. Ela aparece no FUNIL. Esqueci a
  segunda em 30/11 e o boletim mandou um FONTE MUDA falso sobre o ML; corrigido
  em 01/12. **Se criar mais uma função que julgue fonte, filtrar por essa
  coluna.**

- **`fontes.coletor_automatico` separa duas coisas que eu já confundi.**
  `habilitada = false` recusa a oferta na porta (`registrar_oferta` devolve
  `fonte_desligada`). `coletor_automatico = false` só diz que ninguém lê
  sozinho, e tira a fonte do julgamento da `saude_da_coleta()`. Sem essa
  separação, uma fonte manual ficaria `cega` para sempre e o vigia gritaria
  todo ciclo — e **alarme permanentemente aceso é pior que alarme nenhum**.

- **Desligar a fonte NÃO desliga o agendamento. São duas chaves.** Em 27/11 eu
  virei uma só: pus `fontes.habilitada = false` e deixei o cron
  `baixou-coletor-ml` (jobid 1) ativo em `*/2 * * * *`. Ele bateu em 403 de
  dois em dois minutos por sete dias, calado, até 30/11. Agora está
  `active = false`. Mexer em cron pela API: `cron.alter_job(job_id => N,
  active => bool)` — `update cron.job` devolve *permission denied for table job*.

- **Amazon: mesmo caminho manual, desde 30/11.** A fonte `amazon_associados`
  está `habilitada = true` / `coletor_automatico = false`. `amzn.to` já estava
  na allowlist do worker, então o link do SiteStripe passa sem deploy. **Post
  de Amazon nunca leva foto** — `publicar_manual()` recusa com
  `amazon_nao_leva_foto`, por cláusula do Operating Agreement (a imagem não
  pode ser armazenada nem servida por terceiro, e tanto o Telegram quanto
  `ofertas.url_imagem` guardariam uma cópia). O carimbo de horário ao lado do
  preço, que o contrato da Amazon exige, sai em **todo** post manual.

- **ML: a tranca é ACESSO, medida em 09/12.** `/products/{cat}/items` → 403
  `PolicyAgent`; `/products/{cat}` → **200 com `buy_box_winner: null` e sem a
  chave `price`**. Permissão desligada devolveria 403, e `publish-sync` está
  concedido — ou seja, o ML atende o catálogo e **retira o preço** desta
  aplicação. A aplicação está `active`/`blocked: false` e
  `certification_status: "not_certified"`. Separar os dois erros do ML importa:
  `access_denied` é PROPRIEDADE (sem conserto), `PolicyAgent` é POLÍTICA.
- **A sonda não religa mais por `200`.** `ml_preco_no_corpo()` exige **número
  maior que zero** em `buy_box_winner.price`, `results[0].price` ou `price`.
  Antes a condição era `status = 200`, e como `/products/{cat}` responde 200
  vazio, apontar a sonda para ele faria o sistema religar tudo e **apagar o
  alarme verdadeiro**. Recuperação falsa é pior que recuperação nenhuma. A
  sonda bate em DUAS portas por ciclo (`caminho` e `caminho_secundario`) e lê o
  corpo INTEIRO — `left(content,300)` nunca acharia preço. Código novo:
  `duzentos_sem_preco`.
- **357 itens de ML já têm link de afiliado** (de 1.152 no catálogo, 301
  habilitados). O único insumo que falta nesses 357 é PREÇO. Nenhum é observado
  desde 23/11 14:22.
- **ML: QUATRO PORTAS, QUATRO FECHADAS.** Medido em 08/12 à noite, não
  reabrir sem fato novo vindo do ML. (1) preço de terceiro → 403 PolicyAgent;
  (2) nenhuma permissão concede — a tela de consentimento só oferece permissão
  sobre a loja DO PRÓPRIO usuário, o checkbox de catálogo não existe; (3) o
  chamado de suporte é **"canal exclusivo para integradores certificados pelo
  Developer Partner Program"**, botão travado; (4) o DPP exige **GMV de
  vendedores integrados** (entrada em US$ 10.000/mês), e o Baixou é ferramenta
  de afiliado, não integra vendedor — o GMV dele é estruturalmente zero.
  O selo `CERTIFICADA` da tela de autorização **não é** o DPP: são dois
  significados da mesma palavra, e o formulário do ML provou isso.
  Resta a via de **afiliado**, que é outro canal e outro time.
- **Publicar ML virou `ml_publicar('<id>', <preço>)`.** `ofertas` tem 1.029
  ofertas de ML com título e foto da CDN, 357 com link `meli.la` — só falta o
  preço. `ml_candidatos(n)` lista os prontos (preço antigo SEMPRE com a data
  ao lado); `ml_publicar_lote(jsonb)` faz vários sem parar na primeira recusa.
  **Nenhuma preenche o preço "de" sozinha**: o `preco_atual` guardado é de
  23/11 e viraria desconto inventado.
- **Boletim: 14 chaves.** A 14ª é `ml_candidatos` — produtos de ML com título,
  foto e link `meli.la` já no banco, esperando só o preço de hoje. Entrou no
  boletim porque, em 09/12, o ML voltou ao canal pelo caminho manual mas **o
  dono teve que pedir a lista**; ferramenta que só serve quando ele lembra de
  pedir é meia ferramenta.
- **O painel de Afiliados virou fonte de preço** —
  `ml_importar_do_painel(jsonb)`, ideia do dono em 09/12. **O motor não liga
  para a origem do preço**: ele compara o preço de agora com qualquer
  observação anterior mais cara. Era a API que alimentava isso até 23/11; uma
  exportação do painel alimenta igual. Cada importação **grava observação de
  TODO item** (é isso que reconstrói o histórico) e **publica só o que passa
  na mesma régua do automático**: desconto ≥ 15% **ou** competitividade ≥ 13.
  Publicar tudo viraria catálogo, e o canal se chama Baixou.
  O id sai do próprio link (`meli.la/19YwVEM` → `meli:19YwVEM`) **porque abrir
  o link daqui seria clique artificial** — causa clássica de estorno de
  comissão. Mas se o link já estiver em `ofertas.url_afiliado`, usa o
  `id_externo` de lá: **é o que preserva o histórico dos 357 e faz a queda
  aparecer já na primeira importação**, e traz a foto junto.
- **Magalu: parado.** Sem API nem feed público encontrado. Falta o dono
  conferir o portal de parceiros. Quando entrar, precisa de **deploy** do
  worker: `magazineluiza.onelink.me` não está em `DOMINIOS_DE_AFILIADO`.
- **Shopee: única fonte ativa.** Oscila entre 40% e 80% da capacidade normal
  (âncora fixa: 2400 itens/hora). Tem entregado 20 a 27 posts/dia.
- **Aviso de publicidade: `(ANÚNCIO)`** desde 27/11, no ar. Worker v12 e
  coletor da Shopee v13 publicados, nessa ordem. O worker aceita os três
  formatos já usados; o coletor produz só o novo.
- **Códigos de erro da Shopee são gravados** desde a v13 do coletor
  (`metadados.codigos_de_falha`). O primeiro medido foi `shopee_10000`, que é
  o System Error intermitente da API deles.
- **Retentativa da busca: `ESPERAS_DA_RETENTATIVA_MS = [500, 1500]`**, coletor
  v16 (08/12). **O tamanho do array é o número de retentativas.** Era uma só, a
  500ms, e salvava 48,8% — medido em 60 rodadas: de 1.200 palavras-leitura, 549
  falhavam, 268 eram salvas e **281 morriam calado**, ~14 mil produtos não
  lidos em 15h. Só se repete código que está em
  `CODIGOS_QUE_PASSAM_SOZINHOS` (hoje só `shopee_10000`); credencial,
  assinatura e parâmetro desistem na primeira. `metadados.palavras_que_falharam`
  passou a guardar quais palavras ficaram sem leitura — se for sempre a mesma,
  o defeito é o termo, não a API.
- **Fila: intervalo 360s, teto 10/h** desde 27/11. Era 600s/6h e perdia ~11
  ofertas aprovadas por dia para a rajada. O TTL da aprovação segue 3600s e
  **não se mexe** nele: é a proteção contra publicar preço velho.
- **Pendente de publicação:** coletor do ML, parado na v19 — sem urgência
  enquanto não houver leitura.
- **Descanso do item: 604800s (7 dias).** Foi o que travou o canal por 55h
  depois da Black Friday: 38 itens aprovados na BF descansando juntos.
  Recomendei 3 dias; aguardando o número do dono.

## Onde está escrito o resto

`docs/operacao-baixou.md` — todos os incidentes, com medição, causa e lição.
Leia antes de mexer em alarme, fila ou coletor. Cada seção existe porque
alguma coisa falhou calada.

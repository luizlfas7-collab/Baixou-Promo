# Baixou

Automação que observa preços de marketplace, pontua o que caiu de verdade e
publica no canal do Telegram [`@aixou_promocoes`](https://t.me/aixou_promocoes).
Projeto antes chamado **Sintonia**.

Não tem relação com o Radar Rota nem com o CRM de proteção veicular — são
projetos separados, com contas, bancos e canais próprios.

## Onde roda

| | |
|---|---|
| Supabase | projeto `baixou`, ref `xxskmxhpzbqzxoaffiul`, `sa-east-1` |
| Postgres | 17, com `pg_cron`, `pg_net`, `pgcrypto` e Vault |
| Edge Functions | `baixou-worker`, `baixou-ml-oauth`, `baixou-coletor-ml` |

## Estrutura

```
supabase/
  migrations/          na ordem em que foram aplicadas
  functions/
    baixou-ml-oauth/   conecta o Mercado Livre e guarda o token no cofre
    baixou-coletor-ml/ observa preço, pontua, enfileira
    baixou-coletor-shopee/ mesma coisa para a Shopee, gerando link com subids
    baixou-vigia/      avisa o dono no Telegram privado quando algo para
    baixou-worker/     publica no Telegram
  tests/               testes SQL de comportamento (rodam em Postgres descartável)
    _compartilhado/    validação do post e allowlist de afiliados
```

## Como o motor funciona

```
itens_ml (watchlist)
     ↓  coletor, a cada 5 min
  ofertas → historico_precos
     ↓  desconto verificado contra o próprio histórico
 aprovacoes  (amarra payload + versão exata da oferta)
     ↓
fila_publicacao  (reserva por token, retentativa, raias)
     ↓  worker, a cada 2 min
 publicacoes
```

Apoio: `estado_destino` (reserva durável do canal), `credenciais_ml`,
`configuracoes` (linha única), `execucoes`, `erros`, `auditoria`, `perfis`.

Todas as tabelas têm RLS. O navegador só lê; quem escreve é o `service_role`,
usado pelas Edge Functions.

## As garantias que moram no banco

- **Impossível publicar conteúdo não aprovado.** `fila_publicacao` tem chave
  estrangeira composta para `aprovacoes` em
  `(aprovacao_id, oferta_id, hash_conteudo_oferta, hash_payload)`. Enfileirar
  payload diferente do aprovado é fisicamente impossível.
- **Um envio por destino por vez.** Advisory lock por `canal:destino` mais
  reserva durável em `estado_destino`.
- **Resultado desconhecido vira quarentena**, não retentativa. Se o despacho
  começou e não se sabe o desfecho, o canal trava até `reconciliar_destino`.
- **Renovação de token sob lease.** O refresh do ML é rotativo; duas renovações
  simultâneas matariam a conexão em silêncio.
- **Nada de credencial em `jsonb`** — `contem_dado_sensivel()` roda em CHECK.
- Todo post carrega `PUBLICIDADE • LINK DE AFILIADO`, e toda URL visível
  precisa ser de encurtador de afiliado da allowlist.

## Duas decisões que explicam o resto

**O desconto é o que nós observamos, não o que a loja diz.** O preço "de" que o
Mercado Livre exibe é ignorado. Uma oferta só é aprovada com duas ou mais
leituras a preços diferentes e queda de pelo menos 15%. Por isso o bot precisa
de tempo de observação antes de publicar qualquer coisa.

**A nota é calculada sobre o que deu para observar.** O denominador é a soma
dos pesos *disponíveis*; sinal ausente sai da conta em vez de valer zero. Peso
fixo com zero para o que falta é veneno: quando um endpoint do fornecedor muda,
o componente vira zero permanente e a coleta "funciona" publicando nada.

## O caminho de leitura do Mercado Livre

`/items/{id}` de anúncio de terceiro responde **403** para este tipo de
aplicação — com token, sem token, e com todas as permissões marcadas. Não é
credencial vencida.

O que funciona:

| Endpoint | Traz |
|---|---|
| `/products/{catálogo}/items` | preço, preço original, condição, frete, vendedor |
| `/products/{catálogo}` | título, foto, atributos |
| `/users/{vendedor}` | reputação |
| `/reviews/item/{id}` | avaliações |

Por isso a watchlist guarda o **id de catálogo**. Linha sem `item_id` segue o
vencedor da vitrine — que é o que o leitor vê ao clicar.

## Operação

```sql
select jsonb_pretty(public.saude_da_coleta());       -- a coleta está viva?
select jsonb_pretty(public.ml_conexao_estado());     -- saúde da conexão
select jsonb_pretty(public.vistoria_para_soltar());  -- pré-condições
select jsonb_pretty(public.soltar_trava());          -- libera publicação
select public.puxar_trava();                         -- freio de mão
```

`saude_da_coleta()` é a primeira a consultar quando o canal ficar quieto. Ela
cruza **rodada** com **leitura de preço** de propósito: coletor que roda e não
lê é uma falha diferente de coletor que não roda, e as duas precisam aparecer.
Veredito `muda` significa mais de 20 minutos sem rodada — algo parou.

Cada rodada abre e fecha uma linha em `execucoes`, com contadores e motivo.
Rodada que morre no meio fica em `rodando` e a faxina a encerra como `falhou`
depois de 15 minutos, para que "penduradas" reflita problema de agora.

A trava de emergência é freio de **publicação**, não de observação: com ela
ligada o coletor continua formando histórico, só não enfileira.

## Observar e publicar são coisas separadas

O link de afiliado **não é necessário para observar**. Ele só faz falta na hora
de publicar.

Isso inverte o trabalho do operador. Exigir link no cadastro obrigava a gerar
link no escuro, antes de saber se o produto valia — e por isso a watchlist
ficou em 8 itens por semanas. Base pequena é o que mais limita resultado: o
Baixou só anuncia queda que ele mesmo viu, então oportunidade é função direta
de quantos produtos ele vigia.

Linha sem link observa, forma histórico e pontua igual. Quando passa do corte,
é carimbada em vez de enfileirada:

```sql
select * from public.ml_prontos_para_link();   -- já caiu, só falta o link
select public.ml_item_vincular('MLB00000000', 'https://meli.la/XXXXXXX');
```

Linha sem link **nunca chega à publicação**, por duas barreiras independentes:
o coletor nem tenta enfileirar, e a validação de payload recusaria a URL por
estar fora da allowlist. Uma bastaria; são duas porque publicar link errado no
canal é pior do que não publicar.

Cadastrar item:

```sql
-- Só observando (sem link)
select public.ml_item_observar('MLB00000000', 'Categoria', 'apelido');

-- Já com link, publica sozinho
select public.ml_item_cadastrar(
  'MLB00000000',              -- catálogo (obrigatório)
  'https://meli.la/XXXXXXX',  -- link de afiliado
  'Categoria', 'apelido',
  'MLB0000000000',            -- anúncio (opcional; sem ele, segue o vencedor)
  100                         -- prioridade
);
```

O id de catálogo está na URL pública de qualquer anúncio
(`mercadolivre.com.br/p/MLB…`). A busca da API (`/sites/MLB/search`) responde
403 nesta aplicação, com ou sem token — mesma parede do `/items`.

**Tempo de revisita** é o que decide se queda relâmpago é pega: o coletor lê 10
itens a cada 5 minutos, ou 120 por hora. Com 130 itens, cada um é olhado uma
vez por hora. Crescer a watchlist sem crescer o lote transforma revisita em
horas, e aí o preço já subiu quando o item volta a ser lido.

## Segredos

Nada de segredo neste repositório. O que precisa existir:

- Cofre do banco: `baixou_worker_cron_secret`, `baixou_ml_client_secret`,
  `baixou_ml_access_token`, `baixou_ml_refresh_token`
- Secrets das Edge Functions: `TELEGRAM_BOT_TOKEN`; para a Shopee,
  `SHOPEE_AFFILIATE_APP_ID` e `SHOPEE_AFFILIATE_APP_SECRET`; para o vigia,
  `TELEGRAM_ADMIN_CHAT_ID` (o chat privado do dono com o bot — mande `/start`
  ao bot antes, senão o Telegram recusa a mensagem)

`SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` são injetados pelo Supabase.

## Conectar o Mercado Livre

No DevCenter, o `offline_access` **não se chama assim**: é a caixa
**"Refresh Token"** em *Editar → Configuração e scopes → Fluxos OAuth*. Sem
ela, o ML não emite refresh e a automação morreria a cada 6 horas.

Redirect: a própria URL da Edge Function `baixou-ml-oauth`. Não é preciso
domínio próprio.


## Shopee

`baixou-coletor-shopee` segue o mesmo desenho do coletor do Mercado Livre:
observa, mede, pontua e só então gasta uma chamada de link. A fonte
`shopee_open_api` nasce **desabilitada**; a configuração mora em
`fontes.configuracao`.

```
palavras-chave ─▶ productOfferV2 ─▶ porta de entrada (nota, vendas, preço, comissão ≥ piso)
        ─▶ registrar_oferta_na_raia (só observa, grava histórico)
        ─▶ vantagem_de_preco  ─▶ nota própria ─▶ ordena por preço × comissão
        ─▶ generateShortLink com subids ─▶ validação do payload ─▶ fila
```

**Dois modos**, em `configuracao.modo`:

| Modo | Publica quando | Raia | Observação |
|---|---|---|---|
| `vantagem` (padrão) | o preço está abaixo da própria referência do Baixou (competitividade ≥ 13) | `confiavel` | mantém a promessa do canal; exige dias de histórico por produto |
| `qualidade` | nota e volume de vendas passam, sem afirmar queda | `rapida` | mais volume; só enfileira com `raia_rapida_ativa = true` |

Escolhas que explicam o resto:

- **Comissão ordena, nunca corta.** O corte antigo de 5% saiu da configuração.
  Resta um piso de 1% só para não gastar link em produto que não paga.
- **Faixa de preço é recusada no modo `vantagem`.** Produto com variações tem
  menor preço que muda quando a variação mais barata esgota, e isso fabricaria
  "queda" do nada. `aceita_preco_com_variacao: true` libera, sob seu risco.
- **Nota própria da Shopee** (`pontuacao_minima`, padrão 75). O corte global de
  88 foi calibrado para os sinais do Mercado Livre; a nota é remapeada para a
  escala global sem premiar quem está abaixo do corte da fonte.
- **Nenhum "de R$", percentual ou urgência.** A Shopee não entrega histórico
  próprio; só o que o banco observou pode virar afirmação, e só quando a
  competitividade comprova.

### Ativar (nesta ordem)

```bash
# 1. aplicar a migration 20260903000000 no projeto `baixou`
# 2. guardar as credenciais
supabase secrets set SHOPEE_AFFILIATE_APP_ID=... SHOPEE_AFFILIATE_APP_SECRET=...
# 3. publicar as functions
supabase functions deploy baixou-coletor-shopee --no-verify-jwt
supabase functions deploy baixou-vigia --no-verify-jwt
```

```sql
-- 4. ensaio: observa e relata, nunca gera link nem enfileira
update public.fontes set habilitada = true where slug = 'shopee_open_api';
select public.disparar_funcao('baixou-coletor-shopee');
select * from public.execucoes order by id desc limit 3;   -- confira `metadados.motivos`

-- 5. só depois de ver o ensaio coerente, agendar (a trava de emergência segue sendo o freio)
select cron.schedule('baixou-coletor-shopee', '*/10 * * * *', $$select public.disparar_funcao('baixou-coletor-shopee')$$);
select cron.schedule('baixou-vigia',          '*/10 * * * *', $$select public.disparar_funcao('baixou-vigia')$$);
```

Com `trava_emergencia = true` o coletor da Shopee, como o do Mercado Livre,
observa e forma histórico mas não enfileira.

> **Validar no primeiro ensaio.** Os nomes de campos do GraphQL
> (`productOfferV2`, `generateShortLink`, `subIds`), os códigos de erro
> `10020`/`10030` e o formato de `shopType` foram escritos a partir da
> documentação e das notas do Radar Rota, **sem acesso à API real**. Se o
> ensaio devolver `busca_*` em `motivos`, o ajuste é em `shopee.ts` e os testes
> mostram onde.

## Atribuição: saber o que rende

O Baixou publicou 24 posts em 7 dias e teve 3 cliques. Volume sem medida é
aposta, então cada link da Shopee sai com subids — `bx-<categoria>-<raia>-o<id>`
— guardados em `atribuicoes_de_link`.

O Telegram não mostra venda; o painel de afiliados da Shopee mostra. Exporte o
relatório, cole as linhas e peça o resultado:

```sql
select public.ganhos_importar('shopee', '[
  {"chave_utm":"bx-fonedeouvido-confiavel-o12","periodo":"2026-09-10",
   "cliques":14,"pedidos":2,"comissao":9.50}
]'::jsonb);

select * from public.relatorio_de_retorno(30);   -- comissão por post, por categoria e raia
```

`relatorio_de_retorno` mede **comissão por post**, não comissão total: categoria
com 40 posts parece melhor que uma com 5 só por ter mais chances. Reimportar o
mesmo período substitui, não soma. `sem_link_correspondente` na resposta indica
chave digitada errada ou venda de link que o robô não gerou.

> A chave de junção assume que o relatório da Shopee mostra os subids unidos por
> `-`. Confirme com o primeiro relatório real; se o formato for outro, só a
> chave colada muda — a tabela não.

## Vigia

`saude_da_coleta()` só responde quando alguém pergunta. `baixou-vigia` pergunta
sozinho a cada 10 min e avisa no Telegram privado:

- `coleta_muda` — coleta ligada e nenhuma rodada há mais de 20 min;
- `fila_parada` — robô ligado, trava solta e item pronto há mais de 30 min sem sair.

Cada problema avisa uma vez, repete a cada 6 horas se persistir e avisa de novo
quando se resolve. O banco decide **quando** avisar (`vigia_avaliar`); a função
só entrega e confirma depois que o Telegram aceitou — se o envio falhar, o aviso
volta na próxima rodada. Coleta desligada de propósito não é incidente.

## Testes

```bash
deno test supabase/functions/                      # cliente, pontuação, rodada, vigia
deno check supabase/functions/*/index.ts

# SQL: num Postgres descartável, com as migrations aplicadas em ordem
psql -v ON_ERROR_STOP=1 -f supabase/tests/004_shopee_atribuicao_e_vigia.sql
```

Os testes de rodada usam banco e Shopee simulados: nada toca rede, Telegram ou
Supabase. O teste SQL foi executado contra Postgres 16 com stubs de
`vault`, `pg_cron` e `pg_net`.

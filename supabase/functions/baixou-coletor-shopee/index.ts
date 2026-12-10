import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.112.3"

import { validarPayloadTelegram } from "../_compartilhado/payload.ts"
import { buscarPorPalavra, ErroShopee, type ProdutoShopee } from "./shopee.ts"
import { montarPayload, pontuar } from "./oferta.ts"

const FONTE = "shopee_open_api"
const FORMATO_URL_SUPABASE = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/
const LIMITE_CORPO_BYTES = 2048

/**
 * Teto por rodada, so para impedir que uma configuracao absurda trave a
 * Edge Function. NAO e a regua de quantas palavras o dono quer: essa vive em
 * `palavras_chave`.
 *
 * Ja custou caro uma vez: o teto era 6 e a configuracao passou a ter 14. O
 * coletor cortou nas 6 primeiras EM SILENCIO, e como `metadados.palavras`
 * gravava a contagem DEPOIS do corte, o resumo dizia 6 e batia com o
 * esperado. As 8 palavras novas nunca rodaram, e nada no banco acusou.
 *
 * Por isso agora a rodada grava as duas contagens — configuradas e usadas.
 * Teto que corta calado e teto que mente.
 */
const MAX_PALAVRAS_POR_RODADA = 20

/**
 * Codigos que PASSAM SOZINHOS, e so esses se repete.
 *
 * `10000` e o "System Error" da Shopee, e ele nao e raro. MEDIDO em 02/12,
 * hora a hora: entre 16 e 52 das 80 palavras morriam com esse codigo, e
 * `itens_vistos` caia na mesma proporcao -- 1.920 itens na hora de 16 falhas,
 * 840 na hora de 52. Falha de busca e shopee_10000 sao o MESMO numero, hora
 * apos hora, 1 para 1.
 *
 * Sem retentativa, a palavra que falha leva junto o pedaco do catalogo dela
 * naquela rodada. Com metade das palavras morrendo, varriamos metade da loja --
 * e e essa a explicacao de o canal ter caido de 20-27 para 5 posts por dia,
 * nao "o mercado sem desconto".
 *
 * NAO se repete credencial, assinatura nem limite de taxa: esses nao se curam
 * com insistencia e ainda gastam cota. Repetir o que nao passa e tao ruim
 * quanto nao repetir o que passa.
 *
 * O CODIGO E `shopee_10000`, com prefixo, nao `10000`: shopee.ts monta o
 * codigo como `shopee_${ext.code}`. Escrito sem o prefixo, o Set nunca casa e
 * a retentativa nunca dispara -- defeito que quase foi ao ar em 02/12.
 */
const CODIGOS_QUE_PASSAM_SOZINHOS = new Set(["shopee_10000"])
// Espera antes de cada tentativa extra, em ms. O TAMANHO deste array e o
// numero de retentativas; a espera cresce porque um System Error que repete
// com 500ms costuma precisar de mais tempo. Medido em 08/12: das 549 palavras
// que falharam na primeira tentativa em 15h, a unica retentativa salvou 268
// (48,8%) e as outras 281 morriam sem segunda chance -- ~14 mil produtos nao
// lidos. A segunda tentativa so custa chamada quando a primeira ja falhou.
const ESPERAS_DA_RETENTATIVA_MS = [500, 1500]

/**
 * Teto de tempo da RODADA INTEIRA, nao de cada chamada.
 *
 * O cron dispara nos minutos 7, 23, 37 e 53 -- de 14 em 14 minutos. Rodada
 * que passa disso se SOBREPOE a seguinte, e duas rodadas simultaneas dobram a
 * chamada contra uma API que ja devolve System Error. Ou seja: a sobreposicao
 * piora exatamente a falha que a retentativa existe para consertar.
 *
 * MEDIDO em 72h, depois da v16: a v15 nunca passou de 5 minutos em 136
 * rodadas; a v16 teve 1 em 150 chegando a 23 MINUTOS. O conserto de ontem
 * melhorou a MEDIA (112s -> 135s) e piorou a CAUDA, porque cada palavra que
 * falha passou a poder queimar 3 x 12s de timeout em vez de 2 x 12s. Eu disse
 * que o custo era zero no caminho que da certo: era verdade para a media, e
 * eu nao tinha olhado a cauda.
 *
 * 9 minutos deixa folga para o laco terminar e a execucao fechar antes do
 * proximo disparo.
 *
 * O prazo NAO mata a rodada: ele desliga a retentativa e, se ainda assim
 * estourar, para de abrir palavra nova. O que foi lido ate ali vale, e o que
 * ficou de fora e GRAVADO em palavras_nao_tentadas -- teto que corta calado e
 * teto que mente, como ja esta escrito em MAX_PALAVRAS_POR_RODADA.
 */
const PRAZO_DA_RODADA_MS = 9 * 60 * 1000

/**
 * Quantas paginas de resultado a busca percorre, uma por rodada, girando.
 *
 * ACHADO de 02/12, e e o limite estrutural do coletor inteiro: em 24 horas o
 * motor registrou 39.030 visualizacoes e apenas 392 PRODUTOS DISTINTOS -- a
 * mesma prateleira, cerca de cem vezes por dia. Produtos novos no periodo: 5.
 *
 * A causa e que a busca sempre pediu `page: 1`. Vinte palavras fixas vezes a
 * primeira pagina de cada uma e um catalogo fechado, e dentro de um catalogo
 * fechado so publica quem baixar de preco: 82% das recusas eram
 * `sem_vantagem_de_preco`, o que eu li por tres dias como "o mercado esta sem
 * desconto". Nao estava: a amostra e que era pequena.
 *
 * Girando a pagina a cada rodada, o alcance multiplica sem gastar UMA chamada
 * a mais -- a Shopee cobra por chamada, nao por resultado.
 *
 * O PRECO disso e a frequencia de revisita: cada pagina passa a ser relida de
 * hora em hora em vez de a cada 15 minutos. Isso e aceitavel porque
 * registrar_oferta compara o preco de agora com QUALQUER observacao anterior
 * mais cara, nao so com a ultima -- a queda continua sendo detectada, so que
 * ate uma hora depois. Largura vale mais que frequencia quando so 101 dos 392
 * produtos mudam de preco por dia.
 *
 * 4 paginas porque o cron roda 4 vezes por hora (minutos 7, 23, 37, 53): cada
 * pagina cai exatamente uma vez por hora. Mudar o cron sem mudar este numero
 * desalinha a rotacao.
 */
const PAGINAS_NA_ROTACAO = 4

function exigirVariavel(nome: string): string {
  const valor = Deno.env.get(nome)
  if (!valor) throw new Error(`Variavel de ambiente ausente: ${nome}`)
  return valor
}

function responder(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "content-type": "application/json" },
  })
}

type Resumo = {
  vistos: number
  observados: number
  enfileirados: number
  recusados: number
  falhas: number
  detalhes: Array<Record<string, unknown>>
}

type Filtros = {
  notaMinima: number
  vendasMinimas: number
  precoMinimo: number
  ganhoMinimo: number
  limitePorPalavra: number
  palavras: string[]
  /** Quantas vieram da configuracao, antes do teto. Expoe a truncagem. */
  palavrasConfiguradas: number
}

/**
 * Chave estavel por item e por minuto: rodada repetida nao duplica observacao.
 * Prefixo por fonte porque id da Shopee e do ML podem colidir por acaso.
 */
function chaveObservacao(itemId: string, agora: Date): string {
  return `shopee:${itemId}:${Math.floor(agora.getTime() / 60_000)}`
}

function lerFiltros(configuracao: Record<string, unknown> | null): Filtros {
  const cfg = configuracao ?? {}
  const palavras = Array.isArray(cfg.palavras_chave)
    ? (cfg.palavras_chave as unknown[]).filter((p): p is string => typeof p === "string")
    : []

  return {
    notaMinima: Number(cfg.nota_minima ?? 0),
    vendasMinimas: Number(cfg.vendas_minimas ?? 0),
    precoMinimo: Number(cfg.preco_minimo ?? 0),
    // ganho_minimo substituiu comissao_minima em 20260916234500: o que ordena
    // e preco x comissao, nunca a taxa isolada.
    ganhoMinimo: Number(cfg.ganho_minimo ?? 0),
    limitePorPalavra: Math.max(1, Math.min(Number(cfg.limite_por_palavra ?? 10), 50)),
    palavras: palavras.slice(0, MAX_PALAVRAS_POR_RODADA),
    palavrasConfiguradas: palavras.length,
  }
}

/**
 * Porteira barata, antes de qualquer ida ao banco.
 *
 * Devolve o motivo em vez de um booleano: quando a rodada inteira for recusada,
 * o dono precisa saber se foi preco, nota ou ganho — "0 aprovados" nao diz nada
 * sobre qual numero apertar.
 */
function recusaPorFiltro(p: ProdutoShopee, f: Filtros): string | null {
  if (p.precoAtual < f.precoMinimo) return "preco_abaixo_do_minimo"
  if (f.notaMinima > 0 && (p.nota === null || p.nota < f.notaMinima)) return "nota_abaixo_do_minimo"
  if (f.vendasMinimas > 0 && (p.vendas === null || p.vendas < f.vendasMinimas)) {
    return "vendas_abaixo_do_minimo"
  }
  if (f.ganhoMinimo > 0) {
    if (p.comissao === null) return "sem_comissao_informada"
    if (p.precoAtual * p.comissao < f.ganhoMinimo) return "ganho_abaixo_do_minimo"
  }
  return null
}

async function processarProduto(
  supabase: SupabaseClient,
  produto: ProdutoShopee,
  palavra: string,
  pontuacaoMinima: number,
  ensaio: boolean,
  resumo: Resumo,
): Promise<void> {
  const agora = new Date()
  const chave = chaveObservacao(produto.itemId, agora)

  // Primeira passada sem payload: o banco grava a observacao e devolve o
  // desconto que ELE apurou. priceDiscountRate da Shopee nao entra nisso —
  // preco "de" de loja e marketing, nao observacao.
  const { data: observacao, error: erroObservar } = await supabase.rpc("registrar_oferta", {
    p_fonte_slug: FONTE,
    p_id_externo: produto.itemId,
    p_titulo: produto.titulo,
    p_url_canonica: produto.urlCanonica,
    p_preco_atual: produto.precoAtual,
    p_chave_observacao: chave,
    p_url_afiliado: produto.urlAfiliado,
    p_url_imagem: produto.urlImagem,
    p_metadados: {
      palavra,
      loja: produto.loja,
      loja_oficial: produto.lojaOficial,
      comissao: produto.comissao,
      vendas: produto.vendas,
      nota: produto.nota,
      desconto_alegado: produto.descontoAlegado,
      preco_maximo: produto.precoMaximo,
    },
  })

  if (erroObservar) {
    resumo.falhas += 1
    resumo.detalhes.push({ item: produto.itemId, etapa: "observar", erro: erroObservar.message })
    return
  }

  resumo.observados += 1

  const situacao = (observacao as Record<string, unknown> | null)?.situacao
  if (situacao === "coleta_desligada" || situacao === "fonte_desligada") {
    resumo.detalhes.push({ item: produto.itemId, situacao })
    return
  }

  const descontoBruto = Number((observacao as Record<string, unknown> | null)?.desconto)
  const descontoVerificado = Number.isFinite(descontoBruto) ? descontoBruto : null

  // O link ESTAVEL da oferta, devolvido por registrar_oferta. Na primeira vez
  // que o produto e visto ele e igual ao que veio da API; nas seguintes e o
  // que ja estava gravado. E esse que tem que ir para o post, senao o botao
  // publicado e a tabela divergem e o alarme de link vira ruido permanente.
  const linkBruto = (observacao as Record<string, unknown> | null)?.url_afiliado
  const linkGuardado = typeof linkBruto === "string" && linkBruto !== ""
    ? linkBruto
    : produto.urlAfiliado

  const ofertaId = Number((observacao as Record<string, unknown> | null)?.oferta_id)
  let competitividade: number | null = null

  if (Number.isFinite(ofertaId)) {
    const { data: vantagem, error: erroVantagem } = await supabase.rpc("vantagem_de_preco", {
      p_oferta_id: ofertaId,
    })
    if (!erroVantagem) {
      const bruto = Number((vantagem as Record<string, unknown> | null)?.competitividade)
      competitividade = Number.isFinite(bruto) ? bruto : null
    }
  }

  const sinais = { produto, descontoVerificado, competitividade }
  const pontuacao = pontuar(sinais)

  if (pontuacao.recusa !== null || pontuacao.total < pontuacaoMinima) {
    resumo.recusados += 1
    resumo.detalhes.push({
      item: produto.itemId,
      situacao: "nao_aprovada",
      motivo: pontuacao.recusa ?? "pontuacao_abaixo_do_minimo",
      pontuacao: pontuacao.total,
      // Sem os componentes, saber POR QUE o quase-aprovado nao passou exigia
      // reproduzir a formula na mao em SQL. Foi feito em 04/10 e achou o
      // defeito da tracao — mas so porque deu tempo. A rodada tem a conta na
      // memoria; guardar e de graca.
      componentes: pontuacao.componentes,
      cobertura: Number(pontuacao.cobertura.toFixed(2)),
      ausentes: pontuacao.ausentes,
    })
    return
  }

  const payload = montarPayload(sinais, linkGuardado)
  const validacao = validarPayloadTelegram(payload)

  if (!validacao.ok) {
    resumo.recusados += 1
    resumo.detalhes.push({ item: produto.itemId, situacao: "payload_invalido", erros: validacao.erros })
    return
  }

  if (ensaio) {
    resumo.detalhes.push({
      item: produto.itemId,
      situacao: "ensaio_aprovaria",
      pontuacao: pontuacao.total,
      cobertura: Number(pontuacao.cobertura.toFixed(2)),
      componentes: pontuacao.componentes,
      desconto: descontoVerificado,
      previa: validacao.payload.text,
    })
    return
  }

  const { data: enfileiramento, error: erroEnfileirar } = await supabase.rpc("registrar_oferta", {
    p_fonte_slug: FONTE,
    p_id_externo: produto.itemId,
    p_titulo: produto.titulo,
    p_url_canonica: produto.urlCanonica,
    p_preco_atual: produto.precoAtual,
    p_chave_observacao: chave,
    p_url_afiliado: linkGuardado,
    p_url_imagem: produto.urlImagem,
    p_pontuacao: pontuacao.total,
    p_payload: validacao.payload,
    p_metadados: { palavra, componentes: pontuacao.componentes, comissao: produto.comissao },
  })

  if (erroEnfileirar) {
    resumo.falhas += 1
    resumo.detalhes.push({ item: produto.itemId, etapa: "enfileirar", erro: erroEnfileirar.message })
    return
  }

  const desfecho = (enfileiramento as Record<string, unknown> | null)?.situacao
  if (desfecho === "enfileirada") resumo.enfileirados += 1
  else resumo.recusados += 1

  resumo.detalhes.push({
    item: produto.itemId,
    situacao: desfecho,
    motivo: (enfileiramento as Record<string, unknown> | null)?.motivo ?? null,
    pontuacao: pontuacao.total,
  })
}

Deno.serve(async (requisicao: Request) => {
  if (requisicao.method !== "POST") return responder(405, { erro: "Somente POST" })

  let urlSupabase: string
  let chaveServico: string

  try {
    urlSupabase = exigirVariavel("SUPABASE_URL")
    chaveServico = exigirVariavel("SUPABASE_SERVICE_ROLE_KEY")
  } catch (erro) {
    console.error("configuracao incompleta:", erro instanceof Error ? erro.message : erro)
    return responder(500, { erro: "Funcao mal configurada" })
  }

  if (!FORMATO_URL_SUPABASE.test(urlSupabase)) {
    return responder(500, { erro: "SUPABASE_URL fora do formato oficial" })
  }

  const bruto = await requisicao.text()
  if (new TextEncoder().encode(bruto).length > LIMITE_CORPO_BYTES) {
    return responder(413, { erro: "Corpo grande demais" })
  }

  let ensaio = false
  if (bruto.trim() !== "") {
    try {
      ensaio = (JSON.parse(bruto) as Record<string, unknown>).ensaio === true
    } catch {
      return responder(400, { erro: "Corpo nao e JSON" })
    }
  }

  const supabase = createClient(urlSupabase, chaveServico, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const recebido = requisicao.headers.get("x-cron-secret") ?? ""
  const { data: autorizado, error: erroSegredo } = await supabase.rpc("cron_secreto_confere", {
    p_segredo: recebido,
  })

  if (erroSegredo) {
    console.error("falha ao conferir o segredo:", erroSegredo.message)
    return responder(500, { erro: "Nao foi possivel conferir a autorizacao" })
  }
  if (autorizado !== true) return responder(401, { erro: "Nao autorizado" })

  const identificadorWorker = `coletor-shopee:${crypto.randomUUID().slice(0, 8)}`

  const resumo: Resumo = {
    vistos: 0,
    observados: 0,
    enfileirados: 0,
    recusados: 0,
    falhas: 0,
    detalhes: [],
  }

  let execucaoId: number | null = null
  let situacaoFinal = "falhou"
  let resumoErro: string | null = null
  const metadadosFinais: Record<string, unknown> = {}

  const { data: idAberto, error: erroAbrir } = await supabase.rpc("execucao_abrir", {
    p_chave: `coleta:${identificadorWorker}:${new Date().toISOString()}`,
    p_tipo: "coleta",
    p_worker: identificadorWorker,
    p_fonte_slug: FONTE,
  })

  if (erroAbrir) console.error("[coletor-shopee] execucao_abrir:", erroAbrir.message)
  else execucaoId = typeof idAberto === "number" ? idAberto : null

  try {
    const { data: fonte, error: erroFonte } = await supabase
      .from("fontes")
      .select("habilitada, configuracao")
      .eq("slug", FONTE)
      .maybeSingle()

    if (erroFonte) throw new Error(`Nao foi possivel ler a fonte: ${erroFonte.message}`)
    if (!fonte) throw new Error(`Fonte ${FONTE} nao existe`)

    if (fonte.habilitada !== true) {
      situacaoFinal = "concluida"
      metadadosFinais.motivo = "fonte_desligada"
      return responder(200, { ...resumo, situacao: "fonte_desligada" })
    }

    const { data: credencial, error: erroCredencial } = await supabase
      .rpc("shopee_credenciais_ler")

    if (erroCredencial) throw new Error(`Credencial: ${erroCredencial.message}`)

    const cred = credencial as Record<string, unknown> | null
    if (cred?.situacao !== "pronta") {
      // Nao e excecao: e estado conhecido, e o registro precisa dizer QUAL.
      situacaoFinal = "falhou"
      resumoErro = String(cred?.motivo ?? "Credencial indisponivel")
      metadadosFinais.motivo = cred?.situacao ?? "sem_credencial"
      return responder(200, { ...resumo, situacao: cred?.situacao ?? "sem_credencial" })
    }

    const appId = String(cred.app_id)
    const secret = String(cred.secret)

    const { data: configuracao } = await supabase
      .from("configuracoes")
      .select("coleta_ativa, aprovacao_pontuacao_minima")
      .eq("id", 1)
      .maybeSingle()

    if (configuracao?.coleta_ativa === false) {
      situacaoFinal = "concluida"
      metadadosFinais.motivo = "coleta_desligada"
      return responder(200, { ...resumo, situacao: "coleta_desligada" })
    }

    const pontuacaoMinima = Number(configuracao?.aprovacao_pontuacao_minima ?? 70)
    const filtros = lerFiltros(fonte.configuracao as Record<string, unknown> | null)

    if (filtros.palavras.length === 0) {
      throw new Error("A fonte nao tem palavras_chave configuradas")
    }

    const recusasPorFiltro: Record<string, number> = {}
    let recuperadasNaRetentativa = 0
    // Quais palavras ficaram sem leitura nenhuma depois de todas as
    // tentativas. O contador agregado diz QUANTAS; sem a lista nao da para
    // saber se e sempre a mesma palavra (defeito nosso, no termo) ou se e
    // sorteio (defeito deles, intermitente), e os dois pedem conserto
    // diferente.
    const palavrasQueFalharam: string[] = []
    const palavrasNaoTentadas: string[] = []
    const comecouEm = Date.now()
    let prazoEstourado = false

    // Sem estado guardado: a pagina sai do relogio, em blocos de 15 minutos,
    // que e o passo do cron. Rodada repetida no mesmo bloco le a mesma pagina,
    // o que e o certo -- repeticao nao deve pular pedaco do catalogo.
    const pagina = (Math.floor(Date.now() / (15 * 60 * 1000)) % PAGINAS_NA_ROTACAO) + 1

    for (const palavra of filtros.palavras) {
      // Palavra nova so comeca se ainda ha prazo. Parar aqui e o que impede a
      // rodada de invadir a proxima; o que ficou de fora aparece nos
      // metadados em vez de sumir.
      if (Date.now() - comecouEm > PRAZO_DA_RODADA_MS) {
        prazoEstourado = true
        palavrasNaoTentadas.push(palavra)
        continue
      }

      let produtos: ProdutoShopee[] | null = null
      let ultimoCodigo = "desconhecido"
      let ultimaMensagem = ""

      // A tentativa 0 e a normal. As seguintes so acontecem para codigo que
      // CODIGOS_QUE_PASSAM_SOZINHOS marca como intermitente: erro de
      // credencial, de assinatura ou de parametro desiste na hora, porque
      // repetir o mesmo pedido errado nao conserta e so queima chamada.
      for (let tentativa = 0; tentativa <= ESPERAS_DA_RETENTATIVA_MS.length; tentativa += 1) {
        if (tentativa > 0) {
          // Sem prazo, desiste da RETENTATIVA (nao da palavra): ler uma vez
          // ainda e ler. Insistir e que custa os 12s de timeout que estouram
          // a rodada.
          if (Date.now() - comecouEm > PRAZO_DA_RODADA_MS) {
            prazoEstourado = true
            break
          }
          const espera = ESPERAS_DA_RETENTATIVA_MS[tentativa - 1]
          await new Promise((resolver) => setTimeout(resolver, espera))
        }

        try {
          produtos = await buscarPorPalavra(appId, secret, palavra, filtros.limitePorPalavra, pagina)
          // A recuperacao vai para METADADOS, nao para `detalhes`: o contador
          // mais abaixo transforma todo `detalhe.etapa` em `falha_<etapa>`, e
          // uma palavra recuperada apareceria como falha no boletim -- o
          // conserto mentindo sobre si mesmo. Conta UMA vez por palavra
          // salva, nao uma por tentativa gasta.
          if (tentativa > 0) recuperadasNaRetentativa += 1
          break
        } catch (erro) {
          ultimoCodigo = erro instanceof ErroShopee ? erro.codigo : "desconhecido"
          ultimaMensagem = erro instanceof Error ? erro.message : String(erro)
          if (!CODIGOS_QUE_PASSAM_SOZINHOS.has(ultimoCodigo)) break
        }
      }

      if (produtos === null) {
        resumo.falhas += 1
        resumo.detalhes.push({ palavra, etapa: "buscar", codigo: ultimoCodigo, erro: ultimaMensagem })
        palavrasQueFalharam.push(palavra)
        continue
      }

      for (const produto of produtos) {
        resumo.vistos += 1

        const recusa = recusaPorFiltro(produto, filtros)
        if (recusa !== null) {
          resumo.recusados += 1
          recusasPorFiltro[recusa] = (recusasPorFiltro[recusa] ?? 0) + 1
          continue
        }

        try {
          await processarProduto(supabase, produto, palavra, pontuacaoMinima, ensaio, resumo)
        } catch (erro) {
          const mensagem = erro instanceof Error ? erro.message : String(erro)
          resumo.falhas += 1
          resumo.detalhes.push({ item: produto.itemId, etapa: "processar", erro: mensagem })
        }
      }
    }

    // As recusas que importam nao estavam sendo contadas.
    //
    // recusasPorFiltro conta so a PORTEIRA BARATA (preco, nota de estrelas,
    // vendas, ganho), que roda antes de ir ao banco. Quem passa dela e
    // pontuado dentro de processarProduto, e ESSAS recusas iam apenas para
    // `resumo.detalhes` — que existe na resposta HTTP e nunca e gravado.
    //
    // MEDIDO em 03/10: de 600 vistos, 221 caem na porteira e 379 chegam a ser
    // pontuados. Nenhum passa. E nao havia um unico numero no banco dizendo
    // por que, nem a que distancia do corte. Mesmo defeito que custou tres
    // dias no coletor do ML.
    const recusasPorNota: Record<string, number> = {}
    // Falha de CHAMADA nao e recusa de PRODUTO, e misturar as duas custou seis
    // dias. Entre 05 e 11/11 a Shopee passou a devolver "error [10000]: System
    // Error" em metade das palavras; essas falhas caem em `detalhes` sem
    // `motivo` nem `situacao`, entao viravam "sem_motivo" nesta conta — e o
    // boletim relatava "produto recusado sem explicacao" quando a verdade era
    // "a busca nem aconteceu". O coletor do ML ja rotulava por `etapa`; este
    // nao, e a divergencia entre as duas implementacoes foi o defeito.
    //
    // O CODIGO tambem passa a ser gravado. Sem ele nao se distingue limite de
    // taxa, assinatura invalida, credencial vencida e instabilidade da Shopee —
    // quatro remedios diferentes para o mesmo numero. Diagnosticar isso exigiu
    // criar ensaio_coletor_shopee() e ler a resposta HTTP na mao.
    const codigosDeFalha: Record<string, number> = {}
    let pontuacaoMaxima: number | null = null
    let quaseAprovou: Record<string, unknown> | null = null

    for (const detalhe of resumo.detalhes) {
      if (typeof detalhe.etapa === "string") {
        const rotulo = `falha_${detalhe.etapa}`
        recusasPorNota[rotulo] = (recusasPorNota[rotulo] ?? 0) + 1
        const codigo = typeof detalhe.codigo === "string" ? detalhe.codigo : "sem_codigo"
        codigosDeFalha[codigo] = (codigosDeFalha[codigo] ?? 0) + 1
        continue
      }

      const motivo = typeof detalhe.motivo === "string"
        ? detalhe.motivo
        : typeof detalhe.situacao === "string"
          ? detalhe.situacao
          : "sem_motivo"
      recusasPorNota[motivo] = (recusasPorNota[motivo] ?? 0) + 1

      // So quem foi barrado PELO CORTE entra na conta da distancia. Item
      // recusado por falta de vantagem de preco pode ter nota alta sem
      // significar nada, e entraria aqui mentindo que o corte esta perto.
      const nota = detalhe.pontuacao
      if (motivo === "pontuacao_abaixo_do_minimo" && typeof nota === "number") {
        if (pontuacaoMaxima === null || nota > pontuacaoMaxima) {
          pontuacaoMaxima = nota
          quaseAprovou = {
            item: detalhe.item,
            pontuacao: nota,
            componentes: detalhe.componentes,
            cobertura: detalhe.cobertura,
            ausentes: detalhe.ausentes,
          }
        }
      }
    }

    // Rodada de ensaio tem que ser RECONHECIVEL no banco. O coletor do ML
    // grava isso desde sempre; este nao gravava, e a consequencia apareceu em
    // 11/11: tres ensaios de diagnostico inflaram vistos_1h de ~900 para 1500
    // e empurraram a razao de leitura de 0,39 para 0,65, justamente acima do
    // corte de 0,60 — ou seja, o ato de diagnosticar o problema escondeu o
    // problema do alarme. Medicao que o proprio diagnostico altera nao serve.
    metadadosFinais.ensaio = ensaio
    metadadosFinais.recusas_por_nota = recusasPorNota
    // Quantas palavras a retentativa salvou nesta rodada. Numero proprio, para
    // dar para medir se o conserto vale o que custa: se vier sempre 0, a
    // retentativa e peso morto e sai; se vier alto, cada unidade e um pedaco
    // do catalogo que a gente teria perdido.
    metadadosFinais.recuperadas_na_retentativa = recuperadasNaRetentativa
    // Vazio quando toda palavra foi lida. Com conteudo, diz EXATAMENTE qual
    // pedaco do catalogo nao foi varrido nesta rodada, e repetir sempre a
    // mesma palavra aqui e o sinal de que o problema e o termo, nao a API.
    if (palavrasQueFalharam.length > 0) {
      metadadosFinais.palavras_que_falharam = palavrasQueFalharam
    }
    // Vazio e o normal. Com conteudo, a rodada bateu no teto de tempo: a
    // leitura ficou incompleta DE PROPOSITO para nao invadir a proxima, e
    // estes dois campos sao a unica prova disso.
    if (prazoEstourado) {
      metadadosFinais.prazo_estourado = true
      metadadosFinais.segundos_na_rodada = Math.round((Date.now() - comecouEm) / 1000)
    }
    if (palavrasNaoTentadas.length > 0) {
      metadadosFinais.palavras_nao_tentadas = palavrasNaoTentadas
    }
    // Qual pagina esta rodada varreu. Sem isto, "vistos caiu" nao se distingue
    // de "esta pagina tem menos produto", e a rotacao viraria ruido no alarme.
    metadadosFinais.pagina = pagina
    // Vazio quando a rodada foi limpa; com conteudo, e a primeira coisa a ler.
    if (Object.keys(codigosDeFalha).length > 0) {
      metadadosFinais.codigos_de_falha = codigosDeFalha
    }
    // O numero que decide se o corte vale calibragem: 87 pede uma conversa,
    // 40 significa que o corte nem e o obstaculo e mexer nele seria encher o
    // canal de preco normal disfarcado de promocao.
    metadadosFinais.pontuacao_maxima = pontuacaoMaxima
    if (quaseAprovou !== null) metadadosFinais.quase_aprovou = quaseAprovou
    metadadosFinais.corte_em_uso = pontuacaoMinima

    metadadosFinais.recusas_por_filtro = recusasPorFiltro
    metadadosFinais.palavras = filtros.palavras.length
    metadadosFinais.palavras_configuradas = filtros.palavrasConfiguradas
    if (filtros.palavrasConfiguradas > filtros.palavras.length) {
      // Truncagem aparece como aviso, nunca como silencio.
      metadadosFinais.palavras_ignoradas =
        filtros.palavrasConfiguradas - filtros.palavras.length
    }

    // Buscar e nao ler nada e o formato de silencio que este registro expoe:
    // a rodada aconteceu, a API respondeu, e mesmo assim nada entrou.
    if (resumo.falhas === 0) {
      situacaoFinal = "concluida"
    } else if (resumo.observados === 0) {
      situacaoFinal = "falhou"
      resumoErro = `Nenhum produto observado em ${resumo.vistos} vistos.`
    } else {
      situacaoFinal = "parcial"
      resumoErro = `${resumo.falhas} falhas em ${filtros.palavras.length} palavras.`
    }

    console.log("[coletor-shopee] rodada", JSON.stringify({
      ensaio,
      vistos: resumo.vistos,
      observados: resumo.observados,
      enfileirados: resumo.enfileirados,
      recusados: resumo.recusados,
      falhas: resumo.falhas,
      recusas: recusasPorFiltro,
      pontuacao_maxima: pontuacaoMaxima,
    }))

    return responder(200, { ...resumo, ensaio, recusas_por_filtro: recusasPorFiltro })
  } catch (erro) {
    resumoErro = erro instanceof Error ? erro.message : String(erro)
    console.error("[coletor-shopee] rodada abortada:", resumoErro)
    return responder(500, { erro: "Rodada abortada" })
  } finally {
    if (execucaoId !== null) {
      const { error: erroFechar } = await supabase.rpc("execucao_fechar", {
        p_id: execucaoId,
        p_situacao: situacaoFinal,
        p_vistos: resumo.vistos,
        p_inseridos: resumo.observados,
        p_recusados: resumo.recusados,
        p_enfileirados: resumo.enfileirados,
        p_resumo_erro: resumoErro,
        p_metadados: metadadosFinais,
      })
      if (erroFechar) console.error("[coletor-shopee] execucao_fechar:", erroFechar.message)
    }
  }
})

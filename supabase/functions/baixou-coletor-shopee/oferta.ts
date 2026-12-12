import { ehImagemOficial } from "../_compartilhado/afiliados.ts"
import { LINHA_DE_PUBLICIDADE, type PayloadTelegram } from "../_compartilhado/payload.ts"
import type { OfertaShopee } from "./shopee.ts"

const LIMITE_LEGENDA = 1024
const LIMITE_TITULO = 110

/** Abaixo disso a nota foi calculada sobre pouco sinal e nao significa nada. */
const COBERTURA_MINIMA = 0.70

export type ConfiguracaoShopee = {
  modo: "vantagem" | "qualidade"
  palavrasChave: string[]
  limitePorPalavra: number
  notaMinima: number
  vendasMinimas: number
  /** Piso so para nao gastar link em produto que nao paga. Nunca ordena nem corta por valor. */
  comissaoPiso: number
  precoMinimo: number
  maxEnfileiramentosPorRodada: number
  maxCandidatosPorRodada: number
  /** Competitividade (0 a 15) exigida no modo 'vantagem'. */
  competitividadeMinima: number
  /**
   * Corte proprio da Shopee. O 88 global foi calibrado para os sinais do
   * Mercado Livre; com os sinais da Shopee, um produto excelente fica perto de
   * 80, e usar o 88 cru nao publicaria nada.
   */
  pontuacaoMinima: number
  /**
   * Produto com variacoes tem faixa de preco, e o menor preco pode mudar so
   * porque a variacao mais barata esgotou. No modo 'vantagem' isso fabricaria
   * "queda" a partir de nada, entao a faixa e recusada por padrao.
   */
  aceitaPrecoComVariacao: boolean
}

/** Le a configuracao da fonte com defaults conservadores. */
export function lerConfiguracao(bruta: Record<string, unknown>): ConfiguracaoShopee {
  const num = (v: unknown, padrao: number): number => {
    const n = typeof v === "number" ? v : Number(v)
    return Number.isFinite(n) ? n : padrao
  }

  const palavras = Array.isArray(bruta.palavras_chave)
    ? bruta.palavras_chave.filter((p): p is string => typeof p === "string" && p.trim() !== "")
    : []

  return {
    // Qualquer valor desconhecido cai no modo mais exigente.
    modo: bruta.modo === "qualidade" ? "qualidade" : "vantagem",
    palavrasChave: palavras,
    limitePorPalavra: Math.max(1, Math.min(num(bruta.limite_por_palavra, 10), 50)),
    notaMinima: num(bruta.nota_minima, 4.7),
    vendasMinimas: num(bruta.vendas_minimas, 100),
    comissaoPiso: num(bruta.comissao_piso, 0.01),
    precoMinimo: num(bruta.preco_minimo, 30),
    maxEnfileiramentosPorRodada: Math.max(0, Math.min(num(bruta.max_enfileiramentos_por_rodada, 3), 20)),
    maxCandidatosPorRodada: Math.max(1, Math.min(num(bruta.max_candidatos_por_rodada, 40), 200)),
    competitividadeMinima: num(bruta.competitividade_minima, 13),
    pontuacaoMinima: entre(num(bruta.pontuacao_minima, 75), 50, 99),
    aceitaPrecoComVariacao: bruta.aceita_preco_com_variacao === true,
  }
}

/** Porta de entrada: o que nem vale observar. */
export function recusar(oferta: OfertaShopee, cfg: ConfiguracaoShopee): string | null {
  if (oferta.nota === null || oferta.nota < cfg.notaMinima) return "nota_abaixo_do_minimo"
  if (oferta.vendas === null || oferta.vendas < cfg.vendasMinimas) return "poucas_vendas"
  if (oferta.precoMin < cfg.precoMinimo) return "preco_abaixo_do_minimo"
  if (oferta.comissao === null || oferta.comissao < cfg.comissaoPiso) return "sem_comissao"
  if (!/^https:\/\/([a-z0-9-]+\.)*shopee\.com\.br\//.test(oferta.urlProduto)) return "origem_fora_da_shopee"
  if (cfg.modo === "vantagem" && !cfg.aceitaPrecoComVariacao && oferta.precoMax > oferta.precoMin) {
    return "preco_com_variacao"
  }
  return null
}

export type Sinais = {
  oferta: OfertaShopee
  /** Competitividade 0 a 15 apurada pelo banco; null quando nao deu para medir. */
  competitividade: number | null
}

export type Pontuacao = {
  total: number
  cobertura: number
  componentes: Record<string, number>
  ausentes: string[]
  recusa: string | null
}

function entre(valor: number, minimo: number, maximo: number): number {
  return Math.min(Math.max(valor, minimo), maximo)
}

/**
 * Nota sobre o que deu para observar. O denominador e a soma dos pesos
 * DISPONIVEIS: sinal que a API nao trouxe sai da conta em vez de valer zero.
 *
 * A comissao NAO entra aqui. Ela decide a ordem da fila; se entrasse na nota,
 * o canal passaria a publicar oferta pior por pagar melhor.
 */
export function pontuar({ oferta, competitividade }: Sinais): Pontuacao {
  const componentes = [
    {
      nome: "avaliacao",
      peso: 35,
      // 4,5 vale 0; 5,0 vale 1. Abaixo de 4,5 ja foi recusado na entrada.
      fracao: oferta.nota === null ? 0 : entre((oferta.nota - 4.5) / 0.5, 0, 1),
      disponivel: oferta.nota !== null,
    },
    {
      nome: "vendas",
      peso: 30,
      // Escala logaritmica: 100 vendas vale pouco, 5.000 satura. Venda crua
      // faria produto viral engolir tudo.
      fracao: oferta.vendas === null || oferta.vendas <= 0
        ? 0
        : entre(Math.log10(oferta.vendas / 100) / Math.log10(50), 0, 1),
      disponivel: oferta.vendas !== null,
    },
    {
      nome: "vantagem_de_preco",
      peso: 25,
      fracao: competitividade === null ? 0 : entre(competitividade / 15, 0, 1),
      // Competitividade 0 vem junto de 'historico_curto' e 'vendedor_mudou':
      // e ausencia de evidencia, nao evidencia de preco ruim.
      disponivel: competitividade !== null && competitividade > 0,
    },
    {
      nome: "loja",
      peso: 10,
      // 1 = oficial, 2 = preferencial. So conta quando a API informou.
      fracao: oferta.tiposLoja.some((t) => t === 1 || t === 2) ? 1 : 0.4,
      disponivel: oferta.tiposLoja.length > 0,
    },
  ]

  const disponiveis = componentes.filter((c) => c.disponivel)
  const pesoDisponivel = disponiveis.reduce((s, c) => s + c.peso, 0)
  const pesoTotal = componentes.reduce((s, c) => s + c.peso, 0)
  const cobertura = pesoDisponivel / pesoTotal

  const detalhe: Record<string, number> = {}
  for (const c of disponiveis) detalhe[c.nome] = Math.round(c.peso * c.fracao)

  const ausentes = componentes.filter((c) => !c.disponivel).map((c) => c.nome)

  if (cobertura < COBERTURA_MINIMA) {
    return { total: 0, cobertura, componentes: detalhe, ausentes, recusa: "cobertura_insuficiente" }
  }

  const ganho = disponiveis.reduce((s, c) => s + c.peso * c.fracao, 0)
  return {
    total: Math.round((ganho / pesoDisponivel) * 100),
    cobertura,
    componentes: detalhe,
    ausentes,
    recusa: null,
  }
}

/**
 * O banco aplica UM corte global (aprovacao_pontuacao_minima) a qualquer oferta.
 * Para a Shopee passar por ele sem enfraquecer o corte, a nota e remapeada de
 * [minimoDaFonte, 100] para [minimoGlobal, 100]. A transformacao e crescente,
 * entao a ordem da fila e preservada, e quem esta abaixo do corte da fonte nunca
 * chega perto do global.
 */
export function normalizarParaOCorteGlobal(total: number, minimoDaFonte: number, minimoGlobal: number): number {
  if (total < minimoDaFonte) return total
  if (minimoDaFonte >= 100) return minimoGlobal
  const proporcao = (total - minimoDaFonte) / (100 - minimoDaFonte)
  return Math.min(100, Math.round(minimoGlobal + proporcao * (100 - minimoGlobal)))
}

const dinheiro = new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" })

function escaparHtml(t: string): string {
  return t.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c] as string)
}

function encurtar(titulo: string): string {
  const limpo = titulo.replace(/\s+/g, " ").trim()
  return limpo.length <= LIMITE_TITULO ? limpo : `${limpo.slice(0, LIMITE_TITULO - 1).trimEnd()}…`
}

function vendasPorExtenso(vendas: number): string {
  if (vendas >= 1000) return `${Math.floor(vendas / 100) / 10}`.replace(".", ",") + " mil vendidos"
  return `${vendas} vendidos`
}

/**
 * Monta o post. Nenhum preco "de", nenhum percentual, nenhuma urgencia: a
 * Shopee nao entrega historico proprio, entao o unico numero que podemos
 * afirmar sobre queda e o que o BANCO observou — e isso so entra na frase
 * quando a competitividade comprova.
 */
export function montarPayload(
  { oferta, competitividade }: Sinais,
  urlAfiliado: string,
): PayloadTelegram {
  const linhas: string[] = []

  linhas.push(`🔥 <b>${escaparHtml(encurtar(oferta.titulo))}</b>`)
  linhas.push("")

  // Faixa de preco por variacao: sem isso o "a partir de" viraria preco unico.
  const variacao = oferta.precoMax > oferta.precoMin
  linhas.push(
    variacao
      ? `💰 A partir de <b>${dinheiro.format(oferta.precoMin)}</b>`
      : `💰 <b>${dinheiro.format(oferta.precoMin)}</b>`,
  )

  if (competitividade !== null && competitividade >= 15) {
    linhas.push("📉 Menor preço que já vimos neste produto")
  } else if (competitividade !== null && competitividade >= 13) {
    linhas.push("📉 Abaixo do preço de costume")
  }

  if (oferta.nota !== null) {
    const estrelas = oferta.nota.toFixed(1).replace(".", ",")
    linhas.push(`⭐ ${estrelas}${oferta.vendas ? ` · ${vendasPorExtenso(oferta.vendas)}` : ""}`)
  }

  if (oferta.tiposLoja.includes(1)) linhas.push("✅ Loja oficial")

  linhas.push("")
  linhas.push(LINHA_DE_PUBLICIDADE)

  let texto = linhas.join("\n")

  if (texto.length > LIMITE_LEGENDA) {
    texto = `🔥 <b>${escaparHtml(encurtar(oferta.titulo))}</b>\n\n` +
      `💰 <b>${dinheiro.format(oferta.precoMin)}</b>\n\n${LINHA_DE_PUBLICIDADE}`
  }

  const compartilhar = new URL("https://t.me/share/url")
  compartilhar.searchParams.set("url", urlAfiliado)
  compartilhar.searchParams.set("text", "Achei essa oferta no Baixou")

  const payload: PayloadTelegram = {
    text: texto,
    parse_mode: "HTML",
    reply_markup: {
      inline_keyboard: [
        [{ text: "🛒 Ver oferta", url: urlAfiliado }],
        [{ text: "↗️ Compartilhar", url: compartilhar.toString() }],
      ],
    },
  }

  // Foto fora da CDN oficial nao derruba o post: publica sem ela.
  if (oferta.urlImagem && ehImagemOficial(oferta.urlImagem)) payload.photo = oferta.urlImagem

  return payload
}

/** Ordem da fila dentro da rodada: o que mais rende primeiro. Nunca corta. */
export function ganhoEsperado(oferta: OfertaShopee): number {
  return oferta.precoMin * (oferta.comissao ?? 0)
}

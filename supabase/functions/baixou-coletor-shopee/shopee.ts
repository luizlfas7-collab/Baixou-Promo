/**
 * Cliente da Open API de afiliados da Shopee.
 *
 * Duas operacoes, ambas GraphQL, ambas assinadas:
 *  - productOfferV2: busca por palavra-chave, ja devolvendo link de afiliado;
 *  - generateShortLink: o mesmo link, mas com subIds proprios — e o que permite
 *    saber depois QUAL post vendeu.
 *
 * Nada aqui toca banco nem Telegram. Recebe `buscar` por injecao para que os
 * testes nao precisem de rede.
 */

const ENDPOINT = "https://open-api.affiliate.shopee.com.br/graphql"

export class ErroShopee extends Error {
  constructor(
    mensagem: string,
    readonly codigo: string,
    /** true: parar a rodada inteira (limite de uso, credencial recusada). */
    readonly fatal = false,
  ) {
    super(mensagem)
    this.name = "ErroShopee"
  }
}

export type OfertaShopee = {
  itemId: string
  shopId: string
  titulo: string
  /** Menor preco entre as variacoes. */
  precoMin: number
  precoMax: number
  /** Fracao: 0,05 = 5%. */
  comissao: number | null
  nota: number | null
  vendas: number | null
  urlProduto: string
  /** Link de afiliado devolvido pela busca, SEM subIds. So serve para previa. */
  urlAfiliadoBusca: string | null
  urlImagem: string | null
  loja: string | null
  /** 1 = loja oficial, 2 = preferencial, etc. Vazio quando a API nao informa. */
  tiposLoja: number[]
}

export type ClienteShopee = {
  buscarPorPalavra: (palavra: string, limite: number) => Promise<OfertaShopee[]>
  gerarLink: (urlProduto: string, subids: string[]) => Promise<string>
}

type Opcoes = {
  appId: string
  segredo: string
  buscar?: typeof fetch
  agora?: () => number
  tempoLimiteMs?: number
}

async function sha256Hex(texto: string): Promise<string> {
  const bytes = new TextEncoder().encode(texto)
  const resumo = await crypto.subtle.digest("SHA-256", bytes)
  return Array.from(new Uint8Array(resumo))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("")
}

/**
 * Assinatura do Explorer oficial: sha256(appId + timestamp + corpo + segredo),
 * onde `corpo` e EXATAMENTE a string enviada. Reserializar o JSON depois de
 * assinar invalida a assinatura.
 */
export async function assinar(
  appId: string,
  segredo: string,
  timestamp: number,
  corpo: string,
): Promise<string> {
  return await sha256Hex(`${appId}${timestamp}${corpo}${segredo}`)
}

export function cabecalhoDeAutorizacao(appId: string, timestamp: number, assinatura: string): string {
  return `SHA256 Credential=${appId}, Timestamp=${timestamp}, Signature=${assinatura}`
}

/** Aceita numero, string numerica ou lixo; devolve null no lixo. */
export function numero(valor: unknown): number | null {
  if (typeof valor === "number") return Number.isFinite(valor) ? valor : null
  if (typeof valor === "string" && valor.trim() !== "") {
    const n = Number(valor.replace(",", "."))
    return Number.isFinite(n) ? n : null
  }
  return null
}

function texto(valor: unknown): string | null {
  if (typeof valor === "string" && valor.trim() !== "") return valor.trim()
  if (typeof valor === "number" && Number.isFinite(valor)) return String(valor)
  return null
}

/**
 * Normaliza um no da API. Dado ausente vira null — nunca zero. Nota e venda
 * "0" por falta de campo fariam o motor tratar produto desconhecido como
 * produto ruim, ou pior, como produto neutro.
 */
export function normalizarOferta(bruto: unknown): OfertaShopee | null {
  if (typeof bruto !== "object" || bruto === null) return null
  const o = bruto as Record<string, unknown>

  const itemId = texto(o.itemId)
  const shopId = texto(o.shopId)
  const titulo = texto(o.productName)
  const urlProduto = texto(o.productLink)

  const precoMin = numero(o.priceMin) ?? numero(o.price)
  const precoMax = numero(o.priceMax) ?? precoMin

  if (!itemId || !shopId || !titulo || !urlProduto || precoMin === null || precoMin <= 0) {
    return null
  }

  const tipos = Array.isArray(o.shopType)
    ? o.shopType.map(numero).filter((n): n is number => n !== null)
    : []

  return {
    itemId,
    shopId,
    titulo,
    precoMin,
    precoMax: precoMax ?? precoMin,
    comissao: numero(o.commissionRate),
    nota: numero(o.ratingStar),
    vendas: numero(o.sales),
    urlProduto,
    urlAfiliadoBusca: texto(o.offerLink),
    urlImagem: texto(o.imageUrl),
    loja: texto(o.shopName),
    tiposLoja: tipos,
  }
}

/**
 * Subids aceitos: so letras e numeros, ate 5 itens. Qualquer outro caractere
 * e removido em vez de recusado — o valor sai da nossa classificacao, nao do
 * usuario, e travar a rodada por um acento seria o pior defeito possivel.
 */
export function limparSubid(valor: string): string {
  return valor
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^A-Za-z0-9]/g, "")
    .slice(0, 40)
}

export function montarSubids(partes: string[]): string[] {
  return partes.map(limparSubid).filter((p) => p !== "").slice(0, 5)
}

/** Literal GraphQL de string. JSON.stringify ja escapa aspas e quebras. */
function literal(valor: string): string {
  return JSON.stringify(valor)
}

export function criarClienteShopee({
  appId,
  segredo,
  buscar = fetch,
  agora = () => Math.floor(Date.now() / 1000),
  tempoLimiteMs = 20_000,
}: Opcoes): ClienteShopee {
  if (!/^\d{4,}$/.test(appId)) {
    throw new Error("SHOPEE_AFFILIATE_APP_ID fora do formato esperado")
  }
  if (segredo.length < 16) {
    throw new Error("SHOPEE_AFFILIATE_APP_SECRET curto demais")
  }

  async function consultar(consulta: string): Promise<Record<string, unknown>> {
    const corpo = JSON.stringify({ query: consulta })
    const timestamp = agora()
    const assinatura = await assinar(appId, segredo, timestamp, corpo)

    let resposta: Response
    try {
      resposta = await buscar(ENDPOINT, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: cabecalhoDeAutorizacao(appId, timestamp, assinatura),
        },
        body: corpo,
        signal: AbortSignal.timeout(tempoLimiteMs),
      })
    } catch {
      throw new ErroShopee("Sem resposta da Shopee", "rede")
    }

    if (resposta.status === 429) {
      throw new ErroShopee("Limite de uso da Shopee", "limite_de_uso", true)
    }
    if (resposta.status === 401 || resposta.status === 403) {
      throw new ErroShopee("Credencial recusada pela Shopee", "credencial_recusada", true)
    }
    if (!resposta.ok) {
      throw new ErroShopee(`HTTP ${resposta.status} da Shopee`, "http")
    }

    let json: unknown
    try {
      json = await resposta.json()
    } catch {
      throw new ErroShopee("Resposta da Shopee nao e JSON", "resposta_invalida")
    }

    const raiz = json as { data?: Record<string, unknown>; errors?: Array<Record<string, unknown>> }

    if (Array.isArray(raiz.errors) && raiz.errors.length > 0) {
      const primeiro = raiz.errors[0] ?? {}
      const extensoes = (primeiro.extensions ?? {}) as Record<string, unknown>
      const codigo = String(extensoes.code ?? "erro_graphql")
      const mensagem = String(primeiro.message ?? "erro desconhecido").slice(0, 300)
      // 10020 = assinatura/credencial; 10030 = limite de uso. Ambos param a rodada.
      const fatal = codigo === "10020" || codigo === "10030"
      throw new ErroShopee(mensagem, codigo, fatal)
    }

    return raiz.data ?? {}
  }

  return {
    async buscarPorPalavra(palavra, limite) {
      const consulta = `query { productOfferV2(keyword: ${literal(palavra)}, limit: ${
        Math.max(1, Math.min(Math.trunc(limite), 50))
      }, page: 1) { nodes { itemId shopId productName commissionRate price priceMin priceMax sales ratingStar imageUrl productLink offerLink shopName shopType } } }`

      const dados = await consultar(consulta)
      const nos = (dados.productOfferV2 as { nodes?: unknown[] } | undefined)?.nodes
      if (!Array.isArray(nos)) return []

      return nos.map(normalizarOferta).filter((o): o is OfertaShopee => o !== null)
    },

    async gerarLink(urlProduto, subids) {
      if (!/^https:\/\/([a-z0-9-]+\.)*shopee\.com\.br\//.test(urlProduto)) {
        throw new ErroShopee("URL de origem fora da Shopee", "origem_invalida")
      }
      const limpos = montarSubids(subids)
      const consulta = `mutation { generateShortLink(input: { originUrl: ${literal(urlProduto)}, subIds: [${
        limpos.map(literal).join(", ")
      }] }) { shortLink } }`

      const dados = await consultar(consulta)
      const link = (dados.generateShortLink as { shortLink?: unknown } | undefined)?.shortLink

      if (typeof link !== "string" || link === "") {
        throw new ErroShopee("Shopee nao devolveu o link curto", "sem_link")
      }
      return link
    },
  }
}

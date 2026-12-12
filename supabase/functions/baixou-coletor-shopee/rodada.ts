import { validarPayloadTelegram } from "../_compartilhado/payload.ts"
import {
  type ConfiguracaoShopee,
  ganhoEsperado,
  montarPayload,
  normalizarParaOCorteGlobal,
  pontuar,
  recusar,
} from "./oferta.ts"
import {
  type ClienteShopee,
  ErroShopee,
  limparSubid,
  montarSubids,
  type OfertaShopee,
} from "./shopee.ts"

export const FONTE = "shopee_open_api"

/** O minimo do cliente do banco que a rodada usa. Permite fingir nos testes. */
export type Banco = {
  rpc: (
    nome: string,
    argumentos: Record<string, unknown>,
  ) => PromiseLike<{ data: unknown; error: { message: string } | null }>
}

export type Resumo = {
  vistos: number
  observados: number
  enfileirados: number
  /** Historico ainda curto demais para julgar preco. Nao e recusa. */
  aguardando: number
  recusados: number
  falhas: number
  /** Codigo do erro fatal que interrompeu a rodada, se houve. */
  abortada: string | null
  motivos: Record<string, number>
  detalhes: Array<Record<string, unknown>>
}

export function resumoVazio(): Resumo {
  return {
    vistos: 0,
    observados: 0,
    enfileirados: 0,
    aguardando: 0,
    recusados: 0,
    falhas: 0,
    abortada: null,
    motivos: {},
    detalhes: [],
  }
}

type Entrada = {
  banco: Banco
  shopee: ClienteShopee
  cfg: ConfiguracaoShopee
  /** Corte GLOBAL do banco (configuracoes.aprovacao_pontuacao_minima). */
  pontuacaoMinima: number
  /** Ensaio observa e pontua, mas nao gera link nem enfileira. */
  ensaio: boolean
  agora?: () => Date
}

function contar(resumo: Resumo, motivo: string): void {
  resumo.motivos[motivo] = (resumo.motivos[motivo] ?? 0) + 1
}

/** "fone de ouvido" -> "fonedeouvido": slug de categoria para subid e relatorio. */
export function categoriaDe(palavra: string): string {
  return limparSubid(palavra).toLowerCase() || "geral"
}

function chaveObservacao(itemId: string, agora: Date): string {
  return `shopee:${itemId}:${Math.floor(agora.getTime() / 60_000)}`
}

function numeroOuNull(valor: unknown): number | null {
  const n = Number(valor)
  return Number.isFinite(n) ? n : null
}

type Pronto = {
  oferta: OfertaShopee
  categoria: string
  ofertaId: number
  competitividade: number | null
  /** Nota da Shopee, na escala propria. */
  pontuacao: number
  componentes: Record<string, number>
  chave: string
}

export async function executarRodada(entrada: Entrada): Promise<Resumo> {
  const { banco, shopee, cfg, pontuacaoMinima, ensaio } = entrada
  const agora = entrada.agora ?? (() => new Date())
  const resumo = resumoVazio()

  if (cfg.palavrasChave.length === 0) {
    resumo.abortada = "sem_palavras_chave"
    return resumo
  }

  // ---- 1. Busca ---------------------------------------------------------
  const candidatos = new Map<string, { oferta: OfertaShopee; categoria: string }>()

  for (const palavra of cfg.palavrasChave) {
    try {
      const achadas = await shopee.buscarPorPalavra(palavra, cfg.limitePorPalavra)
      for (const oferta of achadas) {
        if (!candidatos.has(oferta.itemId)) {
          candidatos.set(oferta.itemId, { oferta, categoria: categoriaDe(palavra) })
        }
      }
    } catch (erro) {
      resumo.falhas += 1
      const codigo = erro instanceof ErroShopee ? erro.codigo : "desconhecido"
      contar(resumo, `busca_${codigo}`)
      if (erro instanceof ErroShopee && erro.fatal) {
        resumo.abortada = erro.codigo
        return resumo
      }
    }
  }

  resumo.vistos = candidatos.size

  // ---- 2. Porta de entrada, mais rentavel primeiro -----------------------
  const aceitos: Array<{ oferta: OfertaShopee; categoria: string }> = []

  for (const candidato of candidatos.values()) {
    const motivo = recusar(candidato.oferta, cfg)
    if (motivo) {
      resumo.recusados += 1
      contar(resumo, motivo)
    } else {
      aceitos.push(candidato)
    }
  }

  // O teto de candidatos protege a duracao da rodada. A ordem decide QUEM
  // entra quando ha mais do que cabe: o que rende mais. Nao decide quem e bom.
  aceitos.sort((a, b) => ganhoEsperado(b.oferta) - ganhoEsperado(a.oferta))
  const observaveis = aceitos.slice(0, cfg.maxCandidatosPorRodada)

  // ---- 3. Observa, mede a vantagem e pontua -----------------------------
  const prontos: Pronto[] = []
  const raia = cfg.modo === "qualidade" ? "rapida" : "confiavel"

  for (const { oferta, categoria } of observaveis) {
    const chave = chaveObservacao(oferta.itemId, agora())

    const { data: observacao, error: erroObservar } = await banco.rpc("registrar_oferta_na_raia", {
      p_fonte_slug: FONTE,
      p_id_externo: oferta.itemId,
      p_titulo: oferta.titulo,
      p_url_canonica: oferta.urlProduto,
      p_preco_atual: oferta.precoMin,
      p_chave_observacao: chave,
      p_url_imagem: oferta.urlImagem,
      // A Shopee nao entrega historico proprio; qualquer "preco de" seria dela,
      // nao nosso. O desconto so existe se o banco o observar.
      p_preco_original: null,
      p_raia: raia,
      // `vendedor` e a chave que impede troca de loja virar "queda de preco".
      p_metadados: {
        categoria,
        vendedor: oferta.shopId,
        preco_max: oferta.precoMax,
        comissao: oferta.comissao,
      },
    })

    if (erroObservar) {
      resumo.falhas += 1
      contar(resumo, "observar_falhou")
      resumo.detalhes.push({ item: oferta.itemId, etapa: "observar", erro: erroObservar.message })
      continue
    }

    const obs = (observacao ?? {}) as Record<string, unknown>

    if (obs.situacao === "coleta_desligada" || obs.situacao === "fonte_desligada") {
      resumo.abortada = String(obs.situacao)
      return resumo
    }

    resumo.observados += 1

    const ofertaId = numeroOuNull(obs.oferta_id)
    if (ofertaId === null) {
      resumo.falhas += 1
      contar(resumo, "sem_oferta_id")
      continue
    }

    let competitividade: number | null = null
    const { data: vantagem, error: erroVantagem } = await banco.rpc("vantagem_de_preco", {
      p_oferta_id: ofertaId,
    })
    if (!erroVantagem) {
      competitividade = numeroOuNull((vantagem as Record<string, unknown> | null)?.competitividade)
    }

    if (cfg.modo === "vantagem") {
      if (competitividade === null || competitividade <= 0) {
        // Sem historico suficiente (ou vendedor mudou): ainda nao da para
        // afirmar nada sobre preco. Segue observando.
        resumo.aguardando += 1
        contar(resumo, "aguardando_historico")
        continue
      }
      if (competitividade < cfg.competitividadeMinima) {
        resumo.recusados += 1
        contar(resumo, "sem_vantagem_de_preco")
        continue
      }
    }

    const pontuacao = pontuar({ oferta, competitividade })

    if (pontuacao.recusa !== null || pontuacao.total < cfg.pontuacaoMinima) {
      resumo.recusados += 1
      contar(resumo, pontuacao.recusa ?? "pontuacao_baixa")
      continue
    }

    prontos.push({
      oferta,
      categoria,
      ofertaId,
      competitividade,
      pontuacao: pontuacao.total,
      componentes: pontuacao.componentes,
      chave,
    })
  }

  // ---- 4. Enfileira os que mais rendem, ate o teto da rodada -------------
  prontos.sort((a, b) => ganhoEsperado(b.oferta) - ganhoEsperado(a.oferta))

  for (const pronto of prontos.slice(0, cfg.maxEnfileiramentosPorRodada)) {
    const { oferta } = pronto
    const subids = montarSubids(["bx", pronto.categoria, raia, `o${pronto.ofertaId}`])

    if (ensaio) {
      // Ensaio nao gasta chamada de link: previa com o link da busca, so para
      // o operador ver o texto que sairia.
      const previa = oferta.urlAfiliadoBusca
        ? validarPayloadTelegram(montarPayload(pronto, oferta.urlAfiliadoBusca))
        : null
      resumo.detalhes.push({
        item: oferta.itemId,
        situacao: "ensaio_aprovaria",
        pontuacao: pronto.pontuacao,
        competitividade: pronto.competitividade,
        componentes: pronto.componentes,
        subids,
        previa: previa && previa.ok ? previa.payload.text : null,
      })
      continue
    }

    let urlAfiliado: string
    try {
      urlAfiliado = await shopee.gerarLink(oferta.urlProduto, subids)
    } catch (erro) {
      resumo.falhas += 1
      const codigo = erro instanceof ErroShopee ? erro.codigo : "desconhecido"
      contar(resumo, `link_${codigo}`)
      if (erro instanceof ErroShopee && erro.fatal) {
        resumo.abortada = erro.codigo
        return resumo
      }
      continue
    }

    const validacao = validarPayloadTelegram(montarPayload(pronto, urlAfiliado))
    if (!validacao.ok) {
      // Link fora da allowlist ou texto invalido: nada vai para a fila.
      resumo.recusados += 1
      contar(resumo, "payload_invalido")
      resumo.detalhes.push({ item: oferta.itemId, situacao: "payload_invalido", erros: validacao.erros })
      continue
    }

    const { data: enfileiramento, error: erroEnfileirar } = await banco.rpc("registrar_oferta_na_raia", {
      p_fonte_slug: FONTE,
      p_id_externo: oferta.itemId,
      p_titulo: oferta.titulo,
      p_url_canonica: oferta.urlProduto,
      p_preco_atual: oferta.precoMin,
      p_chave_observacao: pronto.chave,
      p_url_afiliado: urlAfiliado,
      p_url_imagem: oferta.urlImagem,
      p_preco_original: null,
      // Na escala do corte global; a nota crua fica nos metadados.
      p_pontuacao: normalizarParaOCorteGlobal(pronto.pontuacao, cfg.pontuacaoMinima, pontuacaoMinima),
      p_payload: validacao.payload,
      p_raia: raia,
      p_metadados: {
        categoria: pronto.categoria,
        vendedor: oferta.shopId,
        preco_max: oferta.precoMax,
        comissao: oferta.comissao,
        componentes: pronto.componentes,
        pontuacao_shopee: pronto.pontuacao,
      },
    })

    if (erroEnfileirar) {
      resumo.falhas += 1
      contar(resumo, "enfileirar_falhou")
      resumo.detalhes.push({ item: oferta.itemId, etapa: "enfileirar", erro: erroEnfileirar.message })
      continue
    }

    const resultado = (enfileiramento ?? {}) as Record<string, unknown>

    if (resultado.situacao !== "enfileirada") {
      contar(resumo, String(resultado.motivo ?? resultado.situacao_raia ?? resultado.situacao ?? "nao_enfileirada"))
      continue
    }

    resumo.enfileirados += 1

    const { error: erroAtribuicao } = await banco.rpc("atribuicao_registrar", {
      p_oferta_id: pronto.ofertaId,
      p_plataforma: "shopee",
      p_categoria: pronto.categoria,
      p_raia: raia,
      p_subids: subids,
      p_url_afiliado: urlAfiliado,
    })

    // Perder a atribuicao nao desfaz a publicacao: so tira o post do relatorio.
    if (erroAtribuicao) contar(resumo, "atribuicao_falhou")
  }

  return resumo
}

import { assert, assertEquals } from "jsr:@std/assert@1"

import { lerConfiguracao } from "./oferta.ts"
import { type Banco, executarRodada } from "./rodada.ts"
import { type ClienteShopee, ErroShopee, type OfertaShopee } from "./shopee.ts"

function oferta(id: string, extra: Partial<OfertaShopee> = {}): OfertaShopee {
  return {
    itemId: id,
    shopId: "7",
    titulo: `Produto ${id}`,
    precoMin: 100,
    precoMax: 100,
    comissao: 0.08,
    nota: 4.9,
    vendas: 2000,
    urlProduto: `https://shopee.com.br/product/7/${id}`,
    urlAfiliadoBusca: `https://s.shopee.com.br/B${id}`,
    urlImagem: "https://down-br.img.susercontent.com/file/x",
    loja: "Loja",
    tiposLoja: [1],
    ...extra,
  }
}

type Chamada = { nome: string; args: Record<string, unknown> }

/** Banco falso: devolve o que o teste mandar e guarda o que foi chamado. */
function bancoFalso(opcoes: {
  competitividade?: (ofertaId: number) => number
  enfileirar?: Record<string, unknown>
  observar?: Record<string, unknown>
} = {}) {
  const chamadas: Chamada[] = []
  let proximoId = 100

  const banco: Banco = {
    rpc(nome, args) {
      chamadas.push({ nome, args })
      let data: unknown = null

      if (nome === "registrar_oferta_na_raia") {
        if (args.p_payload === null || args.p_payload === undefined) {
          data = opcoes.observar ?? { situacao: "observada", oferta_id: proximoId++ }
        } else {
          data = opcoes.enfileirar ?? { situacao: "enfileirada", oferta_id: 1, fila_id: 1 }
        }
      } else if (nome === "vantagem_de_preco") {
        data = { competitividade: opcoes.competitividade?.(Number(args.p_oferta_id)) ?? 13 }
      } else if (nome === "atribuicao_registrar") {
        data = 1
      }
      return Promise.resolve({ data, error: null })
    },
  }
  return { banco, chamadas }
}

function shopeeFalsa(porPalavra: Record<string, OfertaShopee[]>, falhaNoLink = false) {
  const links: Array<{ url: string; subids: string[] }> = []
  const cliente: ClienteShopee = {
    buscarPorPalavra: (palavra) => Promise.resolve(porPalavra[palavra] ?? []),
    gerarLink: (url, subids) => {
      links.push({ url, subids })
      if (falhaNoLink) throw new ErroShopee("limite", "limite_de_uso", true)
      return Promise.resolve(`https://s.shopee.com.br/L${links.length}`)
    },
  }
  return { cliente, links }
}

const base = { palavras_chave: ["fone de ouvido"], max_enfileiramentos_por_rodada: 2 }

Deno.test("modo vantagem: sem historico observa e aguarda, nao gera link", async () => {
  const { banco, chamadas } = bancoFalso({ competitividade: () => 0 })
  const { cliente, links } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.observados, 1)
  assertEquals(r.aguardando, 1)
  assertEquals(r.enfileirados, 0)
  assertEquals(links.length, 0)
  assertEquals(chamadas.some((c) => c.nome === "atribuicao_registrar"), false)
})

Deno.test("modo vantagem: com preco abaixo da referencia enfileira e registra a atribuicao", async () => {
  const { banco, chamadas } = bancoFalso({ competitividade: () => 15 })
  const { cliente, links } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.enfileirados, 1)
  assertEquals(links.length, 1)
  assertEquals(links[0]?.subids[0], "bx")
  assertEquals(links[0]?.subids[1], "fonedeouvido")
  assertEquals(links[0]?.subids[2], "confiavel")

  const enfileirar = chamadas.find((c) => c.nome === "registrar_oferta_na_raia" && c.args.p_payload)!
  assertEquals(enfileirar.args.p_raia, "confiavel")
  // Sem preco "de": o desconto so existe se o banco observar.
  assertEquals(enfileirar.args.p_preco_original, null)
  // Nota remapeada ao corte global: nunca abaixo dele para quem passou.
  assert(Number(enfileirar.args.p_pontuacao) >= 88)

  const atrib = chamadas.find((c) => c.nome === "atribuicao_registrar")!
  assertEquals(atrib.args.p_plataforma, "shopee")
  assertEquals((atrib.args.p_subids as string[]).length, 4)
})

Deno.test("modo vantagem: preco normal (sem queda) e recusado, nao enfileira", async () => {
  const { banco } = bancoFalso({ competitividade: () => 7 })
  const { cliente, links } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.enfileirados, 0)
  assertEquals(r.motivos.sem_vantagem_de_preco, 1)
  assertEquals(links.length, 0)
})

Deno.test("modo qualidade: enfileira por nota e vendas na raia rapida, sem exigir historico", async () => {
  const { banco, chamadas } = bancoFalso({ competitividade: () => 0 })
  const { cliente } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({
    banco,
    shopee: cliente,
    cfg: lerConfiguracao({ ...base, modo: "qualidade" }),
    pontuacaoMinima: 88,
    ensaio: false,
  })

  assertEquals(r.enfileirados, 1)
  const enfileirar = chamadas.find((c) => c.nome === "registrar_oferta_na_raia" && c.args.p_payload)!
  assertEquals(enfileirar.args.p_raia, "rapida")
})

Deno.test("ensaio observa e relata, mas nao gera link nem enfileira", async () => {
  const { banco, chamadas } = bancoFalso({ competitividade: () => 15 })
  const { cliente, links } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: true })

  assertEquals(links.length, 0)
  assertEquals(r.enfileirados, 0)
  assertEquals(r.detalhes[0]?.situacao, "ensaio_aprovaria")
  assertEquals(chamadas.filter((c) => c.nome === "registrar_oferta_na_raia" && c.args.p_payload).length, 0)
})

Deno.test("o teto por rodada vale e quem rende mais entra primeiro", async () => {
  const { banco } = bancoFalso({ competitividade: () => 15 })
  const lista = [
    oferta("barato", { precoMin: 60, precoMax: 60, comissao: 0.05 }),     // R$ 3
    oferta("caro", { precoMin: 900, precoMax: 900, comissao: 0.05 }),      // R$ 45
    oferta("medio", { precoMin: 200, precoMax: 200, comissao: 0.1 }),      // R$ 20
  ]
  const { cliente, links } = shopeeFalsa({ "fone de ouvido": lista })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.enfileirados, 2)
  assertEquals(links.map((l) => l.url.split("/").pop()), ["caro", "medio"])
})

Deno.test("item recusado na entrada nao gasta observacao nem link", async () => {
  const { banco, chamadas } = bancoFalso()
  const { cliente } = shopeeFalsa({ "fone de ouvido": [oferta("1", { nota: 4.0 }), oferta("2", { vendas: 5 })] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.recusados, 2)
  assertEquals(chamadas.length, 0)
})

Deno.test("erro fatal no link interrompe a rodada sem perder o que ja foi observado", async () => {
  const { banco } = bancoFalso({ competitividade: () => 15 })
  const { cliente } = shopeeFalsa({ "fone de ouvido": [oferta("1"), oferta("2")] }, true)

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.abortada, "limite_de_uso")
  assertEquals(r.observados, 2)
  assertEquals(r.enfileirados, 0)
})

Deno.test("fonte desligada pelo banco interrompe a rodada", async () => {
  const { banco } = bancoFalso({ observar: { situacao: "fonte_desligada" } })
  const { cliente } = shopeeFalsa({ "fone de ouvido": [oferta("1")] })

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })
  assertEquals(r.abortada, "fonte_desligada")
})

Deno.test("mesmo item em duas palavras e tratado uma vez so", async () => {
  const { banco } = bancoFalso({ competitividade: () => 15 })
  const { cliente, links } = shopeeFalsa({ a: [oferta("1")], b: [oferta("1")] })

  const r = await executarRodada({
    banco,
    shopee: cliente,
    cfg: lerConfiguracao({ palavras_chave: ["a", "b"] }),
    pontuacaoMinima: 88,
    ensaio: false,
  })

  assertEquals(r.vistos, 1)
  assertEquals(links.length, 1)
})

Deno.test("falha na busca de uma palavra nao derruba as outras", async () => {
  const { banco } = bancoFalso({ competitividade: () => 15 })
  const cliente: ClienteShopee = {
    buscarPorPalavra: (p) => p === "ruim" ? Promise.reject(new ErroShopee("x", "http")) : Promise.resolve([oferta("1")]),
    gerarLink: () => Promise.resolve("https://s.shopee.com.br/ok"),
  }

  const r = await executarRodada({
    banco,
    shopee: cliente,
    cfg: lerConfiguracao({ palavras_chave: ["ruim", "boa"] }),
    pontuacaoMinima: 88,
    ensaio: false,
  })

  assertEquals(r.falhas, 1)
  assertEquals(r.enfileirados, 1)
})

Deno.test("link devolvido fora da allowlist nunca chega a fila", async () => {
  const { banco, chamadas } = bancoFalso({ competitividade: () => 15 })
  const cliente: ClienteShopee = {
    buscarPorPalavra: () => Promise.resolve([oferta("1")]),
    gerarLink: () => Promise.resolve("https://evil.example/redirect"),
  }

  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao(base), pontuacaoMinima: 88, ensaio: false })

  assertEquals(r.enfileirados, 0)
  assertEquals(r.motivos.payload_invalido, 1)
  assertEquals(chamadas.filter((c) => c.nome === "registrar_oferta_na_raia" && c.args.p_payload).length, 0)
})

Deno.test("sem palavras-chave a rodada nem comeca", async () => {
  const { banco, chamadas } = bancoFalso()
  const { cliente } = shopeeFalsa({})
  const r = await executarRodada({ banco, shopee: cliente, cfg: lerConfiguracao({}), pontuacaoMinima: 88, ensaio: false })
  assertEquals(r.abortada, "sem_palavras_chave")
  assertEquals(chamadas.length, 0)
})

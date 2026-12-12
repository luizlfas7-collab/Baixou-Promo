import { assertEquals, assertRejects } from "jsr:@std/assert@1"

import {
  assinar,
  cabecalhoDeAutorizacao,
  criarClienteShopee,
  ErroShopee,
  limparSubid,
  montarSubids,
  normalizarOferta,
  numero,
} from "./shopee.ts"

Deno.test("assinatura bate com sha256 calculado fora do codigo", async () => {
  // Vetor gerado com `crypto.createHash("sha256")` do Node, nao com este codigo.
  const esperado = "5b23caa0ce359657d099d36d86ebd15c17a8bc924322ef5f43f82a9672fa5445"
  const obtido = await assinar("1234567", "segredo-de-teste-123", 1700000000, '{"query":"{x}"}')
  assertEquals(obtido, esperado)
})

Deno.test("cabecalho segue o formato do Explorer", () => {
  assertEquals(
    cabecalhoDeAutorizacao("1234567", 1700000000, "abc"),
    "SHA256 Credential=1234567, Timestamp=1700000000, Signature=abc",
  )
})

Deno.test("numero aceita string, virgula e recusa lixo", () => {
  assertEquals(numero("4.8"), 4.8)
  assertEquals(numero("4,8"), 4.8)
  assertEquals(numero(12), 12)
  assertEquals(numero(""), null)
  assertEquals(numero("abc"), null)
  assertEquals(numero(undefined), null)
  assertEquals(numero(NaN), null)
})

Deno.test("normalizar: campo ausente vira null, nunca zero", () => {
  const o = normalizarOferta({
    itemId: 1,
    shopId: 2,
    productName: "Fone",
    productLink: "https://shopee.com.br/product/2/1",
    priceMin: "99.90",
  })
  assertEquals(o?.nota, null)
  assertEquals(o?.vendas, null)
  assertEquals(o?.comissao, null)
  assertEquals(o?.precoMin, 99.9)
  assertEquals(o?.precoMax, 99.9)
})

Deno.test("normalizar: sem preco, sem titulo ou sem link nao vira oferta", () => {
  const base = { itemId: 1, shopId: 2, productName: "x", productLink: "https://shopee.com.br/a", priceMin: 10 }
  assertEquals(normalizarOferta({ ...base, priceMin: 0 }), null)
  assertEquals(normalizarOferta({ ...base, productName: "" }), null)
  assertEquals(normalizarOferta({ ...base, productLink: undefined }), null)
  assertEquals(normalizarOferta(null), null)
  assertEquals(normalizarOferta("texto"), null)
})

Deno.test("subids: so letras e numeros, maximo 5", () => {
  assertEquals(limparSubid("fone de ouvido!"), "fonedeouvido")
  assertEquals(limparSubid("Eletrônicos"), "Eletronicos")
  assertEquals(montarSubids(["bx", "a b", "", "c", "d", "e", "f"]), ["bx", "ab", "c", "d", "e"])
})

function respostaJson(corpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(corpo), { status, headers: { "content-type": "application/json" } })
}

const CREDENCIAIS = { appId: "1234567", segredo: "segredo-de-teste-123", agora: () => 1700000000 }

Deno.test("busca: envia assinatura valida e normaliza os nos", async () => {
  let capturado: { corpo: string; auth: string } | null = null

  const cliente = criarClienteShopee({
    ...CREDENCIAIS,
    buscar: (_url, init) => {
      capturado = {
        corpo: String(init?.body),
        auth: String((init?.headers as Record<string, string>).authorization),
      }
      return Promise.resolve(respostaJson({
        data: {
          productOfferV2: {
            nodes: [
              { itemId: "9", shopId: "3", productName: "Fone", productLink: "https://shopee.com.br/p/3/9", priceMin: "50", ratingStar: "4.9", sales: 300, commissionRate: "0.08" },
              { itemId: "10", productName: "sem loja" },
            ],
          },
        },
      }))
    },
  })

  const ofertas = await cliente.buscarPorPalavra('fone "bt"', 10)
  assertEquals(ofertas.length, 1)
  assertEquals(ofertas[0]?.comissao, 0.08)

  // A palavra com aspas foi escapada, nao concatenada crua.
  assertEquals(capturado!.corpo.includes('keyword: \\"fone \\\\\\"bt\\\\\\"\\"'), true)

  // A assinatura enviada confere com a recalculada sobre o corpo exato.
  const esperada = await assinar("1234567", "segredo-de-teste-123", 1700000000, capturado!.corpo)
  assertEquals(capturado!.auth.endsWith(`Signature=${esperada}`), true)
})

Deno.test("erro 429 e credencial recusada interrompem a rodada", async () => {
  const limite = criarClienteShopee({ ...CREDENCIAIS, buscar: () => Promise.resolve(new Response("", { status: 429 })) })
  const erro = await assertRejects(() => limite.buscarPorPalavra("x", 5), ErroShopee)
  assertEquals(erro.fatal, true)
  assertEquals(erro.codigo, "limite_de_uso")

  const negada = criarClienteShopee({ ...CREDENCIAIS, buscar: () => Promise.resolve(new Response("", { status: 401 })) })
  const erro2 = await assertRejects(() => negada.buscarPorPalavra("x", 5), ErroShopee)
  assertEquals(erro2.fatal, true)
})

Deno.test("erro GraphQL comum nao e fatal", async () => {
  const cliente = criarClienteShopee({
    ...CREDENCIAIS,
    buscar: () => Promise.resolve(respostaJson({ errors: [{ message: "x", extensions: { code: "11001" } }] })),
  })
  const erro = await assertRejects(() => cliente.buscarPorPalavra("x", 5), ErroShopee)
  assertEquals(erro.fatal, false)
  assertEquals(erro.codigo, "11001")
})

Deno.test("gerarLink recusa origem fora da Shopee antes de chamar a API", async () => {
  let chamadas = 0
  const cliente = criarClienteShopee({
    ...CREDENCIAIS,
    buscar: () => {
      chamadas += 1
      return Promise.resolve(respostaJson({}))
    },
  })
  await assertRejects(() => cliente.gerarLink("https://exemplo.com/produto", ["bx"]), ErroShopee)
  assertEquals(chamadas, 0)
})

Deno.test("gerarLink envia subIds limpos e devolve o link curto", async () => {
  let corpo = ""
  const cliente = criarClienteShopee({
    ...CREDENCIAIS,
    buscar: (_u, init) => {
      corpo = String(init?.body)
      return Promise.resolve(respostaJson({ data: { generateShortLink: { shortLink: "https://s.shopee.com.br/AbC123" } } }))
    },
  })
  const link = await cliente.gerarLink("https://shopee.com.br/product/3/9", ["bx", "fone de ouvido", "o12"])
  assertEquals(link, "https://s.shopee.com.br/AbC123")
  assertEquals(corpo.includes('subIds: [\\"bx\\", \\"fonedeouvido\\", \\"o12\\"]'), true)
})

Deno.test("credencial malformada falha ja na criacao", () => {
  let falhou = false
  try {
    criarClienteShopee({ appId: "abc", segredo: "segredo-de-teste-123" })
  } catch {
    falhou = true
  }
  assertEquals(falhou, true)
})

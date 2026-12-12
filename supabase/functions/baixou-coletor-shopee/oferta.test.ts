import { assert, assertEquals } from "jsr:@std/assert@1"

import { validarPayloadTelegram } from "../_compartilhado/payload.ts"
import { ganhoEsperado, lerConfiguracao, montarPayload, normalizarParaOCorteGlobal, pontuar, recusar } from "./oferta.ts"
import type { OfertaShopee } from "./shopee.ts"

function oferta(extra: Partial<OfertaShopee> = {}): OfertaShopee {
  return {
    itemId: "9",
    shopId: "3",
    titulo: "Fone Bluetooth <Pro> & Cia",
    precoMin: 99.9,
    precoMax: 99.9,
    comissao: 0.08,
    nota: 4.9,
    vendas: 1500,
    urlProduto: "https://shopee.com.br/product/3/9",
    urlAfiliadoBusca: "https://s.shopee.com.br/Busca1",
    urlImagem: "https://down-br.img.susercontent.com/file/abc",
    loja: "Loja",
    tiposLoja: [1],
    ...extra,
  }
}

const cfg = lerConfiguracao({ palavras_chave: ["fone"] })

Deno.test("configuracao desconhecida cai no modo mais exigente", () => {
  assertEquals(lerConfiguracao({ modo: "qualquer coisa" }).modo, "vantagem")
  assertEquals(lerConfiguracao({ modo: "qualidade" }).modo, "qualidade")
  assertEquals(lerConfiguracao({}).aceitaPrecoComVariacao, false)
})

Deno.test("porta de entrada: nota, vendas, preco, comissao e origem", () => {
  assertEquals(recusar(oferta(), cfg), null)
  assertEquals(recusar(oferta({ nota: 4.5 }), cfg), "nota_abaixo_do_minimo")
  assertEquals(recusar(oferta({ nota: null }), cfg), "nota_abaixo_do_minimo")
  assertEquals(recusar(oferta({ vendas: 10 }), cfg), "poucas_vendas")
  assertEquals(recusar(oferta({ precoMin: 5, precoMax: 5 }), cfg), "preco_abaixo_do_minimo")
  assertEquals(recusar(oferta({ comissao: 0 }), cfg), "sem_comissao")
  assertEquals(recusar(oferta({ urlProduto: "https://evil.com/shopee.com.br/" }), cfg), "origem_fora_da_shopee")
})

Deno.test("comissao alta nao compensa nota ruim: comissao nunca corta nem salva", () => {
  assertEquals(recusar(oferta({ nota: 4.0, comissao: 0.5 }), cfg), "nota_abaixo_do_minimo")
  // E comissao baixa (acima do piso) nao recusa produto bom.
  assertEquals(recusar(oferta({ comissao: 0.02 }), cfg), null)
})

Deno.test("faixa de preco so e recusada no modo vantagem", () => {
  const variada = oferta({ precoMax: 150 })
  assertEquals(recusar(variada, cfg), "preco_com_variacao")
  assertEquals(recusar(variada, lerConfiguracao({ modo: "qualidade" })), null)
  assertEquals(recusar(variada, lerConfiguracao({ aceita_preco_com_variacao: true })), null)
})

Deno.test("a nota nao depende da comissao", () => {
  const a = pontuar({ oferta: oferta({ comissao: 0.01 }), competitividade: 13 })
  const b = pontuar({ oferta: oferta({ comissao: 0.5 }), competitividade: 13 })
  assertEquals(a.total, b.total)
})

Deno.test("sem historico o sinal sai da conta em vez de valer zero", () => {
  const com = pontuar({ oferta: oferta(), competitividade: 15 })
  const sem = pontuar({ oferta: oferta(), competitividade: 0 })
  assertEquals(sem.ausentes.includes("vantagem_de_preco"), true)
  assertEquals(com.ausentes.includes("vantagem_de_preco"), false)
  // Produto excelente sem historico nao e punido por nao ter historico.
  assert(sem.total >= cfg.pontuacaoMinima, `esperava passar o corte da fonte sem historico, veio ${sem.total}`)
})

Deno.test("cobertura insuficiente recusa em vez de inventar nota", () => {
  const p = pontuar({ oferta: oferta({ nota: null, vendas: null, tiposLoja: [] }), competitividade: 0 })
  assertEquals(p.recusa, "cobertura_insuficiente")
  assertEquals(p.total, 0)
})

Deno.test("mais vendas e nota melhor sobem a pontuacao", () => {
  const fraco = pontuar({ oferta: oferta({ nota: 4.7, vendas: 120 }), competitividade: 13 })
  const forte = pontuar({ oferta: oferta({ nota: 5, vendas: 6000 }), competitividade: 13 })
  assert(forte.total > fraco.total)
})

Deno.test("payload: passa na validacao do publicador e escapa HTML", () => {
  const p = montarPayload({ oferta: oferta(), competitividade: 13 }, "https://s.shopee.com.br/Link123")
  const v = validarPayloadTelegram(p)
  assertEquals(v.ok, true)
  assert(p.text.includes("&lt;Pro&gt; &amp; Cia"))
  assert(p.text.includes("PUBLICIDADE • LINK DE AFILIADO"))
  assert(p.text.includes("Abaixo do preço de costume"))
  assertEquals(p.photo, "https://down-br.img.susercontent.com/file/abc")
})

Deno.test("payload nunca afirma preco anterior, percentual ou urgencia", () => {
  for (const comp of [null, 0, 13, 15]) {
    const { text } = montarPayload({ oferta: oferta(), competitividade: comp }, "https://s.shopee.com.br/L")
    assert(!/De R\$|% OFF|OFF|%|últimas|corra|esgot/i.test(text), `texto proibido para competitividade ${comp}: ${text}`)
  }
})

Deno.test("payload: menor preco so quando a competitividade comprova", () => {
  const f = (c: number | null) =>
    montarPayload({ oferta: oferta(), competitividade: c }, "https://s.shopee.com.br/L").text
  assert(f(15).includes("Menor preço que já vimos"))
  assert(!f(null).includes("preço"  + " que já vimos"))
  assert(!f(10).includes("📉"))
})

Deno.test("faixa de preco vira 'a partir de'", () => {
  const { text } = montarPayload({ oferta: oferta({ precoMax: 150 }), competitividade: null }, "https://s.shopee.com.br/L")
  assert(text.includes("A partir de"))
})

Deno.test("foto fora da CDN oficial e descartada sem derrubar o post", () => {
  const p = montarPayload(
    { oferta: oferta({ urlImagem: "https://evil.example/x.jpg" }), competitividade: null },
    "https://s.shopee.com.br/L",
  )
  assertEquals(p.photo, undefined)
  assertEquals(validarPayloadTelegram(p).ok, true)
})

Deno.test("titulo gigante nao estoura a legenda", () => {
  const p = montarPayload({ oferta: oferta({ titulo: "x".repeat(2000) }), competitividade: 15 }, "https://s.shopee.com.br/L")
  assert(p.text.length <= 1024)
  assertEquals(validarPayloadTelegram(p).ok, true)
})

Deno.test("link que nao e de afiliado nao passa na validacao", () => {
  const p = montarPayload({ oferta: oferta(), competitividade: 13 }, "https://shopee.com.br/product/3/9")
  assertEquals(validarPayloadTelegram(p).ok, false)
})

Deno.test("ganho esperado e preco vezes comissao, nao a taxa", () => {
  // 5% de R$ 900 rende mais que 24% de R$ 176.
  assert(ganhoEsperado(oferta({ precoMin: 900, comissao: 0.05 })) > ganhoEsperado(oferta({ precoMin: 176, comissao: 0.24 })))
})

Deno.test("produto medio nao passa o corte da fonte", () => {
  const medio = pontuar({ oferta: oferta({ nota: 4.7, vendas: 150, tiposLoja: [] }), competitividade: 13 })
  assert(medio.total < cfg.pontuacaoMinima, `produto medio veio ${medio.total}`)
})

Deno.test("remapeamento para o corte global e crescente e nao premia quem esta abaixo", () => {
  // Exatamente no corte da fonte -> exatamente no corte global.
  assertEquals(normalizarParaOCorteGlobal(75, 75, 88), 88)
  assertEquals(normalizarParaOCorteGlobal(100, 75, 88), 100)
  // Abaixo do corte da fonte fica abaixo, nunca vira 88.
  assert(normalizarParaOCorteGlobal(74, 75, 88) < 88)
  // Ordem preservada.
  let anterior = 0
  for (let n = 75; n <= 100; n++) {
    const v = normalizarParaOCorteGlobal(n, 75, 88)
    assert(v >= anterior)
    anterior = v
  }
})

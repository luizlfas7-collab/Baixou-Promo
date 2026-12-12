import { assertEquals } from "jsr:@std/assert@1"

import { enviar, formatar, lerAlertas } from "./alerta.ts"

Deno.test("lerAlertas descarta formato invalido em vez de confiar no banco", () => {
  const lista = lerAlertas({
    alertas: [
      { codigo: "coleta_muda", tipo: "problema", mensagem: "parou" },
      { codigo: "x", tipo: "estranho", mensagem: "m" },
      { codigo: 1, tipo: "problema", mensagem: "m" },
      null,
      "texto",
    ],
  })
  assertEquals(lista.length, 1)
  assertEquals(lista[0]?.codigo, "coleta_muda")
  assertEquals(lerAlertas(null), [])
  assertEquals(lerAlertas({ alertas: "nao" }), [])
})

Deno.test("formatar distingue problema de recuperacao e nao leva URL", () => {
  const p = formatar({ codigo: "a", tipo: "problema", mensagem: "parou" })
  const r = formatar({ codigo: "a", tipo: "resolvido", mensagem: "voltou" })
  assertEquals(p.startsWith("🚨"), true)
  assertEquals(r.startsWith("✅"), true)
  assertEquals(/https?:\/\//.test(p + r), false)
})

Deno.test("enviar so devolve true quando o Telegram confirma", async () => {
  const ok = await enviar("t", "1", "oi", () => Promise.resolve(new Response(JSON.stringify({ ok: true }))))
  const recusado = await enviar("t", "1", "oi", () => Promise.resolve(new Response(JSON.stringify({ ok: false }))))
  const http = await enviar("t", "1", "oi", () => Promise.resolve(new Response("", { status: 500 })))
  const rede = await enviar("t", "1", "oi", () => Promise.reject(new Error("caiu")))
  assertEquals([ok, recusado, http, rede], [true, false, false, false])
})

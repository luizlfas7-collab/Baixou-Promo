import { createClient } from "npm:@supabase/supabase-js@2.112.3"

import { enviar, formatar, lerAlertas } from "./alerta.ts"

const FORMATO_URL_SUPABASE = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/
const FORMATO_DO_TOKEN = /^\d{5,}:[A-Za-z0-9_-]{30,}$/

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

/**
 * Vigia de saude. O banco decide QUANDO avisar (vigia_avaliar, com repeticao e
 * aviso de recuperacao); esta funcao so entrega e confirma. Confirmar so apos o
 * Telegram aceitar: se o envio falhar, o mesmo aviso volta na proxima rodada em
 * vez de se perder.
 */
Deno.serve(async (requisicao: Request) => {
  if (requisicao.method !== "POST") return responder(405, { erro: "Somente POST" })

  let urlSupabase: string
  let chaveServico: string
  let token: string
  let chat: string

  try {
    urlSupabase = exigirVariavel("SUPABASE_URL")
    chaveServico = exigirVariavel("SUPABASE_SERVICE_ROLE_KEY")
    token = exigirVariavel("TELEGRAM_BOT_TOKEN")
    chat = exigirVariavel("TELEGRAM_ADMIN_CHAT_ID")
  } catch (erro) {
    console.error("configuracao incompleta:", erro instanceof Error ? erro.message : erro)
    return responder(500, { erro: "Funcao mal configurada" })
  }

  if (!FORMATO_URL_SUPABASE.test(urlSupabase) || !FORMATO_DO_TOKEN.test(token)) {
    return responder(500, { erro: "Configuracao fora do formato esperado" })
  }

  const supabase = createClient(urlSupabase, chaveServico, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const { data: autorizado, error: erroSegredo } = await supabase.rpc("cron_secreto_confere", {
    p_segredo: requisicao.headers.get("x-cron-secret") ?? "",
  })
  if (erroSegredo) return responder(500, { erro: "Nao foi possivel conferir a autorizacao" })
  if (autorizado !== true) return responder(401, { erro: "Nao autorizado" })

  const { data, error } = await supabase.rpc("vigia_avaliar")
  if (error) {
    console.error("[vigia] vigia_avaliar:", error.message)
    return responder(500, { erro: "Falha ao avaliar a saude" })
  }

  const alertas = lerAlertas(data)
  let enviados = 0
  let falhas = 0

  for (const alerta of alertas) {
    if (await enviar(token, chat, formatar(alerta))) {
      const { error: erroConfirmar } = await supabase.rpc("vigia_confirmar", {
        p_codigo: alerta.codigo,
        p_tipo: alerta.tipo,
      })
      if (erroConfirmar) console.error("[vigia] vigia_confirmar:", erroConfirmar.message)
      enviados += 1
    } else {
      falhas += 1
    }
  }

  return responder(200, { avaliados: alertas.length, enviados, falhas })
})

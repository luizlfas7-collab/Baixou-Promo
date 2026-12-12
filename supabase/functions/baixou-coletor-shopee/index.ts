import { createClient } from "npm:@supabase/supabase-js@2.112.3"

import { lerConfiguracao } from "./oferta.ts"
import { executarRodada, FONTE, resumoVazio } from "./rodada.ts"
import { criarClienteShopee } from "./shopee.ts"

const FORMATO_URL_SUPABASE = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/
const LIMITE_CORPO_BYTES = 2048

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

Deno.serve(async (requisicao: Request) => {
  if (requisicao.method !== "POST") {
    return responder(405, { erro: "Somente POST" })
  }

  let urlSupabase: string
  let chaveServico: string
  let appId: string
  let segredoShopee: string

  try {
    urlSupabase = exigirVariavel("SUPABASE_URL")
    chaveServico = exigirVariavel("SUPABASE_SERVICE_ROLE_KEY")
    appId = exigirVariavel("SHOPEE_AFFILIATE_APP_ID")
    segredoShopee = exigirVariavel("SHOPEE_AFFILIATE_APP_SECRET")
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

  const supabase = createClient(urlSupabase, chaveServico, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const { data: autorizado, error: erroSegredo } = await supabase.rpc("cron_secreto_confere", {
    p_segredo: requisicao.headers.get("x-cron-secret") ?? "",
  })

  if (erroSegredo) {
    console.error("falha ao conferir o segredo:", erroSegredo.message)
    return responder(500, { erro: "Nao foi possivel conferir a autorizacao" })
  }
  if (autorizado !== true) return responder(401, { erro: "Nao autorizado" })

  const worker = `coletor-shopee:${crypto.randomUUID().slice(0, 8)}`
  let resumo = resumoVazio()
  let execucaoId: number | null = null
  let situacaoFinal = "falhou"
  let resumoErro: string | null = null
  const metadadosFinais: Record<string, unknown> = {}

  const { data: idAberto, error: erroAbrir } = await supabase.rpc("execucao_abrir", {
    p_chave: `coleta:${worker}:${new Date().toISOString()}`,
    p_tipo: "coleta",
    p_worker: worker,
    p_fonte_slug: FONTE,
  })
  if (erroAbrir) console.error("[coletor-shopee] execucao_abrir:", erroAbrir.message)
  else execucaoId = typeof idAberto === "number" ? idAberto : null

  try {
    const { data: configuracao, error: erroConfiguracao } = await supabase
      .from("configuracoes")
      .select("coleta_ativa, trava_emergencia, aprovacao_pontuacao_minima")
      .eq("id", 1)
      .single()

    if (erroConfiguracao || !configuracao) {
      resumoErro = erroConfiguracao?.message ?? "configuracoes vazias"
      return responder(500, { erro: "Nao foi possivel ler as configuracoes" })
    }

    if (!configuracao.coleta_ativa) {
      situacaoFinal = "ignorada"
      metadadosFinais.motivo = "coleta_desligada"
      return responder(200, { situacao: "coleta_desligada" })
    }

    const { data: fonte, error: erroFonte } = await supabase
      .from("fontes")
      .select("habilitada, configuracao")
      .eq("slug", FONTE)
      .single()

    if (erroFonte || !fonte) {
      resumoErro = erroFonte?.message ?? "fonte inexistente"
      return responder(500, { erro: "Fonte da Shopee nao encontrada" })
    }

    if (!fonte.habilitada) {
      situacaoFinal = "ignorada"
      metadadosFinais.motivo = "fonte_desligada"
      return responder(200, { situacao: "fonte_desligada" })
    }

    // Mesma regra do coletor do Mercado Livre: a trava e freio de publicacao,
    // nao de observacao. Travada, o coletor segue formando historico e so deixa
    // de enfileirar.
    const travada = configuracao.trava_emergencia === true
    let ensaio = travada
    if (bruto !== "") {
      try {
        ensaio = ensaio || (JSON.parse(bruto) as Record<string, unknown>).modo === "ensaio"
      } catch {
        situacaoFinal = "ignorada"
        metadadosFinais.motivo = "corpo_invalido"
        return responder(400, { erro: "Corpo nao e JSON valido" })
      }
    }

    const cfg = lerConfiguracao((fonte.configuracao ?? {}) as Record<string, unknown>)
    metadadosFinais.ensaio = ensaio
    metadadosFinais.travada = travada
    metadadosFinais.modo = cfg.modo

    resumo = await executarRodada({
      banco: supabase,
      shopee: criarClienteShopee({ appId, segredo: segredoShopee }),
      cfg,
      pontuacaoMinima: Number(configuracao.aprovacao_pontuacao_minima),
      ensaio,
    })

    metadadosFinais.motivos = resumo.motivos
    metadadosFinais.aguardando = resumo.aguardando

    if (resumo.abortada) {
      situacaoFinal = "parcial"
      resumoErro = `Rodada interrompida: ${resumo.abortada}`
    } else if (resumo.falhas === 0) {
      situacaoFinal = "concluida"
    } else {
      situacaoFinal = "parcial"
      resumoErro = `${resumo.falhas} falha(s) na rodada.`
    }

    console.log("[coletor-shopee] rodada", JSON.stringify({
      ensaio,
      modo: cfg.modo,
      vistos: resumo.vistos,
      observados: resumo.observados,
      enfileirados: resumo.enfileirados,
      aguardando: resumo.aguardando,
      recusados: resumo.recusados,
      falhas: resumo.falhas,
      abortada: resumo.abortada,
      motivos: resumo.motivos,
    }))

    return responder(200, { ...resumo, ensaio, travada })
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

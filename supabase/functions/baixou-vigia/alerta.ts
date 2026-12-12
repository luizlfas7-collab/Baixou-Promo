/** Um aviso decidido pelo banco em vigia_avaliar(). */
export type Alerta = {
  codigo: string
  tipo: "problema" | "resolvido"
  mensagem: string
}

/** Valida o que veio do banco: a Edge Function nao confia em formato. */
export function lerAlertas(bruto: unknown): Alerta[] {
  const lista = (bruto as { alertas?: unknown } | null)?.alertas
  if (!Array.isArray(lista)) return []

  return lista.flatMap((a): Alerta[] => {
    if (typeof a !== "object" || a === null) return []
    const { codigo, tipo, mensagem } = a as Record<string, unknown>
    if (typeof codigo !== "string" || typeof mensagem !== "string") return []
    if (tipo !== "problema" && tipo !== "resolvido") return []
    return [{ codigo, tipo, mensagem }]
  })
}

/**
 * Texto do aviso. Sem HTML e sem URL de proposito: e uma mensagem para o dono
 * ler no celular, nao um post, e nao deve passar por nada que se pareca com
 * publicacao no canal.
 */
export function formatar(alerta: Alerta): string {
  const icone = alerta.tipo === "problema" ? "🚨" : "✅"
  return `${icone} Baixou\n${alerta.mensagem}`
}

/** Envia ao chat privado do dono. Devolve true so se o Telegram confirmou. */
export async function enviar(
  token: string,
  chat: string,
  texto: string,
  buscar: typeof fetch = fetch,
): Promise<boolean> {
  try {
    const resposta = await buscar(`https://api.telegram.org/bot${token}/sendMessage`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ chat_id: chat, text: texto, disable_notification: false }),
      signal: AbortSignal.timeout(15_000),
    })
    if (!resposta.ok) return false
    const corpo = (await resposta.json()) as { ok?: boolean }
    return corpo.ok === true
  } catch {
    return false
  }
}

-- O BOLETIM PASSA A LEVAR A LISTA DO ML. 14a CHAVE.
--
-- Ontem o ML voltou ao canal depois de 16 dias, e o caminho foi: eu mandei
-- uma lista de produtos, o dono abriu, mandou os precos de hoje, e saiu post.
-- Funcionou. O defeito e que ELE TEVE QUE PEDIR a lista.
--
-- Ferramenta que so serve quando o dono lembra de pedir e meia ferramenta. O
-- projeto inteiro e construido sobre o contrario disso -- o boletim ESCREVE
-- SEMPRE, o vigia roda sozinho, a sonda religa sem ninguem perceber. A lista
-- do ML estava fora dessa regra por esquecimento meu.
--
-- Agora ela chega duas vezes por dia junto com o resto, sem pedido.
--
-- POR QUE ENVELOPE E NAO REESCRITA. boletim() tem ~200 linhas e 13 chaves.
-- Para acrescentar uma eu teria que transcrever o corpo inteiro, e
-- transcricao e justamente onde este projeto ja produziu defeito silencioso
-- (o `new Set(["10000"])` sem prefixo, que teria feito a retentativa nunca
-- disparar, pego por sorte ao copiar para o deploy). O corpo antigo fica
-- intacto como boletim_base() e o boletim novo so acrescenta a chave. Zero
-- risco de eu quebrar o relatorio diario ao mexer nele.
--
-- ATENCAO PARA QUEM FOR ACRESCENTAR A PROXIMA CHAVE: acrescente NO ENVELOPE.
-- Reconstruir boletim() com o corpo inteiro apaga o envelope e a lista do ML
-- some do relatorio sem erro nenhum aparecer.
--
-- 12 itens porque a triagem mata a maioria: em 09/12, de 14 enviados, 4 nao
-- existiam mais, 6 tinham aumentado e 3 caido de menos de 5%. Dois viraram
-- post. Mandar poucos demais e dar trabalho de abrir para nao publicar nada.

alter function public.boletim(integer) rename to boletim_base;

comment on function public.boletim_base(integer) is
  'Corpo original do boletim, com as 13 chaves. Nao chamar direto: use '
  'boletim(), que acrescenta a lista do ML. Existe separado para que '
  'acrescentar chave nao exija transcrever 200 linhas.';

create or replace function public.boletim(p_horas integer default 13)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select public.boletim_base(p_horas)
      || jsonb_build_object('ml_candidatos', public.ml_candidatos(12));
$function$;

comment on function public.boletim(integer) is
  'As 13 chaves de sempre mais ml_candidatos: produtos de ML que ja tem '
  'titulo, foto e link meli.la no banco e so precisam do preco de hoje. '
  'Publicar com ml_publicar(id, preco) ou ml_publicar_lote(jsonb).';

revoke all on function public.boletim(integer) from public, anon;
revoke all on function public.boletim_base(integer) from public, anon;
grant execute on function public.boletim(integer) to service_role, authenticated;
grant execute on function public.boletim_base(integer) to service_role, authenticated;

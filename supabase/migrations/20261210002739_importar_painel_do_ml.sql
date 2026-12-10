-- O PAINEL DE AFILIADOS VIRA FONTE DE PRECO.
--
-- Ideia do dono, em 09/12: "da pra voce coletar tambem atraves do meu painel
-- la do ML, dai todos os produtos que estiverem la voce ja converte em
-- disparos ja com meus links de afiliado".
--
-- POR QUE ISSO E GRANDE. O motor nao liga para a ORIGEM do preco. Ele compara
-- o preco de agora com qualquer observacao anterior mais cara, e a detecao de
-- queda sai dessa comparacao. Era a API do ML que alimentava isso ate 23/11.
-- Um arquivo do painel alimenta igual.
--
-- Entao cada importacao faz DUAS coisas, e a primeira e a que vale mais:
--
--   1. GRAVA A OBSERVACAO de todo item, inclusive o que nao vai publicar.
--      E isso que reconstroi o historico de preco do ML.
--
--   2. PUBLICA so o que passa na mesma regua do automatico.
--
-- A REGUA, e ela nao afrouxa aqui. O dono disse "todos os produtos que
-- estiverem la", e publicar tudo transformaria o canal num catalogo: produto
-- a preco normal com link de afiliado e propaganda, nao promocao, e o canal
-- se chama Baixou. Entao vale o mesmo piso do coletor do ML:
--
--   desconto apurado >= 15%  OU  competitividade >= 13 (FUNDO_PISO do ML)
--
-- Competitividade 7 e a linha que nao se atravessa: preco igual ao de
-- costume. Quem nao passa NAO se perde -- fica gravado, com preco e data, e
-- publica na importacao seguinte se cair.
--
-- O ID. O painel da link meli.la, nao id de catalogo, e eu nao posso abrir o
-- link daqui para descobrir o id: buscar o link de afiliado do dono de um IP
-- de datacenter registra clique artificial, que e causa classica de estorno
-- de comissao e de revisao de conta. Entao o id sai do PROPRIO link:
-- meli.la/19YwVEM -> 'meli:19YwVEM'. Estavel, unico, e nao custa requisicao.
--
-- SUPERSEDIDA no mesmo serao por 20261210003004 (reaproveitar historico) e
-- 20261210004645 (foto e acento). Mantida porque o historico do Supabase tem
-- as tres e o repo tem que reproduzir o banco aplicando em ordem.

create or replace function public.ml_importar_do_painel(
  p_itens    jsonb,
  p_publicar boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  c_desconto_piso constant numeric := 15;
  c_fundo_piso    constant numeric := 13;
  v_item     jsonb;
  v_link     text;
  v_codigo   text;
  v_id       text;
  v_titulo   text;
  v_preco    numeric;
  v_preco_de numeric;
  v_obs      jsonb;
  v_oferta   bigint;
  v_desconto numeric;
  v_comp     numeric;
  v_vant     jsonb;
  v_pub      jsonb;
  v_saida    jsonb := '[]'::jsonb;
  v_grav     integer := 0;
  v_pubn     integer := 0;
  v_guard    integer := 0;
  v_erro     integer := 0;
begin
  if jsonb_typeof(p_itens) <> 'array' then
    return jsonb_build_object('erro',
      'esperava um array de {titulo, link, preco} (preco_de opcional)');
  end if;

  for v_item in select * from jsonb_array_elements(p_itens)
  loop
    v_link     := btrim(coalesce(v_item->>'link', ''));
    v_titulo   := btrim(coalesce(v_item->>'titulo', ''));
    v_preco    := nullif(v_item->>'preco', '')::numeric;
    v_preco_de := nullif(v_item->>'preco_de', '')::numeric;

    v_codigo := substring(v_link from '^https://meli\.la/([A-Za-z0-9]{3,40})$');

    if v_codigo is null then
      v_erro := v_erro + 1;
      v_saida := v_saida || jsonb_build_array(jsonb_build_object(
        'link', v_link, 'situacao', 'recusada', 'motivo', 'link_nao_e_meli_la',
        'detalhe', 'esperado https://meli.la/CODIGO, sem ? e sem #'));
      continue;
    end if;

    if v_titulo = '' or v_preco is null or v_preco <= 0 then
      v_erro := v_erro + 1;
      v_saida := v_saida || jsonb_build_array(jsonb_build_object(
        'link', v_link, 'situacao', 'recusada', 'motivo', 'faltou_titulo_ou_preco'));
      continue;
    end if;

    v_id := 'meli:' || v_codigo;

    v_obs := public.registrar_oferta(
      p_fonte_slug       => 'mercado_livre_api_oficial',
      p_id_externo       => v_id,
      p_titulo           => left(v_titulo, 180),
      p_url_canonica     => v_link,
      p_preco_atual      => v_preco,
      p_chave_observacao => format('painel:%s:%s', v_id,
                                   to_char(now(), 'YYYYMMDD"T"HH24MI')),
      p_url_afiliado     => v_link,
      p_preco_original   => v_preco_de,
      p_moeda            => 'BRL',
      p_metadados        => jsonb_build_object('origem', 'painel_afiliados',
                                               'lido_em', now())
    );

    v_grav := v_grav + 1;
    v_oferta := nullif(v_obs->>'oferta_id', '')::bigint;
    v_desconto := nullif(v_obs->>'desconto', '')::numeric;

    v_comp := null;
    if v_oferta is not null then
      v_vant := public.vantagem_de_preco(v_oferta);
      v_comp := nullif(v_vant->>'competitividade', '')::numeric;
    end if;

    if p_publicar
       and (coalesce(v_desconto, 0) >= c_desconto_piso
            or coalesce(v_comp, 0) >= c_fundo_piso) then

      v_pub := public.publicar_manual(
        p_fonte_slug   => 'mercado_livre_api_oficial',
        p_id_externo   => v_id,
        p_titulo       => v_titulo,
        p_url_afiliado => v_link,
        p_preco        => v_preco,
        p_preco_de     => v_preco_de,
        p_motivo       => case
                            when coalesce(v_desconto,0) >= c_desconto_piso
                              then format('%s%% abaixo do que ja vimos',
                                          round(v_desconto))
                            else 'Bem abaixo do preco de costume'
                          end
      );

      if v_pub->>'situacao' = 'recusada' then
        v_erro := v_erro + 1;
      else
        v_pubn := v_pubn + 1;
      end if;

      v_saida := v_saida || jsonb_build_array(
        jsonb_build_object('id', v_id, 'titulo', left(v_titulo, 60),
                           'desconto', v_desconto, 'competitividade', v_comp)
        || v_pub);
    else
      v_guard := v_guard + 1;
      v_saida := v_saida || jsonb_build_array(jsonb_build_object(
        'id', v_id, 'titulo', left(v_titulo, 60),
        'situacao', 'guardada',
        'motivo', case when v_desconto is null and v_comp is null
                       then 'primeira_vez_sem_historico'
                       else 'sem_vantagem_ainda' end,
        'desconto', v_desconto, 'competitividade', v_comp,
        'preco', v_preco));
    end if;
  end loop;

  return jsonb_build_object(
    'observadas', v_grav,
    'publicadas', v_pubn,
    'guardadas', v_guard,
    'recusadas', v_erro,
    'nota', case when v_pubn = 0 and v_grav > 0
                 then 'Nenhuma publicou, e na primeira importacao isso e o esperado: sem observacao anterior nao existe queda para medir. Importe de novo em alguns dias.'
                 end,
    'itens', v_saida
  );
end;
$function$;

revoke all on function public.ml_importar_do_painel(jsonb, boolean) from public, anon;
grant execute on function public.ml_importar_do_painel(jsonb, boolean) to service_role, authenticated;

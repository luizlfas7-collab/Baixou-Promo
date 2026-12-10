-- A IMPORTACAO DO PAINEL REAPROVEITA O HISTORICO QUE JA EXISTE.
--
-- Defeito pego antes de rodar: o id saia sempre do link (meli.la/19YwVEM ->
-- 'meli:19YwVEM'), e 357 ofertas de ML ja estao gravadas sob o id de
-- catalogo ('MLB64134227') COM o mesmo link meli.la na coluna url_afiliado.
--
-- Importar por link criaria uma oferta NOVA para um produto que ja tem
-- historico, e a oferta nova nasce sem passado. Resultado: a funcao que
-- existe para reconstruir o historico de preco comecaria jogando fora o
-- historico que sobrou -- e a queda so apareceria a partir da SEGUNDA
-- importacao, quando ela ja poderia aparecer na primeira.
--
-- Agora o link e procurado em `ofertas` antes. Achou, usa o id_externo que ja
-- esta la. Nao achou, cunha 'meli:CODIGO' como antes.
--
-- Unica mudanca: o trecho que define v_id.
--
-- SUPERSEDIDA no mesmo serao por 20261210004645 (foto e acento).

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
  v_id_velho text;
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
  v_reaprov  integer := 0;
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

    -- Se este link JA pertence a uma oferta gravada, usa o id dela: e o que
    -- preserva o historico de preco e faz a queda aparecer ja nesta
    -- importacao.
    select o.id_externo into v_id_velho
    from public.ofertas o
    join public.fontes f on f.id = o.fonte_id
    where f.slug = 'mercado_livre_api_oficial'
      and o.url_afiliado = v_link
    order by o.id
    limit 1;

    if v_id_velho is not null then
      v_id := v_id_velho;
      v_reaprov := v_reaprov + 1;
    else
      v_id := 'meli:' || v_codigo;
    end if;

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
    'com_historico_reaproveitado', v_reaprov,
    'nota', case when v_pubn = 0 and v_grav > 0
                 then 'Nenhuma publicou. Para produto novo aqui isso e o esperado na primeira importacao: sem observacao anterior nao ha queda para medir. Importe de novo em alguns dias.'
                 end,
    'itens', v_saida
  );
end;
$function$;

revoke all on function public.ml_importar_do_painel(jsonb, boolean) from public, anon;
grant execute on function public.ml_importar_do_painel(jsonb, boolean) to service_role, authenticated;

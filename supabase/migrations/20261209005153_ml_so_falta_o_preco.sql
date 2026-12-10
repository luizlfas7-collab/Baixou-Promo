-- O ML NAO PRECISA DE TUDO. PRECISA DE UM NUMERO.
--
-- Medido em 08/12 a noite: a tabela `ofertas` tem 1.029 ofertas de
-- mercado_livre_api_oficial, TODAS com titulo e com foto em
-- http2.mlstatic.com, e 357 delas com link meli.la ja gravado.
--
-- Ou seja: de tudo que um post precisa -- titulo, foto, link de afiliado,
-- url canonica -- nao falta NADA em 357 produtos. Falta o preco de hoje, que
-- e exatamente o unico campo que o ML parou de entregar em 23/11.
--
-- Ate agora o caminho manual exigia que o dono digitasse titulo + link +
-- preco + preco "de" por produto. Ele ja disse, em 02/12, o que pensa disso:
-- "o objetivo e que seja automatico e eu nao tenha que ficar colocando nada".
-- Tem razao, e enquanto o preco nao volta o minimo que da para fazer e parar
-- de pedir as quatro coisas quando tres ja estao no banco.
--
-- Com isto, publicar vira: id do anuncio + preco. O resto sai daqui.
--
-- O QUE ESTA FUNCAO NAO FAZ, DE PROPOSITO: ela NAO preenche o preco "de" com
-- o preco_atual guardado. Esse numero e de 23/11 ou antes, e publicar um
-- preco de duas semanas atras como o "de" riscado seria inventar um desconto
-- que ninguem mediu -- a mesma armadilha que o boletim ja avisa sobre o funil
-- ("os precos estao CONGELADOS em 23/11; nunca publicar o desconto que esta
-- la"). O "de" so sai se o dono mandar, porque so ele esta vendo a tela.

create or replace function public.ml_publicar(
  p_id_externo text,
  p_preco      numeric,
  p_preco_de   numeric default null,
  p_motivo     text    default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_o record;
begin
  select o.id_externo, o.titulo, o.url_afiliado, o.url_imagem, o.url_canonica,
         o.preco_atual, o.visto_ultimo_em
    into v_o
  from public.ofertas o
  join public.fontes f on f.id = o.fonte_id
  where f.slug = 'mercado_livre_api_oficial'
    and o.id_externo = btrim(p_id_externo);

  if not found then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'anuncio_desconhecido',
      'detalhe', format('nao existe oferta de ML com id_externo = %L. Use ml_candidatos() para ver os que dao para publicar.', btrim(p_id_externo)));
  end if;

  -- Sem link gravado nao da para publicar, e dizer isso com o nome do produto
  -- economiza uma ida e volta: o dono gera o link no painel e tenta de novo.
  if coalesce(v_o.url_afiliado, '') = '' then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'sem_link_de_afiliado',
      'titulo', v_o.titulo,
      'detalhe', 'esta oferta nao tem link meli.la gravado; gere no painel de Afiliados e ligue com ml_item_vincular()');
  end if;

  return public.publicar_manual(
    p_fonte_slug   => 'mercado_livre_api_oficial',
    p_id_externo   => v_o.id_externo,
    p_titulo       => v_o.titulo,
    p_url_afiliado => v_o.url_afiliado,
    p_preco        => p_preco,
    p_preco_de     => p_preco_de,
    p_motivo       => p_motivo,
    p_url_imagem   => v_o.url_imagem,
    p_url_canonica => v_o.url_canonica
  );
end;
$function$;

revoke all on function public.ml_publicar(text, numeric, numeric, text) from public, anon;
grant execute on function public.ml_publicar(text, numeric, numeric, text) to service_role, authenticated;

-- Varios de uma vez, porque o dono abre varias abas e volta com uma lista.
--
-- Nao para na primeira recusa: cada item traz o proprio desfecho. Parar tudo
-- porque o terceiro tinha preco errado faria perder os dois que estavam bons,
-- e o dono teria que descobrir sozinho quais passaram.
create or replace function public.ml_publicar_lote(p_itens jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_item      jsonb;
  v_res       jsonb;
  v_saida     jsonb := '[]'::jsonb;
  v_ok        integer := 0;
  v_recusados integer := 0;
begin
  if jsonb_typeof(p_itens) <> 'array' then
    return jsonb_build_object('erro', 'esperava um array de {id, preco, preco_de}');
  end if;

  for v_item in select * from jsonb_array_elements(p_itens)
  loop
    v_res := public.ml_publicar(
      p_id_externo => v_item->>'id',
      p_preco      => (v_item->>'preco')::numeric,
      p_preco_de   => nullif(v_item->>'preco_de', '')::numeric,
      p_motivo     => nullif(v_item->>'motivo', '')
    );

    if v_res->>'situacao' = 'recusada' then
      v_recusados := v_recusados + 1;
    else
      v_ok := v_ok + 1;
    end if;

    v_saida := v_saida || jsonb_build_array(
      jsonb_build_object('id', v_item->>'id') || v_res
    );
  end loop;

  return jsonb_build_object(
    'enfileirados', v_ok,
    'recusados', v_recusados,
    'itens', v_saida
  );
end;
$function$;

revoke all on function public.ml_publicar_lote(jsonb) from public, anon;
grant execute on function public.ml_publicar_lote(jsonb) to service_role, authenticated;

-- A lista para o dono escolher.
--
-- Devolve o que JA esta pronto menos o preco, em ordem de quem tinha mais
-- vantagem na ultima vez que conseguimos medir. O preco antigo vai junto com
-- a DATA dele, e rotulado como referencia -- nunca como o preco de agora.
-- Numero velho sem data ao lado e como boletim que le preco_atual: parece
-- informacao e e armadilha.
create or replace function public.ml_candidatos(p_limite integer default 10)
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id_externo,
           'titulo', left(d.titulo, 90),
           'link', d.url_afiliado,
           'preco_de_referencia', d.preco_atual,
           'preco_visto_em', to_char(d.visto_ultimo_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'),
           'publicar_com', format('select public.ml_publicar(%L, <preco de hoje>);', d.id_externo)
         ) order by d.desconto_percentual desc nulls last), '[]'::jsonb)
  from (
    select o.id_externo, o.titulo, o.url_afiliado, o.preco_atual,
           o.visto_ultimo_em, o.desconto_percentual
    from public.ofertas o
    join public.fontes f on f.id = o.fonte_id
    where f.slug = 'mercado_livre_api_oficial'
      and coalesce(o.url_afiliado, '') <> ''
      and coalesce(o.titulo, '') <> ''
    order by o.desconto_percentual desc nulls last, o.visto_ultimo_em desc
    limit greatest(1, least(p_limite, 50))
  ) d;
$function$;

revoke all on function public.ml_candidatos(integer) from public, anon;
grant execute on function public.ml_candidatos(integer) to service_role, authenticated;

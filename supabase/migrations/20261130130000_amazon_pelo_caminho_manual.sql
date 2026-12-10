-- Amazon entra pelo mesmo caminho manual, com a clausula dela respeitada.
--
-- A fonte `amazon_associados` ja existia cadastrada e desligada. O dono tem
-- conta de afiliado mas NAO tem credencial de API: a Creators API pede ~10
-- vendas qualificadas em 30 dias para liberar, e a PA-API 5.0 foi descontinuada
-- em 15/05/2026. Ou seja Amazon esta na mesma situacao do ML -- sem leitura
-- automatica de preco -- e a solucao e a mesma: publicar_manual.
--
-- Alem disso o caminho manual e o que DESTRAVA a API: sao os cliques e vendas
-- dos posts manuais que geram as vendas qualificadas da Creators API. Nao e
-- so um paliativo, e o pre-requisito.
--
-- amzn.to ja esta na DOMINIOS_DE_AFILIADO do worker, entao o link do SiteStripe
-- passa sem deploy nenhum.
--
-- A regra nova: post de Amazon nunca leva foto. O motivo esta no comentario
-- dentro da funcao. Tambem separo v_host_afiliado de v_host, porque a mesma
-- variavel era reaproveitada pelo dominio do link e pelo da foto -- com a regra
-- nova lendo o dominio do afiliado DEPOIS de sobrescrever v_host, ela leria o
-- dominio errado e a barreira da Amazon nunca dispararia.

update public.fontes
   set habilitada = true, coletor_automatico = false
 where slug = 'amazon_associados';

create or replace function public.publicar_manual(
  p_fonte_slug   text,
  p_id_externo   text,
  p_titulo       text,
  p_url_afiliado text,
  p_preco        numeric,
  p_preco_de     numeric default null,
  p_motivo       text    default null,
  p_url_imagem   text    default null,
  p_url_canonica text    default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  c_afiliado constant text[] := array['meli.la', 's.shopee.com.br', 'tidd.ly', 'amzn.to'];
  c_imagem   constant text[] := array['cf.shopee.com.br', 'down-br.img.susercontent.com',
                                      'http2.mlstatic.com', 'images-na.ssl-images-amazon.com',
                                      'm.media-amazon.com'];
  c_aviso    constant text := '(ANÚNCIO)';
  v_host           text;
  v_host_afiliado  text;
  v_titulo   text;
  v_motivo   text;
  v_desconto numeric;
  v_linhas   text[];
  v_texto    text;
  v_payload  jsonb;
  v_com_foto boolean := false;
  v_limite   integer;
  v_agora    text;
  v_res      jsonb;
begin
  -- 1. O basico, antes de qualquer coisa.
  v_titulo := left(btrim(coalesce(p_titulo, '')), 180);
  if v_titulo = '' then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'titulo_vazio');
  end if;

  if p_preco is null or p_preco <= 0 then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'preco_invalido',
                              'detalhe', 'o preco de agora e obrigatorio e tem que ser maior que zero');
  end if;

  if p_preco_de is not null and p_preco_de <= p_preco then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'preco_de_nao_e_maior',
                              'detalhe', 'o preco "de" tem que ser maior que o de agora, senao nao e queda');
  end if;

  -- 2. O link. Mesma regra do ehLinkDeAfiliado() do worker: dominio da lista,
  --    https, sem query e sem fragmento, e com caminho. Link com "?" morre na
  --    validacao do worker -- melhor morrer aqui, dizendo por que.
  if p_url_afiliado is null or p_url_afiliado ~ '[?#]' then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'link_com_query',
                              'detalhe', 'o link de afiliado nao pode ter "?" nem "#": use o encurtado puro');
  end if;

  v_host_afiliado := lower(substring(p_url_afiliado from '^https://([A-Za-z0-9._-]{1,120})/'));

  if v_host_afiliado is null or not (v_host_afiliado = any(c_afiliado)) then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'dominio_fora_da_lista',
                              'dominio', v_host_afiliado, 'permitidos', to_jsonb(c_afiliado));
  end if;

  if p_url_afiliado !~ '^https://[A-Za-z0-9._-]+/[A-Za-z0-9._~%/+=-]+$' then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'link_sem_caminho',
                              'detalhe', 'faltou o codigo depois da barra');
  end if;

  -- 3. A foto, se vier. Fora da CDN oficial o worker recusa o post inteiro.
  --
  -- E post de Amazon NUNCA leva foto. Nao e preferencia estetica: o Operating
  -- Agreement do Amazon Associates exige que a imagem do produto venha pelas
  -- APIs/SiteStripe aprovados e nao seja armazenada nem servida por terceiro.
  -- Mandar `photo` por URL faz o Telegram buscar e guardar a imagem nos
  -- servidores dele, e registrar_oferta ainda gravaria a URL em
  -- ofertas.url_imagem. Sao duas copias que o contrato nao permite. Barro aqui
  -- em vez de confiar em alguem lembrar: perder a conta de afiliado e perder a
  -- receita, e a Amazon e a unica das tres com essa clausula.
  if p_url_imagem is not null and btrim(p_url_imagem) <> '' then
    if v_host_afiliado = 'amzn.to' then
      return jsonb_build_object('situacao', 'recusada', 'motivo', 'amazon_nao_leva_foto',
                                'detalhe', 'o contrato do Amazon Associates nao permite armazenar a imagem do produto; publique sem foto');
    end if;

    v_host := lower(substring(p_url_imagem from '^https://([A-Za-z0-9._-]{1,120})/'));
    if v_host is null or not (v_host = any(c_imagem)) then
      return jsonb_build_object('situacao', 'recusada', 'motivo', 'imagem_fora_da_cdn',
                                'dominio', v_host, 'permitidos', to_jsonb(c_imagem));
    end if;
    v_com_foto := true;
  end if;

  -- 4. O texto.
  -- CORRIGIDO EM 20261130123000: era 'DD/MM "as" HH24:MI', sem o acento, e
  -- "30/11 as 20:47" ia ao ar no canal como erro de portugues.
  v_agora := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM "às" HH24:MI');

  if p_preco_de is not null then
    v_desconto := round(((p_preco_de - p_preco) / p_preco_de) * 100, 0);
  end if;

  v_motivo := btrim(coalesce(p_motivo, ''));
  if v_motivo = '' and v_desconto is not null then
    v_motivo := format('%s%% abaixo de R$ %s', v_desconto, public.reais(p_preco_de));
  end if;

  v_linhas := array[
    '🔥 <b>' || public.html_seguro(v_titulo) || '</b>',
    '',
    case when p_preco_de is not null
         then '💰 <s>R$ ' || public.reais(p_preco_de) || '</s> → <b>R$ ' || public.reais(p_preco) || '</b>'
         else '💰 <b>R$ ' || public.reais(p_preco) || '</b>'
    end
  ];

  if v_motivo <> '' then
    v_linhas := v_linhas || ('📉 ' || public.html_seguro(left(v_motivo, 120)));
  end if;

  -- O horario da leitura nao e enfeite. Preco de post manual foi lido por uma
  -- pessoa, nao por um coletor de 6 em 6 minutos, e pode ter mudado desde
  -- entao. O contrato de Afiliados da Amazon EXIGE essa marca junto do preco;
  -- para ML e Shopee ela e honestidade sobre a origem do numero.
  v_linhas := v_linhas || ('🕒 preço visto em ' || v_agora);
  v_linhas := v_linhas || ''::text || c_aviso;

  v_texto := array_to_string(v_linhas, E'\n');

  -- 5. Guarda que PODE disparar: se um dia alguem mexer no modelo acima e
  --    tirar a linha de publicidade, o post para aqui em vez de ir ao ar sem
  --    marcacao -- que e motivo de suspensao da conta de afiliado.
  if not exists (
    select 1 from unnest(string_to_array(v_texto, E'\n')) l
     where upper(btrim(l)) = upper(c_aviso)
  ) then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'sem_linha_de_publicidade',
                              'detalhe', 'o modelo do texto perdeu a linha ' || c_aviso);
  end if;

  v_limite := case when v_com_foto then 1024 else 4096 end;
  if length(v_texto) > v_limite then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'texto_longo',
                              'caracteres', length(v_texto), 'limite', v_limite);
  end if;

  -- 6. O payload, com as mesmas chaves que o worker permite.
  v_payload := jsonb_build_object(
    'text', v_texto,
    'parse_mode', 'HTML',
    'reply_markup', jsonb_build_object(
      'inline_keyboard', jsonb_build_array(
        jsonb_build_array(jsonb_build_object('text', '🛒 Ver oferta', 'url', p_url_afiliado))
      )
    )
  );

  if v_com_foto then
    v_payload := v_payload || jsonb_build_object('photo', p_url_imagem);
  else
    -- Sem foto, a previa do Telegram abriria o encurtador. Desligada.
    v_payload := v_payload || jsonb_build_object(
      'link_preview_options', jsonb_build_object('is_disabled', true)
    );
  end if;

  -- 7. A mesma porta de sempre.
  v_res := public.registrar_oferta(
    p_fonte_slug       => p_fonte_slug,
    p_id_externo       => p_id_externo,
    p_titulo           => v_titulo,
    p_url_canonica     => coalesce(nullif(btrim(coalesce(p_url_canonica, '')), ''), p_url_afiliado),
    p_preco_atual      => p_preco,
    p_chave_observacao => format('manual:%s:%s:%s', p_fonte_slug, p_id_externo,
                                 to_char(now(), 'YYYYMMDD"T"HH24MISS')),
    p_url_afiliado     => p_url_afiliado,
    p_url_imagem       => nullif(btrim(coalesce(p_url_imagem, '')), ''),
    p_preco_original   => p_preco_de,
    p_moeda            => 'BRL',
    p_pontuacao        => 88,
    p_payload          => v_payload,
    p_raia             => 'confiavel',
    p_metadados        => jsonb_build_object(
                            'origem', 'manual',
                            'aprovado_por', 'dono',
                            'preco_lido_em', now(),
                            'desconto_informado', v_desconto
                          )
  );

  return v_res || jsonb_build_object('texto_do_post', v_texto, 'com_foto', v_com_foto);
end;
$function$;

comment on function public.publicar_manual(text,text,text,text,numeric,numeric,text,text,text) is
  'Publica uma oferta cujo preco foi lido a mao, quando a fonte nao tem leitura automatica (ML desde 23/11, Amazon e Magalu sem API). Monta o payload no formato dos coletores e entrega a registrar_oferta: a fila, o descanso do item, o teto por hora e a validacao do worker continuam valendo. Post de Amazon nunca leva foto, por clausula do Operating Agreement. Pontuacao 88 fixa, marcada como origem=manual em metadados para nao contaminar a media das notas medidas.';

revoke all on function public.publicar_manual(text,text,text,text,numeric,numeric,text,text,text) from public, anon;
grant execute on function public.publicar_manual(text,text,text,text,numeric,numeric,text,text,text) to service_role;

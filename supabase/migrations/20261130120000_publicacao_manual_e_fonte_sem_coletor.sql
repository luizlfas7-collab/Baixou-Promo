-- "Precisamos voltar com os disparos por la tambem" — o dono, 30/11, sobre o ML.
--
-- DA PARA VOLTAR, e nao depende da API que caiu. O que o ML fechou foi a
-- LEITURA de preco. O resto do caminho esta intacto: meli.la segue na
-- allowlist de afiliado, o worker aceita, a fila funciona. Falta alguem saber
-- o preco — e esse alguem e o dono, olhando a pagina.
--
-- NAO existe API oficial de afiliados do ML (checado em 30/11). As ferramentas
-- de terceiros que prometem isso funcionam com o COOKIE DE SESSAO do afiliado,
-- nao com chave documentada. Isso poe em risco a conta de afiliado, que e a
-- receita inteira. Caminho recusado de proposito.
--
-- TRES PECAS, e elas so funcionam juntas.
--
-- 1. `coletor_automatico` em `fontes`. O ML precisa voltar a aceitar oferta
--    (registrar_oferta recusa com `fonte_desligada` quando a fonte esta
--    desligada), mas NAO pode voltar a ser julgado como coletor: sem leitura,
--    saude_da_coleta o marcaria `cega` para sempre e o vigia gritaria todo
--    ciclo. Alarme permanentemente aceso e o defeito que este projeto mais
--    combate. A coluna separa as duas coisas: a fonte publica, mas nao e
--    cobrada por leitura que ela nao faz.
--
-- 2. O cron do coletor do ML FICA DESLIGADO. Ligar a fonte sem desligar o cron
--    traria de volta as chamadas que so recebem 403.
--
-- 3. sondar_acesso_ml() religa as DUAS coisas quando vir 200 — o
--    coletor_automatico e o agendamento. Antes ela so religava `habilitada`;
--    agora `habilitada` ja fica true o tempo todo, entao o que marca a volta
--    e o coletor_automatico.
--
-- publicar_manual() monta o post no mesmo formato dos coletores e entrega a
-- registrar_oferta, ou seja passa pela fila, pelo teto por hora, pelo
-- snapshot e pela validacao do worker antes de ir ao ar. NAO e um atalho em
-- volta das barreiras: e a mesma porta, com o preco vindo da mao em vez da API.

alter table public.fontes
  add column if not exists coletor_automatico boolean not null default true;

comment on column public.fontes.coletor_automatico is
  'A fonte tem coletor que le sozinho? false = publica so por publicar_manual(). Existe para separar "fonte desligada" de "fonte sem leitura automatica": saude_da_coleta so julga quem tem coletor, senao uma fonte manual ficaria `cega` para sempre e o vigia gritaria todo ciclo.';

-- O ML volta a ACEITAR oferta, mas nao volta a ser cobrado por leitura.
update public.fontes
   set habilitada = true, coletor_automatico = false
 where slug = 'mercado_livre_api_oficial';

-- E o agendamento dele PARA AGORA.
--
-- Achado de 30/11, e nao e pequeno: em 27/11 eu desliguei a FONTE
-- (fontes.habilitada = false) e nao o AGENDAMENTO. O jobid 1 continuou
-- ativo em `*/2 * * * *` -- de dois em dois minutos, batendo em 403, por
-- sete dias. Desligar a fonte so impede que a oferta entre; nao impede a
-- chamada de sair. Sao duas chaves, e eu virei uma.
--
-- Uso cron.alter_job e nao `update cron.job`: o papel da migracao recebe
-- "permission denied for table job" no update direto. alter_job e a API
-- suportada do pg_cron e roda como dono do job.
select cron.alter_job(job_id => 1, active => false);

-- ---------------------------------------------------------------------------
-- saude_da_coleta passa a julgar SO quem tem coletor automatico.
-- Unica mudanca no corpo: `where f.habilitada` vira
-- `where f.habilitada and f.coletor_automatico`.
-- ---------------------------------------------------------------------------
create or replace function public.saude_da_coleta()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_fonte_ml constant text := 'mercado_livre_api_oficial';
  v_ultima_rodada timestamptz;
  v_ultima_leitura timestamptz;
  v_minutos numeric;
  v_minutos_leitura numeric;
  v_veredito text;
  v_watchlist integer;
  v_leituras integer;
  v_revisita numeric;
  v_motivo text;
  v_por_fonte jsonb;
begin
  select max(e.iniciada_em) into v_ultima_rodada
  from public.execucoes e
  join public.fontes f on f.id = e.fonte_id
  where e.tipo = 'coleta' and f.slug = v_fonte_ml;

  select max(h.observado_em) into v_ultima_leitura
  from public.historico_precos h
  join public.ofertas o on o.id = h.oferta_id
  join public.fontes f on f.id = o.fonte_id
  where f.slug = v_fonte_ml;

  v_minutos := extract(epoch from (now() - v_ultima_rodada)) / 60.0;
  v_minutos_leitura := extract(epoch from (now() - v_ultima_leitura)) / 60.0;

  select e.metadados ->> 'motivo' into v_motivo
  from public.execucoes e
  join public.fontes f on f.id = e.fonte_id
  where e.tipo = 'coleta' and f.slug = v_fonte_ml
  order by e.iniciada_em desc
  limit 1;

  v_veredito := case
    when v_ultima_rodada is null then 'sem_registro'
    when v_minutos > 20 then 'muda'
    when v_minutos > 10 then 'atrasada'
    when v_ultima_leitura is null or v_minutos_leitura > 20 then 'cega'
    else 'saudavel'
  end;

  select count(*) into v_watchlist from public.itens_ml where habilitado;

  select count(*) into v_leituras
  from public.historico_precos h
  join public.ofertas o on o.id = h.oferta_id
  join public.fontes f on f.id = o.fonte_id
  where f.slug = v_fonte_ml
    and h.observado_em > now() - interval '1 hour';

  v_revisita := case when v_leituras > 0
                     then round(v_watchlist::numeric / v_leituras, 2)
                     end;

  select jsonb_object_agg(x.slug, jsonb_build_object(
           'rodadas_1h', x.rodadas_1h,
           'falhas_1h', x.falhas_1h,
           'leituras_1h', x.leituras_1h,
           'ultima_leitura_em', x.ultima_leitura,
           'minutos_desde_a_leitura', round(x.minutos_leitura, 1),
           'tolerancia_minutos', round(x.tolerancia, 1),
           'vistos_1h', x.vistos_1h,
           'vistos_base', round(x.vistos_base, 0),
           'base_origem', x.base_origem,
           'leitura_vs_base', case when x.vistos_base >= 100
                                   then round(x.vistos_1h / x.vistos_base, 2)
                              end,
           'codigos_de_falha_1h', x.codigos_de_falha,
           'veredito', case
             when x.rodadas_24h = 0 then 'sem_registro'
             when x.ultima_leitura is null then 'cega'
             when x.minutos_leitura > x.tolerancia then 'cega'
             when x.vistos_base >= 100 and x.vistos_1h < x.vistos_base * 0.6
               then 'degradada'
             else 'saudavel'
           end
         ))
    into v_por_fonte
  from (
    select f.slug,
           (select count(*) from public.execucoes e
             where e.fonte_id = f.id and e.tipo = 'coleta'
               and e.metadados ->> 'ensaio' is distinct from 'true'
               and e.iniciada_em > now() - interval '1 hour') as rodadas_1h,
           (select count(*) from public.execucoes e
             where e.fonte_id = f.id and e.tipo = 'coleta'
               and e.metadados ->> 'ensaio' is distinct from 'true'
               and e.situacao in ('falhou', 'parcial')
               and e.iniciada_em > now() - interval '1 hour') as falhas_1h,
           r.rodadas_24h,
           (select count(*) from public.historico_precos h
              join public.ofertas o on o.id = h.oferta_id
             where o.fonte_id = f.id
               and h.observado_em > now() - interval '1 hour') as leituras_1h,
           u.ultima_leitura,
           extract(epoch from (now() - u.ultima_leitura)) / 60.0 as minutos_leitura,
           greatest(1440.0 / greatest(r.rodadas_24h, 1) * 3, 20) as tolerancia,
           coalesce(v.vistos_1h, 0)::numeric as vistos_1h,
           coalesce(b.vistos_base, 0)::numeric as vistos_base,
           b.base_origem,
           c.codigos_de_falha
    from public.fontes f
    cross join lateral (
      select count(*) as rodadas_24h from public.execucoes e
      where e.fonte_id = f.id and e.tipo = 'coleta'
        and e.metadados ->> 'ensaio' is distinct from 'true'
        and e.iniciada_em > now() - interval '24 hours'
    ) r
    cross join lateral (
      select max(h.observado_em) as ultima_leitura
      from public.historico_precos h
      join public.ofertas o on o.id = h.oferta_id
      where o.fonte_id = f.id
    ) u
    cross join lateral (
      select sum(e.itens_vistos) as vistos_1h
      from public.execucoes e
      where e.fonte_id = f.id and e.tipo = 'coleta'
        and e.metadados ->> 'ensaio' is distinct from 'true'
        and e.iniciada_em > now() - interval '1 hour'
    ) v
    cross join lateral (
      select coalesce(
               (select r2.vistos_por_hora
                  from public.referencia_de_leitura r2
                 where r2.fonte_id = f.id),
               m.movel::numeric
             ) as vistos_base,
             case when exists (select 1 from public.referencia_de_leitura r3
                                where r3.fonte_id = f.id)
                  then 'ancora_fixa'
                  else 'mediana_movel_7d'
             end as base_origem
      from (
        select percentile_cont(0.5) within group (order by h.vistos) as movel
        from (
          select sum(e.itens_vistos) as vistos
          from public.execucoes e
          where e.fonte_id = f.id and e.tipo = 'coleta'
            and e.metadados ->> 'ensaio' is distinct from 'true'
            and e.iniciada_em between now() - interval '8 days' and now() - interval '1 hour'
          group by date_trunc('hour', e.iniciada_em)
        ) h
      ) m
    ) b
    cross join lateral (
      select jsonb_object_agg(k.codigo, k.quantas) as codigos_de_falha
      from (
        select d.key as codigo, sum((d.value)::int) as quantas
        from public.execucoes e,
             lateral jsonb_each(coalesce(e.metadados -> 'codigos_de_falha', '{}'::jsonb)) d
        where e.fonte_id = f.id and e.tipo = 'coleta'
          and e.metadados ->> 'ensaio' is distinct from 'true'
          and e.iniciada_em > now() - interval '1 hour'
        group by d.key
      ) k
    ) c
    -- A MUDANCA: fonte sem coletor automatico nao e julgada por leitura.
    where f.habilitada and f.coletor_automatico
  ) x;

  return jsonb_build_object(
    'veredito', v_veredito,
    'motivo_da_cegueira', case when v_veredito = 'cega' then v_motivo end,
    'ultima_rodada_em', v_ultima_rodada,
    'minutos_desde_a_rodada', round(v_minutos, 1),
    'ultima_leitura_em', v_ultima_leitura,
    'minutos_desde_a_leitura', round(v_minutos_leitura, 1),
    'rodadas_1h', (
      select count(*) from public.execucoes e
      join public.fontes f on f.id = e.fonte_id
      where e.tipo = 'coleta' and f.slug = v_fonte_ml
        and e.iniciada_em > now() - interval '1 hour'
    ),
    'falhas_1h', (
      select count(*) from public.execucoes e
      join public.fontes f on f.id = e.fonte_id
      where e.tipo = 'coleta' and f.slug = v_fonte_ml
        and e.situacao in ('falhou', 'parcial')
        and e.iniciada_em > now() - interval '1 hour'
    ),
    'penduradas', (
      select count(*) from public.execucoes
      where situacao = 'rodando' and iniciada_em < now() - interval '15 minutes'
    ),
    'leituras_1h', v_leituras,
    'itens_na_watchlist', v_watchlist,
    'itens_sem_link', (
      select count(*) from public.itens_ml where habilitado and url_afiliado is null
    ),
    'revisita_horas', v_revisita,
    'revisita_veredito', case
      when v_revisita is null then 'sem_leitura'
      when v_revisita > 2 then 'esticada'
      else 'ok'
    end,
    'por_fonte', coalesce(v_por_fonte, '{}'::jsonb)
  );
end;
$function$;

revoke all on function public.saude_da_coleta() from public, anon;
grant execute on function public.saude_da_coleta() to service_role, authenticated;

-- ---------------------------------------------------------------------------
-- A sonda religa as DUAS coisas: o coletor_automatico e o agendamento.
-- Antes ela religava `habilitada`, que agora ja fica true o tempo todo para o
-- ML poder publicar manual. Se eu nao mudasse a condicao, a volta do acesso
-- nao religaria nada e o ML ficaria manual para sempre, calado.
-- ---------------------------------------------------------------------------
create or replace function public.sondar_acesso_ml()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_fonte       bigint;
  v_caminho     text;
  v_pendente    bigint;
  v_status      integer;
  v_corpo       text;
  v_erro        text;
  v_codigo      text;
  v_bloqueado   timestamptz;
  v_novo_pedido bigint;
  v_mudou       text := 'sem_resposta_ainda';
  v_religada    boolean := false;
  v_cron        boolean := false;
begin
  select a.fonte_id, a.caminho, a.pedido_id, a.bloqueado_desde
    into v_fonte, v_caminho, v_pendente, v_bloqueado
  from public.acesso_fonte a
  join public.fontes f on f.id = a.fonte_id
  where f.slug = 'mercado_livre_api_oficial';

  if v_fonte is null then
    return jsonb_build_object('erro', 'sonda_nao_cadastrada');
  end if;

  -- FASE 1: ler o que a chamada anterior respondeu.
  if v_pendente is not null then
    select r.status_code, left(r.content, 300), r.error_msg
      into v_status, v_corpo, v_erro
    from net._http_response r
    where r.id = v_pendente;

    if v_status is not null or v_erro is not null then
      v_codigo := coalesce(
        substring(v_corpo from '"code"\s*:\s*"([A-Za-z0-9_]+)"'),
        substring(v_corpo from '"error"\s*:\s*"([A-Za-z0-9_ ]+)"'),
        case when v_erro is not null then 'erro_de_rede' end
      );

      if coalesce(v_status, 0) = 200 then
        if v_bloqueado is not null then
          v_mudou := 'liberou';

          -- RELIGA no mesmo instante. Desligar foi consequencia do bloqueio;
          -- religar tem que ser consequencia da liberacao, sem depender de
          -- alguem perceber e sem esperar o boletim.
          update public.fontes
             set habilitada = true, coletor_automatico = true
           where id = v_fonte and not coletor_automatico;

          v_religada := found;

          if v_religada then
            -- E o agendamento tambem, senao a fonte voltaria a ser julgada
            -- por leitura sem ninguem lendo: `cega` no ciclo seguinte.
            begin
              perform cron.alter_job(job_id => 1, active => true);
              v_cron := true;
            exception when others then
              -- Se faltar permissao, a sonda NAO morre: ela registra em
              -- `erros` que o agendamento ficou para tras, e o vigia leva
              -- isso ao dono. Falhar calado aqui seria o ML "religado" sem
              -- coletor nenhum rodando.
              v_cron := false;
            end;

            insert into public.erros (
              chave_idempotencia, gravidade, codigo, mensagem, contexto,
              ocorrencias, visto_primeiro_em, visto_ultimo_em
            )
            values (
              'acesso_ml_liberado', 'aviso', 'acesso_liberado',
              format('O Mercado Livre voltou a responder 200 em %s. A fonte voltou ao modo automatico e o agendamento do coletor foi %s. Conferir tambem /reviews/item/, que caiu junto em 23/11 e e usado por lerAvaliacao().',
                     v_caminho,
                     case when v_cron then 'reativado' else 'NAO reativado — religar na mao' end),
              jsonb_build_object('caminho', v_caminho, 'bloqueado_desde', v_bloqueado, 'cron_reativado', v_cron),
              1, now(), now()
            )
            on conflict (chave_idempotencia) do update
              set ocorrencias = public.erros.ocorrencias + 1,
                  visto_ultimo_em = now(),
                  resolvido_em = null;
          end if;
        else
          v_mudou := 'segue_ok';
        end if;
        v_bloqueado := null;
      else
        if v_bloqueado is null then
          v_mudou := 'bloqueou';
          v_bloqueado := now();
        else
          v_mudou := 'segue_bloqueado';
        end if;
      end if;

      update public.acesso_fonte
         set status_code = v_status,
             codigo = v_codigo,
             mensagem = left(coalesce(v_erro, v_corpo), 300),
             verificado_em = now(),
             bloqueado_desde = v_bloqueado,
             atualizado_em = now()
       where fonte_id = v_fonte;
    end if;
  end if;

  -- FASE 2: disparar a proxima.
  begin
    v_novo_pedido := public.ensaio_get_ml(v_caminho);
  exception when others then
    v_novo_pedido := null;
  end;

  update public.acesso_fonte
     set pedido_id = v_novo_pedido, atualizado_em = now()
   where fonte_id = v_fonte;

  return jsonb_build_object(
    'caminho', v_caminho,
    'status', v_status,
    'codigo', v_codigo,
    'bloqueado_desde', v_bloqueado,
    'transicao', v_mudou,
    'fonte_religada', v_religada,
    'cron_reativado', v_cron
  );
end;
$function$;

revoke all on function public.sondar_acesso_ml() from public, anon;
grant execute on function public.sondar_acesso_ml() to service_role;

-- ---------------------------------------------------------------------------
-- Dois auxiliares pequenos, usados so para montar o texto.
-- ---------------------------------------------------------------------------
create or replace function public.html_seguro(p_texto text)
returns text
language sql
immutable
set search_path to ''
as $function$
  select replace(replace(replace(coalesce(p_texto, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
$function$;

comment on function public.html_seguro(text) is
  'Escapa &, < e > para o parse_mode HTML do Telegram. Sem isso um titulo com "&" derruba o envio com "can''t parse entities".';

-- Milhar com ponto e centavos com virgula, como o brasileiro le o preco.
--
-- Uso ',' e '.' no modelo, NAO 'G' e 'D': G e D seguem o lc_numeric do
-- servidor, que eu nao controlo e que pode mudar numa migracao de plano. Com
-- eles, a troca abaixo as vezes acerta e as vezes inverte o preco -- 1.234,56
-- virando 1,234.56 em cima de uma oferta real. Com ',' e '.' a saida do
-- to_char e sempre a mesma e a troca e deterministica.
create or replace function public.reais(p_valor numeric)
returns text
language sql
immutable
set search_path to ''
as $function$
  select replace(replace(replace(
           to_char(p_valor, 'FM999,999,999,990.00'),
         ',', '#'), '.', ','), '#', '.');
$function$;

-- ---------------------------------------------------------------------------
-- publicar_manual(): o preco vem da mao, o resto do caminho e o mesmo.
--
-- NAO e atalho em volta das barreiras. Ela monta o payload no formato dos
-- coletores e entrega a registrar_oferta, que continua cobrando tudo: fila,
-- descanso de 7 dias do item, conteudo ja aprovado, teto por hora no
-- despachante, e a validacao do worker como ultima barreira antes do envio.
--
-- O que ela repete em SQL, de proposito, e o que o worker ja cobra: dominio de
-- afiliado, link sem query, CDN oficial da foto, limite de caracteres, linha
-- de publicidade. Repetir e para a falha aparecer AQUI, com o motivo escrito,
-- em vez de o post entrar na fila e morrer calado na validacao do worker --
-- que e justamente o tipo de falha silenciosa que este projeto combate.
--
-- A pontuacao e 88 fixo, o minimo, e NAO uma nota calculada. O numero 88 nunca
-- desce; o que muda aqui e quem julga. A nota automatica mede loja, tracao,
-- vantagem e avaliacao porque ninguem olhou a pagina. Num post manual alguem
-- olhou -- e e o dono. Fica marcado em metadados.origem = 'manual' para que
-- qualquer analise de nota (como a que usei para provar que o colapso de
-- 27/11 nao foi meu deploy) possa excluir esses registros em vez de ter a
-- media contaminada por um 88 que nao foi medido.
-- ---------------------------------------------------------------------------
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
  v_host     text;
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

  v_host := lower(substring(p_url_afiliado from '^https://([A-Za-z0-9._-]{1,120})/'));

  if v_host is null or not (v_host = any(c_afiliado)) then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'dominio_fora_da_lista',
                              'dominio', v_host, 'permitidos', to_jsonb(c_afiliado));
  end if;

  if p_url_afiliado !~ '^https://[A-Za-z0-9._-]+/[A-Za-z0-9._~%/+=-]+$' then
    return jsonb_build_object('situacao', 'recusada', 'motivo', 'link_sem_caminho',
                              'detalhe', 'faltou o codigo depois da barra');
  end if;

  -- 3. A foto, se vier. Fora da CDN oficial o worker recusa o post inteiro.
  if p_url_imagem is not null and btrim(p_url_imagem) <> '' then
    v_host := lower(substring(p_url_imagem from '^https://([A-Za-z0-9._-]{1,120})/'));
    if v_host is null or not (v_host = any(c_imagem)) then
      return jsonb_build_object('situacao', 'recusada', 'motivo', 'imagem_fora_da_cdn',
                                'dominio', v_host, 'permitidos', to_jsonb(c_imagem));
    end if;
    v_com_foto := true;
  end if;

  -- 4. O texto.
  v_agora := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM "as" HH24:MI');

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
  'Publica uma oferta cujo preco foi lido a mao, quando a fonte nao tem leitura automatica (ML desde 23/11, Amazon e Magalu sem API). Monta o payload no formato dos coletores e entrega a registrar_oferta: a fila, o descanso do item, o teto por hora e a validacao do worker continuam valendo. Pontuacao 88 fixa, marcada como origem=manual em metadados para nao contaminar a media das notas medidas.';

revoke all on function public.publicar_manual(text,text,text,text,numeric,numeric,text,text,text) from public, anon;
grant execute on function public.publicar_manual(text,text,text,text,numeric,numeric,text,text,text) to service_role;

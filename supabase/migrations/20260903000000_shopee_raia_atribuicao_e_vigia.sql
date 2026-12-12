-- Shopee, atribuicao por post e vigia de saude
--
-- Tres pecas que faltavam, reunidas porque dependem uma da outra:
--
-- 1. SHOPEE ENTRA PELA MESMA PORTA. O coletor da Shopee usa registrar_oferta
--    como o do Mercado Livre. Esta migration so acrescenta (a) um invólucro que
--    respeita o interruptor `raia_rapida_ativa`, que existia na configuracao e
--    que nenhuma funcao consultava, e (b) uma vantagem_de_preco() sem "ml_" no
--    nome, porque a conta e a mesma para qualquer loja.
--
-- 2. ATRIBUICAO. O Baixou publicou 24 posts em 7 dias e teve 3 cliques. Sem
--    saber QUAL post, categoria e raia rende, volume maior e so aposta. Cada
--    link gerado agora guarda os subids que foram anexados a ele; o dono cola a
--    exportacao do painel de afiliados e relatorio_de_retorno() diz o que
--    funciona.
--
-- 3. VIGIA. saude_da_coleta() existe, mas so responde se alguem perguntar. O
--    mesmo silencio que deixou o Radar Rota 34 dias mudo acontece com o Baixou
--    se ninguem olhar. vigia_avaliar() decide QUANDO avisar; quem avisa e a
--    Edge Function baixou-vigia, no Telegram privado do dono.

-- ---------------------------------------------------------------------------
-- 1a. vantagem_de_preco: o mesmo calculo, sem prefixo de loja
-- ---------------------------------------------------------------------------

create or replace function public.vantagem_de_preco(p_oferta_id bigint)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select public.ml_vantagem_de_preco(p_oferta_id);
$$;

comment on function public.vantagem_de_preco(bigint) is
  'Competitividade contra a mediana das medianas diarias, para qualquer loja. Delega a ml_vantagem_de_preco, que so le historico_precos.';

revoke all on function public.vantagem_de_preco(bigint) from public, anon, authenticated;
grant execute on function public.vantagem_de_preco(bigint) to service_role;

-- ---------------------------------------------------------------------------
-- 1b. registrar_oferta_na_raia: respeita o interruptor da raia rapida
--
-- Raia diferente de 'confiavel' so enfileira com raia_rapida_ativa. Com o
-- interruptor desligado a oferta continua sendo OBSERVADA (historico segue
-- formando), so nao chega na fila. Nao e recusa: e freio.
-- ---------------------------------------------------------------------------

create or replace function public.registrar_oferta_na_raia(
  p_fonte_slug text,
  p_id_externo text,
  p_titulo text,
  p_url_canonica text,
  p_preco_atual numeric,
  p_chave_observacao text,
  p_url_afiliado text default null,
  p_url_imagem text default null,
  p_preco_original numeric default null,
  p_moeda text default 'BRL',
  p_pontuacao numeric default null,
  p_payload jsonb default null,
  p_raia text default 'confiavel',
  p_metadados jsonb default '{}'::jsonb,
  p_expira_em timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ativa boolean;
  v_resultado jsonb;
begin
  if p_raia not in ('confiavel', 'rapida', 'cupom') then
    raise exception 'Raia % desconhecida', p_raia using errcode = '22023';
  end if;

  if p_raia <> 'confiavel' and p_payload is not null then
    select raia_rapida_ativa into v_ativa from public.configuracoes where id = 1;

    if not coalesce(v_ativa, false) then
      -- Observa, nao enfileira.
      v_resultado := public.registrar_oferta(
        p_fonte_slug, p_id_externo, p_titulo, p_url_canonica, p_preco_atual,
        p_chave_observacao, p_url_afiliado, p_url_imagem, p_preco_original,
        p_moeda, p_pontuacao, null, p_raia, p_metadados, p_expira_em
      );
      return v_resultado || jsonb_build_object('situacao_raia', 'raia_desligada');
    end if;
  end if;

  return public.registrar_oferta(
    p_fonte_slug, p_id_externo, p_titulo, p_url_canonica, p_preco_atual,
    p_chave_observacao, p_url_afiliado, p_url_imagem, p_preco_original,
    p_moeda, p_pontuacao, p_payload, p_raia, p_metadados, p_expira_em
  );
end;
$$;

revoke execute on function public.registrar_oferta_na_raia(
  text, text, text, text, numeric, text, text, text, numeric, text, numeric,
  jsonb, text, jsonb, timestamptz
) from anon, authenticated, public;

grant execute on function public.registrar_oferta_na_raia(
  text, text, text, text, numeric, text, text, text, numeric, text, numeric,
  jsonb, text, jsonb, timestamptz
) to service_role;

comment on function public.registrar_oferta_na_raia(
  text, text, text, text, numeric, text, text, text, numeric, text, numeric,
  jsonb, text, jsonb, timestamptz
) is
  'registrar_oferta com o freio da raia: raia rapida/cupom so enfileira com raia_rapida_ativa; sem ela, apenas observa.';

-- ---------------------------------------------------------------------------
-- 1c. Configuracao da fonte Shopee
--
-- Acrescenta chaves sem apagar as existentes e continua DESABILITADA.
--
-- COMISSAO NAO CORTA. A semente antiga tinha comissao_minima 5%; isso e filtro
-- por dinheiro, e o dinheiro so pode decidir a ORDEM (ver a migration de
-- comissao). Fica um piso de 1% apenas para nao gastar link em produto que nao
-- paga nada.
--
-- MODO. 'vantagem' (padrao): so publica se o preco esta abaixo da propria
-- referencia do Baixou — a promessa do canal. 'qualidade': publica por nota e
-- volume de vendas, sem afirmar queda; e o modo de maior volume e tem de ser
-- escolha consciente do dono, com raia_rapida_ativa ligada.
-- ---------------------------------------------------------------------------

update public.fontes
set configuracao = (configuracao - 'comissao_minima') || jsonb_build_object(
      'modo', coalesce(configuracao->>'modo', 'vantagem'),
      'comissao_piso', 0.01,
      'max_enfileiramentos_por_rodada', 3,
      'max_candidatos_por_rodada', 40,
      'competitividade_minima', 13,
      'pontuacao_minima', 75,
      'aceita_preco_com_variacao', false
    )
where slug = 'shopee_open_api';

-- ---------------------------------------------------------------------------
-- 2a. atribuicoes_de_link: qual link, com quais subids, em qual raia
-- ---------------------------------------------------------------------------

create table if not exists public.atribuicoes_de_link (
  id bigint primary key generated always as identity,
  oferta_id bigint not null references public.ofertas (id) on delete cascade,
  plataforma text not null
    constraint atribuicoes_plataforma_ck check (plataforma in ('shopee', 'mercado_livre', 'amazon', 'outro')),
  categoria text not null default 'geral'
    constraint atribuicoes_categoria_ck check (categoria ~ '^[a-z0-9]{1,40}$'),
  raia text not null default 'confiavel'
    constraint atribuicoes_raia_ck check (raia in ('confiavel', 'rapida', 'cupom')),
  subids text[] not null
    constraint atribuicoes_subids_ck check (
      cardinality(subids) between 1 and 5
      and array_to_string(subids, '') ~ '^[A-Za-z0-9]+$'
    ),
  -- Chave de juncao com o relatorio da loja: subids unidos por "-". Coluna
  -- comum (array_to_string nao e imutavel, entao nao serve de coluna gerada);
  -- quem preenche e atribuicao_registrar, e o CHECK confere.
  chave_utm text not null
    constraint atribuicoes_chave_confere_ck check (chave_utm = array_to_string(subids, '-')),
  url_afiliado text not null
    constraint atribuicoes_url_ck check (url_afiliado ~ '^https://'),
  criada_em timestamptz not null default now()
);

create index if not exists atribuicoes_oferta_idx on public.atribuicoes_de_link (oferta_id, criada_em desc);
create unique index if not exists atribuicoes_chave_uk on public.atribuicoes_de_link (plataforma, chave_utm);

alter table public.atribuicoes_de_link enable row level security;

drop policy if exists "operador ativo le atribuicoes" on public.atribuicoes_de_link;
create policy "operador ativo le atribuicoes"
  on public.atribuicoes_de_link for select to authenticated
  using (public.eh_operador_ativo());

comment on table public.atribuicoes_de_link is
  'Cada link gerado com subids proprios. A chave_utm casa com o relatorio de conversoes da loja.';

create or replace function public.atribuicao_registrar(
  p_oferta_id bigint,
  p_plataforma text,
  p_categoria text,
  p_raia text,
  p_subids text[],
  p_url_afiliado text
)
returns bigint
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_id bigint;
begin
  insert into public.atribuicoes_de_link (
    oferta_id, plataforma, categoria, raia, subids, chave_utm, url_afiliado
  )
  values (
    p_oferta_id, p_plataforma, p_categoria, p_raia, p_subids,
    array_to_string(p_subids, '-'), p_url_afiliado
  )
  on conflict (plataforma, chave_utm) do update
    set url_afiliado = excluded.url_afiliado
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.atribuicao_registrar(bigint, text, text, text, text[], text) from public, anon, authenticated;
grant execute on function public.atribuicao_registrar(bigint, text, text, text, text[], text) to service_role;

-- ---------------------------------------------------------------------------
-- 2b. ganhos_importados: o que o painel da loja informou
--
-- O Telegram nao mostra clique; a loja mostra. O dono exporta o relatorio e
-- cola aqui como JSON. A chave e a mesma chave_utm, entao nao depende de
-- adivinhar qual oferta gerou o pedido.
-- ---------------------------------------------------------------------------

create table if not exists public.ganhos_importados (
  id bigint primary key generated always as identity,
  plataforma text not null
    constraint ganhos_plataforma_ck check (plataforma in ('shopee', 'mercado_livre', 'amazon', 'outro')),
  chave_utm text not null
    constraint ganhos_chave_ck check (char_length(chave_utm) between 1 and 200),
  periodo date not null,
  cliques integer not null default 0 constraint ganhos_cliques_ck check (cliques >= 0),
  pedidos integer not null default 0 constraint ganhos_pedidos_ck check (pedidos >= 0),
  comissao numeric(12, 2) not null default 0 constraint ganhos_comissao_ck check (comissao >= 0),
  importado_em timestamptz not null default now(),
  constraint ganhos_uk unique (plataforma, chave_utm, periodo)
);

alter table public.ganhos_importados enable row level security;

drop policy if exists "operador ativo le ganhos" on public.ganhos_importados;
create policy "operador ativo le ganhos"
  on public.ganhos_importados for select to authenticated
  using (public.eh_operador_ativo());

-- Importar e idempotente: colar o mesmo periodo duas vezes substitui, nao soma.
-- Cada linha: {"chave_utm":"bx-eletronicos-confiavel-o12","periodo":"2026-09-01",
--              "cliques":3,"pedidos":1,"comissao":4.20}
create or replace function public.ganhos_importar(p_plataforma text, p_linhas jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_linha jsonb;
  v_ok integer := 0;
  v_desconhecidas integer := 0;
begin
  if jsonb_typeof(p_linhas) <> 'array' then
    return jsonb_build_object('ok', false, 'motivo', 'esperava_uma_lista');
  end if;

  for v_linha in select * from jsonb_array_elements(p_linhas) loop
    insert into public.ganhos_importados (plataforma, chave_utm, periodo, cliques, pedidos, comissao)
    values (
      p_plataforma,
      v_linha->>'chave_utm',
      (v_linha->>'periodo')::date,
      coalesce((v_linha->>'cliques')::integer, 0),
      coalesce((v_linha->>'pedidos')::integer, 0),
      coalesce((v_linha->>'comissao')::numeric, 0)
    )
    on conflict (plataforma, chave_utm, periodo) do update
      set cliques = excluded.cliques,
          pedidos = excluded.pedidos,
          comissao = excluded.comissao,
          importado_em = now();
    v_ok := v_ok + 1;

    if not exists (
      select 1 from public.atribuicoes_de_link a
      where a.plataforma = p_plataforma and a.chave_utm = v_linha->>'chave_utm'
    ) then
      v_desconhecidas := v_desconhecidas + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'linhas', v_ok,
    -- Linha cuja chave nao bate com nenhum link nosso: venda de link que nao
    -- foi gerado pelo robo, ou chave digitada errada.
    'sem_link_correspondente', v_desconhecidas
  );
end;
$$;

revoke all on function public.ganhos_importar(text, jsonb) from public, anon, authenticated;
grant execute on function public.ganhos_importar(text, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- 2c. relatorio_de_retorno: o que rende, por categoria e raia
--
-- Mede comissao POR POST, que e a unica unidade que responde "vale publicar
-- mais disto?". Comissao total engana: categoria com 40 posts parece melhor que
-- uma com 5 so por ter mais chances.
-- ---------------------------------------------------------------------------

create or replace function public.relatorio_de_retorno(p_dias integer default 30)
returns table (
  plataforma text,
  categoria text,
  raia text,
  posts bigint,
  cliques bigint,
  pedidos bigint,
  comissao numeric,
  comissao_por_post numeric,
  cliques_por_post numeric
)
language sql
stable
security definer
set search_path to ''
as $$
  with posts as (
    select a.plataforma, a.categoria, a.raia, a.chave_utm, count(distinct p.id) as n
    from public.atribuicoes_de_link a
    join public.publicacoes p on p.oferta_id = a.oferta_id
    where p.publicado_em > now() - make_interval(days => greatest(1, coalesce(p_dias, 30)))
    group by 1, 2, 3, 4
  ),
  ganhos as (
    select g.plataforma, g.chave_utm,
           sum(g.cliques) as cliques, sum(g.pedidos) as pedidos, sum(g.comissao) as comissao
    from public.ganhos_importados g
    where g.periodo > (now() - make_interval(days => greatest(1, coalesce(p_dias, 30))))::date
    group by 1, 2
  )
  select s.plataforma, s.categoria, s.raia,
         sum(s.n)::bigint,
         coalesce(sum(g.cliques), 0)::bigint,
         coalesce(sum(g.pedidos), 0)::bigint,
         coalesce(sum(g.comissao), 0)::numeric,
         round(coalesce(sum(g.comissao), 0) / nullif(sum(s.n), 0), 2),
         round(coalesce(sum(g.cliques), 0)::numeric / nullif(sum(s.n), 0), 2)
  from posts s
  left join ganhos g on g.plataforma = s.plataforma and g.chave_utm = s.chave_utm
  group by 1, 2, 3
  order by 8 desc nulls last, 4 desc;
$$;

revoke all on function public.relatorio_de_retorno(integer) from public, anon, authenticated;
grant execute on function public.relatorio_de_retorno(integer) to service_role;

comment on function public.relatorio_de_retorno(integer) is
  'Comissao por post, por loja, categoria e raia. Exige ganhos_importar() para ter numeros de retorno.';

-- ---------------------------------------------------------------------------
-- 3. Vigia: decide QUANDO avisar, sem avisar duas vezes a mesma coisa
--
-- Dois problemas distintos, dois codigos:
--   coleta_muda  -> nenhuma rodada de coleta ha mais de 20 min
--   fila_parada  -> ha item pronto na fila ha mais de 30 min, com o robo ligado
--                   e a trava solta: o worker nao esta escoando
--
-- Cada problema avisa uma vez, repete a cada 6 horas se persistir, e avisa de
-- novo quando se resolve. Quem envia a mensagem confirma depois, com
-- vigia_confirmar(): se o Telegram falhar, o aviso volta na proxima rodada em
-- vez de se perder.
-- ---------------------------------------------------------------------------

create table if not exists public.vigia_estado (
  codigo text primary key
    constraint vigia_codigo_ck check (codigo ~ '^[a-z_]{3,40}$'),
  ativo boolean not null default true,
  avisado_em timestamptz not null default now(),
  desde timestamptz not null default now()
);

alter table public.vigia_estado enable row level security;

create or replace function public.vigia_avaliar()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_cfg public.configuracoes;
  v_saude jsonb;
  v_veredito text;
  v_minutos numeric;
  v_parados integer;
  v_problemas jsonb := '{}'::jsonb;
  v_alertas jsonb := '[]'::jsonb;
  v_estado public.vigia_estado;
  v_codigo text;
  v_texto text;
begin
  select * into v_cfg from public.configuracoes where id = 1;
  v_saude := public.saude_da_coleta();
  v_veredito := v_saude->>'veredito';
  v_minutos := (v_saude->>'minutos_desde_a_rodada')::numeric;

  -- So vigia o que esta ligado: coleta desligada de proposito nao e incidente.
  if coalesce(v_cfg.coleta_ativa, false) and v_veredito in ('muda', 'sem_registro') then
    v_problemas := v_problemas || jsonb_build_object(
      'coleta_muda',
      case when v_veredito = 'sem_registro'
           then 'A coleta esta ligada, mas nunca registrou uma rodada.'
           else format('Nenhuma rodada de coleta ha %s minutos.', round(v_minutos)) end
    );
  end if;

  select count(*) into v_parados
  from public.fila_publicacao f
  where f.situacao in ('pendente', 'retentar')
    and f.agendada_para < now() - interval '30 minutes';

  if coalesce(v_cfg.automacao_ativa, false) and not coalesce(v_cfg.trava_emergencia, true) and v_parados > 0 then
    v_problemas := v_problemas || jsonb_build_object(
      'fila_parada',
      format('%s oferta(s) prontas ha mais de 30 minutos sem sair do canal.', v_parados)
    );
  end if;

  -- Problemas ativos: avisa na primeira vez e a cada 6 horas.
  for v_codigo, v_texto in select key, value #>> '{}' from jsonb_each(v_problemas) loop
    select * into v_estado from public.vigia_estado where codigo = v_codigo;

    if not found or not v_estado.ativo or v_estado.avisado_em < now() - interval '6 hours' then
      v_alertas := v_alertas || jsonb_build_object(
        'codigo', v_codigo, 'tipo', 'problema', 'mensagem', v_texto
      );
    end if;
  end loop;

  -- Problemas resolvidos: avisa uma vez que voltou.
  for v_estado in select * from public.vigia_estado where ativo loop
    if not (v_problemas ? v_estado.codigo) then
      v_alertas := v_alertas || jsonb_build_object(
        'codigo', v_estado.codigo, 'tipo', 'resolvido',
        'mensagem', format('Voltou ao normal: %s.', replace(v_estado.codigo, '_', ' '))
      );
    end if;
  end loop;

  return jsonb_build_object('alertas', v_alertas, 'saude', v_saude);
end;
$$;

create or replace function public.vigia_confirmar(p_codigo text, p_tipo text)
returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  if p_tipo = 'resolvido' then
    update public.vigia_estado set ativo = false, avisado_em = now() where codigo = p_codigo;
  else
    insert into public.vigia_estado (codigo, ativo, avisado_em, desde)
    values (p_codigo, true, now(), now())
    on conflict (codigo) do update
      set ativo = true,
          avisado_em = now(),
          desde = case when public.vigia_estado.ativo then public.vigia_estado.desde else now() end;
  end if;
end;
$$;

revoke all on function public.vigia_avaliar() from public, anon, authenticated;
revoke all on function public.vigia_confirmar(text, text) from public, anon, authenticated;
grant execute on function public.vigia_avaliar() to service_role;
grant execute on function public.vigia_confirmar(text, text) to service_role;

-- ---------------------------------------------------------------------------
-- Disparo dos novos coletores
--
-- Mesmo desenho de disparar_worker e disparar_coletor_ml: a URL vem da
-- configuracao e o segredo do cofre. NAO sao agendadas aqui — ver README:
-- agendar so depois de publicar as functions e guardar as credenciais, para o
-- cron nao martelar uma URL que ainda nao existe.
-- ---------------------------------------------------------------------------

create or replace function public.disparar_funcao(p_nome text)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text;
  v_segredo text;
  v_pedido bigint;
begin
  if p_nome not in ('baixou-coletor-shopee', 'baixou-vigia') then
    raise exception 'Funcao % nao autorizada para disparo', p_nome using errcode = '22023';
  end if;

  select url_das_funcoes into v_url from public.configuracoes where id = 1;

  if v_url is null or v_url = '' then
    raise exception 'url_das_funcoes nao configurada' using errcode = 'P0002';
  end if;

  select decrypted_secret into v_segredo
  from vault.decrypted_secrets
  where name = 'baixou_worker_cron_secret';

  if v_segredo is null then
    raise exception 'Segredo baixou_worker_cron_secret nao existe no cofre'
      using errcode = 'P0002';
  end if;

  select net.http_post(
    url := v_url || '/' || p_nome,
    headers := jsonb_build_object(
      'content-type', 'application/json',
      'x-cron-secret', v_segredo
    ),
    body := jsonb_build_object('trigger', 'cron', 'requested_at', now()),
    timeout_milliseconds := 60000
  ) into v_pedido;

  return v_pedido;
end;
$$;

revoke execute on function public.disparar_funcao(text) from anon, authenticated, public;

comment on function public.disparar_funcao(text) is
  'Aciona uma Edge Function do Baixou pelo nome, com a lista fechada de funcoes permitidas.';

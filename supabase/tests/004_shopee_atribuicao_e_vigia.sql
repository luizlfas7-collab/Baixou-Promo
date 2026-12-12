-- Teste de comportamento da migration 20260903000000.
-- Roda em banco descartavel: `psql -v ON_ERROR_STOP=1 -f 004_...sql`.
-- Tudo acontece numa transacao que termina em ROLLBACK.
begin;

do $teste$
declare
  r jsonb;
  v_oferta bigint;
  v_n integer;
  v_fila bigint;
  v_pub bigint;
begin
  update public.configuracoes
     set coleta_ativa = true, aprovacao_automatica_ativa = true,
         destino_padrao = '@teste', raia_rapida_ativa = false;
  update public.fontes set habilitada = true where slug = 'shopee_open_api';

  -- ---------- configuracao da fonte Shopee ----------
  assert (select configuracao->>'modo' from public.fontes where slug = 'shopee_open_api') = 'vantagem',
    'modo padrao deve ser vantagem';
  assert not (select configuracao ? 'comissao_minima' from public.fontes where slug = 'shopee_open_api'),
    'comissao_minima (corte por dinheiro) deve ter sido removida';
  assert (select (configuracao->>'pontuacao_minima')::int from public.fontes where slug = 'shopee_open_api') = 75;

  -- ---------- observar nao enfileira ----------
  r := public.registrar_oferta_na_raia(
    'shopee_open_api', 'SP1', 'Fone', 'https://shopee.com.br/product/1/1', 100, 'k1');
  assert r->>'situacao' = 'observada', 'sem payload so observa: ' || r::text;
  v_oferta := (r->>'oferta_id')::bigint;

  -- ---------- raia rapida desligada: observa, nao enfileira ----------
  r := public.registrar_oferta_na_raia(
    'shopee_open_api', 'SP1', 'Fone', 'https://shopee.com.br/product/1/1', 100, 'k2',
    'https://s.shopee.com.br/Abc', null, null, 'BRL', 95,
    '{"text":"x"}'::jsonb, 'rapida');
  assert r->>'situacao_raia' = 'raia_desligada', 'raia rapida desligada deve frear: ' || r::text;
  assert (select count(*) from public.fila_publicacao where oferta_id = v_oferta) = 0, 'nada na fila';

  -- ---------- raia rapida ligada: enfileira ----------
  update public.configuracoes set raia_rapida_ativa = true;
  r := public.registrar_oferta_na_raia(
    'shopee_open_api', 'SP1', 'Fone', 'https://shopee.com.br/product/1/1', 100, 'k3',
    'https://s.shopee.com.br/Abc', null, null, 'BRL', 95,
    '{"text":"x"}'::jsonb, 'rapida');
  assert r->>'situacao' = 'enfileirada', 'raia rapida ligada deve enfileirar: ' || r::text;
  assert (select raia from public.fila_publicacao where oferta_id = v_oferta) = 'rapida';

  -- Pontuacao abaixo do corte global continua sendo recusada.
  r := public.registrar_oferta_na_raia(
    'shopee_open_api', 'SP2', 'Outro', 'https://shopee.com.br/product/1/2', 100, 'k4',
    'https://s.shopee.com.br/Def', null, null, 'BRL', 50,
    '{"text":"x"}'::jsonb, 'confiavel');
  assert r->>'motivo' = 'pontuacao_abaixo_do_minimo', 'corte global preservado: ' || r::text;

  -- Raia inventada e erro, nao silencio.
  begin
    perform public.registrar_oferta_na_raia(
      'shopee_open_api', 'SP3', 'x', 'https://shopee.com.br/product/1/3', 10, 'k5',
      null, null, null, 'BRL', 99, '{"text":"x"}'::jsonb, 'inventada');
    assert false, 'raia desconhecida deveria falhar';
  exception when sqlstate '22023' then null;
  end;

  -- ---------- vantagem_de_preco sem historico ----------
  assert (public.vantagem_de_preco(v_oferta)->>'competitividade')::int = 0, 'historico curto = 0';

  -- ---------- atribuicao ----------
  perform public.atribuicao_registrar(v_oferta, 'shopee', 'fonedeouvido', 'rapida',
    array['bx','fonedeouvido','rapida','o' || v_oferta], 'https://s.shopee.com.br/Abc');
  -- Idempotente: a mesma chave nao duplica.
  perform public.atribuicao_registrar(v_oferta, 'shopee', 'fonedeouvido', 'rapida',
    array['bx','fonedeouvido','rapida','o' || v_oferta], 'https://s.shopee.com.br/Abc2');
  assert (select count(*) from public.atribuicoes_de_link) = 1, 'atribuicao idempotente';
  assert (select chave_utm from public.atribuicoes_de_link) = 'bx-fonedeouvido-rapida-o' || v_oferta;

  begin
    perform public.atribuicao_registrar(v_oferta, 'shopee', 'x', 'rapida',
      array['com espaco'], 'https://s.shopee.com.br/Z');
    assert false, 'subid com espaco deveria falhar';
  exception when check_violation then null;
  end;

  begin
    perform public.atribuicao_registrar(v_oferta, 'shopee', 'x', 'rapida',
      array['a','b','c','d','e','f'], 'https://s.shopee.com.br/Z');
    assert false, 'mais de 5 subids deveria falhar';
  exception when check_violation then null;
  end;

  -- ---------- relatorio: precisa de uma publicacao ----------
  select id into v_fila from public.fila_publicacao where oferta_id = v_oferta;
  insert into public.publicacoes (fila_id, oferta_id, canal, destino, id_mensagem_externa,
                                  chave_idempotencia, snapshot_payload, hash_payload)
  select f.id, f.oferta_id, f.canal, f.destino, '1', 'pub-teste', f.payload, f.hash_payload
  from public.fila_publicacao f where f.id = v_fila;

  -- Sem ganhos importados: o post aparece, retorno zero.
  select posts, comissao into v_n, r from (select posts, comissao from public.relatorio_de_retorno(30) limit 1) x;
  assert v_n = 1, 'o post deve aparecer no relatorio';

  r := public.ganhos_importar('shopee', jsonb_build_array(
    jsonb_build_object('chave_utm', 'bx-fonedeouvido-rapida-o' || v_oferta,
                       'periodo', current_date::text, 'cliques', 12, 'pedidos', 2, 'comissao', 9.50),
    jsonb_build_object('chave_utm', 'chave-que-nao-existe',
                       'periodo', current_date::text, 'cliques', 1, 'pedidos', 0, 'comissao', 0)));
  assert (r->>'linhas')::int = 2 and (r->>'sem_link_correspondente')::int = 1, 'importacao: ' || r::text;

  -- Importar de novo SUBSTITUI, nao soma.
  perform public.ganhos_importar('shopee', jsonb_build_array(
    jsonb_build_object('chave_utm', 'bx-fonedeouvido-rapida-o' || v_oferta,
                       'periodo', current_date::text, 'cliques', 12, 'pedidos', 2, 'comissao', 9.50)));
  assert (select comissao from public.relatorio_de_retorno(30) where categoria = 'fonedeouvido') = 9.50,
    'reimportar nao pode somar';
  assert (select comissao_por_post from public.relatorio_de_retorno(30) where categoria = 'fonedeouvido') = 9.50;

  -- ---------- vigia ----------
  -- Coleta ligada e nunca rodou: avisa uma vez.
  r := public.vigia_avaliar();
  assert jsonb_array_length(r->'alertas') = 1 and r->'alertas'->0->>'codigo' = 'coleta_muda',
    'sem registro deve alertar: ' || r::text;

  perform public.vigia_confirmar('coleta_muda', 'problema');
  r := public.vigia_avaliar();
  assert jsonb_array_length(r->'alertas') = 0, 'nao repete o mesmo aviso: ' || r::text;

  -- Passadas 6 horas, repete.
  update public.vigia_estado set avisado_em = now() - interval '7 hours';
  r := public.vigia_avaliar();
  assert jsonb_array_length(r->'alertas') = 1, 'repete apos 6h: ' || r::text;
  perform public.vigia_confirmar('coleta_muda', 'problema');

  -- A coleta volta: avisa a recuperacao uma vez.
  perform public.execucao_abrir('rodada-teste', 'coleta', 'teste', 'shopee_open_api');
  r := public.vigia_avaliar();
  assert r->'alertas'->0->>'tipo' = 'resolvido', 'deve avisar a recuperacao: ' || r::text;
  perform public.vigia_confirmar('coleta_muda', 'resolvido');
  r := public.vigia_avaliar();
  assert jsonb_array_length(r->'alertas') = 0, 'recuperacao avisada uma vez so';

  -- Coleta desligada de proposito nao e incidente.
  update public.execucoes set iniciada_em = now() - interval '2 hours';
  update public.configuracoes set coleta_ativa = false, aprovacao_automatica_ativa = false;
  r := public.vigia_avaliar();
  assert jsonb_array_length(r->'alertas') = 0, 'coleta desligada nao alerta: ' || r::text;

  -- Fila parada: robo ligado, trava solta, item pronto ha mais de 30 min.
  update public.configuracoes set coleta_ativa = true, aprovacao_automatica_ativa = true, automacao_ativa = true, trava_emergencia = false;
  update public.execucoes set iniciada_em = now();
  update public.fila_publicacao set agendada_para = now() - interval '40 minutes' where oferta_id = v_oferta;
  r := public.vigia_avaliar();
  assert r->'alertas'->0->>'codigo' = 'fila_parada', 'fila parada deve alertar: ' || r::text;

  -- ---------- disparo: lista fechada ----------
  begin
    perform public.disparar_funcao('baixou-worker');
    assert false, 'funcao fora da lista deveria falhar';
  exception when sqlstate '22023' then null;
  end;

  -- ---------- permissoes ----------
  assert not has_function_privilege('authenticated', 'public.atribuicao_registrar(bigint,text,text,text,text[],text)', 'execute');
  assert not has_function_privilege('anon', 'public.relatorio_de_retorno(integer)', 'execute');
  assert has_function_privilege('service_role', 'public.registrar_oferta_na_raia(text,text,text,text,numeric,text,text,text,numeric,text,numeric,jsonb,text,jsonb,timestamptz)', 'execute');
  assert not has_function_privilege('authenticated', 'public.vigia_avaliar()', 'execute');
end
$teste$;

rollback;
\echo 'OK: 004_shopee_atribuicao_e_vigia'

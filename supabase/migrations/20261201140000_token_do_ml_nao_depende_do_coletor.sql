-- O token do ML morreu porque eu desliguei o coletor. Cadeia inteira:
--
--   30/11 16:34  coletor roda e renova o token (vida util: 6h)
--   30/11 ~20:45 EU desligo o cron do coletor para parar os 403
--   30/11 20:18  ultima rodada do coletor, a ultima renovacao de todas
--   30/11 22:34  o token vence
--   01/12 13:30  a sonda esta devolvendo 401 "invalid access token"
--
-- Quem renovava era O PROPRIO COLETOR, a cada rodada -- 377 geracoes. Nao
-- existia cron de renovacao. Desligar o coletor desligou a renovacao junto, e
-- eu nao percebi porque isso nao e "coleta parada": e credencial morta.
--
-- E a consequencia e pior que perder coleta. A sonda sondar_acesso_ml() existe
-- para avisar quando o ML voltar, e ela manda o token do cofre. Com token
-- vencido ela recebe 401 em vez da resposta real -- ou seja ela NUNCA MAIS
-- poderia ver um 200, e a volta automatica do ML que eu prometi ao dono estava
-- morta, calada, desde 22:34 de ontem. Guarda que nao pode mais disparar.
--
-- Pior ainda: o 401 MASCARA o 403. Eu nao tinha como saber se o bloqueio do
-- PolicyAgent ainda existia. Renovei o token na mao em 01/12 13:39 (geracao
-- 378) e repeti a leitura: 10 itens, 10x HTTP 403. O bloqueio e real e segue
-- de pe. Mas por 15 horas a resposta esteve indisponivel por culpa minha.
--
-- TRES CONSERTOS.
--
-- 1. A renovacao ganha cron proprio. A vida do token nao tem nada a ver com a
--    intencao de coletar, e amarrar as duas foi o erro de arquitetura que
--    permitiu isso.
--
--    Reaproveito ensaio_coletor_ml(), que chama o coletor em `modo: ensaio` e
--    renova pelo mesmo caminho que ja funcionou 377 vezes. NAO escrevo codigo
--    novo para mexer em refresh_token: o refresh_token ROTACIONA a cada uso, e
--    um erro ali derruba a conexao inteira e obriga o dono a reautorizar.
--    Reusar o caminho provado e a escolha segura, mesmo custando 10 leituras
--    que vao tomar 403 enquanto o ML estiver fechado -- ~40 por dia, contra as
--    ~5.000 que o cron esquecido queimou em sete dias.
--
-- 2. Ela registra em `erros` quando acha o token VENCIDO, nao so quando falha
--    ao renovar. Token vencido nao e um susto do momento: e prova de que a
--    renovacao falhou antes e ninguem viu. E `erros` ja e lido por
--    erros_abertos(24), que o vigia le de 30 em 30 minutos -- entao o alarme
--    chega ao dono sem eu precisar mexer no corpo do vigia.
--
-- 3. E ela CHAMA alerta_resolvido() quando o token esta sadio, para o alarme
--    poder apagar. Alarme que nao apaga mente igual a alarme que nao acende.

create or replace function public.renovar_token_ml()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_expira    timestamptz;
  v_geracao   integer;
  v_lock      boolean;
  v_minutos   numeric;
  v_pedido    bigint;
begin
  select c.expira_em,
         c.geracao,
         (c.locada_por is not null and coalesce(c.lock_expira_em, now()) > now())
    into v_expira, v_geracao, v_lock
  from public.credenciais_ml c
  order by c.id
  limit 1;

  if v_expira is null then
    return jsonb_build_object('acao', 'sem_credencial');
  end if;

  v_minutos := round(extract(epoch from (v_expira - now())) / 60.0, 1);

  -- Token vencido e sintoma de falha ANTERIOR. Registra antes de tentar
  -- consertar, senao um conserto bem-sucedido apaga a prova de que falhou.
  if v_minutos < 0 then
    insert into public.erros (
      chave_idempotencia, gravidade, codigo, mensagem, contexto,
      ocorrencias, visto_primeiro_em, visto_ultimo_em
    )
    values (
      'token_ml_vencido', 'erro', 'token_vencido',
      format('O token do Mercado Livre esta VENCIDO ha %s minutos (geracao %s, venceu em %s). Enquanto estiver assim a sonda de acesso recebe 401 em vez da resposta real do ML, ou seja ela nao consegue ver o ML voltar. Renovacao disparada automaticamente.',
             abs(v_minutos), v_geracao, to_char(v_expira - interval '3 hours', 'DD/MM HH24:MI')),
      jsonb_build_object('expira_em', v_expira, 'geracao', v_geracao,
                         'minutos_vencido', abs(v_minutos)),
      1, now(), now()
    )
    on conflict (chave_idempotencia) do update
      set ocorrencias = public.erros.ocorrencias + 1,
          visto_ultimo_em = now(),
          mensagem = excluded.mensagem,
          resolvido_em = null;
  end if;

  -- Renovacao em andamento por outro worker: nao empilhar pedido.
  if v_lock then
    return jsonb_build_object('acao', 'renovacao_em_andamento',
                              'minutos_para_vencer', v_minutos);
  end if;

  -- Longe de vencer e sem alarme aberto: nada a fazer. 90 minutos de folga
  -- sobre uma vida util de 6h da tres tentativas antes de morrer, mesmo que
  -- duas falhem.
  if v_minutos > 90 then
    perform public.alerta_resolvido('token_ml_vencido');
    return jsonb_build_object('acao', 'nada_a_fazer',
                              'minutos_para_vencer', v_minutos);
  end if;

  begin
    v_pedido := public.ensaio_coletor_ml();
  exception when others then
    insert into public.erros (
      chave_idempotencia, gravidade, codigo, mensagem, contexto,
      ocorrencias, visto_primeiro_em, visto_ultimo_em
    )
    values (
      'token_ml_renovacao_falhou', 'erro', 'renovacao_falhou',
      format('Nao consegui nem DISPARAR a renovacao do token do ML: %s. O token vence em %s minutos. Sem renovacao, a sonda de acesso fica cega e o ML nao volta sozinho.',
             sqlerrm, v_minutos),
      jsonb_build_object('erro', sqlerrm, 'minutos_para_vencer', v_minutos),
      1, now(), now()
    )
    on conflict (chave_idempotencia) do update
      set ocorrencias = public.erros.ocorrencias + 1,
          visto_ultimo_em = now(),
          mensagem = excluded.mensagem,
          resolvido_em = null;

    return jsonb_build_object('acao', 'disparo_falhou', 'erro', sqlerrm,
                              'minutos_para_vencer', v_minutos);
  end;

  perform public.alerta_resolvido('token_ml_renovacao_falhou');

  return jsonb_build_object('acao', 'renovacao_disparada',
                            'pedido', v_pedido,
                            'minutos_para_vencer', v_minutos,
                            'geracao_antes', v_geracao);
end;
$function$;

comment on function public.renovar_token_ml() is
  'Renova o token do ML de hora em hora, independente do coletor. Existe porque a renovacao vivia DENTRO do coletor: ao desligar o cron do coletor em 30/11 para parar os 403, a renovacao parou junto, o token venceu as 22:34 e a sonda de acesso passou a receber 401 em vez da resposta real -- a volta automatica do ML ficou impossivel, calada. Reusa ensaio_coletor_ml() de proposito, para nao escrever codigo novo em cima do refresh_token, que rotaciona a cada uso e cuja perda obriga o dono a reautorizar.';

revoke all on function public.renovar_token_ml() from public, anon;
grant execute on function public.renovar_token_ml() to service_role;

-- De hora em hora, no minuto 27. Fora do :00 e do :30 de proposito: ali se
-- acumulam os agendamentos de todo mundo e a rodada atrasa.
select cron.schedule('baixou-token-ml', '27 * * * *', 'select public.renovar_token_ml();');

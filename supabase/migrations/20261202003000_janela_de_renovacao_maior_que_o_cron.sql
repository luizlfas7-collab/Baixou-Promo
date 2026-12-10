-- Quatro defeitos, achados ao conferir se o conserto das 13h39 tinha pegado.
-- Ele pegou pela metade, e o jeito de descobrir foi olhar `alertas_enviados`.
--
-- ===========================================================================
-- 1. A JANELA DE RENOVACAO ERA MENOR QUE O INTERVALO DO CRON.
--
-- ml_token_adquirir() so pede renovacao quando falta <= 5 minutos para o token
-- vencer. Isso era certo quando o coletor rodava de 2 em 2 minutos: a janela
-- de 5 minutos sempre caia dentro de alguma rodada.
--
-- Mas hoje eu criei o cron baixou-token-ml DE HORA EM HORA. Uma janela de 5
-- minutos quase nunca coincide com uma batida horaria, entao renovar_token_ml()
-- disparava o coletor, o coletor respondia "ainda tem tempo" e nao renovava
-- nada. O token so renovava na primeira rodada DEPOIS de vencer.
--
-- Medido: token renovado 13:39 (vida 6h, vencia 19:39). Rodadas as 14:27,
-- 15:27, 16:27, 17:27, 18:27 e 19:27, todas `succeeded` e todas inuteis. Na
-- de 18:27 faltavam 72 minutos e o coletor nao mexeu, porque 72 > 5. O token
-- morreu as 19:39 e so voltou as 20:27 -- 48 MINUTOS MORTO, e nesse intervalo
-- a sonda de acesso estava cega de novo.
--
-- A REGRA, que eu nao tinha escrito em lugar nenhum: a janela de renovacao
-- precisa ser MAIOR que o intervalo de quem chama a renovacao. Senao existe um
-- buraco entre duas chamadas onde o token vence sem ninguem ter autorizacao
-- para renova-lo.
--
-- 75 minutos contra um cron de 60: na ultima rodada antes do vencimento faltam
-- no maximo 60 minutos, que e menor que 75, entao a renovacao SEMPRE acontece
-- antes. E o proprio comentario original ja dizia a direcao certa -- "renovar
-- cedo custa uma chamada, renovar tarde custa a rodada inteira".
--
-- Custo: cerca de 5 renovacoes por dia em vez de 4. O refresh_token rotaciona
-- a cada uso, entao mais rotacoes e mais chance de falha -- mas o mecanismo ja
-- rodou 379 vezes e o preco de nao renovar e a sonda cega.
-- ===========================================================================

create or replace function public.ml_token_adquirir(p_worker text, p_ttl_segundos integer default 120)
returns table(situacao text, motivo text, client_id text, client_secret text,
              access_token text, refresh_token text, expira_em timestamp with time zone,
              precisa_renovar boolean, lock_token uuid, geracao bigint)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v public.credenciais_ml;
  v_agora timestamptz := now();
  v_access text;
  v_refresh text;
  v_segredo text;
  v_precisa boolean;
  v_livre boolean;
  v_novo_lock uuid;
begin
  select * into v from public.credenciais_ml where id = 1 for update;

  if not found or v.client_id = '' then
    situacao := 'pausada';
    motivo := 'nao_configurada';
    precisa_renovar := false;
    return next;
    return;
  end if;

  if v.situacao = 'reautorizacao_necessaria' then
    situacao := v.situacao;
    motivo := coalesce(v.ultimo_erro_codigo, 'reautorizacao_necessaria');
    precisa_renovar := false;
    return next;
    return;
  end if;

  if v.situacao = 'pausada' then
    situacao := v.situacao;
    motivo := 'pausada_pelo_operador';
    precisa_renovar := false;
    return next;
    return;
  end if;

  select decrypted_secret into v_access
  from vault.decrypted_secrets where name = 'baixou_ml_access_token';
  select decrypted_secret into v_refresh
  from vault.decrypted_secrets where name = 'baixou_ml_refresh_token';
  select decrypted_secret into v_segredo
  from vault.decrypted_secrets where name = 'baixou_ml_client_secret';

  -- 75 MINUTOS, e o numero nao e estetico: ele tem que ser MAIOR que o
  -- intervalo de quem chama a renovacao, hoje o cron baixou-token-ml de hora
  -- em hora. Era 5 minutos, que servia quando so o coletor de 2 em 2 minutos
  -- chamava; com o cron horario, a janela de 5 minutos quase nunca caia numa
  -- batida e o token morria antes de alguem ter permissao de renovar -- 48
  -- minutos mortos em 01/12. Se o intervalo do cron mudar, este numero muda.
  v_precisa := v_access is null
    or v.expira_em is null
    or v.expira_em <= v_agora + interval '75 minutes';

  if not v_precisa then
    situacao := 'pronta';
    motivo := null;
    client_id := v.client_id;
    client_secret := v_segredo;
    access_token := v_access;
    refresh_token := v_refresh;
    expira_em := v.expira_em;
    precisa_renovar := false;
    lock_token := null;
    geracao := v.geracao;
    return next;
    return;
  end if;

  -- Daqui para baixo, precisa renovar.
  if v.situacao = 'aguardando_retentativa'
     and v.tentar_apos is not null and v.tentar_apos > v_agora then
    situacao := v.situacao;
    motivo := 'aguardando_retentativa';
    precisa_renovar := true;
    lock_token := null;
    return next;
    return;
  end if;

  -- Lease vencido pode ser tomado: worker que morreu no meio nao trava tudo.
  v_livre := v.lock_token is null or v.lock_expira_em <= v_agora;

  if not v_livre then
    situacao := v.situacao;
    motivo := 'renovacao_em_andamento';
    precisa_renovar := true;
    lock_token := null;
    return next;
    return;
  end if;

  v_novo_lock := extensions.gen_random_uuid();

  update public.credenciais_ml
    set locada_por = left(coalesce(nullif(btrim(p_worker), ''), 'anonimo'), 160),
        lock_token = v_novo_lock,
        locada_em = v_agora,
        lock_expira_em = v_agora + make_interval(secs => greatest(least(p_ttl_segundos, 900), 30))
    where id = 1;

  situacao := v.situacao;
  motivo := null;
  client_id := v.client_id;
  client_secret := v_segredo;
  access_token := v_access;
  refresh_token := v_refresh;
  expira_em := v.expira_em;
  precisa_renovar := true;
  lock_token := v_novo_lock;
  geracao := v.geracao;
  return next;
end;
$function$;

-- ===========================================================================
-- 2. TODO ALARME DE ERRO SAIU COM A HORA 3h ADIANTADA DESDE 25/11.
--
-- A sessao do banco roda em UTC e erros_abertos() fazia
-- `to_char(d.ultimo, 'DD/MM HH24:MI')` sem converter. O dono recebeu hoje, de
-- verdade, "a mais recente em 01/12 23:27" quando eram 20:27 em Brasilia.
--
-- Nao e detalhe: alarme com hora errada manda a pessoa procurar no log na hora
-- errada. O resto do projeto converte, e essas tres funcoes ficaram de fora.
--
-- Uso `at time zone 'America/Sao_Paulo'` em vez do `- interval '3 hours'` que
-- o resto do codigo usa: o offset fixo e o mesmo hoje porque o Brasil acabou
-- com o horario de verao em 2019, mas se voltar, o offset fixo passa a mentir
-- metade do ano e o `at time zone` continua certo.
-- ===========================================================================

create or replace function public.erros_abertos(p_janela_horas integer default 24)
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'chave', 'erro:' || d.codigo,
           'texto', format(
             'ERRO REGISTRADO: %s ocorrencia(s) de "%s" (%s) nas ultimas %s horas, a mais recente em %s. Mensagem: %s',
             d.ocorrencias, d.codigo, d.gravidade, p_janela_horas,
             to_char(d.ultimo at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
             d.mensagem)
         )), '[]'::jsonb)
  from (
    select e.codigo,
           e.gravidade,
           sum(e.ocorrencias) as ocorrencias,
           max(e.visto_ultimo_em) as ultimo,
           left(max(e.mensagem), 200) as mensagem
    from public.erros e
    where e.resolvido_em is null
      and e.gravidade in ('critico', 'erro')
      and e.visto_ultimo_em > now() - make_interval(hours => greatest(1, coalesce(p_janela_horas, 24)))
    group by e.codigo, e.gravidade
  ) d;
$function$;

revoke all on function public.erros_abertos(integer) from public, anon;
grant execute on function public.erros_abertos(integer) to service_role, authenticated;

create or replace function public.acesso_bloqueado()
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'chave', 'acesso:' || d.slug,
           'texto', format(
             'ACESSO NEGADO NA FONTE: %s responde HTTP %s (%s) em %s desde %s, ou seja ha %s. Sem esse recurso a fonte nao le preco e nao ha deteccao de queda. Isso NAO se resolve por codigo: e politica de acesso da plataforma. Ultima verificacao: %s.',
             d.slug, d.status_code, coalesce(d.codigo, 'sem codigo'), d.caminho,
             to_char(d.bloqueado_desde at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
             justify_hours(date_trunc('minute', now() - d.bloqueado_desde)),
             to_char(d.verificado_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))
         )), '[]'::jsonb)
  from (
    select f.slug, a.caminho, a.status_code, a.codigo,
           a.bloqueado_desde, a.verificado_em
    from public.acesso_fonte a
    join public.fontes f on f.id = a.fonte_id
    where a.bloqueado_desde is not null
      and a.bloqueado_desde < now() - interval '15 minutes'
  ) d;
$function$;

revoke all on function public.acesso_bloqueado() from public, anon;
grant execute on function public.acesso_bloqueado() to service_role, authenticated;

-- ===========================================================================
-- 3. e 4. motor_travado(): a hora e o "6" fixo no codigo.
--
-- O alarme de agendamento comparava `count(*) filter (where active) < 6`. Eram
-- 6 agendamentos quando eu escrevi. Hoje sao 8 -- somei baixou-sonda-acesso e
-- baixou-token-ml -- e um deles esta desligado de proposito (baixou-coletor-ml,
-- fonte manual). Com 7 ativos, se UM cair sozinho sobram 6, e `6 < 6` e falso:
-- o alarme fica CALADO exatamente no caso para o qual existe.
--
-- Numero fixo em guarda e dívida: ele envelhece calado a cada coisa que se
-- soma ao sistema. Agora o guarda CALCULA quem deveria estar ativo, e trata
-- como esperado-desligado apenas o agendamento de uma fonte marcada como
-- manual em agendamento_da_fonte. Qualquer outro desligado e alarme.
-- ===========================================================================

create or replace function public.motor_travado()
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(x.problema), '[]'::jsonb)
  from (
    select jsonb_build_object(
             'chave', 'penduradas',
             'texto', format('RODADA PENDURADA: %s execucao(oes) em "rodando" ha mais de 15 minutos. O coletor pode ter morrido no meio e a vaga fica presa.', p.n)
           ) as problema
    from (select count(*) as n from public.execucoes
           where situacao = 'rodando' and iniciada_em < now() - interval '15 minutes') p
    where p.n > 0

    union all

    select jsonb_build_object(
             'chave', 'cron',
             'texto', format('AGENDAMENTO CAIDO: %s de %s agendamentos estao desligados sem motivo registrado: %s. Sem cron o motor nao roda. (Agendamento de fonte manual nao conta: esse esta desligado de proposito.)',
                             c.caidos, c.total, c.faltantes)
           )
    from (
      select count(*) as total,
             count(*) filter (where not j.active and not e.esperado) as caidos,
             string_agg(j.jobname, ', ') filter (where not j.active and not e.esperado) as faltantes
      from cron.job j
      cross join lateral (
        select exists (
          select 1 from public.agendamento_da_fonte a
          join public.fontes f on f.id = a.fonte_id
          where a.jobname = j.jobname and not f.coletor_automatico
        ) as esperado
      ) e
    ) c
    where c.caidos > 0

    union all

    select jsonb_build_object(
             'chave', 'trava',
             'texto', 'TRAVA LIGADA: configuracoes.trava_emergencia esta ativa. Nada publica enquanto isso. Se foi de proposito, ignore; se foi esquecimento, soltar com soltar_trava().'
           )
    from public.configuracoes c
    where c.id = 1 and c.trava_emergencia

    union all

    select jsonb_build_object(
             'chave', 'coleta_desligada',
             'texto', 'COLETA DESLIGADA: configuracoes.coleta_ativa esta falsa. O motor nao capta nada.'
           )
    from public.configuracoes c
    where c.id = 1 and not c.coleta_ativa

    union all

    select jsonb_build_object(
             'chave', 'token_ml_vencido',
             'texto', format('TOKEN VENCIDO MENTINDO: credenciais_ml diz "%s" mas expira_em passou em %s. A situacao nao reflete a validade.',
                             m.situacao,
                             to_char(m.expira_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))
           )
    from public.credenciais_ml m
    where m.id = 1 and m.expira_em < now() and m.situacao = 'pronta'
  ) x;
$function$;

revoke all on function public.motor_travado() from public, anon;
grant execute on function public.motor_travado() to service_role, authenticated;

-- A SONDA DO ML PODIA MENTIR, E PODIA FICAR CEGA. DOIS DEFEITOS, UM ARQUIVO.
--
-- Medido em 08/12 a noite, com autorizacao valida (geracao 412):
--
--   GET /products/MLB45880631/items  -> 403 PA_UNAUTHORIZED_RESULT_FROM_POLICIES
--   GET /products/MLB45880631        -> 200, produto `active`, nome, fotos,
--                                      atributos, permalink... e
--                                      "buy_box_winner": null
--                                      SEM a chave "price" na resposta
--
-- Ou seja: o ML atende o catalogo e RETIRA o dado comercial. Nao e permissao
-- funcional desligada (isso devolveria 403, e `publish-sync` esta concedido:
-- urn:ml:mktp:publish-sync:/read-write e urn:ml:all:publish-sync:/read-write
-- estao na autorizacao do usuario 239443581). Nao e credencial. E politica de
-- acesso da plataforma sobre dado de TERCEIRO, aplicada em duas camadas.
--
-- DEFEITO 1 — 200 NAO E PRECO. A sonda tratava `status = 200` como "liberou":
--
--       if coalesce(v_status, 0) = 200 then ... v_mudou := 'liberou'
--
--   e nesse ramo ela RELIGA a fonte, RELIGA o cron do coletor e grava
--   'acesso_ml_liberado' em `erros`, que vai ao boletim como "o Mercado Livre
--   voltou". Hoje /products/{catalogo} devolve 200 sem preco. Bastava apontar
--   a sonda para ele -- a coisa mais obvia a tentar quando se procura outra
--   porta -- para o sistema declarar vitoria, religar tudo, limpar o alarme
--   que estava CERTO e passar a ler zero preco com o painel todo verde.
--
--   Recuperacao falsa e pior que recuperacao nenhuma: ela apaga o alarme
--   verdadeiro. E o mesmo defeito de 02/12 (alarme que nao apagava) virado do
--   avesso -- alarme que apaga sozinho sem o problema ter saido.
--
--   Agora o que conta como liberado e PRECO DE VERDADE NO CORPO, por
--   ml_preco_no_corpo(). Numero, maior que zero. buy_box_winner null, results
--   vazio e price null nao contam, que e exatamente o que o ML devolve hoje.
--
-- DEFEITO 2 — UMA PORTA SO. A sonda olhava apenas /products/{catalogo}/items.
--   O preco de terceiro pode voltar por outra porta: `buy_box_winner.price`
--   em /products/{catalogo} ja foi o caminho antes de 23/11. Se o ML
--   restaurasse por lá, a sonda nao veria NADA e o ML ficaria desligado para
--   sempre -- esperando um endpoint especifico reabrir enquanto o preco
--   estaria servido ao lado.
--
--   Agora sao duas, a cada ciclo de 10 minutos, e o registro diz qual abriu.
--
-- O QUE ESTA MIGRACAO NAO FAZ: nao religa o ML. O bloqueio e real e atual (403
-- desde 23/11 14:22, 16 dias). Isso aqui e a porta: no dia em que o preco
-- voltar, por qualquer uma das duas rotas, as 3 da manha de um domingo, a
-- coleta recomeca em 10 minutos sem depender de ninguem perceber.

alter table public.acesso_fonte
  add column if not exists caminho_secundario text,
  add column if not exists pedido_secundario bigint;

comment on column public.acesso_fonte.caminho_secundario is
  'Segunda porta da sonda. A primeira (caminho) e o endpoint que o bloqueio '
  'fechou; esta e outra rota para o MESMO dado, para o caso de a plataforma '
  'restaurar por um caminho diferente do que caiu.';

update public.acesso_fonte a
   set caminho_secundario = '/products/MLB45880631',
       atualizado_em = now()
  from public.fontes f
 where f.id = a.fonte_id
   and f.slug = 'mercado_livre_api_oficial'
   and a.caminho_secundario is null;

-- O preco, onde ele mora em cada uma das respostas do ML.
--
-- Devolve numero so quando ha numero. jsonb_typeof separa o numero do null, da
-- string e da ausencia, e e por isso que a checagem nao e `? 'price'`: a chave
-- EXISTIR nao significa que ela tem valor -- 'buy_box_winner' existe hoje e
-- vale null, que foi o engano que este arquivo conserta.
create or replace function public.ml_preco_no_corpo(p_corpo text)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v      jsonb;
  v_no   jsonb;
begin
  if p_corpo is null or p_corpo = '' then
    return null;
  end if;

  begin
    v := p_corpo::jsonb;
  exception when others then
    return null;
  end;

  -- /products/{catalogo} -> buy_box_winner.price (a porta de antes de 23/11)
  v_no := v #> '{buy_box_winner,price}';
  if jsonb_typeof(v_no) = 'number' then
    return (v_no #>> '{}')::numeric;
  end if;

  -- /products/{catalogo}/items -> results[0].price (a porta que caiu)
  v_no := v #> '{results,0,price}';
  if jsonb_typeof(v_no) = 'number' then
    return (v_no #>> '{}')::numeric;
  end if;

  -- /items/{id} e parentes -> price na raiz
  v_no := v #> '{price}';
  if jsonb_typeof(v_no) = 'number' then
    return (v_no #>> '{}')::numeric;
  end if;

  return null;
end;
$function$;

revoke all on function public.ml_preco_no_corpo(text) from public, anon;
grant execute on function public.ml_preco_no_corpo(text) to service_role, authenticated;

create or replace function public.sondar_acesso_ml()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_fonte     bigint;
  v_cam_a     text;
  v_cam_b     text;
  v_ped_a     bigint;
  v_ped_b     bigint;
  v_status_a  integer;
  v_status_b  integer;
  v_corpo_a   text;
  v_corpo_b   text;
  v_erro_a    text;
  v_erro_b    text;
  v_preco     numeric;
  v_porta     text;
  v_codigo    text;
  v_amostra   text;
  v_bloqueado timestamptz;
  v_novo_a    bigint;
  v_novo_b    bigint;
  v_mudou     text := 'sem_resposta_ainda';
  v_religada  boolean := false;
  v_cron      boolean := false;
begin
  select a.fonte_id, a.caminho, a.caminho_secundario,
         a.pedido_id, a.pedido_secundario, a.bloqueado_desde
    into v_fonte, v_cam_a, v_cam_b, v_ped_a, v_ped_b, v_bloqueado
  from public.acesso_fonte a
  join public.fontes f on f.id = a.fonte_id
  where f.slug = 'mercado_livre_api_oficial';

  if v_fonte is null then
    return jsonb_build_object('erro', 'sonda_nao_cadastrada');
  end if;

  -- FASE 1: ler o que as chamadas anteriores responderam.
  --
  -- O corpo vem INTEIRO, nao left(...,300) como antes: o preco mora depois do
  -- caracter 300 em qualquer resposta real do ML, entao procurar preco num
  -- corpo truncado nunca acharia nada e a sonda ficaria presa em 'bloqueado'
  -- mesmo depois de liberar. Truncar e so para GRAVAR a mensagem.
  if v_ped_a is not null then
    select r.status_code, r.content, r.error_msg
      into v_status_a, v_corpo_a, v_erro_a
    from net._http_response r where r.id = v_ped_a;
  end if;

  if v_ped_b is not null then
    select r.status_code, r.content, r.error_msg
      into v_status_b, v_corpo_b, v_erro_b
    from net._http_response r where r.id = v_ped_b;
  end if;

  if (v_status_a is not null or v_erro_a is not null)
     or (v_status_b is not null or v_erro_b is not null) then

    -- LIBEROU e preco de verdade, nunca o 200.
    v_preco := public.ml_preco_no_corpo(v_corpo_a);
    if v_preco is not null then
      v_porta := v_cam_a;
    else
      v_preco := public.ml_preco_no_corpo(v_corpo_b);
      if v_preco is not null then
        v_porta := v_cam_b;
      end if;
    end if;

    -- O que se GRAVA e o estado da porta principal: e ela que o bloqueio
    -- fechou e e dela que o alarme fala.
    v_amostra := left(coalesce(v_erro_a, v_corpo_a, v_erro_b, v_corpo_b, ''), 400);
    v_codigo := coalesce(
      substring(v_amostra from '"code"\s*:\s*"([A-Za-z0-9_]+)"'),
      substring(v_amostra from '"error"\s*:\s*"([A-Za-z0-9_ ]+)"'),
      case when coalesce(v_erro_a, v_erro_b) is not null then 'erro_de_rede' end,
      -- O estado que o desenho antigo nao sabia dizer: respondeu bem e veio
      -- sem preco. Sem este nome, 200 sem preco era indistinguivel de 200 com
      -- preco, e era por isso que a sonda podia cantar vitoria vazia.
      case when v_preco is null and coalesce(v_status_a, v_status_b) = 200
           then 'duzentos_sem_preco' end
    );

    if v_preco is not null then
      if v_bloqueado is not null then
        v_mudou := 'liberou';

        update public.fontes
           set habilitada = true, coletor_automatico = true
         where id = v_fonte and not coletor_automatico;

        v_religada := found;

        if v_religada then
          begin
            perform cron.alter_job(job_id => 1, active => true);
            v_cron := true;
          exception when others then
            v_cron := false;
          end;

          insert into public.erros (
            chave_idempotencia, gravidade, codigo, mensagem, contexto,
            ocorrencias, visto_primeiro_em, visto_ultimo_em
          )
          values (
            'acesso_ml_liberado', 'aviso', 'acesso_liberado',
            format('O Mercado Livre voltou a ENTREGAR PRECO em %s (exemplo: %s). A fonte voltou ao modo automatico e o agendamento do coletor foi %s. Conferir tambem /reviews/item/, que caiu junto em 23/11 e e usado por lerAvaliacao().',
                   v_porta,
                   to_char(v_preco, 'FM999999990.00'),
                   case when v_cron then 'reativado'
                        else 'NAO reativado — religar na mao' end),
            jsonb_build_object('porta', v_porta, 'preco_exemplo', v_preco,
                               'bloqueado_desde', v_bloqueado,
                               'cron_reativado', v_cron),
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
       set status_code = coalesce(v_status_a, v_status_b),
           codigo = v_codigo,
           mensagem = left(coalesce(v_erro_a, v_corpo_a, v_erro_b, v_corpo_b), 300),
           verificado_em = now(),
           bloqueado_desde = v_bloqueado,
           atualizado_em = now()
     where fonte_id = v_fonte;
  end if;

  -- FASE 2: disparar as duas proximas. Uma falhar nao impede a outra.
  begin
    v_novo_a := public.ensaio_get_ml(v_cam_a);
  exception when others then
    v_novo_a := null;
  end;

  if v_cam_b is not null then
    begin
      v_novo_b := public.ensaio_get_ml(v_cam_b);
    exception when others then
      v_novo_b := null;
    end;
  end if;

  update public.acesso_fonte
     set pedido_id = v_novo_a,
         pedido_secundario = v_novo_b,
         atualizado_em = now()
   where fonte_id = v_fonte;

  return jsonb_build_object(
    'porta_principal', v_cam_a,
    'porta_secundaria', v_cam_b,
    'status_principal', v_status_a,
    'status_secundaria', v_status_b,
    'codigo', v_codigo,
    'preco_encontrado', v_preco,
    'porta_que_abriu', v_porta,
    'bloqueado_desde', v_bloqueado,
    'transicao', v_mudou,
    'fonte_religada', v_religada,
    'cron_reativado', v_cron
  );
end;
$function$;

revoke all on function public.sondar_acesso_ml() from public, anon, authenticated;
grant execute on function public.sondar_acesso_ml() to service_role;

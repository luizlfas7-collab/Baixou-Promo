-- O alarme do token acendia e nao apagava. Defeito meu, de horas atras, na
-- propria funcao que eu escrevi para consertar o token.
--
-- Duas chaves diferentes, e eu misturei as duas:
--
--   public.erros.chave_idempotencia   = 'token_ml_vencido'   (o registro do erro)
--   public.alertas_enviados.chave     = 'erro:token_vencido' (o envio ao dono)
--
-- renovar_token_ml() chamava alerta_resolvido('token_ml_vencido'). Essa funcao
-- apaga de alertas_enviados, onde a chave tem o prefixo `erro:` -- entao a
-- chamada nao encontrava nada e nao fazia NADA. Duas consequencias:
--
--   a) o registro em `erros` ficava aberto com o token ja sadio, e
--      erros_abertos(24) seguia devolvendo o alarme por 24 horas. Medido:
--      token renovado as 20:27 e o alarme ainda de pe as 21:30.
--   b) a linha em alertas_enviados tambem ficava, e e ela que faz a
--      deduplicacao do envio. Ou seja o PROXIMO vencimento de verdade seria
--      engolido como repetido e o dono nao receberia aviso nenhum.
--
-- (b) e o mais grave: o alarme que nao apaga deixa de avisar da proxima vez.
-- "Alarme que nao apaga mente igual a alarme que nao acende" era exatamente o
-- que eu escrevi no comentario da funcao, enquanto escrevia o defeito.
--
-- Conserto: quando o token esta sadio, marcar `erros.resolvido_em` E apagar a
-- linha de alertas_enviados com a chave CERTA. O registro em `erros` nao e
-- deletado, so marcado -- `ocorrencias` e `visto_primeiro_em` ficam para a
-- proxima investigacao.
--
-- Tambem alinho o numero: a janela de ml_token_adquirir virou 75 minutos nesta
-- mesma noite, e disparar aqui com 90 garante que, na rodada seguinte, o
-- coletor ja esteja dentro da janela dele.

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
             abs(v_minutos), v_geracao,
             to_char(v_expira at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI')),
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

  -- Longe de vencer: apaga o alarme nas DUAS tabelas e sai.
  if v_minutos > 90 then
    update public.erros
       set resolvido_em = now()
     where chave_idempotencia = 'token_ml_vencido'
       and resolvido_em is null;

    -- A chave de ENVIO leva o prefixo `erro:`. Sem apagar esta linha, o
    -- proximo vencimento de verdade seria engolido como repetido.
    perform public.alerta_resolvido('erro:token_vencido');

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

  update public.erros
     set resolvido_em = now()
   where chave_idempotencia = 'token_ml_renovacao_falhou'
     and resolvido_em is null;

  perform public.alerta_resolvido('erro:renovacao_falhou');

  return jsonb_build_object('acao', 'renovacao_disparada',
                            'pedido', v_pedido,
                            'minutos_para_vencer', v_minutos,
                            'geracao_antes', v_geracao);
end;
$function$;

comment on function public.renovar_token_ml() is
  'Renova o token do ML de hora em hora, independente do coletor, e acende/apaga o alarme nas duas tabelas (erros e alertas_enviados, cuja chave leva o prefixo `erro:`). Existe porque a renovacao vivia DENTRO do coletor: ao desligar o cron do coletor em 30/11, a renovacao parou junto e a sonda de acesso passou a receber 401 em vez da resposta real do ML. O limite de 90 minutos tem de ser maior que a janela de ml_token_adquirir (75) e que o intervalo do cron (60).';

revoke all on function public.renovar_token_ml() from public, anon;
grant execute on function public.renovar_token_ml() to service_role;

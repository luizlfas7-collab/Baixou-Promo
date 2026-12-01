-- Dois defeitos que o boletim das 20:52 de 30/11 mostrou. O primeiro e meu, de
-- hoje.
--
-- DEFEITO 1 — alarme falso que eu mesmo criei horas antes.
--
-- O boletim trouxe:
--   "FONTE MUDA: mercado_livre_api_oficial nao publicou nada em 24h, mas vinha
--    entregando 1.0 por dia nos 7 dias anteriores. Le e nao entrega."
--
-- Mentira em duas camadas. O ML nao "le e nao entrega": ele nao le NADA, de
-- proposito, desde que virou manual hoje. E nao publicar nao e falha dele --
-- e o dono ainda nao ter mandado link e preco.
--
-- Eu tirei a fonte manual do julgamento da saude_da_coleta() e esqueci a
-- entrega_por_fonte(). Exatamente o defeito que eu estava tentando evitar
-- quando criei a coluna coletor_automatico, aparecendo na funcao vizinha.
-- Alarme que nao pode parar mente igual a alarme que nao pode disparar.
--
-- E deixar de alarmar nao cega ninguem: fonte manual que para de publicar
-- aparece na secao FUNIL do boletim, que e justamente a lista de produtos
-- esperando link do dono.

create or replace function public.entrega_por_fonte()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with contagem as (
    select f.slug,
           count(p.id) filter (where p.publicado_em > now() - interval '24 hours') as recentes,
           count(p.id) filter (where p.publicado_em <= now() - interval '24 hours'
                                 and p.publicado_em >  now() - interval '8 days') as anteriores
      from public.fontes f
      left join public.ofertas o     on o.fonte_id = f.id
      left join public.publicacoes p on p.oferta_id = o.id
                                    and p.situacao = 'publicada'
     -- A MUDANCA: so quem le sozinho pode ser acusado de "le e nao entrega".
     where f.habilitada and f.coletor_automatico
     group by f.slug
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'chave', 'entrega:' || slug,
           'texto', format(
             'FONTE MUDA: %s nao publicou nada em 24h, mas vinha entregando %s por dia nos 7 dias anteriores (%s posts no total). Le e nao entrega — o alarme geral fica calado porque as OUTRAS fontes publicam.',
             slug, round(anteriores / 7.0, 1), anteriores)
         )), '[]'::jsonb)
    from contagem
   where recentes = 0 and anteriores >= 7
$function$;

revoke all on function public.entrega_por_fonte() from public, anon;
grant execute on function public.entrega_por_fonte() to service_role, authenticated;

-- ---------------------------------------------------------------------------
-- DEFEITO 2 — nenhum guarda media DESPERDICIO.
--
-- Em 27/11 eu desliguei a fonte do ML e deixei o agendamento `baixou-coletor-ml`
-- ativo em */2. Ele bateu em 403 de dois em dois minutos por SETE DIAS, calado,
-- e so apareceu em 30/11 porque fui procurar o jobid por outro motivo.
--
-- Nenhum dos guardas que eu escrevi pegava isso, e o motivo e estrutural:
-- todos medem LEITURA, OFERTA, FILA, ERRO, DISCO e ACESSO. Um cron ativo
-- apontando para uma fonte que nao le e cota e dinheiro indo embora sem passar
-- por nenhum desses seis. O guarda que falta compara as DUAS CHAVES que eu
-- confundi: o agendamento e o coletor_automatico.
--
-- Vale nos dois sentidos, e o segundo e o pior:
--   cron ligado  + coletor_automatico false -> desperdicio (o caso de 27/11)
--   cron DESLIGADO + coletor_automatico true -> fonte que deveria estar lendo
--     e nao esta, e a saude_da_coleta vai chamar de `cega` sem dizer por que.
--
-- O mapeamento vai em TABELA e nao dentro da funcao: quando Amazon ou Magalu
-- ganharem coletor, o guarda passa a cobri-las com um insert, sem migracao de
-- funcao. Uma fonte sem linha aqui nao e julgada -- e por isso a propria
-- ausencia tambem e reportada.

create table if not exists public.agendamento_da_fonte (
  fonte_id  bigint primary key references public.fontes(id) on delete cascade,
  jobname   text not null unique,
  criado_em timestamptz not null default now()
);

comment on table public.agendamento_da_fonte is
  'Liga cada fonte ao nome do job do pg_cron que roda o coletor dela. Existe para agendamento_divergente() poder comparar cron.job.active com fontes.coletor_automatico -- as duas chaves que eu confundi em 27/11, quando desliguei a fonte do ML e deixei o cron batendo em 403 por sete dias.';

insert into public.agendamento_da_fonte (fonte_id, jobname)
select f.id, v.jobname
  from (values ('mercado_livre_api_oficial', 'baixou-coletor-ml'),
               ('shopee_open_api',           'baixou-coletor-shopee')) as v(slug, jobname)
  join public.fontes f on f.slug = v.slug
    on conflict (jobname) do nothing;

create or replace function public.agendamento_divergente()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with par as (
    select f.slug,
           f.coletor_automatico,
           a.jobname,
           j.active     as cron_ativo,
           j.schedule   as agenda
      from public.fontes f
      left join public.agendamento_da_fonte a on a.fonte_id = f.id
      left join cron.job j                    on j.jobname  = a.jobname
     where f.habilitada
  ),
  divergencias as (
    -- Desperdicio: o coletor roda e a fonte nao le. Foi o caso de 27/11.
    select 'agendamento:desperdicio:' || slug as chave,
           format('DESPERDICIO: o agendamento %s esta ATIVO em "%s", mas a fonte %s esta com coletor_automatico = false. Cada rodada e uma chamada que nao vai gerar leitura nenhuma. Desligar com: select cron.alter_job(job_id => (select jobid from cron.job where jobname = ''%s''), active => false);',
                  jobname, agenda, slug, jobname) as texto
      from par
     where jobname is not null and cron_ativo and not coletor_automatico

    union all

    -- O inverso, e e o pior: a fonte deveria ler e ninguem a chama. A
    -- saude_da_coleta vai chama-la de `cega` sem dizer que a causa e o cron.
    select 'agendamento:parado:' || slug,
           format('COLETOR PARADO: a fonte %s esta com coletor_automatico = true, mas o agendamento %s esta DESATIVADO. Ela vai aparecer como `cega` na saude_da_coleta sem que a causa seja o site da loja. Religar com: select cron.alter_job(job_id => (select jobid from cron.job where jobname = ''%s''), active => true);',
                  slug, jobname, jobname)
      from par
     where jobname is not null and coletor_automatico and not coalesce(cron_ativo, false)

    union all

    -- Fonte habilitada que nao esta no mapeamento: o guarda nao a cobre, e
    -- dizer isso e melhor que ficar calado sobre o proprio ponto cego.
    select 'agendamento:sem_mapeamento:' || slug,
           format('FORA DO GUARDA: a fonte %s esta habilitada mas nao tem linha em agendamento_da_fonte, entao ninguem confere se o agendamento dela combina com o coletor_automatico. Se ela tiver coletor, cadastrar o jobname; se for manual, confirmar que e manual mesmo.',
                  slug)
      from par
     where jobname is null and coletor_automatico
  )
  select coalesce(jsonb_agg(jsonb_build_object('chave', chave, 'texto', texto)), '[]'::jsonb)
    from divergencias
$function$;

comment on function public.agendamento_divergente() is
  'Compara cron.job.active com fontes.coletor_automatico e grita na divergencia, nos dois sentidos. Existe porque nenhum outro guarda media desperdicio: em 27/11 o cron do coletor do ML ficou ativo com a fonte desligada e bateu em 403 de dois em dois minutos por sete dias, sem aparecer em leitura, oferta, fila, erro, disco nem acesso.';

revoke all on function public.agendamento_divergente() from public, anon;
grant execute on function public.agendamento_divergente() to service_role, authenticated;

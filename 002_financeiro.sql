-- =====================================================================
-- TAHANA MOBILITY 3.1 · Supabase · Migração 002 – FINANCEIRO (ERD 17)
-- Contas a receber/pagar, baixas, caixa, conciliação e fluxo de caixa.
-- Os módulos (Rent, Seminovos...) geram documentos_financeiros; a baixa
-- é feita aqui e atualiza título, caixa e saldo da conta sozinha.
-- =====================================================================

create table public.bancos (                       -- domínio global
  id     bigint generated always as identity primary key,
  codigo varchar(10) not null unique,               -- código COMPE
  nome   varchar(255) not null,
  ativo  boolean not null default true
);

create table public.contas_bancarias (
  id            bigint generated always as identity primary key,
  tenant_id     bigint not null references public.tenants(id),
  empresa_id    bigint not null references public.empresas(id),
  filial_id     bigint references public.filiais(id),
  banco_id      bigint references public.bancos(id),
  nome          varchar(100) not null,               -- ex.: Conta principal, Caixa loja
  tipo          text not null default 'CORRENTE' check (tipo in ('CORRENTE','POUPANCA','CAIXA','PAGAMENTO','APLICACAO')),
  agencia       varchar(20),
  conta         varchar(30),
  conta_digito  varchar(5),
  pix_chave     varchar(255),
  saldo_inicial numeric(15,2) not null default 0,
  saldo_atual   numeric(15,2) not null default 0,
  ativo         boolean not null default true,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create unique index on public.contas_bancarias (empresa_id, nome) where deleted_at is null;

create table public.planos_contas (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  empresa_id  bigint references public.empresas(id),          -- NULL = plano do grupo
  conta_pai_id bigint references public.planos_contas(id),
  codigo      varchar(50) not null,                           -- ex.: 3.1.01
  nome        varchar(255) not null,
  natureza    text not null check (natureza in ('RECEITA','DESPESA','ATIVO','PASSIVO','PATRIMONIO')),
  aceita_lancamento boolean not null default true,
  ativo       boolean not null default true,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create unique index on public.planos_contas (tenant_id, coalesce(empresa_id,0), codigo) where deleted_at is null;

create table public.centros_custo (
  id           bigint generated always as identity primary key,
  tenant_id    bigint not null references public.tenants(id),
  empresa_id   bigint not null references public.empresas(id),
  centro_pai_id bigint references public.centros_custo(id),
  codigo       varchar(50) not null,
  nome         varchar(255) not null,
  modulo       varchar(50),                                   -- RENT, LOG... (resultado por unidade)
  descricao    text,
  ativo        boolean not null default true,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create unique index on public.centros_custo (empresa_id, codigo) where deleted_at is null;

create table public.documentos_financeiros (
  id             bigint generated always as identity primary key,
  tenant_id      bigint not null references public.tenants(id),
  empresa_id     bigint not null references public.empresas(id),
  filial_id      bigint references public.filiais(id),
  modulo         varchar(50) not null,
  origem_tipo    varchar(100) not null,        -- ex.: locacoes, vendas_seminovos
  origem_id      bigint not null,
  entidade_id    bigint references public.entidades(id),
  tipo           text not null check (tipo in ('RECEITA','DESPESA')),
  descricao      text not null,
  valor_total    numeric(15,2) not null check (valor_total >= 0),
  data_documento date not null default current_date,
  status         text not null default 'ATIVO' check (status in ('ATIVO','CANCELADO')),
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create index on public.documentos_financeiros (origem_tipo, origem_id);

-- Títulos: contas a receber e a pagar têm a mesma estrutura
do $$
declare t text;
begin
  foreach t in array array['contas_receber','contas_pagar'] loop
    execute format($s$
      create table public.%I (
        id                       bigint generated always as identity primary key,
        tenant_id                bigint not null references public.tenants(id),
        empresa_id               bigint not null references public.empresas(id),
        filial_id                bigint references public.filiais(id),
        documento_financeiro_id  bigint references public.documentos_financeiros(id),
        entidade_id              bigint references public.entidades(id),
        plano_conta_id           bigint references public.planos_contas(id),
        centro_custo_id          bigint references public.centros_custo(id),
        forma_pagamento_id       bigint references public.formas_pagamento(id),
        modulo                   varchar(50),
        descricao                varchar(255) not null,
        numero_titulo            varchar(100),
        numero_parcela           int not null default 1 check (numero_parcela >= 1),
        total_parcelas           int not null default 1 check (total_parcelas >= 1),
        competencia              date,
        emissao                  date not null default current_date,
        vencimento               date not null,
        valor_original           numeric(15,2) not null check (valor_original > 0),
        juros                    numeric(15,2) not null default 0,
        multa                    numeric(15,2) not null default 0,
        desconto                 numeric(15,2) not null default 0,
        valor_baixado            numeric(15,2) not null default 0,
        valor_aberto             numeric(15,2) generated always as (round(valor_original + juros + multa - desconto - valor_baixado, 2)) stored,
        status                   text not null default 'ABERTO' check (status in ('ABERTO','PARCIAL','PAGO','CANCELADO')),
        observacoes              text,
        created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
        updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz,
        check (numero_parcela <= total_parcelas)
      )$s$, t);
    execute format('create unique index on public.%I (empresa_id, numero_titulo, numero_parcela) where numero_titulo is not null and deleted_at is null', t);
    execute format('create index on public.%I (tenant_id, empresa_id, status, vencimento)', t);
    execute format('create index on public.%I (entidade_id)', t);
  end loop;
end $$;

-- Baixas (entrada = recebimentos, saída = pagamentos)
create table public.recebimentos (
  id                 bigint generated always as identity primary key,
  tenant_id          bigint not null references public.tenants(id),
  conta_receber_id   bigint not null references public.contas_receber(id),
  conta_bancaria_id  bigint not null references public.contas_bancarias(id),
  forma_pagamento_id bigint not null references public.formas_pagamento(id),
  valor              numeric(15,2) not null check (valor > 0),
  data_recebimento   timestamptz not null default now(),
  codigo_transacao   varchar(255),
  conciliado         boolean not null default false,
  estornado_em       timestamptz,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id)
);
create index on public.recebimentos (conta_receber_id);

create table public.pagamentos (
  id                 bigint generated always as identity primary key,
  tenant_id          bigint not null references public.tenants(id),
  conta_pagar_id     bigint not null references public.contas_pagar(id),
  conta_bancaria_id  bigint not null references public.contas_bancarias(id),
  forma_pagamento_id bigint not null references public.formas_pagamento(id),
  valor              numeric(15,2) not null check (valor > 0),
  data_pagamento     timestamptz not null default now(),
  codigo_transacao   varchar(255),
  conciliado         boolean not null default false,
  estornado_em       timestamptz,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id)
);
create index on public.pagamentos (conta_pagar_id);

create table public.movimentacoes_caixa (
  id                bigint generated always as identity primary key,
  tenant_id         bigint not null references public.tenants(id),
  empresa_id        bigint not null references public.empresas(id),
  conta_bancaria_id bigint not null references public.contas_bancarias(id),
  tipo              text not null check (tipo in ('ENTRADA','SAIDA')),
  origem_tipo       varchar(100) not null,          -- recebimentos, pagamentos, transferencia, ajuste
  origem_id         bigint,
  plano_conta_id    bigint references public.planos_contas(id),
  centro_custo_id   bigint references public.centros_custo(id),
  descricao         varchar(255) not null,
  valor             numeric(15,2) not null check (valor > 0),
  data_movimento    timestamptz not null default now(),
  conciliado        boolean not null default false,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id)
);
create index on public.movimentacoes_caixa (conta_bancaria_id, data_movimento);
create index on public.movimentacoes_caixa (tenant_id, empresa_id, data_movimento);

create table public.conciliacoes_bancarias (
  id                bigint generated always as identity primary key,
  tenant_id         bigint not null references public.tenants(id),
  empresa_id        bigint not null references public.empresas(id),
  conta_bancaria_id bigint not null references public.contas_bancarias(id),
  data_conciliacao  date not null,
  saldo_extrato     numeric(15,2) not null,
  saldo_sistema     numeric(15,2) not null,
  diferenca         numeric(15,2) generated always as (saldo_extrato - saldo_sistema) stored,
  status            text not null default 'PENDENTE' check (status in ('PENDENTE','CONCILIADO')),
  observacao        text,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id),
  unique (conta_bancaria_id, data_conciliacao)
);

-- ---------------------------------------------------------------------
-- Baixa automática: recebimento/pagamento atualiza o título, o caixa e o saldo
-- ---------------------------------------------------------------------
create or replace function app.tg_baixa() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_tit_tab text := case when tg_table_name = 'recebimentos' then 'contas_receber' else 'contas_pagar' end;
  v_j       jsonb := to_jsonb(new);
  v_tit_id  bigint := coalesce(v_j->>'conta_receber_id', v_j->>'conta_pagar_id')::bigint;
  v_data    timestamptz := coalesce(v_j->>'data_recebimento', v_j->>'data_pagamento')::timestamptz;
  v_tipo    text := case when tg_table_name = 'recebimentos' then 'ENTRADA' else 'SAIDA' end;
  v_sinal   int  := case when tg_table_name = 'recebimentos' then 1 else -1 end;
  t record; v_aberto numeric; v_conta record;
begin
  execute format('select * from public.%I where id = $1 for update', v_tit_tab) into t using v_tit_id;
  select * into v_conta from public.contas_bancarias where id = new.conta_bancaria_id;
  if v_conta.empresa_id <> t.empresa_id then raise exception 'A conta bancária é de outra empresa.'; end if;

  if tg_op = 'INSERT' then
    if t.status in ('PAGO','CANCELADO') then raise exception 'Título % já está %.', t.id, lower(t.status); end if;
    if new.valor > t.valor_aberto then raise exception 'Valor (%) maior que o saldo em aberto (%).', new.valor, t.valor_aberto; end if;
    execute format('update public.%I set valor_baixado = valor_baixado + $1 where id = $2', v_tit_tab) using new.valor, v_tit_id;
    insert into public.movimentacoes_caixa (tenant_id, empresa_id, conta_bancaria_id, tipo, origem_tipo, origem_id,
                                            plano_conta_id, centro_custo_id, descricao, valor, data_movimento)
    values (new.tenant_id, t.empresa_id, new.conta_bancaria_id, v_tipo, tg_table_name, new.id,
            t.plano_conta_id, t.centro_custo_id, t.descricao, new.valor, v_data);
    update public.contas_bancarias set saldo_atual = saldo_atual + v_sinal * new.valor where id = new.conta_bancaria_id;
  elsif tg_op = 'UPDATE' and old.estornado_em is null and new.estornado_em is not null then
    execute format('update public.%I set valor_baixado = valor_baixado - $1 where id = $2', v_tit_tab) using old.valor, v_tit_id;
    insert into public.movimentacoes_caixa (tenant_id, empresa_id, conta_bancaria_id, tipo, origem_tipo, origem_id,
                                            plano_conta_id, centro_custo_id, descricao, valor, data_movimento)
    values (new.tenant_id, t.empresa_id, new.conta_bancaria_id, case when v_tipo='ENTRADA' then 'SAIDA' else 'ENTRADA' end,
            tg_table_name||'_estorno', new.id, t.plano_conta_id, t.centro_custo_id, 'Estorno: '||t.descricao, old.valor, now());
    update public.contas_bancarias set saldo_atual = saldo_atual - v_sinal * old.valor where id = new.conta_bancaria_id;
  elsif tg_op = 'UPDATE' and (new.valor <> old.valor or new.conta_bancaria_id <> old.conta_bancaria_id) then
    raise exception 'Para corrigir uma baixa, estorne e lance de novo.';
  end if;

  -- recalcula a situação do título
  execute format('select valor_aberto, valor_baixado from public.%I where id = $1', v_tit_tab) into t using v_tit_id;
  execute format($u$update public.%I set status = case when $1 <= 0 then 'PAGO' when $2 > 0 then 'PARCIAL' else 'ABERTO' end
                    where id = $3 and status <> 'CANCELADO'$u$, v_tit_tab) using t.valor_aberto, t.valor_baixado, v_tit_id;

  perform app.publicar_evento(case when tg_table_name='recebimentos' then 'conta_receber.baixada' else 'conta_pagar.baixada' end,
                              'FINANCEIRO', v_tit_tab, v_tit_id, v_conta.empresa_id, jsonb_build_object('valor', new.valor));
  return new;
end $$;

create trigger tg_baixa after insert or update on public.recebimentos for each row execute function app.tg_baixa();
create trigger tg_baixa after insert or update on public.pagamentos   for each row execute function app.tg_baixa();

-- baixas não são apagadas: estorna-se (estornado_em)
create or replace function app.tg_sem_delete() returns trigger language plpgsql as $$
begin raise exception 'Registro financeiro não pode ser excluído. Use o estorno.'; end $$;
create trigger tg_sem_delete before delete on public.recebimentos for each row execute function app.tg_sem_delete();
create trigger tg_sem_delete before delete on public.pagamentos   for each row execute function app.tg_sem_delete();
create trigger tg_sem_delete before delete on public.movimentacoes_caixa for each row execute function app.tg_sem_delete();

-- saldo inicial entra no saldo atual quando a conta é criada
create or replace function app.tg_saldo_inicial() returns trigger language plpgsql as $$
begin new.saldo_atual := new.saldo_inicial; return new; end $$;
create trigger tg_saldo_inicial before insert on public.contas_bancarias for each row execute function app.tg_saldo_inicial();

-- ---------------------------------------------------------------------
-- Gera parcelas a partir de um documento financeiro
--   select app.gerar_parcelas(<documento_id>, 3, '2026-12-10', 30);
-- ---------------------------------------------------------------------
create or replace function app.gerar_parcelas(p_documento bigint, p_parcelas int, p_primeiro_venc date, p_intervalo_dias int default 30)
returns int language plpgsql security invoker set search_path = public as $$
declare d record; i int; v numeric; resto numeric; tab text;
begin
  select * into d from public.documentos_financeiros where id = p_documento;
  if d.id is null then raise exception 'Documento % não encontrado.', p_documento; end if;
  tab := case when d.tipo = 'RECEITA' then 'contas_receber' else 'contas_pagar' end;
  v := trunc(d.valor_total / p_parcelas, 2); resto := d.valor_total - v * p_parcelas;
  for i in 1..p_parcelas loop
    execute format('insert into public.%I (tenant_id, empresa_id, filial_id, documento_financeiro_id, entidade_id, modulo, descricao,
                    numero_titulo, numero_parcela, total_parcelas, vencimento, valor_original)
                    values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)', tab)
      using d.tenant_id, d.empresa_id, d.filial_id, d.id, d.entidade_id, d.modulo, d.descricao,
            'DF'||d.id, i, p_parcelas, p_primeiro_venc + (i-1) * p_intervalo_dias, v + case when i = 1 then resto else 0 end;
  end loop;
  return p_parcelas;
end $$;

-- ---------------------------------------------------------------------
-- Visões
-- ---------------------------------------------------------------------
create or replace view public.vw_fluxo_caixa with (security_invoker = true) as
select tenant_id, empresa_id, date_trunc('month', data_movimento)::date as mes,
       sum(valor) filter (where tipo = 'ENTRADA') as entradas,
       sum(valor) filter (where tipo = 'SAIDA')   as saidas,
       coalesce(sum(valor) filter (where tipo = 'ENTRADA'),0) - coalesce(sum(valor) filter (where tipo = 'SAIDA'),0) as saldo_mes
  from public.movimentacoes_caixa group by 1,2,3;

create or replace view public.vw_titulos_vencidos with (security_invoker = true) as
select 'RECEBER' as tipo, id, tenant_id, empresa_id, entidade_id, descricao, vencimento, valor_aberto, current_date - vencimento as dias_atraso
  from public.contas_receber where status in ('ABERTO','PARCIAL') and vencimento < current_date and deleted_at is null
union all
select 'PAGAR', id, tenant_id, empresa_id, entidade_id, descricao, vencimento, valor_aberto, current_date - vencimento
  from public.contas_pagar   where status in ('ABERTO','PARCIAL') and vencimento < current_date and deleted_at is null;

-- ---------------------------------------------------------------------
-- Controle, auditoria e RLS
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['contas_bancarias','planos_contas','centros_custo','documentos_financeiros','contas_receber',
                           'contas_pagar','recebimentos','pagamentos','conciliacoes_bancarias'] loop
    execute format('create trigger tg_controle before insert or update on public.%I for each row execute function app.tg_controle()', t);
    execute format('create trigger tg_auditoria after insert or update or delete on public.%I for each row execute function app.tg_auditoria()', t);
  end loop;
  execute 'create trigger tg_tenant before insert on public.movimentacoes_caixa for each row execute function app.tg_tenant()';
end $$;

do $$
declare rec record;
begin
  for rec in select * from (values
      ('contas_bancarias','empresa_id'),('planos_contas','empresa_id'),('centros_custo','empresa_id'),
      ('documentos_financeiros','empresa_id'),('contas_receber','empresa_id'),('contas_pagar','empresa_id'),
      ('movimentacoes_caixa','empresa_id'),('conciliacoes_bancarias','empresa_id')) v(tab,col)
  loop
    execute format('alter table public.%I enable row level security', rec.tab);
    execute format($p$create policy ler on public.%I for select to authenticated
                     using (tenant_id = app.tenant_id() and app.ve_empresa(%I) and app.pode('financeiro.ver', %I))$p$, rec.tab, rec.col, rec.col);
    execute format($p$create policy incluir on public.%I for insert to authenticated
                     with check (coalesce(tenant_id, app.tenant_id()) = app.tenant_id() and app.pode('financeiro.editar', %I))$p$, rec.tab, rec.col);
    execute format($p$create policy alterar on public.%I for update to authenticated
                     using (tenant_id = app.tenant_id() and app.pode('financeiro.editar', %I)) with check (tenant_id = app.tenant_id())$p$, rec.tab, rec.col);
    execute format($p$create policy excluir on public.%I for delete to authenticated
                     using (tenant_id = app.tenant_id() and app.pode('financeiro.excluir', %I))$p$, rec.tab, rec.col);
  end loop;
end $$;

-- baixas: a empresa vem do título
alter table public.recebimentos enable row level security;
alter table public.pagamentos   enable row level security;
create policy ler on public.recebimentos for select to authenticated using (tenant_id = app.tenant_id()
  and exists (select 1 from public.contas_receber c where c.id = conta_receber_id and app.pode('financeiro.ver', c.empresa_id)));
create policy gravar on public.recebimentos for insert to authenticated with check (coalesce(tenant_id, app.tenant_id()) = app.tenant_id()
  and exists (select 1 from public.contas_receber c where c.id = conta_receber_id and app.pode('financeiro.editar', c.empresa_id)));
create policy estornar on public.recebimentos for update to authenticated using (tenant_id = app.tenant_id()
  and exists (select 1 from public.contas_receber c where c.id = conta_receber_id and app.pode('financeiro.aprovar', c.empresa_id)));
create policy ler on public.pagamentos for select to authenticated using (tenant_id = app.tenant_id()
  and exists (select 1 from public.contas_pagar c where c.id = conta_pagar_id and app.pode('financeiro.ver', c.empresa_id)));
create policy gravar on public.pagamentos for insert to authenticated with check (coalesce(tenant_id, app.tenant_id()) = app.tenant_id()
  and exists (select 1 from public.contas_pagar c where c.id = conta_pagar_id and app.pode('financeiro.editar', c.empresa_id)));
create policy estornar on public.pagamentos for update to authenticated using (tenant_id = app.tenant_id()
  and exists (select 1 from public.contas_pagar c where c.id = conta_pagar_id and app.pode('financeiro.aprovar', c.empresa_id)));

alter table public.bancos enable row level security;
create policy ler on public.bancos for select to authenticated using (true);

grant select, insert, update, delete on all tables in schema public to authenticated;
revoke insert, update, delete on public.bancos from authenticated;
revoke insert, update, delete on public.movimentacoes_caixa from authenticated;   -- só a baixa grava o caixa
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema app to authenticated;
revoke execute on function app.instalar(text,text,text,text,text,text) from public, authenticated;

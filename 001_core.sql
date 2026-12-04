-- =====================================================================
-- TAHANA MOBILITY 3.1 · Supabase · Migração 001 – CORE + IAM
-- Base: ERDs revisados V1.2 (ERD 01, 01-A, 16, 20)
-- Execute no SQL Editor do Supabase, nesta ordem: 001, 002, 003.
-- =====================================================================
-- Convenções
--   · PK bigint identity; toda FK declara a tabela de destino.
--   · Multiempresa: tenant_id em toda tabela do tenant; empresa_id/filial_id
--     nas tabelas operacionais (Regra R1). O tenant é preenchido sozinho.
--   · Situações como text + CHECK (listas fechadas); classificações
--     que crescem viram tabela de domínio (Emenda 07).
--   · Login: Supabase Auth (auth.users). Sessões, MFA, SSO, redefinição de
--     senha e bloqueio por tentativas são do próprio Supabase Auth, por isso
--     as tabelas sessoes, mfa_fatores, identidades_externas, tentativas_login
--     e redefinicoes_senha do ERD 16 não são criadas aqui.
--   · Segurança: RLS em todas as tabelas. Cada usuário vê só o seu tenant,
--     as empresas a que tem acesso e grava só onde tem permissão.
-- =====================================================================

create schema if not exists app;
grant usage on schema app to authenticated;

-- ---------------------------------------------------------------------
-- Funções utilitárias
-- ---------------------------------------------------------------------
create or replace function app.tg_controle() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.tenant_id is null then new.tenant_id := app.tenant_id(); end if;
    new.created_at := coalesce(new.created_at, now());
    new.created_by := coalesce(new.created_by, app.usuario_id());
  else
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.tenant_id  := old.tenant_id;            -- tenant nunca muda
    new.updated_at := now();
    new.updated_by := app.usuario_id();
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------
-- TENANTS, EMPRESAS, FILIAIS
-- ---------------------------------------------------------------------
create table public.tenants (
  id          bigint generated always as identity primary key,
  nome        varchar(255) not null,
  subdominio  varchar(100) unique,
  plano       varchar(100),
  status      text not null default 'ATIVO' check (status in ('ATIVO','SUSPENSO','CANCELADO')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz,
  deleted_at  timestamptz
);

create table public.empresas (
  id                 bigint generated always as identity primary key,
  tenant_id          bigint not null references public.tenants(id),
  razao_social       varchar(255) not null,
  nome_fantasia      varchar(255),
  cnpj               varchar(18) not null,
  inscricao_estadual varchar(30),
  inscricao_municipal varchar(30),
  telefone           varchar(30),
  email              varchar(255),
  site               varchar(255),
  status             text not null default 'ATIVA' check (status in ('ATIVA','INATIVA','BLOQUEADA')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index empresas_cnpj_uq on public.empresas (tenant_id, cnpj) where deleted_at is null;

create table public.filiais (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  empresa_id  bigint not null references public.empresas(id),
  codigo      varchar(50) not null,
  nome        varchar(255) not null,
  cidade      varchar(100),
  uf          char(2),
  telefone    varchar(30),
  email       varchar(255),
  status      text not null default 'ATIVA' check (status in ('ATIVA','INATIVA')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index filiais_codigo_uq on public.filiais (empresa_id, codigo) where deleted_at is null;
create index on public.filiais (tenant_id);

-- ---------------------------------------------------------------------
-- ENTIDADES (cadastro único de pessoas e empresas – Emenda 03)
-- ---------------------------------------------------------------------
create table public.entidades (
  id              bigint generated always as identity primary key,
  tenant_id       bigint not null references public.tenants(id),
  tipo_pessoa     text not null check (tipo_pessoa in ('PF','PJ')),
  nome            varchar(255) not null,
  nome_fantasia   varchar(255),
  documento       varchar(20),                   -- CPF/CNPJ só dígitos
  rg_ie           varchar(30),
  data_nascimento date,
  email           varchar(255),
  telefone        varchar(30),
  whatsapp        varchar(30),
  observacoes     text,
  status          text not null default 'ATIVA' check (status in ('ATIVA','INATIVA','BLOQUEADA')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz,
  constraint entidades_documento_digitos check (documento is null or documento ~ '^[0-9]{11}$|^[0-9]{14}$')
);
create unique index entidades_doc_uq on public.entidades (tenant_id, documento) where documento is not null and deleted_at is null;
create index on public.entidades (tenant_id, nome);

create table public.papeis_entidade (               -- domínio global
  id     bigint generated always as identity primary key,
  codigo varchar(30) not null unique,
  nome   varchar(100) not null
);

create table public.entidades_papeis (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  entidade_id bigint not null references public.entidades(id) on delete cascade,
  papel_id    bigint not null references public.papeis_entidade(id),
  empresa_id  bigint references public.empresas(id),
  inicio      date not null default current_date,
  fim         date,
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint
);
create unique index entidades_papeis_uq on public.entidades_papeis (entidade_id, papel_id, coalesce(empresa_id,0));

create table public.enderecos (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  entidade_id bigint references public.entidades(id) on delete cascade,
  filial_id   bigint references public.filiais(id) on delete cascade,
  tipo        text not null default 'PRINCIPAL' check (tipo in ('PRINCIPAL','COBRANCA','ENTREGA','COMERCIAL','RESIDENCIAL')),
  cep         varchar(10),
  logradouro  varchar(255) not null,
  numero      varchar(50),
  complemento varchar(255),
  bairro      varchar(100),
  cidade      varchar(100) not null,
  uf          char(2) not null,
  codigo_ibge varchar(7),
  latitude    numeric(10,7),
  longitude   numeric(10,7),
  principal   boolean not null default false,
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz,
  constraint enderecos_dono check (entidade_id is not null or filial_id is not null)
);
create index on public.enderecos (entidade_id);

create table public.clientes (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  entidade_id bigint not null references public.entidades(id),
  empresa_id  bigint references public.empresas(id),      -- NULL = cliente de todo o grupo
  segmento    text not null default 'PESSOA_FISICA' check (segmento in ('PESSOA_FISICA','EMPRESA','FROTISTA','SEGURADORA','PARCEIRO')),
  limite_credito numeric(15,2),
  observacoes text,
  status      text not null default 'ATIVO' check (status in ('ATIVO','INATIVO','BLOQUEADO')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index clientes_entidade_uq on public.clientes (tenant_id, entidade_id) where deleted_at is null;

create table public.categorias_fornecedor (
  id        bigint generated always as identity primary key,
  tenant_id bigint not null references public.tenants(id),
  nome      varchar(100) not null,
  ativo     boolean not null default true,
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint
);
create unique index on public.categorias_fornecedor (tenant_id, nome);

create table public.fornecedores (
  id                      bigint generated always as identity primary key,
  tenant_id               bigint not null references public.tenants(id),
  empresa_id              bigint references public.empresas(id),
  entidade_id             bigint not null references public.entidades(id),
  categoria_fornecedor_id bigint references public.categorias_fornecedor(id),
  codigo                  varchar(50),
  prazo_medio_entrega     int,
  condicao_pagamento      varchar(100),
  observacoes             text,
  status                  text not null default 'ATIVO' check (status in ('ATIVO','INATIVO','BLOQUEADO')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index fornecedores_entidade_uq on public.fornecedores (tenant_id, entidade_id) where deleted_at is null;

-- ---------------------------------------------------------------------
-- IAM (ERD 16 sobre o Supabase Auth)
-- ---------------------------------------------------------------------
create table public.usuarios (
  id               bigint generated always as identity primary key,
  auth_user_id     uuid not null unique references auth.users(id) on delete cascade,
  tenant_id        bigint not null references public.tenants(id),
  empresa_id       bigint references public.empresas(id),      -- empresa padrão
  filial_id        bigint references public.filiais(id),
  entidade_id      bigint references public.entidades(id),     -- obrigatório p/ CLIENTE e PARCEIRO
  tipo_usuario     text not null default 'INTERNO' check (tipo_usuario in ('INTERNO','CLIENTE','PARCEIRO','SISTEMA')),
  nome             varchar(255) not null,
  email            varchar(255) not null,
  telefone         varchar(30),
  ultimo_login     timestamptz,
  status           text not null default 'ATIVO' check (status in ('CONVIDADO','ATIVO','INATIVO','BLOQUEADO')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz,
  constraint usuarios_externo_entidade check (tipo_usuario in ('INTERNO','SISTEMA') or entidade_id is not null)
);
create unique index usuarios_email_uq on public.usuarios (tenant_id, lower(email)) where deleted_at is null;

create table public.colaboradores (
  id                bigint generated always as identity primary key,
  tenant_id         bigint not null references public.tenants(id),
  empresa_id        bigint not null references public.empresas(id),
  filial_id         bigint references public.filiais(id),
  entidade_id       bigint not null references public.entidades(id),
  usuario_id        bigint references public.usuarios(id),       -- opcional: quem não usa o sistema
  matricula         varchar(50),
  cargo             varchar(100),
  tipo_vinculo      text not null default 'CLT' check (tipo_vinculo in ('CLT','PJ','TERCEIRO','ESTAGIO','AUTONOMO')),
  data_admissao     date,
  data_desligamento date,
  status            text not null default 'ATIVO' check (status in ('ATIVO','AFASTADO','DESLIGADO')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index on public.colaboradores (empresa_id, matricula) where matricula is not null and deleted_at is null;
create unique index on public.colaboradores (usuario_id) where usuario_id is not null and deleted_at is null;

create table public.permissions (                    -- catálogo global
  id        bigint generated always as identity primary key,
  codigo    varchar(150) not null unique,               -- ex.: financeiro.editar
  modulo    varchar(50)  not null,
  acao      text not null check (acao in ('VER','EDITAR','EXCLUIR','APROVAR','EXPORTAR','ADMIN')),
  descricao text
);

create table public.roles (
  id           bigint generated always as identity primary key,
  tenant_id    bigint not null references public.tenants(id),
  nome         varchar(100) not null,
  descricao    text,
  tipo_usuario text not null default 'INTERNO' check (tipo_usuario in ('INTERNO','CLIENTE','PARCEIRO')),
  sistema      boolean not null default false,          -- perfil padrão: não pode ser excluído
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz
);
create unique index roles_nome_uq on public.roles (tenant_id, nome) where deleted_at is null;

create table public.role_permissions (
  id            bigint generated always as identity primary key,
  tenant_id     bigint not null references public.tenants(id),
  role_id       bigint not null references public.roles(id) on delete cascade,
  permission_id bigint not null references public.permissions(id),
  created_at    timestamptz not null default now(),
  unique (role_id, permission_id)
);

create table public.usuarios_roles (
  id         bigint generated always as identity primary key,
  tenant_id  bigint not null references public.tenants(id),
  usuario_id bigint not null references public.usuarios(id) on delete cascade,
  role_id    bigint not null references public.roles(id),
  empresa_id bigint references public.empresas(id),          -- NULL = todas as empresas do tenant
  filial_id  bigint references public.filiais(id),
  valido_ate timestamptz,
  created_at timestamptz not null default now(),
  created_by bigint
);
create unique index usuarios_roles_uq on public.usuarios_roles (usuario_id, role_id, coalesce(empresa_id,0), coalesce(filial_id,0));

create table public.tokens_api (
  id                bigint generated always as identity primary key,
  tenant_id         bigint not null references public.tenants(id),
  nome              varchar(100) not null,
  usuario_id        bigint references public.usuarios(id),
  token_hash        char(64) not null unique,
  escopos           jsonb not null default '[]',
  limite_por_minuto int,
  expira_em         timestamptz,
  ultimo_uso        timestamptz,
  revogado_em       timestamptz,
  created_at        timestamptz not null default now(),
  created_by        bigint
);

create table public.acessos_externos (
  id                 bigint generated always as identity primary key,
  tenant_id          bigint not null references public.tenants(id),
  usuario_id         bigint not null references public.usuarios(id) on delete cascade,
  entidade_id        bigint not null references public.entidades(id),
  canal              text not null check (canal in ('PORTAL','APP')),
  perfil_app_id      bigint references public.roles(id),
  convite_enviado_em timestamptz,
  primeiro_acesso_em timestamptz,
  status             text not null default 'CONVIDADO' check (status in ('CONVIDADO','ATIVO','BLOQUEADO','REVOGADO')),
  created_at timestamptz not null default now(), created_by bigint,
  updated_at timestamptz, updated_by bigint, deleted_at timestamptz,
  unique (usuario_id, canal)
);

create table public.delegacoes_acesso (
  id                 bigint generated always as identity primary key,
  tenant_id          bigint not null references public.tenants(id),
  usuario_origem_id  bigint not null references public.usuarios(id),
  usuario_destino_id bigint not null references public.usuarios(id),
  role_id            bigint not null references public.roles(id),
  empresa_id         bigint references public.empresas(id),
  inicio             timestamptz not null,
  fim                timestamptz not null,
  motivo             varchar(255),
  aprovado_por       bigint references public.usuarios(id),
  created_at         timestamptz not null default now(),
  created_by         bigint,
  check (fim > inicio)
);

-- FKs de controle (criadas aqui porque usuarios só existe agora)
do $$
declare t text;
begin
  foreach t in array array['empresas','filiais','entidades','entidades_papeis','enderecos','clientes','categorias_fornecedor',
                           'fornecedores','usuarios','colaboradores','roles','acessos_externos'] loop
    execute format('alter table public.%I add foreign key (created_by) references public.usuarios(id)', t);
    execute format('alter table public.%I add foreign key (updated_by) references public.usuarios(id)', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- Funções de contexto e permissão (usadas pelo RLS)
-- ---------------------------------------------------------------------
create or replace function app.usuario_id() returns bigint
language sql stable security definer set search_path = public as $$
  select id from public.usuarios
   where auth_user_id = auth.uid() and status = 'ATIVO' and deleted_at is null
$$;

create or replace function app.tenant_id() returns bigint
language sql stable security definer set search_path = public as $$
  select tenant_id from public.usuarios
   where auth_user_id = auth.uid() and status = 'ATIVO' and deleted_at is null
$$;

-- perfis válidos agora (próprios + delegados)
create or replace function app.meus_perfis() returns table (role_id bigint, empresa_id bigint)
language sql stable security definer set search_path = public as $$
  select ur.role_id, ur.empresa_id from public.usuarios_roles ur
   where ur.usuario_id = app.usuario_id() and (ur.valido_ate is null or ur.valido_ate > now())
  union
  select d.role_id, d.empresa_id from public.delegacoes_acesso d
   where d.usuario_destino_id = app.usuario_id() and now() between d.inicio and d.fim and d.aprovado_por is not null
$$;

create or replace function app.e_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from app.meus_perfis() p
                   join public.role_permissions rp on rp.role_id = p.role_id
                   join public.permissions pe on pe.id = rp.permission_id
                  where pe.codigo = 'admin.total')
$$;

-- tem a permissão (ex.: 'financeiro.editar') para a empresa informada (ou em alguma, se NULL)
create or replace function app.pode(p_codigo text, p_empresa bigint default null) returns boolean
language sql stable security definer set search_path = public as $$
  select app.e_admin() or exists (
    select 1 from app.meus_perfis() p
      join public.role_permissions rp on rp.role_id = p.role_id
      join public.permissions pe on pe.id = rp.permission_id
     where pe.codigo = p_codigo
       and (p.empresa_id is null or p_empresa is null or p.empresa_id = p_empresa))
$$;

-- pode ver a empresa (tem qualquer perfil nela ou em todo o tenant)
create or replace function app.ve_empresa(p_empresa bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select p_empresa is null or app.e_admin()
      or exists (select 1 from app.meus_perfis() p where p.empresa_id is null or p.empresa_id = p_empresa)
$$;

grant execute on all functions in schema app to authenticated;

-- ---------------------------------------------------------------------
-- VEÍCULOS
-- ---------------------------------------------------------------------
create table public.veiculos (
  id             bigint generated always as identity primary key,
  tenant_id      bigint not null references public.tenants(id),
  placa          varchar(10),
  chassi         varchar(17),
  renavam        varchar(11),
  marca          varchar(100) not null,
  modelo         varchar(100) not null,
  versao         varchar(150),
  ano_fabricacao smallint,
  ano_modelo     smallint,
  cor            varchar(50),
  combustivel    varchar(50),
  cambio         varchar(50),
  quilometragem  int check (quilometragem >= 0),
  codigo_fipe    varchar(20),
  observacoes    text,
  foto_documento_id bigint,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create unique index veiculos_placa_uq  on public.veiculos (tenant_id, upper(placa))  where placa  is not null and deleted_at is null;
create unique index veiculos_chassi_uq on public.veiculos (tenant_id, upper(chassi)) where chassi is not null and deleted_at is null;

create table public.veiculos_proprietarios (
  id          bigint generated always as identity primary key,
  tenant_id   bigint not null references public.tenants(id),
  veiculo_id  bigint not null references public.veiculos(id) on delete cascade,
  entidade_id bigint not null references public.entidades(id),
  vinculo     text not null check (vinculo in ('PROPRIETARIO','CONDUTOR_PRINCIPAL','LOCATARIO')),
  inicio      date not null default current_date,
  fim         date,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id)
);
create index on public.veiculos_proprietarios (veiculo_id, fim);

-- ---------------------------------------------------------------------
-- DOMÍNIOS (tenant_id NULL = padrão do sistema)
-- ---------------------------------------------------------------------
create table public.tipos_documento (
  id             bigint generated always as identity primary key,
  tenant_id      bigint references public.tenants(id),
  codigo         varchar(50) not null,
  nome           varchar(100) not null,
  modulo         varchar(50),
  exige_validade boolean not null default false
);
create unique index on public.tipos_documento (coalesce(tenant_id,0), codigo);

create table public.formas_pagamento (
  id                     bigint generated always as identity primary key,
  tenant_id              bigint references public.tenants(id),
  codigo                 varchar(30) not null,
  nome                   varchar(100) not null,
  prazo_compensacao_dias int not null default 0,
  ativo                  boolean not null default true
);
create unique index on public.formas_pagamento (coalesce(tenant_id,0), codigo);

-- ---------------------------------------------------------------------
-- DOCUMENTOS (arquivos no Supabase Storage, bucket "documentos")
-- ---------------------------------------------------------------------
create table public.documentos (
  id                bigint generated always as identity primary key,
  tenant_id         bigint not null references public.tenants(id),
  empresa_id        bigint references public.empresas(id),
  filial_id         bigint references public.filiais(id),
  tipo_documento_id bigint references public.tipos_documento(id),
  origem_tipo       varchar(100),              -- tabela de origem (ex.: clientes)
  origem_id         bigint,
  nome              varchar(255) not null,
  storage_path      varchar(500) not null,     -- caminho no bucket
  mime_type         varchar(100),
  tamanho_bytes     bigint,
  validade          date,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz
);
create index on public.documentos (origem_tipo, origem_id);
alter table public.veiculos add foreign key (foto_documento_id) references public.documentos(id);

-- ---------------------------------------------------------------------
-- AGENDA
-- ---------------------------------------------------------------------
create table public.agendamentos (
  id             bigint generated always as identity primary key,
  tenant_id      bigint not null references public.tenants(id),
  empresa_id     bigint not null references public.empresas(id),
  filial_id      bigint references public.filiais(id),
  modulo         varchar(50) not null,                 -- RENT, AUTO_CENTER, CARE...
  cliente_id     bigint references public.clientes(id),
  responsavel_id bigint references public.usuarios(id),
  colaborador_id bigint references public.colaboradores(id),
  origem_tipo    varchar(100),
  origem_id      bigint,
  titulo         varchar(255) not null,
  descricao      text,
  inicio         timestamptz not null,
  fim            timestamptz,
  status         text not null default 'AGENDADO' check (status in ('AGENDADO','CONFIRMADO','REALIZADO','CANCELADO','FALTOU')),
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id), deleted_at timestamptz,
  check (fim is null or fim >= inicio)
);
create index on public.agendamentos (tenant_id, empresa_id, inicio);

-- ---------------------------------------------------------------------
-- CONFIGURAÇÕES
-- ---------------------------------------------------------------------
create table public.configuracoes (
  id         bigint generated always as identity primary key,
  tenant_id  bigint not null references public.tenants(id),
  empresa_id bigint references public.empresas(id),
  filial_id  bigint references public.filiais(id),
  chave      varchar(150) not null,
  valor      text,
  created_at timestamptz not null default now(), created_by bigint references public.usuarios(id),
  updated_at timestamptz, updated_by bigint references public.usuarios(id)
);
create unique index on public.configuracoes (tenant_id, coalesce(empresa_id,0), coalesce(filial_id,0), chave);

-- ---------------------------------------------------------------------
-- EVENTOS CORPORATIVOS e AUDITORIA (somente inserção)
-- ---------------------------------------------------------------------
create table public.eventos_corporativos (
  id            bigint generated always as identity primary key,
  tenant_id     bigint not null references public.tenants(id),
  empresa_id    bigint references public.empresas(id),
  filial_id     bigint references public.filiais(id),
  evento_tipo   varchar(100) not null,        -- ex.: conta_receber.baixada
  modulo        varchar(50)  not null,
  origem_tipo   varchar(100) not null,
  origem_id     bigint not null,
  usuario_id    bigint references public.usuarios(id),
  correlacao_id uuid,
  payload       jsonb not null default '{}',
  data_evento   timestamptz not null default now()
);
create index on public.eventos_corporativos (tenant_id, evento_tipo, data_evento);
create index on public.eventos_corporativos (origem_tipo, origem_id);

create table public.auditorias (
  id               bigint generated always as identity primary key,
  tenant_id        bigint references public.tenants(id),
  empresa_id       bigint,
  usuario_id       bigint references public.usuarios(id),
  tabela           varchar(100) not null,
  registro_id      bigint not null,
  acao             text not null check (acao in ('INSERT','UPDATE','DELETE')),
  dados_anteriores jsonb,
  dados_novos      jsonb,
  created_at       timestamptz not null default now()
);
create index on public.auditorias (tenant_id, tabela, registro_id);
create index on public.auditorias (tenant_id, created_at);

create or replace function app.tg_auditoria() returns trigger
language plpgsql security definer set search_path = public as $$
declare r jsonb := to_jsonb(coalesce(new, old));
begin
  insert into public.auditorias (tenant_id, empresa_id, usuario_id, tabela, registro_id, acao, dados_anteriores, dados_novos)
  values ((r->>'tenant_id')::bigint, (r->>'empresa_id')::bigint, app.usuario_id(), tg_table_name, (r->>'id')::bigint, tg_op,
          case when tg_op <> 'INSERT' then to_jsonb(old) end,
          case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;

create or replace function app.publicar_evento(p_tipo text, p_modulo text, p_origem_tipo text, p_origem_id bigint,
                                               p_empresa bigint default null, p_payload jsonb default '{}')
returns void language sql security definer set search_path = public as $$
  insert into public.eventos_corporativos (tenant_id, empresa_id, evento_tipo, modulo, origem_tipo, origem_id, usuario_id, payload)
  values (app.tenant_id(), p_empresa, p_tipo, p_modulo, p_origem_tipo, p_origem_id, app.usuario_id(), p_payload)
$$;

-- ---------------------------------------------------------------------
-- Gatilhos de controle e auditoria
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['empresas','filiais','entidades','entidades_papeis','enderecos','clientes','categorias_fornecedor',
                           'fornecedores','usuarios','colaboradores','roles','acessos_externos','veiculos',
                           'veiculos_proprietarios','documentos','agendamentos','configuracoes'] loop
    execute format('create trigger tg_controle before insert or update on public.%I for each row execute function app.tg_controle()', t);
  end loop;
  foreach t in array array['empresas','filiais','entidades','clientes','fornecedores','usuarios','colaboradores','roles',
                           'role_permissions','usuarios_roles','delegacoes_acesso','tokens_api','veiculos','documentos','agendamentos','configuracoes'] loop
    execute format('create trigger tg_auditoria after insert or update or delete on public.%I for each row execute function app.tg_auditoria()', t);
  end loop;
end $$;

-- tabelas com tenant_id mas sem colunas de controle completas: só preenche o tenant
create or replace function app.tg_tenant() returns trigger language plpgsql as $$
begin
  if new.tenant_id is null then new.tenant_id := app.tenant_id(); end if;
  return new;
end $$;
do $$
declare t text;
begin
  foreach t in array array['role_permissions','usuarios_roles','tokens_api','delegacoes_acesso'] loop
    execute format('create trigger tg_tenant before insert on public.%I for each row execute function app.tg_tenant()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------
-- Leitura: mesmo tenant + empresa permitida. Escrita: permissão do módulo.
do $$
declare
  rec record;
begin
  for rec in select * from (values
      -- tabela, coluna de empresa (ou NULL), permissão de escrita
      ('empresas',            'id',         'core.admin'),
      ('filiais',             'empresa_id', 'core.admin'),
      ('entidades',           null,         'core.editar'),
      ('entidades_papeis',    'empresa_id', 'core.editar'),
      ('enderecos',           null,         'core.editar'),
      ('clientes',            'empresa_id', 'core.editar'),
      ('categorias_fornecedor', null,       'core.editar'),
      ('fornecedores',        'empresa_id', 'core.editar'),
      ('colaboradores',       'empresa_id', 'core.editar'),
      ('veiculos',            null,         'core.editar'),
      ('veiculos_proprietarios', null,      'core.editar'),
      ('documentos',          'empresa_id', 'core.editar'),
      ('agendamentos',        'empresa_id', 'agenda.editar'),
      ('configuracoes',       'empresa_id', 'core.admin'),
      ('usuarios',            'empresa_id', 'core.admin'),
      ('roles',               null,         'core.admin'),
      ('role_permissions',    null,         'core.admin'),
      ('usuarios_roles',      'empresa_id', 'core.admin'),
      ('delegacoes_acesso',   'empresa_id', 'core.admin'),
      ('tokens_api',          null,         'core.admin'),
      ('acessos_externos',    null,         'core.admin')
    ) v(tab, col_emp, perm)
  loop
    execute format('alter table public.%I enable row level security', rec.tab);
    execute format($p$create policy ler on public.%I for select to authenticated
                     using (tenant_id = app.tenant_id() %s)$p$,
                   rec.tab, case when rec.col_emp is null then '' else format('and app.ve_empresa(%I)', rec.col_emp) end);
    execute format($p$create policy incluir on public.%I for insert to authenticated
                     with check (coalesce(tenant_id, app.tenant_id()) = app.tenant_id() and app.pode(%L, %s))$p$,
                   rec.tab, rec.perm, coalesce(quote_ident(rec.col_emp), 'null'));
    execute format($p$create policy alterar on public.%I for update to authenticated
                     using (tenant_id = app.tenant_id() and app.pode(%L, %s))
                     with check (tenant_id = app.tenant_id())$p$,
                   rec.tab, rec.perm, coalesce(quote_ident(rec.col_emp), 'null'));
    execute format($p$create policy excluir on public.%I for delete to authenticated
                     using (tenant_id = app.tenant_id() and app.pode(%L, %s))$p$,
                   rec.tab, replace(rec.perm, '.editar', '.excluir'), coalesce(quote_ident(rec.col_emp), 'null'));
  end loop;
end $$;

-- usuário sempre lê o próprio cadastro
create policy ler_proprio on public.usuarios for select to authenticated using (auth_user_id = auth.uid());

-- tenants: lê só o próprio
alter table public.tenants enable row level security;
create policy ler on public.tenants for select to authenticated using (id = app.tenant_id());

-- domínios globais: leitura para todos os autenticados
alter table public.papeis_entidade  enable row level security;
alter table public.permissions      enable row level security;
create policy ler on public.papeis_entidade for select to authenticated using (true);
create policy ler on public.permissions     for select to authenticated using (true);
alter table public.tipos_documento  enable row level security;
alter table public.formas_pagamento enable row level security;
create policy ler on public.tipos_documento  for select to authenticated using (tenant_id is null or tenant_id = app.tenant_id());
create policy ler on public.formas_pagamento for select to authenticated using (tenant_id is null or tenant_id = app.tenant_id());
create policy gravar on public.tipos_documento  for all to authenticated using (tenant_id = app.tenant_id() and app.pode('core.admin')) with check (tenant_id = app.tenant_id());
create policy gravar on public.formas_pagamento for all to authenticated using (tenant_id = app.tenant_id() and app.pode('core.admin')) with check (tenant_id = app.tenant_id());

-- eventos e auditoria: leitura conforme permissão, gravação só pelo sistema (funções security definer)
alter table public.eventos_corporativos enable row level security;
alter table public.auditorias           enable row level security;
create policy ler on public.eventos_corporativos for select to authenticated using (tenant_id = app.tenant_id() and app.ve_empresa(empresa_id));
create policy ler on public.auditorias           for select to authenticated using (tenant_id = app.tenant_id() and app.pode('auditoria.ver'));

grant select, insert, update, delete on all tables in schema public to authenticated;
revoke insert, update, delete on public.eventos_corporativos, public.auditorias, public.tenants,
                                 public.papeis_entidade, public.permissions from authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- ---------------------------------------------------------------------
-- Instalação: cria o tenant, a primeira empresa/filial e o administrador
-- Uso (SQL Editor, depois de criar o usuário em Authentication > Users):
--   select app.instalar('Grupo TAHANA', 'Tahana Mobility Ltda', '00000000000100',
--                       'Matriz Itajaí', 'admin@tahana.com.br', 'Administrador');
-- ---------------------------------------------------------------------
create or replace function app.instalar(p_tenant text, p_razao text, p_cnpj text, p_filial text,
                                        p_email_admin text, p_nome_admin text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_tenant bigint; v_emp bigint; v_auth uuid; v_usr bigint; v_role bigint; v_ger bigint; v_con bigint;
begin
  select id into v_auth from auth.users where lower(email) = lower(p_email_admin);
  if v_auth is null then raise exception 'Crie antes o usuário % em Authentication > Users.', p_email_admin; end if;
  if exists (select 1 from public.usuarios where auth_user_id = v_auth) then raise exception 'Este usuário já está instalado.'; end if;

  insert into public.tenants (nome) values (p_tenant) returning id into v_tenant;
  insert into public.empresas (tenant_id, razao_social, cnpj) values (v_tenant, p_razao, p_cnpj) returning id into v_emp;
  insert into public.filiais (tenant_id, empresa_id, codigo, nome) values (v_tenant, v_emp, '001', p_filial);
  insert into public.usuarios (auth_user_id, tenant_id, empresa_id, nome, email)
       values (v_auth, v_tenant, v_emp, p_nome_admin, p_email_admin) returning id into v_usr;

  insert into public.roles (tenant_id, nome, descricao, sistema) values
    (v_tenant, 'Administrador', 'Acesso total', true) returning id into v_role;
  insert into public.roles (tenant_id, nome, descricao, sistema) values
    (v_tenant, 'Gerente', 'Edita todos os módulos, sem administração', true) returning id into v_ger;
  insert into public.roles (tenant_id, nome, descricao, sistema) values
    (v_tenant, 'Consulta', 'Somente visualização', true) returning id into v_con;

  insert into public.role_permissions (tenant_id, role_id, permission_id)
    select v_tenant, v_role, id from public.permissions where codigo = 'admin.total';
  insert into public.role_permissions (tenant_id, role_id, permission_id)
    select v_tenant, v_ger, id from public.permissions where acao in ('VER','EDITAR','EXPORTAR','APROVAR') and modulo <> 'admin';
  insert into public.role_permissions (tenant_id, role_id, permission_id)
    select v_tenant, v_con, id from public.permissions where acao = 'VER';

  insert into public.usuarios_roles (tenant_id, usuario_id, role_id) values (v_tenant, v_usr, v_role);
  return v_tenant;
end $$;
revoke execute on function app.instalar(text,text,text,text,text,text) from public, authenticated;

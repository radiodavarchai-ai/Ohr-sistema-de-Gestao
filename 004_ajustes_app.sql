-- =====================================================================
-- TAHANA MOBILITY 3.1 · Supabase · Migração 004 – AJUSTES PARA AS TELAS
-- Rode depois da 003. Acrescenta colunas que as telas usam.
-- =====================================================================
alter table public.entidades add column if not exists cidade varchar(100);
alter table public.entidades add column if not exists uf char(2);

alter table public.veiculos add column if not exists origem text not null default 'CLIENTE'
  check (origem in ('CLIENTE','FROTA','ESTOQUE_SEMINOVOS'));

alter table public.agendamentos add column if not exists responsavel_nome varchar(100);

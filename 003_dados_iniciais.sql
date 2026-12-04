-- =====================================================================
-- TAHANA MOBILITY 3.1 · Supabase · Migração 003 – DADOS INICIAIS
-- Catálogos globais: permissões, papéis, formas de pagamento, tipos de
-- documento e bancos. Pode rodar de novo sem duplicar.
-- =====================================================================

insert into public.permissions (codigo, modulo, acao, descricao)
select m||'.'||lower(a), m, a, initcap(a)||' – '||m
  from unnest(array['core','agenda','crm','posvenda','documentos','fiscal','financeiro','frota','contratos','marketplace',
                    'rent','log','auto_center','funilaria','resgate','seminovos','parts','bike','care','bi','ia','auditoria']) m
 cross join unnest(array['VER','EDITAR','EXCLUIR','APROVAR','EXPORTAR']) a
on conflict (codigo) do nothing;
insert into public.permissions (codigo, modulo, acao, descricao) values
  ('core.admin',  'core',  'ADMIN', 'Usuários, perfis, empresas e configurações'),
  ('admin.total', 'admin', 'ADMIN', 'Acesso total ao tenant')
on conflict (codigo) do nothing;

insert into public.papeis_entidade (codigo, nome) values
  ('CLIENTE','Cliente'),('FORNECEDOR','Fornecedor'),('PARCEIRO','Parceiro'),('PRESTADOR','Prestador de serviço'),
  ('SEGURADORA','Seguradora'),('COLABORADOR','Colaborador'),('CONDUTOR','Condutor')
on conflict (codigo) do nothing;

insert into public.formas_pagamento (tenant_id, codigo, nome, prazo_compensacao_dias)
select null, v.c, v.n, v.d from (values
  ('PIX','Pix',0),('BOLETO','Boleto',1),('CARTAO_CREDITO','Cartão de crédito',30),('CARTAO_DEBITO','Cartão de débito',1),
  ('TED','Transferência (TED)',0),('DINHEIRO','Dinheiro',0),('DEBITO_AUTOMATICO','Débito automático',0),('FINANCIAMENTO','Financiamento',30)) v(c,n,d)
where not exists (select 1 from public.formas_pagamento f where f.tenant_id is null and f.codigo = v.c);

insert into public.tipos_documento (tenant_id, codigo, nome, modulo, exige_validade)
select null, v.c, v.n, v.m, v.e from (values
  ('CONTRATO','Contrato',null,false),('FOTO','Foto',null,false),('VIDEO','Vídeo',null,false),('VISTORIA','Vistoria',null,false),
  ('GARANTIA','Termo de garantia',null,false),('NOTA_FISCAL','Nota fiscal','FISCAL',false),('CNH','CNH','FROTA',true),
  ('CRLV','CRLV','FROTA',true),('APOLICE','Apólice de seguro','FROTA',true),('LAUDO','Laudo',null,false),('ANEXO','Outro anexo',null,false)) v(c,n,m,e)
where not exists (select 1 from public.tipos_documento t where t.tenant_id is null and t.codigo = v.c);

insert into public.bancos (codigo, nome) values
  ('001','Banco do Brasil'),('033','Santander'),('041','Banrisul'),('077','Inter'),('104','Caixa Econômica Federal'),
  ('136','Unicred'),('237','Bradesco'),('260','Nu Pagamentos (Nubank)'),('336','C6 Bank'),('341','Itaú Unibanco'),
  ('748','Sicredi'),('756','Sicoob')
on conflict (codigo) do nothing;

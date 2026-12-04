# Tahana Mobility no Supabase – Fase 1 (Core + Financeiro)

## Como instalar

1. Em **supabase.com**, crie um projeto novo (região: South America – São Paulo).
2. Em **Authentication › Users › Add user**, crie o usuário administrador (e-mail e senha).
3. Em **SQL Editor**, abra uma consulta nova e rode **um arquivo por vez, nesta ordem**:
   - `001_core.sql`
   - `002_financeiro.sql`
   - `003_dados_iniciais.sql`
   - `004_ajustes_app.sql` (colunas usadas pelas telas)
4. Ainda no SQL Editor, rode a instalação, trocando os dados pelos seus:

   ```sql
   select app.instalar('Grupo TAHANA', 'Tahana Mobility Ltda', '00000000000100',
                       'Matriz Itajaí', 'admin@tahana.com.br', 'Administrador');
   ```

   O CNPJ vai só com números. O e-mail precisa ser o mesmo do passo 2.

5. Em **Storage**, crie um bucket privado chamado `documentos` (para fotos, contratos e anexos).

Pronto: o banco tem 39 tabelas, todas com segurança por linha (RLS) ligada.

## Criar outros usuários

1. **Authentication › Users › Add user** (e-mail e senha da pessoa).
2. No SQL Editor, troque o e-mail, o nome e o perfil (`Administrador`, `Gerente` ou `Consulta`):

```sql
insert into public.usuarios (auth_user_id, tenant_id, empresa_id, nome, email)
select id, 1, 1, 'Nome da Pessoa', email from auth.users where email = 'pessoa@tahana.com.br';

insert into public.usuarios_roles (tenant_id, usuario_id, role_id)
select 1, u.id, r.id from public.usuarios u, public.roles r
 where u.email = 'pessoa@tahana.com.br' and r.nome = 'Gerente' and r.tenant_id = 1;
```

Para o perfil valer só numa empresa, acrescente `empresa_id` no segundo insert.

## Recuperação de senha

Em **Authentication › URL Configuration**, coloque em *Site URL* o endereço onde o sistema fica publicado (por exemplo o do GitHub Pages). É para lá que o link de "Esqueci minha senha" leva.

## O que vem criado

- **Core:** tenants, empresas, filiais, entidades (cadastro único de pessoas e empresas), papéis, endereços, clientes, fornecedores, colaboradores, veículos e proprietários, documentos, agenda, configurações.
- **Acesso:** usuários ligados ao login do Supabase, perfis (Administrador, Gerente, Consulta), 112 permissões por módulo, perfil por empresa, delegação temporária, tokens de API e acesso ao Portal/App.
- **Financeiro:** contas bancárias, plano de contas, centros de custo, documentos financeiros, contas a receber e a pagar, recebimentos, pagamentos, caixa, conciliação, visões de fluxo de caixa e de títulos vencidos.
- **Registro automático:** toda inclusão, alteração e exclusão vai para `auditorias`, e as baixas publicam eventos em `eventos_corporativos`.

## Regras que o banco garante sozinho

- Cada usuário só enxerga o próprio grupo (tenant) e as empresas em que tem perfil.
- Só grava quem tem permissão no módulo (ex.: `financeiro.editar`); estornar exige `financeiro.aprovar`.
- Ao lançar um recebimento ou pagamento: o título é baixado (aberto → parcial → pago), o caixa recebe o lançamento e o saldo da conta é atualizado.
- Não aceita receber mais que o saldo em aberto. Baixa não se apaga: estorna-se (`estornado_em`), e o estorno desfaz título, caixa e saldo.
- Placa, chassi, CPF/CNPJ e e-mail não se repetem dentro do grupo.
- Para gerar parcelas: `select app.gerar_parcelas(<id do documento financeiro>, 3, '2026-12-10', 30);`

## O que o Supabase Auth já cobre

Login, sessões, recuperação de senha, MFA, login com Google/Microsoft e bloqueio por tentativas são configurados no painel em **Authentication**, sem tabelas próprias.

## Próximas migrações

- **004:** CRM e Pós-Venda (garantias e chamados).
- **005:** Frota e Contratos.
- **006:** a primeira unidade em uso real.

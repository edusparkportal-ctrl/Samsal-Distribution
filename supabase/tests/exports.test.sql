-- =====================================================================
-- Data exports test suite. Run AFTER all migrations on a scratch database:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/rls.test.sql
-- Needs a Postgres where roles anon/authenticated exist and auth.uid() reads
-- request.jwt.claim.sub (true on Supabase). Creates and removes test rows
-- inside the schema "tst"; do NOT run against production data.
-- =====================================================================
drop schema if exists tst cascade;
create schema tst;
create table tst.results (n serial, passed boolean, label text, detail text);
grant usage on schema tst to public;
grant all on tst.results to public;
grant usage on sequence tst.results_n_seq to public;

create function tst.admin() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '', false); end $$;
create function tst.anon() returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '', false); set role anon; end $$;
-- as_user = a signed-in user whose session passed MFA just now (aal2); as_user_aal1 = password only.
create function tst.as_user(u uuid) returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claim.sub', u::text, false);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated', 'aal', 'aal2', 'amr', jsonb_build_array(jsonb_build_object('method', 'totp', 'timestamp', extract(epoch from now())::bigint)))::text, false); set role authenticated; end $$;
create function tst.as_user_aal1(u uuid) returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claim.sub', u::text, false);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated', 'aal', 'aal1', 'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', extract(epoch from now())::bigint)))::text, false); set role authenticated; end $$;
create function tst.as_user_stale_mfa(u uuid) returns void language plpgsql as $$ begin reset role; perform set_config('request.jwt.claim.sub', u::text, false);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated', 'aal', 'aal2', 'amr', jsonb_build_array(jsonb_build_object('method', 'totp', 'timestamp', extract(epoch from now())::bigint - 7200)))::text, false); set role authenticated; end $$;
create function tst.ok(cond boolean, lbl text) returns void language plpgsql as $$ begin insert into tst.results(passed,label) values (coalesce(cond,false), lbl); end $$;
create function tst.count_is(q text, expected bigint, lbl text) returns void language plpgsql as $$
declare c bigint; begin execute q into c; insert into tst.results(passed,label,detail) values (c = expected, lbl, 'got '||c||' expected '||expected); end $$;
create function tst.fails(q text, lbl text) returns void language plpgsql as $$
begin
  begin execute q; insert into tst.results(passed,label,detail) values (false, lbl, 'statement unexpectedly succeeded');
  exception when others then insert into tst.results(passed,label,detail) values (true, lbl, sqlerrm); end;
end $$;
create function tst.works(q text, lbl text) returns void language plpgsql as $$
begin
  begin execute q; insert into tst.results(passed,label) values (true, lbl);
  exception when others then insert into tst.results(passed,label,detail) values (false, lbl, sqlerrm); end;
end $$;
create function tst.affects(q text, expected int, lbl text) returns void language plpgsql as $$
declare n int; begin execute q; get diagnostics n = row_count; insert into tst.results(passed,label,detail) values (n = expected, lbl, 'affected '||n||' expected '||expected); end $$;

-- ---------------- fixtures ----------------
select tst.admin();
insert into auth.users(id,email) values
 ('b0000000-0000-0000-0000-000000000001','super@t.test'),
 ('b0000000-0000-0000-0000-000000000002','proc@t.test'),
 ('b0000000-0000-0000-0000-000000000003','dir@t.test'),
 ('b0000000-0000-0000-0000-000000000004','inv@t.test'),
 ('b0000000-0000-0000-0000-000000000005','fin@t.test'),
 ('b0000000-0000-0000-0000-000000000006','acct@t.test'),
 ('b0000000-0000-0000-0000-000000000007','edit@t.test'),
 ('b0000000-0000-0000-0000-000000000008','dir2@t.test'),
 ('b0000000-0000-0000-0000-000000000009','sales@t.test');
select public.bootstrap_super_admin('super@t.test');
update public.profiles p set is_active = true, role_id = r.id from public.roles r
  where (p.email, r.key) in (('proc@t.test','procurement_manager'),('dir@t.test','director'),('inv@t.test','inventory_manager'),
    ('fin@t.test','finance_manager'),('acct@t.test','accountant'),('edit@t.test','content_editor'),('dir2@t.test','director'),('sales@t.test','sales_manager'));
update public.modules set enabled = true where key in ('trade','finance','procurement','inventory','people');

insert into public.suppliers(id, name) values ('c1000000-0000-0000-0000-000000000001', 'Test Supplier Ltd');
insert into public.units(code,name,abbreviation) values ('bagx','Bag','bag') on conflict do nothing;
insert into public.products(id, slug, name, status) values ('d1000000-0000-0000-0000-000000000001', 'trade-p', 'Trade product', 'published');
insert into public.product_variants(id, product_id, sku, name) values ('e1000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000001', 'TR-1', 'Trade 1');
insert into public.warehouses(id,name) values ('a1000000-0000-0000-0000-000000000001','Main');
select tst.admin();
insert into public.departments(id, name) values ('e5000000-0000-0000-0000-000000000001', 'Operations');
insert into public.employees(id, full_name, department_id, job_title, status) values
  ('e6000000-0000-0000-0000-000000000001', 'Amina Test', 'e5000000-0000-0000-0000-000000000001', 'Clerk', 'active'),
  ('e6000000-0000-0000-0000-000000000002', 'Brian Test', null, 'Driver', 'left');
insert into public.payroll_runs(id, reference, period_start, period_end) values ('e7000000-0000-0000-0000-000000000001', 'PAY-TEST', date '2026-10-01', date '2026-10-31');
insert into public.payroll_lines(run_id, employee_id, gross_pay, deductions) values ('e7000000-0000-0000-0000-000000000001', 'e6000000-0000-0000-0000-000000000001', 50000, 8000);
insert into public.finance_transactions(txn_date, kind, category_id, amount, description, reference)
  select date '2026-10-15', 'income', id, 1000, 'Test sale', 'R1' from public.finance_categories where kind = 'income' limit 1;
insert into public.finance_transactions(txn_date, kind, category_id, amount, description, reference)
  select date '2026-10-16', 'expense', id, 400, 'Test cost', 'R2' from public.finance_categories where kind = 'expense' limit 1;

-- nobody has the export permissions until the owner assigns them
select tst.ok(not exists (select 1 from public.role_permissions where permission_key in ('finance.export','people.export','people.payroll_export')), 'exports: no role has them by default');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails($$select * from public.export_transactions(date '2026-10-01', date '2026-10-31')$$, 'transactions: finance manager refused before assignment');
select tst.fails($$select * from public.export_employees()$$, 'employees: refused before assignment');
select tst.fails($$select * from public.export_payroll(date '2026-10-01', date '2026-10-31')$$, 'payroll: refused before assignment');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select * from public.export_payroll(date '2026-10-01', date '2026-10-31')$$, 'payroll: even a director is refused before assignment');

-- the super admin always can
select tst.as_user('b0000000-0000-0000-0000-000000000001');
select tst.count_is($$select count(*) from public.export_transactions(date '2026-10-01', date '2026-10-31')$$, 2, 'transactions: super admin gets both rows');
select tst.count_is($$select count(*) from public.export_transactions(date '2026-10-01', date '2026-10-31', 'expense')$$, 1, 'transactions: kind filter');
select tst.count_is($$select count(*) from public.export_transactions(date '2026-11-01', date '2026-11-30')$$, 0, 'transactions: period filter');
select tst.fails($$select * from public.export_transactions(date '2026-10-31', date '2026-10-01')$$, 'transactions: reversed period refused');
select tst.fails($$select * from public.export_transactions(date '2010-01-01', date '2026-10-01')$$, 'transactions: period over five years refused');
select tst.fails($$select * from public.export_transactions(date '2026-10-01', date '2026-10-31', 'bogus')$$, 'transactions: bad kind refused');
select tst.count_is($$select count(*) from public.export_employees()$$, 2, 'employees: both rows');
select tst.count_is($$select count(*) from public.export_employees('active')$$, 1, 'employees: status filter');
select tst.ok((select department from public.export_employees('active')) = 'Operations', 'employees: department name included');
select tst.count_is($$select count(*) from public.export_payroll(date '2026-10-01', date '2026-10-31')$$, 1, 'payroll: one line');
select tst.ok((select net_pay from public.export_payroll(date '2026-10-01', date '2026-10-31')) = 42000, 'payroll: net pay');
select tst.count_is($$select count(*) from public.export_payroll(date '2026-12-01', date '2026-12-31')$$, 0, 'payroll: period filter');

-- the owner assigns a permission to a role: only that permission opens only that export
select tst.admin();
insert into public.role_permissions(role_id, permission_key) select id, 'finance.export' from public.roles where key = 'finance_manager';
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.count_is($$select count(*) from public.export_transactions(date '2026-10-01', date '2026-10-31')$$, 2, 'transactions: allowed once assigned (no other access needed)');
select tst.fails($$select * from public.export_payroll(date '2026-10-01', date '2026-10-31')$$, 'payroll: still refused, permissions are separate');
select tst.fails($$select * from public.export_employees()$$, 'employees: still refused, permissions are separate');

-- the module switch applies
select tst.admin();
update public.modules set enabled = false where key = 'finance';
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails($$select * from public.export_transactions(date '2026-10-01', date '2026-10-31')$$, 'transactions: refused when the finance module is off');

select tst.anon();
select tst.fails($$select * from public.export_employees()$$, 'anonymous visitors are refused');

-- ---------------- report ----------------
select tst.admin();
select case when passed then 'PASS' else 'FAIL' end as result, label, coalesce(detail,'') as detail from tst.results where not passed order by n;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed from tst.results;
do $$ begin
  if exists (select 1 from tst.results where not passed) then raise exception 'DATA EXPORT TESTS FAILED'; end if;
end $$;

-- =====================================================================
-- Trade documents, returns test suite. Run AFTER all migrations on a scratch database:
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
update public.modules set enabled = true where key in ('trade','finance','procurement','inventory');

insert into public.suppliers(id, name) values ('c1000000-0000-0000-0000-000000000001', 'Test Supplier Ltd');
insert into public.units(code,name,abbreviation) values ('bagx','Bag','bag') on conflict do nothing;
insert into public.products(id, slug, name, status) values ('d1000000-0000-0000-0000-000000000001', 'trade-p', 'Trade product', 'published');
insert into public.product_variants(id, product_id, sku, name) values ('e1000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000001', 'TR-1', 'Trade 1');
insert into public.warehouses(id,name) values ('a1000000-0000-0000-0000-000000000001','Main');
create temp table _t (k text primary key, v uuid);
grant all on _t to public;
insert into public.customers(id, company_name, contact_name, email) values ('f1000000-0000-0000-0000-000000000001', 'Returns Customer', 'Ria Buyer', 'ria@buyer.test');
insert into public.stock_movements(variant_id, warehouse_id, movement_type, quantity, note) values ('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'receipt', 20, 'opening');

select tst.count_is($$select count(*) from public.doc_types where chain = 'returns'$$, 6, 'catalogue: six returns documents');
select tst.count_is($$select count(*) from public.approval_policies where subject in ('trade_credit','trade_refund','trade_adjustment')$$, 3, 'approvals: three new default policies');

-- an issued invoice of 10,000 + 16% = 11,600 and a payment of 11,600 (customer has paid in full)
select tst.admin();
insert into public.invoices(id, customer_id, status, tax_rate, currency, number) values ('11000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000001', 'draft', 16, 'KES', 'INV-T-1');
insert into public.invoice_items(invoice_id, line_no, description, quantity, unit_price) values ('11000000-0000-0000-0000-000000000001', 1, 'Goods', 10, 1000);
update public.invoices set status = 'issued', issue_date = current_date, issued_at = now() where id = '11000000-0000-0000-0000-000000000001';
select tst.ok((select total from public.invoice_totals where invoice_id='11000000-0000-0000-0000-000000000001') = 11600, 'invoice: total 11,600');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select public.record_invoice_payment('11000000-0000-0000-0000-000000000001', 11600, current_date, 'bank', 'PAY-1');
select tst.admin();
select tst.ok((select status from public.invoices where id='11000000-0000-0000-0000-000000000001') = 'paid', 'invoice: paid in full');

-- sales return: stock goes back
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _t select 'srn', public.trade_create_doc('sales_return', null, null, 'f1000000-0000-0000-0000-000000000001', 'Damaged cartons', null, null, null, null, null,
  '{"invoice_number":"INV-T-1"}'::jsonb, '[{"description":"Goods","quantity":2,"unit_price":1000,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.ok(public.trade_submit((select v from _t where k='srn')) = 'issued', 'return: issued without approval');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 22, 'return: 2 units back in stock');
select tst.ok(exists(select 1 from public.stock_movements where movement_type='return' and reference_id=(select v from _t where k='srn')), 'return: recorded as a return movement');
select tst.count_is($$select count(*) from public.trade_docs where parent_id=(select v from _t where k='srn') and doc_type='credit_note' and status='draft'$$, 1, 'return: a credit note draft follows automatically');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails($$select public.trade_cancel((select v from _t where k='srn'), 'oops')$$, 'return: an issued return cannot be cancelled');

-- credit note: 2 x 1000 + 16% = 2,320; needs approval; invoice number carried through data
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'crn', id from public.trade_docs where parent_id=(select v from _t where k='srn') and doc_type='credit_note';
select tst.ok((select total from public.trade_docs where id=(select v from _t where k='crn')) = 2320, 'credit note: total includes VAT');
select tst.works($$select public.trade_update_doc((select v from _t where k='crn'), null, 'f1000000-0000-0000-0000-000000000001', 'Credit', null, null, null, null, null, '{"invoice_number":"INV-T-1","vat_rate":"16"}'::jsonb, null, null)$$, 'credit note: invoice number entered');
select tst.ok(public.trade_submit((select v from _t where k='crn')) = 'pending_approval', 'credit note: waits for approval');
select tst.admin();
select tst.ok((select credited from public.invoice_totals where invoice_id='11000000-0000-0000-0000-000000000001') = 0, 'credit note: nothing applied before approval');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='crn')), 'approved', null)$$, 'credit note: admin session (no user) cannot decide');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='crn')), 'approved', null)$$, 'credit note: the preparer cannot approve it');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='crn')), 'approved', null)$$, 'credit note: a director approves');
select tst.admin();
select tst.ok((select status from public.trade_docs where id=(select v from _t where k='crn')) = 'issued', 'credit note: issued on approval');
select tst.ok((select credited from public.invoice_totals where invoice_id='11000000-0000-0000-0000-000000000001') = 2320, 'credit note: invoice credited 2,320');
select tst.ok((select balance from public.invoice_totals where invoice_id='11000000-0000-0000-0000-000000000001') = -2320, 'credit note: customer is owed 2,320');

-- refund: cannot exceed the overpayment; needs reference and approval; posts an expense
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'rfd', public.trade_next_doc((select v from _t where k='crn'));
select tst.ok((select doc_type from public.trade_docs where id=(select v from _t where k='rfd')) = 'refund', 'refund: follows the credit note');
select tst.works($$select public.trade_update_doc((select v from _t where k='rfd'), null, 'f1000000-0000-0000-0000-000000000001', 'Refund', null, null, null, null, null, '{"invoice_number":"INV-T-1","payment_method":"bank","payment_reference":"RF-77"}'::jsonb,
  '[{"description":"Refund","quantity":1,"unit_price":3000}]'::jsonb, null)$$, 'refund: amount above the credit entered');
select tst.ok(public.trade_submit((select v from _t where k='rfd')) = 'pending_approval', 'refund: waits for finance approval');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='rfd')), 'approved', null)$$, 'refund: approval fails because it exceeds what is owed back');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.works($$select public.trade_cancel((select v from _t where k='rfd'), 'Wrong amount')$$, 'refund: a pending refund can be cancelled');
insert into _t select 'rfd2', public.trade_create_doc('refund', (select v from _t where k='crn'), null, null, 'Refund', null, null, null, null, null,
  '{"invoice_number":"INV-T-1","payment_method":"bank","payment_reference":"RF-78"}'::jsonb, '[{"description":"Refund","quantity":1,"unit_price":2320}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='rfd2')) = 'pending_approval', 'refund: corrected refund submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='rfd2')), 'approved', null)$$, 'refund: finance manager approves');
select tst.admin();
select tst.ok((select balance from public.invoice_totals where invoice_id='11000000-0000-0000-0000-000000000001') = 0, 'refund: invoice settled to zero');
select tst.count_is($$select count(*) from public.finance_transactions where source='invoice_refund' and amount=2320 and kind='expense'$$, 1, 'refund: posted as an expense');
select tst.count_is($$select count(*) from public.trade_doc_events where doc_id=(select v from _t where k='rfd2') and action='refund recorded'$$, 1, 'refund: audit trail entry');

-- a credit cannot exceed the invoice
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'crn2', public.trade_create_doc('credit_note', null, null, 'f1000000-0000-0000-0000-000000000001', 'Too much', null, null, null, null, null,
  '{"invoice_number":"INV-T-1"}'::jsonb, '[{"description":"Goods","quantity":10,"unit_price":1000}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='crn2')) = 'pending_approval', 'credit note 2: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='crn2')), 'approved', null)$$, 'credit note 2: more than the invoice has left is refused');

-- credit note without a valid invoice is refused
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'crn3', public.trade_create_doc('credit_note', null, null, 'f1000000-0000-0000-0000-000000000001', 'No invoice', null, null, null, null, null,
  '{}'::jsonb, '[{"description":"Goods","quantity":1,"unit_price":100}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='crn3')) = 'pending_approval', 'credit note 3: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='crn3')), 'approved', null)$$, 'credit note 3: no invoice number, refused');

-- statement shows credit note and refund
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'stm', public.trade_build_statement('f1000000-0000-0000-0000-000000000001', current_date - 30, current_date);
select tst.ok((select (data ->> 'closing_balance')::numeric from public.trade_docs where id=(select v from _t where k='stm')) = 0, 'statement: closes at zero after credit and refund');
select tst.count_is($$select count(*) from public.trade_doc_lines where doc_id=(select v from _t where k='stm')$$, 4, 'statement: invoice, payment, credit note, refund');

-- rejection report and debit note: build a bill of 5,800 and a rejected delivery
select tst.admin();
insert into public.supplier_bills(id, supplier_id, status, currency, amount, number) values ('12000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'approved', 'KES', 5800, 'BILL-T-1');
insert into public.stock_movements(variant_id, warehouse_id, movement_type, quantity, note) values ('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'receipt', 8, 'goods received');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _t select 'rjr', public.trade_create_doc('rejection_report', null, 'c1000000-0000-0000-0000-000000000001', null, 'Spoiled', null, null, null, null, null,
  '{}'::jsonb, '[{"description":"Goods","quantity":3,"unit_price":1000,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 30, 'stock before rejection: 30');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.ok(public.trade_submit((select v from _t where k='rjr')) = 'issued', 'rejection: issued');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 27, 'rejection: 3 units taken out of stock');
select tst.count_is($$select count(*) from public.trade_docs where parent_id=(select v from _t where k='rjr') and doc_type='debit_note' and status='draft'$$, 1, 'rejection: debit note draft follows');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _t select 'dbn', id from public.trade_docs where parent_id=(select v from _t where k='rjr') and doc_type='debit_note';
select tst.ok((select total from public.trade_docs where id=(select v from _t where k='dbn')) = 3480, 'debit note: 3 x 1000 + 16% = 3,480');
select tst.works($$select public.trade_update_doc((select v from _t where k='dbn'), 'c1000000-0000-0000-0000-000000000001', null, 'Debit', null, null, null, null, null, '{"bill_number":"BILL-T-1"}'::jsonb, null, null)$$, 'debit note: bill number entered');
select tst.ok(public.trade_submit((select v from _t where k='dbn')) = 'pending_approval', 'debit note: waits for approval');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='dbn')), 'approved', null)$$, 'debit note: approved');
select tst.admin();
select tst.ok((select balance from public.bill_totals where bill_id='12000000-0000-0000-0000-000000000001') = 2320, 'debit note: bill balance 5,800 - 3,480');

-- stock adjustment
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _t select 'adj', public.trade_create_doc('stock_adjustment', null, null, null, 'Stock count', null, null, null, null, null,
  '{"direction":"decrease","reason":"Annual count shortfall"}'::jsonb, '[{"description":"Goods","quantity":4,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.ok(public.trade_submit((select v from _t where k='adj')) = 'pending_approval', 'adjustment: needs approval');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 27, 'adjustment: no stock change before approval');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='adj')), 'approved', null)$$, 'adjustment: the preparer cannot approve');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='adj')), 'approved', null)$$, 'adjustment: approved');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 23, 'adjustment: stock reduced by 4');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _t select 'adj2', public.trade_create_doc('stock_adjustment', null, null, null, 'Too many', null, null, null, null, null,
  '{"direction":"decrease","reason":"Typo"}'::jsonb, '[{"description":"Goods","quantity":500,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.ok(public.trade_submit((select v from _t where k='adj2')) = 'pending_approval', 'adjustment 2: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='adj2')), 'approved', null)$$, 'adjustment 2: cannot take out more than is in stock');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _t select 'adj3', public.trade_create_doc('stock_adjustment', null, null, null, 'No reason', null, null, null, null, null,
  '{"direction":"increase"}'::jsonb, '[{"description":"Goods","quantity":1,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.ok(public.trade_submit((select v from _t where k='adj3')) = 'pending_approval', 'adjustment 3: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='adj3')), 'approved', null)$$, 'adjustment 3: a reason is required');

-- permissions
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.trade_create_doc('credit_note', null, null, 'f1000000-0000-0000-0000-000000000001')$$, 'permissions: sales staff cannot raise credit notes');
select tst.fails($$select public.trade_create_doc('stock_adjustment')$$, 'permissions: sales staff cannot adjust stock');
select tst.anon();
select tst.fails($$select * from public.invoice_credits$$, 'permissions: anonymous visitors cannot read credits');

-- ---------------- report ----------------
select tst.admin();
select case when passed then 'PASS' else 'FAIL' end as result, label, coalesce(detail,'') as detail from tst.results where not passed order by n;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed from tst.results;
do $$ begin
  if exists (select 1 from tst.results where not passed) then raise exception 'TRADE RETURNS TESTS FAILED'; end if;
end $$;

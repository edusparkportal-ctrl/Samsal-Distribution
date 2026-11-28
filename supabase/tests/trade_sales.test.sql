-- =====================================================================
-- Trade documents, sales chain test suite. Run AFTER all migrations on a scratch database:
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


insert into public.customers(id, company_name, contact_name, email) values ('f1000000-0000-0000-0000-000000000001', 'Sales Test Customer', 'Sam Buyer', 'sam@buyer.test');
insert into public.stock_movements(variant_id, warehouse_id, movement_type, quantity, note) values ('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'receipt', 20, 'opening');

select tst.count_is($$select count(*) from public.doc_types where chain = 'sales'$$, 12, 'catalogue: twelve sales documents');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.count_is($$select count(*) from public.suppliers$$, 0, 'visibility: sales staff cannot read suppliers');
select tst.fails($$select public.trade_create_doc('purchase_requisition')$$, 'visibility: sales staff cannot raise procurement documents');

-- automatic: an enquiry from a known customer makes a customer-enquiry document
select tst.admin();
insert into public.enquiries(customer_id, product_text, quantity_text, source) values ('f1000000-0000-0000-0000-000000000001', 'Cooking oil 20L', '10 cartons', 'portal');
create temp table _s (k text primary key, v uuid); grant all on _s to public;
insert into _s select 'cen', id from public.trade_docs where doc_type = 'customer_enquiry';
select tst.count_is($$select count(*) from public.trade_docs where doc_type = 'customer_enquiry' and status = 'issued' and enquiry_id is not null$$, 1, 'auto: enquiry became an issued customer enquiry document');
select tst.ok((select quantity from public.trade_doc_lines where doc_id = (select v from _s where k='cen')) = 10, 'auto: quantity read from the enquiry text');

-- quotation, LPO, order
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _s select 'qtn', public.trade_next_doc((select v from _s where k='cen'));
select tst.works($$select public.trade_update_doc((select v from _s where k='qtn'), null, 'f1000000-0000-0000-0000-000000000001', 'Quote', null, null, null, null, null, '{"payment_terms":"30 days"}'::jsonb,
  '[{"description":"Cooking oil 20L","quantity":10,"unit_price":5000,"product_id":"d1000000-0000-0000-0000-000000000001","variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, null)$$, 'quotation: priced with a stock item');
select tst.ok(public.trade_submit((select v from _s where k='qtn')) = 'issued', 'quotation: issued');
select tst.admin();
insert into _s select 'clp', id from public.trade_docs where parent_id = (select v from _s where k='qtn') and doc_type = 'customer_lpo';
select tst.ok((select v from _s where k='clp') is not null, 'auto-next: LPO draft after the quotation');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.trade_submit((select v from _s where k='clp'))$$, 'LPO: the customer''s LPO number is required');
select tst.works($$select public.trade_update_doc((select v from _s where k='clp'), null, 'f1000000-0000-0000-0000-000000000001', 'LPO', 'LPO-7788', null, null, null, null, null, null, null)$$, 'LPO: number entered');
select tst.ok(public.trade_submit((select v from _s where k='clp')) = 'issued', 'LPO: issued');
select tst.admin();
insert into _s select 'sod', id from public.trade_docs where parent_id = (select v from _s where k='clp') and doc_type = 'sales_order';
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.ok(public.trade_submit((select v from _s where k='sod')) = 'issued', 'sales order: issued');
select tst.admin();
select tst.count_is($$select count(*) from public.sales_orders where id = (select sales_order_id from public.trade_docs where id=(select v from _s where k='sod'))$$, 1, 'sales order: order record created');
select tst.count_is($$select count(*) from public.trade_docs where doc_type='sales_order'$$, 1, 'sales order: no duplicate document from the order trigger');
select tst.ok((select count(*) from public.sales_order_items where order_id=(select sales_order_id from public.trade_docs where id=(select v from _s where k='sod'))) = 1, 'sales order: items copied');
select tst.ok((select count(*) from public.trade_docs where root_id = (select root_id from public.trade_docs where id=(select v from _s where k='sod')) and sales_order_id is not null) >= 3, 'links: order id spread over the chain');

-- reservation
insert into _s select 'rsv', id from public.trade_docs where parent_id = (select v from _s where k='sod') and doc_type = 'stock_reservation';
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails($$select public.trade_submit((select v from _s where k='rsv'))$$, 'reservation: warehouse required');
select tst.works($$select public.trade_update_doc((select v from _s where k='rsv'), null, 'f1000000-0000-0000-0000-000000000001', null, null, null, null, null, null, null,
  (select jsonb_agg(jsonb_build_object('description', description, 'quantity', 25, 'variant_id', variant_id, 'product_id', product_id)) from public.trade_doc_lines where doc_id=(select v from _s where k='rsv')), 'a1000000-0000-0000-0000-000000000001')$$, 'reservation: asked for more than exists');
select tst.fails($$select public.trade_submit((select v from _s where k='rsv'))$$, 'reservation: cannot hold more than is in stock');
select tst.works($$select public.trade_update_doc((select v from _s where k='rsv'), null, 'f1000000-0000-0000-0000-000000000001', null, null, null, null, null, null, null,
  (select jsonb_agg(jsonb_build_object('description', description, 'quantity', 10, 'variant_id', variant_id, 'product_id', product_id)) from public.trade_doc_lines where doc_id=(select v from _s where k='rsv')), 'a1000000-0000-0000-0000-000000000001')$$, 'reservation: corrected to 10');
select tst.ok(public.trade_submit((select v from _s where k='rsv')) = 'issued', 'reservation: issued');
select tst.admin();
select tst.ok(public.trade_available_stock('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001') = 10, 'reservation: 10 of 20 left to promise');

-- picking, packing, delivery note
insert into _s select 'pck', id from public.trade_docs where parent_id = (select v from _s where k='rsv') and doc_type = 'picking_list';
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.ok(public.trade_submit((select v from _s where k='pck')) = 'issued', 'picking list: issued');
select tst.admin();
insert into _s select 'pkl', id from public.trade_docs where parent_id = (select v from _s where k='pck') and doc_type = 'packing_list';
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.ok(public.trade_submit((select v from _s where k='pkl')) = 'issued', 'packing list: issued');
select tst.admin();
insert into _s select 'dnt', id from public.trade_docs where parent_id = (select v from _s where k='pkl') and doc_type = 'delivery_note';
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.ok(public.trade_submit((select v from _s where k='dnt')) = 'issued', 'delivery note: issued');
select tst.admin();
select tst.ok((select sum(quantity) from public.stock_movements where variant_id='e1000000-0000-0000-0000-000000000001') = 10, 'delivery note: 10 units left the warehouse');
select tst.count_is($$select count(*) from public.stock_reservations where status = 'fulfilled'$$, 1, 'delivery note: reservation fulfilled');
select tst.ok((select total from public.trade_docs where id=(select v from _s where k='dnt')) = 0, 'delivery note: carries no prices');

-- proof of delivery
insert into _s select 'pod', id from public.trade_docs where parent_id = (select v from _s where k='dnt') and doc_type = 'proof_of_delivery';
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails($$select public.trade_submit((select v from _s where k='pod'))$$, 'proof of delivery: receiver name required');
select tst.works($$select public.trade_update_doc((select v from _s where k='pod'), null, 'f1000000-0000-0000-0000-000000000001', null, null, null, null, null, null, '{"received_by":"Sam Buyer"}'::jsonb, null, null)$$, 'proof of delivery: receiver entered');
select tst.ok(public.trade_submit((select v from _s where k='pod')) = 'issued', 'proof of delivery: issued');
select tst.works($$select public.trade_sign((select v from _s where k='pod'), 'Received by', 'Sam Buyer')$$, 'proof of delivery: customer signature recorded');

-- invoice, eTIMS invoice
select tst.admin();
update public.sales_orders set status = 'delivered' where id = (select sales_order_id from public.trade_docs where id=(select v from _s where k='sod'));
select public.auto_draft_invoice_from_order((select sales_order_id from public.trade_docs where id=(select v from _s where k='sod')));
update public.invoices set tax_rate = 16 where status = 'draft';
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select public.issue_invoice((select id from public.invoices where sales_order_id=(select sales_order_id from public.trade_docs where id=(select v from _s where k='sod')) and status='draft'));
select tst.admin();
insert into _s select 'ein', id from public.trade_docs where doc_type='etims_invoice';
select tst.count_is($$select count(*) from public.trade_docs where doc_type='etims_invoice'$$, 1, 'eTIMS: one invoice document (draft attached to the issued invoice)');
select tst.ok((select invoice_id from public.trade_docs where id=(select v from _s where k='ein')) is not null, 'eTIMS: linked to the invoice');
select tst.ok((select total from public.trade_docs where id=(select v from _s where k='ein')) = 58000, 'eTIMS: total includes 16% VAT (50,000 + 8,000)');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails($$select public.trade_submit((select v from _s where k='ein'))$$, 'eTIMS: KRA control unit invoice number required');
select tst.works($$select public.trade_update_doc((select v from _s where k='ein'), null, 'f1000000-0000-0000-0000-000000000001', null, null, null, null, null, null, '{"vat_rate":"16","kra_invoice_no":"0123456789ABC","cu_serial":"KRAMW001","qr_payload":"https://etims.kra.go.ke/verify/xyz"}'::jsonb, null, null)$$, 'eTIMS: KRA details entered');
select tst.ok(public.trade_submit((select v from _s where k='ein')) = 'issued', 'eTIMS: issued');

-- payment receipt records the payment
select tst.admin();
insert into _s select 'rct', id from public.trade_docs where parent_id=(select v from _s where k='ein') and doc_type='payment_receipt';
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails($$select public.trade_submit((select v from _s where k='rct'))$$, 'receipt: payment reference required');
select tst.works($$select public.trade_update_doc((select v from _s where k='rct'), null, 'f1000000-0000-0000-0000-000000000001', null, null, null, null, null, null, '{"payment_reference":"QWE123RTY","method":"M-Pesa"}'::jsonb, null, null)$$, 'receipt: reference entered');
select tst.ok(public.trade_submit((select v from _s where k='rct')) = 'issued', 'receipt: issued');
select tst.admin();
select tst.ok((select status from public.invoices where id=(select invoice_id from public.trade_docs where id=(select v from _s where k='ein'))) = 'paid', 'receipt: the invoice is now paid');
select tst.count_is($$select count(*) from public.invoice_payments$$, 1, 'receipt: exactly one payment recorded');
select tst.count_is($$select count(*) from public.trade_docs where doc_type='payment_receipt'$$, 1, 'receipt: no duplicate receipt from the payment trigger');

-- statement
select tst.as_user('b0000000-0000-0000-0000-000000000006');
insert into _s select 'stm', public.trade_build_statement('f1000000-0000-0000-0000-000000000001', current_date - 30, current_date);
select tst.ok((select (data ->> 'closing_balance')::numeric from public.trade_docs where id = (select v from _s where k='stm')) = 0, 'statement: closing balance is zero after payment');
select tst.count_is($$select count(*) from public.trade_doc_lines where doc_id = (select v from _s where k='stm')$$, 2, 'statement: one invoice and one payment line');
select tst.fails($$select public.trade_build_statement('f1000000-0000-0000-0000-000000000001', current_date + 10, current_date + 20)$$, 'statement: an empty period is refused');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.trade_build_statement('f1000000-0000-0000-0000-000000000001', current_date - 30, current_date)$$, 'statement: sales staff cannot build finance statements');

-- reservations are released on cancel
select tst.admin();
select tst.as_user('b0000000-0000-0000-0000-000000000004');
insert into _s select 'rsv2', public.trade_create_doc('stock_reservation', null, null, 'f1000000-0000-0000-0000-000000000001', 'Hold', null, null, null, null, null, null,
  '[{"description":"Cooking oil","quantity":4,"variant_id":"e1000000-0000-0000-0000-000000000001"}]'::jsonb, 'a1000000-0000-0000-0000-000000000001');
select tst.ok(public.trade_submit((select v from _s where k='rsv2')) = 'issued', 'second reservation issued');
select tst.admin();
select tst.ok(public.trade_available_stock('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001') = 6, 'reservation: 4 of the remaining 10 held');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select public.trade_cancel((select v from _s where k='rsv2'), 'Customer changed mind');
select tst.admin();
select tst.ok(public.trade_available_stock('e1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001') = 10, 'reservation: stock released on cancel');

-- ---------------- report ----------------
select tst.admin();
select case when passed then 'PASS' else 'FAIL' end as result, label, coalesce(detail,'') as detail from tst.results where not passed order by n;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed from tst.results;
do $$ begin
  if exists (select 1 from tst.results where not passed) then raise exception 'TRADE TESTS FAILED'; end if;
end $$;

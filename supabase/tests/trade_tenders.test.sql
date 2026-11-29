-- =====================================================================
-- Trade documents, tenders test suite. Run AFTER all migrations on a scratch database:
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
update public.modules set enabled = true where key = 'tenders';
create temp table _t (k text primary key, v uuid);
grant all on _t to public;
insert into public.tenders(id, reference, procuring_entity, title, submission_deadline, estimated_cost)
 values ('71000000-0000-0000-0000-000000000001', 'TND/2026/01', 'County Government', 'Supply of maize flour', now() + interval '10 days', 500000),
        ('71000000-0000-0000-0000-000000000002', 'TND/2026/02', 'Ministry of Education', 'Supply of rice', now() - interval '5 days', 300000);
select tst.count_is($$select count(*) from public.doc_types where chain = 'tenders'$$, 4, 'catalogue: four tender documents');

-- bid
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'bid', public.trade_create_doc('tender_bid', null, null, null, 'Maize flour bid', null, null, null, null, null,
  '{"tender_id":"71000000-0000-0000-0000-000000000001"}'::jsonb, '[{"description":"Maize flour 2kg","quantity":1000,"unit_price":180}]'::jsonb, null);
select tst.ok((select tender_id from public.trade_docs where id=(select v from _t where k='bid')) = '71000000-0000-0000-0000-000000000001', 'bid: linked to the tender');
select tst.ok(public.trade_submit((select v from _t where k='bid')) = 'pending_approval', 'bid: needs approval');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='bid')), 'approved', null)$$, 'bid: preparer cannot approve');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='bid')), 'approved', null)$$, 'bid: director approves');
select tst.admin();
select tst.ok((select bid_status from public.tenders where id='71000000-0000-0000-0000-000000000001') = 'ready', 'bid: tender marked ready');
select tst.ok((select status from public.trade_docs where id=(select v from _t where k='bid')) = 'issued', 'bid: issued');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.works($$select public.trade_tender_submitted((select v from _t where k='bid'), current_date)$$, 'bid: submission recorded');
select tst.admin();
select tst.ok((select submission_status from public.tenders where id='71000000-0000-0000-0000-000000000001') = 'submitted', 'bid: tender shows submitted');
select tst.ok((select status from public.trade_docs where id=(select v from _t where k='bid')) = 'completed', 'bid: completed');

-- late submission
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'bid2', public.trade_create_doc('tender_bid', null, null, null, 'Rice bid', null, null, null, null, null,
  '{"tender_id":"71000000-0000-0000-0000-000000000002"}'::jsonb, '[{"description":"Rice 5kg","quantity":100,"unit_price":600}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='bid2')) = 'pending_approval', 'late bid: submitted for approval');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='bid2')), 'approved', null);
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select public.trade_tender_submitted((select v from _t where k='bid2'), current_date);
select tst.admin();
select tst.ok((select submission_status from public.tenders where id='71000000-0000-0000-0000-000000000002') = 'late', 'late bid: tender marked late');

-- bid without a tender cannot be approved
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'bid3', public.trade_create_doc('tender_bid', null, null, null, 'No tender', null, null, null, null, null, '{}'::jsonb, '[{"description":"X","quantity":1,"unit_price":10}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='bid3')) = 'pending_approval', 'no-tender bid: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='bid3')), 'approved', null)$$, 'no-tender bid: refused at approval');

-- award: lost does not create a contract
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'taw2', public.trade_next_doc((select v from _t where k='bid2'));
select tst.works($$select public.trade_update_doc((select v from _t where k='taw2'), null, null, 'Rice award', null, null, null, null, null, '{"outcome":"lost"}'::jsonb, null, null)$$, 'award 2: outcome entered');
select tst.ok(public.trade_submit((select v from _t where k='taw2')) = 'issued', 'award 2: issued');
select tst.admin();
select tst.ok((select award_outcome from public.tenders where id='71000000-0000-0000-0000-000000000002') = 'lost', 'award 2: tender marked lost');
select tst.count_is($$select count(*) from public.trade_docs where parent_id=(select v from _t where k='taw2')$$, 0, 'award 2: no contract for a lost tender');

-- award: won
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'taw', public.trade_next_doc((select v from _t where k='bid'));
select tst.fails($$select public.trade_submit((select v from _t where k='taw'))$$, 'award: outcome required');
select tst.works($$select public.trade_update_doc((select v from _t where k='taw'), null, null, 'Maize award', null, null, null, null, null, '{"outcome":"won"}'::jsonb, '[{"description":"Awarded","quantity":1,"unit_price":180000}]'::jsonb, null)$$, 'award: won entered');
select tst.fails($$select public.trade_submit((select v from _t where k='taw'))$$, 'award: a won tender needs the award reference');
select tst.works($$select public.trade_update_doc((select v from _t where k='taw'), null, null, 'Maize award', 'CG/AWD/55', null, null, null, null, '{"outcome":"won"}'::jsonb, '[{"description":"Awarded","quantity":1,"unit_price":180000}]'::jsonb, null)$$, 'award: reference entered');
select tst.ok(public.trade_submit((select v from _t where k='taw')) = 'issued', 'award: issued');
select tst.admin();
select tst.ok((select award_outcome from public.tenders where id='71000000-0000-0000-0000-000000000001') = 'won', 'award: tender marked won');
insert into _t select 'tct', id from public.trade_docs where parent_id=(select v from _t where k='taw') and doc_type='tender_contract';
select tst.ok((select tender_id from public.trade_docs where id=(select v from _t where k='tct')) = '71000000-0000-0000-0000-000000000001', 'contract: draft created and linked to the tender');
select tst.ok((select total from public.trade_docs where id=(select v from _t where k='tct')) = 180000, 'contract: lines carried from the bid');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.trade_cancel((select v from _t where k='taw'), 'oops')$$, 'award: a recorded award cannot be cancelled');

-- contract: needs number and dates, then approval
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.works($$select public.trade_update_doc((select v from _t where k='tct'), null, null, 'Maize contract', 'CG/CON/9', null, null, null, null, '{"start_date":"2026-12-01","end_date":"2027-11-30"}'::jsonb, null, null)$$, 'contract: details entered');
select tst.ok(public.trade_submit((select v from _t where k='tct')) = 'pending_approval', 'contract: submitted for approval');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='tct')), 'approved', null)$$, 'contract: director approves');
select tst.admin();
select tst.ok((select status from public.trade_docs where id=(select v from _t where k='tct')) = 'issued', 'contract: issued');
insert into _t select 'tds', id from public.trade_docs where parent_id=(select v from _t where k='tct') and doc_type='delivery_schedule';
select tst.ok((select v from _t where k='tds') is not null, 'schedule: created automatically from the contract');

-- schedule: dates required, deliveries recorded
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.fails($$select public.trade_submit((select v from _t where k='tds'))$$, 'schedule: delivery dates required');
select tst.works($$select public.trade_update_doc((select v from _t where k='tds'), null, null, 'Schedule', null, null, null, null, null, '{}'::jsonb,
  '[{"description":"Awarded","quantity":10,"delivery_date":"2026-12-15"}]'::jsonb, null)$$, 'schedule: dates entered');
select tst.ok(public.trade_submit((select v from _t where k='tds')) = 'issued', 'schedule: issued');
select tst.admin();
insert into _t select 'tdl', id from public.trade_doc_lines where doc_id=(select v from _t where k='tds');
select tst.as_user('b0000000-0000-0000-0000-000000000009');
select tst.works($$select public.trade_schedule_record((select v from _t where k='tdl'), 4, 'first lorry')$$, 'schedule: first delivery recorded');
select tst.fails($$select public.trade_schedule_record((select v from _t where k='tdl'), 7, null)$$, 'schedule: cannot deliver more than scheduled');
select tst.fails($$select public.trade_schedule_record((select v from _t where k='tdl'), 0, null)$$, 'schedule: quantity required');
select tst.works($$select public.trade_schedule_record((select v from _t where k='tdl'), 6, null)$$, 'schedule: rest delivered');
select tst.admin();
select tst.ok((select status from public.trade_docs where id=(select v from _t where k='tds')) = 'completed', 'schedule: completed when everything is delivered');

-- a contract without number and dates is refused at approval
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'tct3', public.trade_create_doc('tender_contract', null, null, null, 'Undated', null, null, null, null, null,
  '{"tender_id":"71000000-0000-0000-0000-000000000001"}'::jsonb, '[{"description":"X","quantity":1,"unit_price":100}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='tct3')) = 'pending_approval', 'contract 3: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='tct3')), 'approved', null)$$, 'contract 3: refused without number and dates');

-- contract cannot be issued for a tender that was not won
select tst.as_user('b0000000-0000-0000-0000-000000000009');
insert into _t select 'tct2', public.trade_create_doc('tender_contract', null, null, null, 'Rice contract', 'MOE/1', null, null, null, null,
  '{"tender_id":"71000000-0000-0000-0000-000000000002","start_date":"2026-12-01","end_date":"2027-01-01"}'::jsonb, '[{"description":"Rice","quantity":1,"unit_price":100}]'::jsonb, null);
select tst.ok(public.trade_submit((select v from _t where k='tct2')) = 'pending_approval', 'contract 2: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails($$select public.decide_approval((select approval_id from public.trade_docs where id=(select v from _t where k='tct2')), 'approved', null)$$, 'contract 2: refused, tender was lost');

-- permissions
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails($$select public.trade_create_doc('tender_bid')$$, 'permissions: warehouse staff cannot prepare bids');
select tst.anon();
select tst.fails($$select public.trade_schedule_record('00000000-0000-0000-0000-000000000000', 1, null)$$, 'permissions: anonymous visitors cannot record deliveries');

-- central dashboard
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.ok((select (public.trade_overview() ->> 'pending_approvals')::int) >= 1, 'dashboard: pending approvals counted (the contracts waiting)');
select tst.ok((public.trade_overview() -> 'tenders' ->> 'won')::int = 1, 'dashboard: one tender won');
select tst.ok((public.trade_overview() -> 'tenders' ->> 'lost')::int = 1, 'dashboard: one tender lost');
select tst.ok(public.trade_overview() -> 'money' is not null, 'dashboard: director sees money figures');
select tst.ok(jsonb_array_length(public.trade_overview() -> 'activity') = 14, 'dashboard: 14 days of activity');
select tst.ok((public.trade_overview() -> 'chains' -> 'tenders' ->> 'open') is not null, 'dashboard: tender chain progress');
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.ok(public.trade_overview() -> 'money' = 'null'::jsonb or public.trade_overview() ->> 'money' is null, 'dashboard: warehouse staff do not see money figures');
select tst.anon();
select tst.fails($$select public.trade_overview()$$, 'dashboard: anonymous visitors refused');

-- ---------------- report ----------------
select tst.admin();
select case when passed then 'PASS' else 'FAIL' end as result, label, coalesce(detail,'') as detail from tst.results where not passed order by n;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed from tst.results;
do $$ begin
  if exists (select 1 from tst.results where not passed) then raise exception 'TRADE TENDERS TESTS FAILED'; end if;
end $$;

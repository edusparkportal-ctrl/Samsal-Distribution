-- =====================================================================
-- Expenses module test suite. Run AFTER all migrations on a scratch database:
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


create function tst.today() returns date language sql stable as $$ select (now() at time zone 'Africa/Nairobi')::date $$;
grant execute on function tst.today() to public;
create table tst.ids (k text primary key, v uuid);
grant all on tst.ids to public;
create function tst.save(key_ text, val_ uuid) returns uuid language plpgsql as $$ begin insert into tst.ids(k, v) values (key_, val_) on conflict on constraint ids_pkey do update set v = excluded.v; return val_; end $$;
create function tst.id(k text) returns uuid language sql stable as $$ select v from tst.ids where k = $1 $$;
grant execute on function tst.save(text, uuid), tst.id(text) to public;
create function tst.exp(amount numeric, extra jsonb default '{}') returns jsonb language sql stable as $$
  select jsonb_build_object('expense_date', tst.today(), 'category_id', (select id from public.exp_categories where code = 'RENT'), 'department_id', tst.id('dept'),
    'amount', amount, 'payment_method', 'bank_transfer', 'supplier_name', 'Landlord Ltd', 'description', 'December rent') || extra $$;
grant execute on function tst.exp(numeric, jsonb) to public;
create function tst.doc(n int) returns text language sql immutable as $$ select 'expense/202612/aaaaaaaa-aaaa-aaaa-aaaa-' || lpad(n::text, 12, '0') || '-signed.pdf' $$;
grant execute on function tst.doc(int) to public;
create function tst.req(subj text, rec uuid) returns uuid language sql stable as $$ select id from public.approval_requests where subject = subj and record_id = rec and status = 'pending' $$;
grant execute on function tst.req(text, uuid) to public;
create function tst.col(rec uuid, c text) returns text language plpgsql stable as $$ declare r text; begin execute format('select %I::text from public.exp_expenses where id = $1', c) into r using rec; return r; end $$;
grant execute on function tst.col(uuid, text) to public;

-- ---------------- fixtures ----------------
select tst.admin();
insert into auth.users(id,email) values
 ('b0000000-0000-0000-0000-000000000001','super@t.test'), ('b0000000-0000-0000-0000-000000000003','dir@t.test'),
 ('b0000000-0000-0000-0000-000000000004','inv@t.test'), ('b0000000-0000-0000-0000-000000000005','fin@t.test'),
 ('b0000000-0000-0000-0000-000000000006','acct@t.test'), ('b0000000-0000-0000-0000-000000000007','edit@t.test'),
 ('b0000000-0000-0000-0000-000000000008','dir2@t.test');
select public.bootstrap_super_admin('super@t.test');
update public.profiles p set is_active = true, role_id = r.id from public.roles r
  where (p.email, r.key) in (('dir@t.test','director'),('inv@t.test','inventory_manager'),('fin@t.test','finance_manager'),('acct@t.test','accountant'),('edit@t.test','content_editor'),('dir2@t.test','director'));
update public.modules set enabled = true where key in ('finance','people','expenses');

select tst.save('dept', (select id from public.departments limit 1));
insert into public.departments(name, code) values ('Test Operations', 'TOPS');
select tst.save('dept', (select id from public.departments where code = 'TOPS'));
insert into public.suppliers(id, name) values ('c1000000-0000-0000-0000-000000000001', 'Test Supplier Ltd');
insert into public.employees(id, full_name, profile_id, department_id, status) values
  ('e1000000-0000-0000-0000-000000000001', 'Accountant Person', 'b0000000-0000-0000-0000-000000000006', (select id from public.departments where code = 'TOPS'), 'active');

-- ---------------- permissions are the owner's to assign ----------------
select tst.ok(not exists (select 1 from public.role_permissions where permission_key like 'expenses.%'), 'no role holds any expenses permission by default');
select tst.ok((select count(*) from public.permissions where key like 'expenses.%') = 12, 'twelve expenses permissions exist');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_create(%L::jsonb)$$, tst.exp(1000)), 'recording refused before the permission is assigned');
select tst.count_is($$select count(*) from public.exp_expenses$$, 0, 'nothing visible without permission');

-- assign: accountant records + pays, finance manager approves + approves payments + budgets + petty + reports, director senior + verify, inventory records
select tst.admin();
insert into public.role_permissions(role_id, permission_key) select r.id, p.perm from public.roles r join (values
  ('accountant','expenses.record'), ('accountant','expenses.pay'), ('accountant','expenses.view'),
  ('finance_manager','expenses.approve'), ('finance_manager','expenses.pay_approve'), ('finance_manager','expenses.budgets'), ('finance_manager','expenses.petty'), ('finance_manager','expenses.pay'),
  ('director','expenses.approve_senior'), ('director','expenses.verify'),
  ('inventory_manager','expenses.record')) as p(role_key, perm) on p.role_key = r.key;

-- ---------------- recording and the mandatory PDF ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.save('e1', public.exp_create(tst.exp(12000)));
select tst.ok(tst.col(tst.id('e1'), 'approval_status') = 'draft' and tst.col(tst.id('e1'), 'doc_status') = 'missing' and tst.col(tst.id('e1'), 'payment_status') = 'unpaid', 'new expense: three separate statuses start at draft / missing / unpaid');
select tst.ok(tst.col(tst.id('e1'), 'number') like 'EX-%', 'expense number issued');
select tst.fails(format($$select public.exp_submit(%L)$$, tst.id('e1')), 'submit refused without a PDF');
select tst.fails(format($$select public.exp_add_document(%L, %L, 'signed.pdf', 4096, repeat('a', 64), false, null)$$, tst.id('e1'), tst.doc(1)), 'upload refused without the signed-and-stamped confirmation');
select tst.fails(format($$select public.exp_add_document(%L, 'expense/202612/not-a-valid-path.pdf', 'signed.pdf', 4096, repeat('a', 64), true, null)$$, tst.id('e1')), 'upload refused with a malformed storage path');
select tst.fails(format($$select public.exp_add_document(%L, %L, 'signed.pdf', 100, repeat('a', 64), true, null)$$, tst.id('e1'), tst.doc(1)), 'upload refused when the file is too small to be a scan');
select tst.works(format($$select public.exp_add_document(%L, %L, 'signed.pdf', 4096, repeat('a', 64), true, null)$$, tst.id('e1'), tst.doc(1)), 'version 1 of the document is accepted');
select tst.ok(tst.col(tst.id('e1'), 'doc_status') = 'uploaded', 'document status: uploaded');
select tst.fails(format($$select public.exp_add_document(%L, %L, 'signed2.pdf', 4096, repeat('b', 64), true, 'oops')$$, tst.id('e1'), tst.doc(2)), 'a replacement needs a real reason');
select tst.works(format($$select public.exp_add_document(%L, %L, 'signed2.pdf', 4096, repeat('b', 64), true, 'Scan was crooked, rescanned')$$, tst.id('e1'), tst.doc(2)), 'version 2 accepted with a reason');
select tst.count_is(format($$select count(*) from public.exp_documents where expense_id = %L$$, tst.id('e1')), 2, 'both versions are kept');
select tst.fails(format($$select public.exp_add_document(%L, %L, 'x.pdf', 4096, repeat('c', 64), true, 'a long enough reason')$$, tst.id('e1'), tst.doc(2)), 'the same stored file cannot be registered twice');
select tst.works(format($$select public.exp_update(%L, '{"amount": 12500}'::jsonb)$$, tst.id('e1')), 'a draft can be edited');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e1')), 'submit works with a PDF');
select tst.ok(tst.col(tst.id('e1'), 'approval_status') = 'submitted' and tst.col(tst.id('e1'), 'doc_status') = 'pending_review', 'after submit: approval submitted, document pending review');
select tst.fails(format($$select public.exp_update(%L, '{"amount": 1}'::jsonb)$$, tst.id('e1')), 'a submitted expense cannot be edited');
select tst.fails(format($$select public.exp_add_document(%L, %L, 'late.pdf', 4096, repeat('d', 64), true, 'a long enough reason')$$, tst.id('e1'), tst.doc(3)), 'no silent replacement after submission');
select tst.admin();
select tst.fails(format($$update public.exp_expenses set amount = 1 where id = %L$$, tst.id('e1')), 'money fields freeze after submission, even for an administrator');
select tst.fails(format($$delete from public.exp_expenses where id = %L$$, tst.id('e1')), 'an expense can never be deleted');
select tst.fails($$truncate public.exp_expenses$$, 'the register cannot be truncated');
select tst.fails(format($$update public.exp_documents set file_name = 'x.pdf' where expense_id = %L$$, tst.id('e1')), 'documents cannot be edited');
select tst.fails(format($$delete from public.exp_documents where expense_id = %L$$, tst.id('e1')), 'documents cannot be deleted');
select tst.fails($$delete from public.exp_events$$, 'the event trail cannot be deleted');
select tst.fails($$update public.exp_events set action = 'x'$$, 'the event trail cannot be edited');

-- users have no direct write access
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails($$insert into public.exp_expenses(expense_date, category_id, department_id, amount, payment_method, description, created_by) select current_date, (select id from public.exp_categories limit 1), (select id from public.departments limit 1), 5, 'cash', 'direct', auth.uid()$$, 'no direct insert into expenses');
select tst.fails($$update public.exp_expenses set approval_status = 'approved'$$, 'no direct status change');
select tst.fails($$insert into public.exp_documents(expense_id, version, storage_path, file_name, mime_type, size_bytes, sha256, attested) values (gen_random_uuid(), 9, 'expense/202612/aaaaaaaa-aaaa-aaaa-aaaa-000000000099-x.pdf', 'x.pdf', 'application/pdf', 2000, repeat('a',64), true)$$, 'no direct document insert');
select tst.fails($$insert into public.exp_events(action) values ('forged')$$, 'no forged event trail entries');

-- ---------------- verification is separate, and approval waits for it ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.count_is(format($$select count(*) from public.exp_expenses where id = %L$$, tst.id('e1')), 1, 'an approver can see the expense');
select tst.fails(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e1'))), 'approval refused until the document is verified');
select tst.fails(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e1')), 'a finance manager cannot verify documents');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e1')), 'recording staff cannot verify');
select tst.admin();
insert into public.role_permissions(role_id, permission_key) select id, 'expenses.verify' from public.roles where key = 'accountant';
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e1')), 'even with the permission, you cannot verify your own expense');
select tst.admin();
delete from public.role_permissions where permission_key = 'expenses.verify' and role_id = (select id from public.roles where key = 'accountant');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.fails(format($$select public.exp_verify(%L, 'reject', null)$$, tst.id('e1')), 'a rejection needs a reason');
select tst.fails(format($$select public.exp_verify(%L, 'reject', 'too short')$$, tst.id('e1')), 'a rejection reason must be real (10+ characters)');
select tst.fails(format($$select public.exp_verify(%L, 'correct', '')$$, tst.id('e1')), 'a correction request needs a reason');
select tst.fails(format($$select public.exp_verify(%L, 'bogus', 'a long enough reason')$$, tst.id('e1')), 'unknown action refused');
select tst.works(format($$select public.exp_verify(%L, 'correct', 'The stamp is missing on page two')$$, tst.id('e1')), 'verifier can request a correction with a reason');
select tst.ok(tst.col(tst.id('e1'), 'doc_status') = 'correction_requested' and tst.col(tst.id('e1'), 'approval_status') = 'draft', 'correction sends the expense back to draft');
select tst.ok(tst.col(tst.id('e1'), 'doc_note') = 'The stamp is missing on page two', 'the verifier''s reason is kept');
select tst.ok(tst.req('exp_txn', tst.id('e1')) is null, 'the pending approval was withdrawn');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.works(format($$select public.exp_add_document(%L, %L, 'signed3.pdf', 4096, repeat('e', 64), true, 'Added the missing stamp')$$, tst.id('e1'), tst.doc(4)), 'creator uploads the corrected version');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e1')), 'and resubmits');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select public.exp_verify(%L, 'reject', 'This is a different supplier''s receipt')$$, tst.id('e1')), 'verifier can reject with a reason');
select tst.ok(tst.col(tst.id('e1'), 'doc_status') = 'rejected', 'document status: rejected');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.works(format($$select public.exp_add_document(%L, %L, 'signed4.pdf', 4096, repeat('f', 64), true, 'Correct receipt attached')$$, tst.id('e1'), tst.doc(5)), 'a rejected document can be replaced');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e1')), 'and resubmitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e1')), 'verifier verifies');
select tst.ok(tst.col(tst.id('e1'), 'doc_status') = 'verified' and tst.col(tst.id('e1'), 'verified_version') = '4', 'verified against the newest version');
select tst.fails(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e1')), 'a verified document is not reviewed twice');

-- ---------------- approval (limits are policies) ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e1'))), 'the person who recorded it cannot approve it');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e1'))), 'under KES 50,000 one approval is enough');
select tst.ok(tst.col(tst.id('e1'), 'approval_status') = 'approved' and tst.col(tst.id('e1'), 'doc_status') = 'verified' and tst.col(tst.id('e1'), 'payment_status') = 'unpaid', 'statuses after approval: approved / verified / unpaid');

-- ---------------- payment: request, approve, record ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails(format($$select public.exp_request_payment(%L)$$, tst.id('e1')), 'staff without the payment permission cannot request payment');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_record_payment(%L, 'REF-1', null)$$, tst.id('e1')), 'cannot record a payment that was never approved');
select tst.works(format($$select public.exp_request_payment(%L)$$, tst.id('e1')), 'payment can be requested');
select tst.ok(tst.col(tst.id('e1'), 'payment_status') = 'pending_approval', 'payment status: pending approval');
select tst.fails(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_payment', tst.id('e1'))), 'the requester cannot approve the payment');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_payment', tst.id('e1'))), 'payment approver approves');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_record_payment(%L, 'MPESA-ABC123', null)$$, tst.id('e1')), 'the person who recorded the expense cannot record its payment');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails(format($$select public.exp_record_payment(%L, 'x', null)$$, tst.id('e1')), 'a payment reference is required');
select tst.works(format($$select public.exp_record_payment(%L, 'MPESA-ABC123', null)$$, tst.id('e1')), 'a different person records the payment');
select tst.ok(tst.col(tst.id('e1'), 'payment_status') = 'paid', 'payment status: paid');
select tst.admin();
select tst.count_is(format($$select count(*) from public.finance_transactions where source = 'expense_payment' and source_id = %L and amount = 12500$$, tst.id('e1')), 1, 'the payment is posted to the Finance ledger');
select tst.count_is(format($$select count(*) from public.exp_payments where expense_id = %L$$, tst.id('e1')), 1, 'one immutable payment record');
select tst.fails(format($$update public.exp_payments set amount = 1 where expense_id = %L$$, tst.id('e1')), 'payment records cannot be edited');
select tst.fails(format($$select public.exp_cancel(%L, 'no longer needed')$$, tst.id('e1')), 'a paid expense cannot be cancelled');

-- ---------------- large amounts need two approvals ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.save('e2', public.exp_create(tst.exp(80000, '{"description":"Generator purchase"}')));
select tst.works(format($$select public.exp_add_document(%L, %L, 'gen.pdf', 5000, repeat('1', 64), true, null)$$, tst.id('e2'), tst.doc(6)), 'large expense: document uploaded');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e2')), 'large expense submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e2')), 'large expense verified');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.ok((select public.decide_approval(tst.req('exp_txn', tst.id('e2')), 'approved', null)) = 'next_step', 'KES 50,000 and above: first approval moves to the senior step');
select tst.ok(tst.col(tst.id('e2'), 'approval_status') = 'submitted', 'still waiting for the senior approver');
select tst.fails(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e2'))), 'the same person cannot give both approvals');
select tst.as_user('b0000000-0000-0000-0000-000000000008');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e2'))), 'senior approver completes it');
select tst.ok(tst.col(tst.id('e2'), 'approval_status') = 'approved', 'large expense approved');

-- ---------------- budgets: thresholds and hard limits ----------------
select tst.admin();
insert into public.exp_budgets(name, department_id, category_id, period_start, period_end, amount, warn_percent, enforcement, created_by)
values ('Rent budget', tst.id('dept'), (select id from public.exp_categories where code = 'RENT'), tst.today() - 30, tst.today() + 60, 100000, 80, 'alert', 'b0000000-0000-0000-0000-000000000001');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.save('e3', public.exp_create(tst.exp(5000, '{"description":"Extra rent"}')));
select tst.works(format($$select public.exp_add_document(%L, %L, 'x.pdf', 5000, repeat('2', 64), true, null)$$, tst.id('e3'), tst.doc(7)), 'budget test: document uploaded');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e3')), 'budget test: submit');
select tst.admin();
select tst.count_is($$select count(*) from public.notifications where rule_key = 'exp_budget_alerts' and recipient_id = 'b0000000-0000-0000-0000-000000000005'$$, 1, 'budget owner is alerted when 80% is passed (12,500 + 80,000 + 5,000 of 100,000)');
select tst.ok((select spent from public.exp_budget_status where name = 'Rent budget') = 92500, 'budget status counts approved spend');
select tst.ok((select pending from public.exp_budget_status where name = 'Rent budget') = 5000, 'budget status counts submitted spend as pending');
update public.exp_budgets set enforcement = 'block', amount = 95000 where name = 'Rent budget';
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.save('e4', public.exp_create(tst.exp(4000, '{"description":"Over the limit"}')));
select tst.works(format($$select public.exp_add_document(%L, %L, 'y.pdf', 5000, repeat('3', 64), true, null)$$, tst.id('e4'), tst.doc(8)), 'hard limit: document uploaded');
select tst.fails(format($$select public.exp_submit(%L)$$, tst.id('e4')), 'a hard-limit budget refuses a submission that would exceed it');
select tst.ok(tst.col(tst.id('e4'), 'approval_status') = 'draft', 'the refused expense stays a draft');
select tst.works(format($$select public.exp_cancel(%L, 'Not needed after all')$$, tst.id('e4')), 'a draft can be cancelled');
select tst.ok(tst.col(tst.id('e4'), 'approval_status') = 'cancelled', 'cancelled, not deleted');
select tst.admin();
update public.exp_budgets set is_active = false where name = 'Rent budget';

-- ---------------- petty cash ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works($$insert into public.exp_petty_funds(name, department_id, float_amount, low_balance_alert) values ('Front office float', (select id from public.departments where code = 'TOPS'), 10000, 2000)$$, 'a petty cash manager creates a fund');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails($$insert into public.exp_petty_funds(name) values ('Sneaky fund')$$, 'staff without the petty cash permission cannot create funds');
select tst.fails($$select public.exp_petty_topup((select id from public.exp_petty_funds limit 1), 1000, 'cash from bank', null)$$, 'nor top one up');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails($$select public.exp_petty_topup((select id from public.exp_petty_funds limit 1), 1000, '', null)$$, 'a top-up needs a note');
select tst.works($$select public.exp_petty_topup((select id from public.exp_petty_funds limit 1), 3000, 'Withdrawal ref 4471', null)$$, 'top-up recorded');
select tst.ok((select balance from public.exp_petty_balances limit 1) = 3000, 'balance is 3,000');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.save('e5', public.exp_create(tst.exp(2500, '{"kind":"petty_cash","payment_method":"petty_cash","supplier_name":"Stationers","description":"Printer paper"}'::jsonb || jsonb_build_object('petty_fund_id', (select id from public.exp_petty_funds limit 1)))));
select tst.ok(tst.col(tst.id('e5'), 'payment_method') = 'petty_cash' and tst.col(tst.id('e5'), 'kind') = 'petty_cash', 'petty cash expense recorded');
select tst.fails(format($$select public.exp_create(%L::jsonb)$$, tst.exp(900, '{"payment_method":"petty_cash"}')), 'petty cash method needs the petty cash type and a fund');
select tst.works(format($$select public.exp_add_document(%L, %L, 'p.pdf', 5000, repeat('4', 64), true, null)$$, tst.id('e5'), tst.doc(9)), 'petty: document uploaded');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e5')), 'petty: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e5')), 'petty: verified');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e5'))), 'petty: approved');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.works(format($$select public.exp_request_payment(%L)$$, tst.id('e5')), 'petty: payment requested');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_payment', tst.id('e5'))), 'petty: payment approved');
select tst.works(format($$select public.exp_record_payment(%L, 'PETTY-001', null)$$, tst.id('e5')), 'petty: paid from the fund');
select tst.ok((select balance from public.exp_petty_balances limit 1) = 500, 'balance falls to 500');
select tst.admin();
select tst.count_is($$select count(*) from public.notifications where rule_key = 'exp_petty_low' and recipient_id = 'b0000000-0000-0000-0000-000000000005'$$, 1, 'low-balance alert raised (balance 500 is under the 2,000 level)');
select tst.fails($$update public.exp_petty_entries set amount = 1$$, 'petty cash entries cannot be edited');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.fails($$select public.exp_petty_count((select id from public.exp_petty_funds limit 1), 400, 'short', null)$$, 'a cash count that differs needs an explanation');
select tst.works($$select public.exp_petty_count((select id from public.exp_petty_funds limit 1), 400, 'Counted 400, 100 unaccounted for', null)$$, 'a cash count records the difference as an adjustment');
select tst.ok((select balance from public.exp_petty_balances limit 1) = 400, 'balance matches the count');

-- ---------------- reimbursement ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000004');
select tst.fails(format($$select public.exp_create(%L::jsonb)$$, tst.exp(700, '{"kind":"reimbursement"}')), 'a reimbursement needs an employee');
select tst.save('e6', public.exp_create(tst.exp(700, '{"kind":"reimbursement","supplier_name":null,"description":"Taxi to client"}'::jsonb || jsonb_build_object('employee_id', 'e1000000-0000-0000-0000-000000000001'))));
select tst.works(format($$select public.exp_add_document(%L, %L, 'r.pdf', 5000, repeat('5', 64), true, null)$$, tst.id('e6'), tst.doc(10)), 'reimbursement: document uploaded');
select tst.works(format($$select public.exp_submit(%L)$$, tst.id('e6')), 'reimbursement: submitted');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select public.exp_verify(%L, 'verify', null)$$, tst.id('e6')), 'reimbursement: verified');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_txn', tst.id('e6'))), 'reimbursement: approved');
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.works(format($$select public.exp_request_payment(%L)$$, tst.id('e6')), 'reimbursement: payment requested');
select tst.as_user('b0000000-0000-0000-0000-000000000001');
select tst.works(format($$select public.decide_approval(%L, 'approved', null)$$, tst.req('exp_payment', tst.id('e6'))), 'reimbursement: payment approved');
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_record_payment(%L, 'SELF-PAY', null)$$, tst.id('e6')), 'an employee cannot record their own reimbursement');

-- ---------------- recurring expenses create drafts only ----------------
select tst.admin();
insert into public.exp_recurring(name, category_id, department_id, amount, payment_method, frequency, next_run, description, created_by)
values ('Office rent', (select id from public.exp_categories where code = 'RENT'), tst.id('dept'), 30000, 'bank_transfer', 'monthly', tst.today() - 1, 'Monthly office rent', 'b0000000-0000-0000-0000-000000000006');
select tst.ok(public.auto_exp_recurring('{}'::jsonb) = 1, 'recurring: one draft generated for the due template');
select tst.count_is($$select count(*) from public.exp_expenses where recurring_id is not null and approval_status = 'draft' and doc_status = 'missing'$$, 1, 'the generated expense is a draft with no document: it cannot be approved or paid without one');
select tst.ok(public.auto_exp_recurring('{}'::jsonb) = 0, 'running again creates nothing (no duplicates)');
select tst.ok((select next_run from public.exp_recurring) > tst.today(), 'next run moved forward');
select tst.count_is($$select count(*) from public.notifications where rule_key = 'exp_recurring' and recipient_id = 'b0000000-0000-0000-0000-000000000006'$$, 1, 'the owner is told to upload the PDF');

-- ---------------- documents: private storage, no update, no delete ----------------
select tst.ok((select public from storage.buckets where id = 'expense-docs') = false, 'the expense-docs bucket is private');
select tst.ok((select allowed_mime_types = array['application/pdf'] from storage.buckets where id = 'expense-docs'), 'only PDF files are accepted');
select tst.count_is($$select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and (qual like '%expense-docs%' or with_check like '%expense-docs%') and cmd in ('UPDATE', 'DELETE', 'ALL')$$, 0, 'no storage policy allows replacing or deleting expense documents');
select tst.count_is($$select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and (qual like '%expense-docs%' or with_check like '%expense-docs%')$$, 2, 'exactly two storage policies: add and read');

-- opening a document is permission-checked and recorded
select tst.as_user('b0000000-0000-0000-0000-000000000007');
select tst.fails(format($$select * from public.exp_doc_open((select id from public.exp_documents where expense_id = %L and version = 4))$$, tst.id('e1')), 'an outsider cannot open a document');
select tst.count_is($$select count(*) from public.exp_documents$$, 0, 'an outsider cannot list documents');
select tst.count_is($$select count(*) from public.exp_events$$, 0, 'an outsider cannot read the event trail');
select tst.as_user('b0000000-0000-0000-0000-000000000003');
select tst.works(format($$select * from public.exp_doc_open((select id from public.exp_documents where expense_id = %L and version = 4), true)$$, tst.id('e1')), 'the verifier can open a document');
select tst.admin();
select tst.count_is(format($$select count(*) from public.exp_events where expense_id = %L and action = 'document_downloaded'$$, tst.id('e1')), 1, 'the download is in the event trail');
select tst.ok((select count(*) from public.exp_events where expense_id = tst.id('e1')) >= 14, 'the event trail holds every step of the first expense');

-- ---------------- dashboard, reports, anonymous ----------------
select tst.as_user('b0000000-0000-0000-0000-000000000005');
select tst.ok((select (public.exp_overview(tst.today() - 30, tst.today() + 30) ->> 'paid_amount')::numeric) >= 12500, 'dashboard: paid total includes the first expense');
select tst.ok((select (public.exp_overview(tst.today() - 30, tst.today() + 30) ->> 'pending_count')::int) >= 1, 'dashboard: pending approvals counted');
select tst.fails($$select * from public.exp_report_rows(tst.today() - 30, tst.today())$$, 'reports are refused without the reports permission');
select tst.as_user('b0000000-0000-0000-0000-000000000007');
select tst.fails($$select public.exp_overview(tst.today() - 30, tst.today())$$, 'the dashboard is refused to outsiders');
select tst.as_user('b0000000-0000-0000-0000-000000000001');
select tst.ok((select count(*) from public.exp_report_rows(tst.today() - 30, tst.today() + 30)) >= 5, 'the super admin can pull a report');
select tst.fails($$select * from public.exp_report_rows(tst.today(), tst.today() - 1)$$, 'a reversed period is refused');
select tst.anon();
select tst.fails($$select * from public.exp_expenses$$, 'anonymous visitors cannot read expenses');
select tst.fails($$select public.exp_create('{}'::jsonb)$$, 'anonymous visitors cannot record expenses');
select tst.fails($$select * from public.exp_report_rows(current_date - 1, current_date)$$, 'anonymous visitors cannot run reports');
select tst.admin();
update public.modules set enabled = false where key = 'expenses';
select tst.as_user('b0000000-0000-0000-0000-000000000006');
select tst.fails(format($$select public.exp_create(%L::jsonb)$$, tst.exp(1000)), 'the module switch applies: recording is refused when Expenses is off');
select tst.count_is($$select count(*) from public.exp_expenses$$, 0, 'and the register is hidden');

-- ---------------- report ----------------
select tst.admin();
select case when passed then 'PASS' else 'FAIL' end as result, label, coalesce(detail,'') as detail from tst.results where not passed order by n;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed from tst.results;
do $$ begin
  if exists (select 1 from tst.results where not passed) then raise exception 'EXPENSES TESTS FAILED'; end if;
end $$;

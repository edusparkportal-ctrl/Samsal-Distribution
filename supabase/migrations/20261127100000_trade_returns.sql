-- =====================================================================
-- Trading & Operations Documents, phase 3: returns, credit and debit notes,
-- refunds, stock adjustments and rejection reports.
-- Documents of the "returns" chain reuse the generic trade engine.
--   Sales Return Note   -> Credit Note -> Refund
--   Inspection Report   -> Rejection Report -> Debit Note
--   Stock Adjustment    (stand-alone, needs approval)
-- =====================================================================

-- ---------------------------------------------------------------------
-- Credits and refunds against invoices and supplier bills
-- ---------------------------------------------------------------------
create table public.invoice_credits (
  id         uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete restrict,
  doc_id     uuid not null unique references public.trade_docs(id) on delete restrict,
  amount     numeric(16,2) not null check (amount > 0),
  created_at timestamptz not null default now()
);
create index invoice_credits_invoice_idx on public.invoice_credits(invoice_id);

create table public.invoice_refunds (
  id         uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete restrict,
  doc_id     uuid not null unique references public.trade_docs(id) on delete restrict,
  amount     numeric(16,2) not null check (amount > 0),
  method     text not null check (method in ('bank', 'mpesa', 'cash', 'cheque', 'other')),
  reference  text not null check (length(reference) >= 3),
  paid_on    date not null default current_date,
  created_at timestamptz not null default now()
);
create index invoice_refunds_invoice_idx on public.invoice_refunds(invoice_id);

create table public.bill_credits (
  id         uuid primary key default gen_random_uuid(),
  bill_id    uuid not null references public.supplier_bills(id) on delete restrict,
  doc_id     uuid not null unique references public.trade_docs(id) on delete restrict,
  amount     numeric(16,2) not null check (amount > 0),
  created_at timestamptz not null default now()
);
create index bill_credits_bill_idx on public.bill_credits(bill_id);

alter table public.invoice_credits enable row level security;
alter table public.invoice_refunds enable row level security;
alter table public.bill_credits enable row level security;
grant select on public.invoice_credits, public.invoice_refunds, public.bill_credits to authenticated;
create policy invcred_read on public.invoice_credits for select to authenticated
  using (public.can('finance.view', 'finance') or public.can('finance.invoices', 'finance') or public.can('trade.finance', 'trade') or public.can('trade.manage', 'trade'));
create policy invref_read on public.invoice_refunds for select to authenticated
  using (public.can('finance.view', 'finance') or public.can('finance.invoices', 'finance') or public.can('trade.finance', 'trade') or public.can('trade.manage', 'trade'));
create policy billcred_read on public.bill_credits for select to authenticated
  using (public.can('finance.view', 'finance') or public.can('finance.bills', 'finance') or public.can('trade.finance', 'trade') or public.can('trade.manage', 'trade'));

-- Balances now take credits and refunds into account (new columns are added at the end).
create or replace view public.invoice_totals with (security_invoker = true) as
select i.id as invoice_id,
       coalesce(s.sub, 0)::numeric(16,2) as subtotal,
       round(coalesce(s.sub, 0) * i.tax_rate / 100, 2)::numeric(16,2) as tax,
       (coalesce(s.sub, 0) + round(coalesce(s.sub, 0) * i.tax_rate / 100, 2))::numeric(16,2) as total,
       coalesce(p.paid, 0)::numeric(16,2) as paid,
       (coalesce(s.sub, 0) + round(coalesce(s.sub, 0) * i.tax_rate / 100, 2) - coalesce(p.paid, 0) - coalesce(c.credited, 0) + coalesce(r.refunded, 0))::numeric(16,2) as balance,
       coalesce(c.credited, 0)::numeric(16,2) as credited,
       coalesce(r.refunded, 0)::numeric(16,2) as refunded
from public.invoices i
left join lateral (select sum(round(x.quantity * x.unit_price, 2)) as sub from public.invoice_items x where x.invoice_id = i.id) s on true
left join lateral (select sum(y.amount) as paid from public.invoice_payments y where y.invoice_id = i.id) p on true
left join lateral (select sum(z.amount) as credited from public.invoice_credits z where z.invoice_id = i.id) c on true
left join lateral (select sum(w.amount) as refunded from public.invoice_refunds w where w.invoice_id = i.id) r on true;

create or replace view public.bill_totals with (security_invoker = true) as
select b.id as bill_id, b.amount as total, coalesce(p.paid, 0)::numeric(16,2) as paid,
       (b.amount - coalesce(p.paid, 0) - coalesce(c.credited, 0))::numeric(16,2) as balance,
       coalesce(c.credited, 0)::numeric(16,2) as credited
from public.supplier_bills b
left join lateral (select sum(amount) as paid from public.bill_payments where bill_id = b.id) p on true
left join lateral (select sum(amount) as credited from public.bill_credits where bill_id = b.id) c on true;

-- ---------------------------------------------------------------------
-- Finance: refunds are an expense
-- ---------------------------------------------------------------------
alter table public.finance_transactions drop constraint finance_transactions_source_check;
alter table public.finance_transactions add constraint finance_transactions_source_check
  check (source in ('manual', 'invoice_payment', 'bill_payment', 'expense_claim', 'payroll', 'invoice_refund'));
insert into public.finance_categories (name, kind, system_key) values ('Customer refunds', 'expense', 'refunds') on conflict do nothing;

-- ---------------------------------------------------------------------
-- Approvals
-- ---------------------------------------------------------------------
alter table public.approval_policies drop constraint approval_policies_subject_check;
alter table public.approval_policies add constraint approval_policies_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment'));
alter table public.approval_requests drop constraint approval_requests_subject_check;
alter table public.approval_requests add constraint approval_requests_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment'));

do $$
declare pid uuid;
begin
  insert into public.approval_policies (subject, name) values ('trade_credit', 'Credit and debit notes: director approval') returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Approver', 'permission', 'trade.approve');
  insert into public.approval_policies (subject, name) values ('trade_refund', 'Customer refunds: finance approval') returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Finance approver', 'permission', 'trade.approve_payment');
  insert into public.approval_policies (subject, name) values ('trade_adjustment', 'Stock adjustments: director approval') returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Approver', 'permission', 'trade.approve');
end $$;

-- ---------------------------------------------------------------------
-- Catalogue
-- ---------------------------------------------------------------------
insert into public.doc_types (key, name, module_group, chain, prefix, step_no, party, permission, approval_subject, has_lines, has_prices, description, sort_order) values
  ('sales_return',     'Sales Return Note',   'warehouse', 'returns', 'SRN', 1, 'customer', 'trade.warehouse', null,               true,  true,  'Goods a customer sends back. Issuing it puts resaleable stock back into the warehouse. Enter the invoice number to link it.', 410),
  ('credit_note',      'Credit Note',         'finance',   'returns', 'CRN', 2, 'customer', 'trade.finance',   'trade_credit',     true,  true,  'Reduces what a customer owes on an invoice. Needs approval. Enter the invoice number.', 420),
  ('refund',           'Refund',              'finance',   'returns', 'RFD', 3, 'customer', 'trade.finance',   'trade_refund',     false, true,  'Pays a customer back money they overpaid after a credit note. Needs approval and the payment reference.', 430),
  ('rejection_report', 'Rejection Report',    'quality',   'returns', 'RJR', 4, 'supplier', 'trade.quality',   null,               true,  true,  'Goods rejected at inspection. Issuing it takes the rejected stock out of the warehouse. Created automatically from an Inspection Report.', 440),
  ('debit_note',       'Debit Note',          'finance',   'returns', 'DBN', 5, 'supplier', 'trade.finance',   'trade_credit',     true,  true,  'Reduces what we owe a supplier on a bill, for rejected or returned goods. Needs approval.', 450),
  ('stock_adjustment', 'Stock Adjustment',    'warehouse', 'returns', 'ADJ', 6, 'none',     'trade.warehouse', 'trade_adjustment', true,  false, 'Corrects stock after a count, damage or loss. Needs approval and a reason.', 460);

insert into public.doc_flow (from_type, to_type, auto) values
  ('sales_return', 'credit_note', true), ('credit_note', 'refund', false),
  ('inspection_report', 'rejection_report', false), ('rejection_report', 'debit_note', true);

-- A "next document" with no type given must follow the automatic path first.
create or replace function public.trade_next_doc(p_doc uuid, p_type text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; nxt text; nid uuid;
begin
  if auth.uid() is null or not public.is_staff() then raise exception 'Not permitted'; end if;
  select * into d from public.trade_docs where id = p_doc and deleted_at is null;
  if not found then raise exception 'Document not found'; end if;
  if d.status not in ('approved', 'issued', 'completed') then raise exception 'Issue or approve this document before creating the next one'; end if;
  nxt := coalesce(p_type, (select to_type from public.doc_flow where from_type = d.doc_type order by (case when auto then 0 else 1 end), to_type limit 1));
  if nxt is null then raise exception 'This is the last step of the chain'; end if;
  select id into nid from public.trade_docs where parent_id = d.id and doc_type = nxt and status <> 'cancelled' and deleted_at is null limit 1;
  if nid is not null then return nid; end if;
  return public.trade_create_doc(nxt, d.id);
end;
$$;

-- Credit notes, debit notes and invoices are entered without VAT; the document total includes it.
create or replace function public.trade_set_lines(p_doc uuid, p_lines jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare l jsonb; n integer := 0; q numeric; pr numeric; d public.trade_docs%rowtype; net numeric; vat numeric;
begin
  delete from public.trade_doc_lines where doc_id = p_doc;
  for l in select * from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) loop
    continue when length(btrim(coalesce(l ->> 'description', ''))) = 0;
    n := n + 1;
    q := coalesce(nullif(l ->> 'quantity', '')::numeric, 0);
    if q <= 0 then raise exception 'Line %: enter a quantity above zero', n; end if;
    pr := coalesce(nullif(l ->> 'unit_price', '')::numeric, 0);
    if pr < 0 then raise exception 'Line %: the price cannot be negative', n; end if;
    insert into public.trade_doc_lines (doc_id, line_no, product_id, variant_id, po_item_id, description, quantity, accepted_qty, unit_id, unit_price, note)
    values (p_doc, n, nullif(l ->> 'product_id', '')::uuid, nullif(l ->> 'variant_id', '')::uuid, nullif(l ->> 'po_item_id', '')::uuid,
            left(btrim(l ->> 'description'), 300), q, nullif(l ->> 'accepted_qty', '')::numeric, nullif(l ->> 'unit_id', '')::uuid, pr, nullif(btrim(coalesce(l ->> 'note', '')), ''));
  end loop;
  select * into d from public.trade_docs where id = p_doc;
  select coalesce(round(sum(quantity * unit_price), 2), 0) into net from public.trade_doc_lines where doc_id = p_doc;
  if d.doc_type in ('etims_invoice', 'credit_note', 'debit_note') then
    vat := coalesce(nullif(d.data ->> 'vat_rate', '')::numeric, 16);
    net := round(net * (1 + vat / 100), 2);
  end if;
  update public.trade_docs set total = net where id = p_doc;
end;
$$;

-- ---------------------------------------------------------------------
-- Effects of issuing a returns document
-- ---------------------------------------------------------------------
create or replace function public.trade_apply_issue_returns(p_doc uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; l record; wh uuid; inv public.invoices%rowtype; bil public.supplier_bills%rowtype; t numeric;
        inv_id uuid; v_bill uuid; num text; onhand numeric; dir text; mv integer := 0; v_paid date; mth text; cname text;
begin
  select * into d from public.trade_docs where id = p_doc;

  if d.doc_type = 'sales_return' then
    wh := d.warehouse_id;
    if coalesce(d.data ->> 'restock', 'yes') <> 'no' then
      for l in select * from public.trade_doc_lines where doc_id = d.id and variant_id is not null order by line_no loop
        if wh is null then raise exception 'Choose the warehouse the returned goods go back into'; end if;
        insert into public.stock_movements (variant_id, warehouse_id, movement_type, quantity, reference_type, reference_id, note, created_by)
        values (l.variant_id, wh, 'return', l.quantity, 'manual', d.id, d.number, auth.uid());
        mv := mv + 1;
      end loop;
      perform public.trade_log(d.id, 'stock returned', mv || ' stock line(s) put back');
    else
      perform public.trade_log(d.id, 'not restocked', 'goods marked as not resaleable');
    end if;

  elsif d.doc_type = 'rejection_report' then
    wh := d.warehouse_id;
    for l in select * from public.trade_doc_lines where doc_id = d.id and variant_id is not null order by line_no loop
      if wh is null then raise exception 'Choose the warehouse the rejected goods are removed from'; end if;
      select coalesce(sum(quantity), 0) into onhand from public.stock_movements where variant_id = l.variant_id and warehouse_id = wh;
      if l.quantity > onhand then raise exception 'Line %: only % in stock, cannot remove % rejected', l.line_no, onhand, l.quantity; end if;
      insert into public.stock_movements (variant_id, warehouse_id, movement_type, quantity, reference_type, reference_id, note, created_by)
      values (l.variant_id, wh, 'adjustment', -l.quantity, 'manual', d.id, 'Rejected: ' || d.number, auth.uid());
      mv := mv + 1;
    end loop;
    perform public.trade_log(d.id, 'rejected stock removed', mv || ' stock line(s) taken out');

  elsif d.doc_type = 'stock_adjustment' then
    wh := d.warehouse_id;
    dir := coalesce(d.data ->> 'direction', '');
    if dir not in ('increase', 'decrease') then raise exception 'Say whether stock goes up or down'; end if;
    if length(btrim(coalesce(d.data ->> 'reason', ''))) < 3 then raise exception 'Enter the reason for the adjustment'; end if;
    if wh is null then raise exception 'Choose the warehouse being adjusted'; end if;
    for l in select * from public.trade_doc_lines where doc_id = d.id order by line_no loop
      if l.variant_id is null then raise exception 'Line %: choose the product variant', l.line_no; end if;
      if dir = 'decrease' then
        select coalesce(sum(quantity), 0) into onhand from public.stock_movements where variant_id = l.variant_id and warehouse_id = wh;
        if l.quantity > onhand then raise exception 'Line %: only % in stock, cannot reduce by %', l.line_no, onhand, l.quantity; end if;
      end if;
      insert into public.stock_movements (variant_id, warehouse_id, movement_type, quantity, reference_type, reference_id, note, created_by)
      values (l.variant_id, wh, 'adjustment', case when dir = 'increase' then l.quantity else -l.quantity end, 'manual', d.id,
              d.number || ': ' || left(d.data ->> 'reason', 150), auth.uid());
      mv := mv + 1;
    end loop;
    perform public.trade_log(d.id, 'stock adjusted', mv || ' line(s), ' || dir);

  elsif d.doc_type = 'credit_note' then
    inv_id := d.invoice_id;
    if inv_id is null and length(btrim(coalesce(d.data ->> 'invoice_number', ''))) > 0 then
      select id into inv_id from public.invoices where upper(number) = upper(btrim(d.data ->> 'invoice_number')) and customer_id = d.customer_id and deleted_at is null;
    end if;
    if inv_id is null then raise exception 'Enter the number of the invoice this credit note is against'; end if;
    select * into inv from public.invoices where id = inv_id for update;
    if inv.customer_id is distinct from d.customer_id then raise exception 'That invoice belongs to a different customer'; end if;
    if inv.status not in ('issued', 'partially_paid', 'paid') then raise exception 'A credit note can only be raised against an issued invoice'; end if;
    select (t0.total - t0.credited) into t from public.invoice_totals t0 where t0.invoice_id = inv_id;
    if d.total > t then raise exception 'The credit (%) is more than the invoice still has to give (%)', d.total, t; end if;
    insert into public.invoice_credits (invoice_id, doc_id, amount) values (inv_id, d.id, d.total);
    update public.trade_docs set invoice_id = inv_id where id = d.id;
    select balance into t from public.invoice_totals where invoice_id = inv_id;
    if t <= 0 and inv.status <> 'paid' then update public.invoices set status = 'paid' where id = inv_id; end if;
    perform public.trade_log(d.id, 'invoice credited', inv.number || ' reduced by ' || d.total || '; balance now ' || t);

  elsif d.doc_type = 'refund' then
    inv_id := d.invoice_id;
    if inv_id is null and length(btrim(coalesce(d.data ->> 'invoice_number', ''))) > 0 then
      select id into inv_id from public.invoices where upper(number) = upper(btrim(d.data ->> 'invoice_number')) and customer_id = d.customer_id and deleted_at is null;
    end if;
    if inv_id is null then raise exception 'Enter the number of the invoice being refunded'; end if;
    mth := coalesce(nullif(d.data ->> 'payment_method', ''), 'bank');
    if mth not in ('bank', 'mpesa', 'cash', 'cheque', 'other') then raise exception 'Choose how the refund is paid'; end if;
    if length(btrim(coalesce(d.data ->> 'payment_reference', ''))) < 3 then raise exception 'Enter the payment reference of the refund'; end if;
    if d.total <= 0 then raise exception 'Enter the amount to refund'; end if;
    select * into inv from public.invoices where id = inv_id for update;
    if inv.customer_id is distinct from d.customer_id then raise exception 'That invoice belongs to a different customer'; end if;
    select balance into t from public.invoice_totals where invoice_id = inv_id;
    if d.total > -t then raise exception 'Only % is owed back to the customer on this invoice (refund asked: %)', greatest(-t, 0), d.total; end if;
    v_paid := coalesce(nullif(d.data ->> 'paid_on', '')::date, current_date);
    insert into public.invoice_refunds (invoice_id, doc_id, amount, method, reference, paid_on)
    values (inv_id, d.id, d.total, mth, left(btrim(d.data ->> 'payment_reference'), 120), v_paid);
    select coalesce(company_name, contact_name) into cname from public.customers where id = d.customer_id;
    perform public.fin_post('invoice_refund', d.id, 'expense', 'refunds', d.total, d.currency, 'Refund on ' || inv.number, cname, d.data ->> 'payment_reference', v_paid);
    update public.trade_docs set invoice_id = inv_id where id = d.id;
    perform public.trade_log(d.id, 'refund recorded', inv.number || ' refunded ' || d.total);

  elsif d.doc_type = 'debit_note' then
    v_bill := d.bill_id;
    if v_bill is null and length(btrim(coalesce(d.data ->> 'bill_number', ''))) > 0 then
      select id into v_bill from public.supplier_bills where upper(number) = upper(btrim(d.data ->> 'bill_number')) and supplier_id = d.supplier_id and deleted_at is null;
    end if;
    if v_bill is null and d.po_id is not null then
      select id into v_bill from public.supplier_bills where purchase_order_id = d.po_id and status <> 'void' and deleted_at is null order by created_at limit 1;
    end if;
    if v_bill is null then raise exception 'Enter the number of the supplier bill this debit note is against'; end if;
    select * into bil from public.supplier_bills where id = v_bill for update;
    if bil.supplier_id is distinct from d.supplier_id then raise exception 'That bill belongs to a different supplier'; end if;
    if bil.status not in ('approved', 'partially_paid', 'paid') then raise exception 'A debit note can only be raised against an approved bill'; end if;
    select (t0.total - t0.credited) into t from public.bill_totals t0 where t0.bill_id = v_bill;
    if d.total > t then raise exception 'The debit (%) is more than the bill still has to give (%)', d.total, t; end if;
    insert into public.bill_credits (bill_id, doc_id, amount) values (v_bill, d.id, d.total);
    update public.trade_docs set bill_id = v_bill where id = d.id;
    select balance into t from public.bill_totals where bill_id = v_bill;
    if t <= 0 and bil.status <> 'paid' then update public.supplier_bills set status = 'paid' where id = v_bill; end if;
    perform public.trade_log(d.id, 'bill reduced', bil.number || ' reduced by ' || d.total || '; balance now ' || t);
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- Issue: add the returns effects; an inspection with rejected goods starts a rejection report
-- ---------------------------------------------------------------------
create or replace function public.trade_issue_internal(p_doc uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; t public.doc_types%rowtype; rj jsonb; nid uuid; num text;
begin
  select * into d from public.trade_docs where id = p_doc for update;
  select * into t from public.doc_types where key = d.doc_type;
  if t.has_lines and not exists (select 1 from public.trade_doc_lines where doc_id = d.id) then raise exception 'Add at least one line before issuing'; end if;
  perform public.trade_apply_issue(p_doc);
  perform public.trade_apply_issue_sales(p_doc);
  perform public.trade_apply_issue_returns(p_doc);
  update public.trade_docs set status = 'issued', issued_by = auth.uid(), issued_at = now() where id = p_doc;
  perform public.trade_log(p_doc, 'issued', null);

  if d.doc_type = 'inspection_report' and public.auto_rule_active('trade_auto_next') and d.supplier_id is not null
     and not exists (select 1 from public.trade_docs x where x.parent_id = d.id and x.doc_type = 'rejection_report' and x.status <> 'cancelled' and x.deleted_at is null) then
    select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'variant_id', l.variant_id, 'po_item_id', l.po_item_id, 'description', l.description,
             'quantity', l.quantity - l.accepted_qty, 'unit_id', l.unit_id, 'unit_price', coalesce(pi.unit_price, 0), 'note', l.note) order by l.line_no)
      into rj
      from public.trade_doc_lines l left join public.purchase_order_items pi on pi.id = l.po_item_id
     where l.doc_id = d.id and l.accepted_qty < l.quantity;
    if rj is not null then
      num := public.trade_next_number('rejection_report');
      insert into public.trade_docs (doc_type, number, title, supplier_id, parent_id, root_id, po_id, warehouse_id, currency, data, created_by)
      values ('rejection_report', num, d.title, d.supplier_id, d.id, d.root_id, d.po_id, d.warehouse_id, d.currency, '{}'::jsonb, null) returning id into nid;
      perform public.trade_set_lines(nid, rj);
      insert into public.trade_doc_events (doc_id, actor, action, detail) values (nid, null, 'created', num || ' (automatically, goods were rejected at ' || d.number || ')');
      perform public.auto_notify_perm('trade_auto_next', 'trade.quality', null, 'Goods rejected: ' || num,
        'Some goods were rejected at ' || d.number || '. Review the rejection report and issue it to take them out of stock.', '/admin/trade/doc/' || nid, 'warning', 'trade-next:' || nid);
      perform public.auto_record_event('trade_auto_next', 1);
    end if;
  end if;

  perform public.trade_auto_advance(p_doc);
end;
$$;

-- ---------------------------------------------------------------------
-- Approval outcome: returns documents take effect when approved
-- ---------------------------------------------------------------------
create or replace function public.trade_apply_approval(p_record uuid, p_outcome text)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype;
begin
  select * into d from public.trade_docs where id = p_record;
  if not found or d.status <> 'pending_approval' then return; end if;
  if p_outcome = 'approved' then
    update public.trade_docs set status = 'approved' where id = p_record;
    perform public.trade_log(p_record, 'approved', null);
    if d.doc_type in ('credit_note', 'debit_note', 'refund', 'stock_adjustment') then
      perform public.trade_apply_issue_returns(p_record);
    end if;
    if d.doc_type in ('purchase_requisition', 'purchase_approval', 'payment_voucher', 'credit_note', 'debit_note', 'refund', 'stock_adjustment') then
      update public.trade_docs set status = 'issued', issued_by = coalesce(
        (select decided_by from public.approval_decisions where request_id = d.approval_id order by decided_at desc limit 1), issued_by), issued_at = now() where id = p_record;
      perform public.trade_log(p_record, 'issued', 'on approval');
      perform public.trade_auto_advance(p_record);
    end if;
  else
    update public.trade_docs set status = 'rejected' where id = p_record;
    perform public.trade_log(p_record, 'rejected', (select string_agg(comment, ' ') from public.approval_decisions where request_id = d.approval_id and decision = 'rejected'));
  end if;
end;
$$;

create or replace function public.approval_apply_trade_credit(p_record uuid, p_outcome text, p_request uuid) returns void language sql security definer set search_path = public as $$ select public.trade_apply_approval(p_record, p_outcome); $$;
create or replace function public.approval_apply_trade_refund(p_record uuid, p_outcome text, p_request uuid) returns void language sql security definer set search_path = public as $$ select public.trade_apply_approval(p_record, p_outcome); $$;
create or replace function public.approval_apply_trade_adjustment(p_record uuid, p_outcome text, p_request uuid) returns void language sql security definer set search_path = public as $$ select public.trade_apply_approval(p_record, p_outcome); $$;

-- ---------------------------------------------------------------------
-- Cancel: a returns document that has already moved stock or money is reversed by a new document, not cancelled
-- ---------------------------------------------------------------------
create or replace function public.trade_cancel(p_doc uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype;
begin
  select * into d from public.trade_docs where id = p_doc and deleted_at is null for update;
  if not found then raise exception 'Document not found'; end if;
  if not public.trade_can_write(d.doc_type) then raise exception 'Not permitted'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Say why it is being cancelled'; end if;
  if d.status = 'cancelled' then return; end if;
  if d.doc_type = 'grn' and d.status in ('issued', 'completed') then
    raise exception 'A received GRN cannot be cancelled. Record a stock adjustment or return instead.';
  end if;
  if d.doc_type = 'delivery_note' and d.status in ('issued', 'completed') then
    raise exception 'A delivery note that has taken stock out cannot be cancelled. Record a return or stock adjustment instead.';
  end if;
  if d.doc_type in ('sales_return', 'rejection_report', 'stock_adjustment', 'credit_note', 'debit_note', 'refund') and d.status in ('issued', 'completed') then
    raise exception 'This document has already changed stock or balances and cannot be cancelled. Raise a correcting document instead.';
  end if;
  if d.status in ('issued', 'completed') and d.doc_type <> 'stock_reservation' and not public.can('trade.manage', 'trade') then
    raise exception 'Only a document manager can cancel an issued document';
  end if;
  if d.status = 'pending_approval' and d.approval_id is not null then
    update public.approval_requests set status = 'cancelled' where id = d.approval_id and status = 'pending';
  end if;
  update public.trade_docs set status = 'cancelled', cancel_reason = left(btrim(p_reason), 300) where id = p_doc;
  if d.doc_type = 'purchase_order' and d.po_id is not null then
    update public.purchase_orders set status = 'cancelled' where id = d.po_id and status in ('draft', 'pending_approval', 'approved', 'sent');
  end if;
  perform public.trade_log(p_doc, 'cancelled', p_reason);
end;
$$;

-- ---------------------------------------------------------------------
-- Customer statement: credit notes reduce the balance, refunds raise it again
-- ---------------------------------------------------------------------
create or replace function public.trade_build_statement(p_customer uuid, p_from date, p_to date)
returns uuid language plpgsql security definer set search_path = public as $$
declare opening numeric; closing numeric; lines jsonb := '[]'::jsonb; r record; bal numeric; cname text;
begin
  if not public.trade_can_write('customer_statement') then raise exception 'Not permitted'; end if;
  if p_customer is null then raise exception 'Choose the customer'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  select coalesce(company_name, contact_name) into cname from public.customers where id = p_customer;
  select coalesce(sum(t.total), 0) into opening from public.invoices i join public.invoice_totals t on t.invoice_id = i.id
   where i.customer_id = p_customer and i.status <> 'void' and i.status <> 'draft' and i.deleted_at is null and coalesce(i.issue_date, i.issued_at::date) < p_from;
  opening := opening - coalesce((select sum(p.amount) from public.invoice_payments p join public.invoices i on i.id = p.invoice_id
                                  where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and p.paid_on < p_from), 0)
                     - coalesce((select sum(c.amount) from public.invoice_credits c join public.invoices i on i.id = c.invoice_id
                                  where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and c.created_at::date < p_from), 0)
                     + coalesce((select sum(f.amount) from public.invoice_refunds f join public.invoices i on i.id = f.invoice_id
                                  where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and f.paid_on < p_from), 0);
  bal := opening;
  if opening <> 0 then
    lines := lines || jsonb_build_array(jsonb_build_object('description', p_from || '  Balance brought forward', 'quantity', 1, 'unit_price', abs(opening), 'note', case when opening >= 0 then 'debit' else 'credit' end));
  end if;
  for r in
    select d, descr, kind, amt from (
      select coalesce(i.issue_date, i.issued_at::date) d, 'Invoice ' || i.number descr, 'debit' kind, t.total amt
        from public.invoices i join public.invoice_totals t on t.invoice_id = i.id
       where i.customer_id = p_customer and i.status not in ('void', 'draft') and i.deleted_at is null and coalesce(i.issue_date, i.issued_at::date) between p_from and p_to
      union all
      select p.paid_on, 'Payment received' || coalesce(' (' || nullif(p.reference, '') || ')', ''), 'credit', p.amount
        from public.invoice_payments p join public.invoices i on i.id = p.invoice_id
       where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and p.paid_on between p_from and p_to
      union all
      select c.created_at::date, 'Credit note ' || x.number || ' on ' || i.number, 'credit', c.amount
        from public.invoice_credits c join public.invoices i on i.id = c.invoice_id join public.trade_docs x on x.id = c.doc_id
       where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and c.created_at::date between p_from and p_to
      union all
      select f.paid_on, 'Refund ' || x.number || ' on ' || i.number, 'debit', f.amount
        from public.invoice_refunds f join public.invoices i on i.id = f.invoice_id join public.trade_docs x on x.id = f.doc_id
       where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and f.paid_on between p_from and p_to
    ) x order by d, kind
  loop
    bal := bal + case when r.kind = 'debit' then r.amt else -r.amt end;
    lines := lines || jsonb_build_array(jsonb_build_object('description', r.d || '  ' || r.descr, 'quantity', 1, 'unit_price', r.amt, 'note', r.kind));
  end loop;
  closing := bal;
  if jsonb_array_length(lines) = 0 then raise exception 'There is nothing to show for this customer in that period'; end if;
  return public.trade_create_doc('customer_statement', null, null, p_customer, 'Statement ' || p_from || ' to ' || p_to, null, p_to, null, 'KES', null,
    jsonb_build_object('period_from', p_from::text, 'period_to', p_to::text, 'opening_balance', opening::text, 'closing_balance', closing::text), lines, null);
end;
$$;

-- Automation rule description now covers the rejection report
update public.automation_rules set description =
  'When a trade document is issued or approved, creates the next document in its chain as a draft with the details carried over, and tells the people who prepare it. Goods rejected at inspection start a Rejection Report. Switch off to create each next document by hand.'
 where key = 'trade_auto_next';

-- ---------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------
revoke all on function
  public.trade_apply_issue_returns(uuid), public.trade_issue_internal(uuid), public.trade_apply_approval(uuid, text),
  public.approval_apply_trade_credit(uuid, text, uuid), public.approval_apply_trade_refund(uuid, text, uuid), public.approval_apply_trade_adjustment(uuid, text, uuid)
from public, anon, authenticated;
revoke all on function public.trade_next_doc(uuid, text), public.trade_cancel(uuid, text), public.trade_build_statement(uuid, date, date) from public, anon;
grant execute on function public.trade_next_doc(uuid, text), public.trade_cancel(uuid, text), public.trade_build_statement(uuid, date, date) to authenticated;

-- =====================================================================
-- Trading & Operations Documents, phase 4: Government & Institutional Tender management.
--   Tender Bid -> Tender Award -> Tender Contract -> Delivery Schedule
-- The tender register itself is the existing "tenders" table; these documents hang off it.
-- =====================================================================

alter table public.trade_docs add column tender_id uuid references public.tenders(id) on delete set null;
create index trade_docs_tender_idx on public.trade_docs(tender_id);
alter table public.trade_doc_lines add column delivery_date date;
alter table public.trade_doc_lines add column delivered_qty numeric(14,3) not null default 0 check (delivered_qty >= 0);

-- The tender is chosen on the form (stored in data.tender_id) and carried to every later document.
create or replace function public.trg_trade_tender_link()
returns trigger language plpgsql security definer set search_path = public as $$
declare p public.trade_docs%rowtype;
begin
  if new.tender_id is null and new.parent_id is not null then
    select tender_id into new.tender_id from public.trade_docs where id = new.parent_id;
  end if;
  if coalesce(new.data ->> 'tender_id', '') ~ '^[0-9a-fA-F-]{36}$' then
    new.tender_id := (new.data ->> 'tender_id')::uuid;
  end if;
  return new;
end;
$$;
create trigger trade_docs_tender_link before insert or update on public.trade_docs for each row execute function public.trg_trade_tender_link();

-- ---------------------------------------------------------------------
-- Approvals
-- ---------------------------------------------------------------------
alter table public.approval_policies drop constraint approval_policies_subject_check;
alter table public.approval_policies add constraint approval_policies_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment', 'trade_tender'));
alter table public.approval_requests drop constraint approval_requests_subject_check;
alter table public.approval_requests add constraint approval_requests_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment', 'trade_tender'));
do $$
declare pid uuid;
begin
  insert into public.approval_policies (subject, name) values ('trade_tender', 'Tender bids and contracts: director approval') returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Approver', 'permission', 'trade.approve');
end $$;
create or replace function public.approval_apply_trade_tender(p_record uuid, p_outcome text, p_request uuid) returns void language sql security definer set search_path = public as $$ select public.trade_apply_approval(p_record, p_outcome); $$;

-- ---------------------------------------------------------------------
-- Catalogue
-- ---------------------------------------------------------------------
insert into public.doc_types (key, name, module_group, chain, prefix, step_no, party, permission, approval_subject, has_lines, has_prices, description, sort_order) values
  ('tender_bid',        'Tender Bid',        'contracts', 'tenders', 'TBD', 1, 'none', 'trade.contracts', 'trade_tender', true,  true,  'The priced bid (bill of quantities) for a tender. Needs approval before it is submitted. Choose the tender it is for.', 510),
  ('tender_award',      'Tender Award',      'contracts', 'tenders', 'TAW', 2, 'none', 'trade.contracts', null,           false, true,  'The result of the tender: won, lost or cancelled. Winning creates the contract.', 520),
  ('tender_contract',   'Tender Contract',   'contracts', 'tenders', 'TCT', 3, 'none', 'trade.contracts', 'trade_tender', true,  true,  'The signed supply contract: contract number, period and value. Needs approval.', 530),
  ('delivery_schedule', 'Delivery Schedule', 'logistics', 'tenders', 'TDS', 4, 'none', 'trade.logistics', null,           true,  false, 'What must be delivered and when, with deliveries recorded against each line.', 540);
insert into public.doc_flow (from_type, to_type, auto) values
  ('tender_bid', 'tender_award', false), ('tender_award', 'tender_contract', false), ('tender_contract', 'delivery_schedule', true);

-- ---------------------------------------------------------------------
-- Lines carry a delivery date
-- ---------------------------------------------------------------------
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
    insert into public.trade_doc_lines (doc_id, line_no, product_id, variant_id, po_item_id, description, quantity, accepted_qty, unit_id, unit_price, note, delivery_date)
    values (p_doc, n, nullif(l ->> 'product_id', '')::uuid, nullif(l ->> 'variant_id', '')::uuid, nullif(l ->> 'po_item_id', '')::uuid,
            left(btrim(l ->> 'description'), 300), q, nullif(l ->> 'accepted_qty', '')::numeric, nullif(l ->> 'unit_id', '')::uuid, pr, nullif(btrim(coalesce(l ->> 'note', '')), ''),
            case when coalesce(l ->> 'delivery_date', '') ~ '^\d{4}-\d{2}-\d{2}$' then (l ->> 'delivery_date')::date end);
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
-- Effects of issuing a tender document
-- ---------------------------------------------------------------------
create or replace function public.trade_apply_issue_tenders(p_doc uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; tn public.tenders%rowtype; outcome text; nid uuid; num text; lines jsonb; s date; e date;
begin
  select * into d from public.trade_docs where id = p_doc;
  if d.doc_type not in ('tender_bid', 'tender_award', 'tender_contract', 'delivery_schedule') then return; end if;
  if d.doc_type <> 'delivery_schedule' then
    if d.tender_id is null then raise exception 'Choose the tender this document is for'; end if;
    select * into tn from public.tenders where id = d.tender_id and deleted_at is null for update;
    if not found then raise exception 'The tender was not found'; end if;
  end if;

  if d.doc_type = 'tender_bid' then
    if d.total <= 0 then raise exception 'Enter the bid prices'; end if;
    update public.tenders set bid_status = 'ready' where id = tn.id and bid_status in ('monitoring', 'preparing');
    perform public.trade_log(d.id, 'bid ready', 'tender ' || tn.reference || ' marked ready to submit');

  elsif d.doc_type = 'tender_award' then
    outcome := coalesce(d.data ->> 'outcome', '');
    if outcome not in ('won', 'lost', 'cancelled') then raise exception 'Say whether the tender was won, lost or cancelled'; end if;
    if outcome = 'won' then
      if length(btrim(coalesce(d.reference, ''))) < 2 then raise exception 'Enter the award or notification reference'; end if;
      if d.total <= 0 then raise exception 'Enter the awarded value'; end if;
    end if;
    update public.tenders set award_outcome = outcome where id = tn.id;
    perform public.trade_log(d.id, 'tender ' || outcome, tn.reference);
    if outcome = 'won' and public.auto_rule_active('trade_auto_next')
       and not exists (select 1 from public.trade_docs x where x.parent_id = d.id and x.doc_type = 'tender_contract' and x.status <> 'cancelled' and x.deleted_at is null) then
      lines := public.trade_source_lines(d.id, true);
      num := public.trade_next_number('tender_contract');
      insert into public.trade_docs (doc_type, number, title, parent_id, root_id, tender_id, currency, data, created_by)
      values ('tender_contract', num, d.title, d.id, d.root_id, d.tender_id, d.currency, '{}'::jsonb, null) returning id into nid;
      perform public.trade_set_lines(nid, lines);
      insert into public.trade_doc_events (doc_id, actor, action, detail) values (nid, null, 'created', num || ' (automatically, tender won)');
      perform public.auto_notify_perm('trade_auto_next', 'trade.contracts', null, 'Tender won: ' || tn.reference, 'Prepare the contract ' || num || ' and send it for approval.', '/admin/trade/doc/' || nid, 'info', 'trade-next:' || nid);
      perform public.auto_record_event('trade_auto_next', 1);
    end if;

  elsif d.doc_type = 'tender_contract' then
    if length(btrim(coalesce(d.reference, ''))) < 2 then raise exception 'Enter the contract number as the reference'; end if;
    if coalesce(d.data ->> 'start_date', '') !~ '^\d{4}-\d{2}-\d{2}$' or coalesce(d.data ->> 'end_date', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'Enter the contract start and end dates';
    end if;
    s := (d.data ->> 'start_date')::date; e := (d.data ->> 'end_date')::date;
    if e < s then raise exception 'The contract cannot end before it starts'; end if;
    if tn.award_outcome <> 'won' then raise exception 'The tender has not been recorded as won. Record the Tender Award first.'; end if;
    perform public.trade_log(d.id, 'contract in force', d.reference || ' from ' || s || ' to ' || e);

  elsif d.doc_type = 'delivery_schedule' then
    if exists (select 1 from public.trade_doc_lines where doc_id = d.id and delivery_date is null) then
      raise exception 'Enter a delivery date on every line';
    end if;
  end if;
end;
$$;

-- The tender bid is submitted to the procuring entity: record when
create or replace function public.trade_tender_submitted(p_doc uuid, p_on date default null)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; tn public.tenders%rowtype; on_date date := coalesce(p_on, current_date);
begin
  select * into d from public.trade_docs where id = p_doc and deleted_at is null for update;
  if not found or d.doc_type <> 'tender_bid' then raise exception 'Tender bid not found'; end if;
  if not public.trade_can_write('tender_bid') then raise exception 'Not permitted'; end if;
  if d.status <> 'issued' then raise exception 'The bid must be approved and issued before it is submitted'; end if;
  select * into tn from public.tenders where id = d.tender_id for update;
  if not found then raise exception 'The tender was not found'; end if;
  update public.tenders set bid_status = 'ready',
    submission_status = case when submission_deadline is not null and on_date > (submission_deadline at time zone 'Africa/Nairobi')::date then 'late' else 'submitted' end
   where id = tn.id;
  update public.trade_docs set status = 'completed', completed_at = now(), data = data || jsonb_build_object('submitted_on', on_date::text) where id = d.id;
  perform public.trade_log(d.id, 'bid submitted', 'to ' || tn.procuring_entity || ' on ' || on_date);
end;
$$;

-- Record goods delivered against a schedule line
create or replace function public.trade_schedule_record(p_line uuid, p_qty numeric, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare l public.trade_doc_lines%rowtype; d public.trade_docs%rowtype;
begin
  select * into l from public.trade_doc_lines where id = p_line for update;
  if not found then raise exception 'Line not found'; end if;
  select * into d from public.trade_docs where id = l.doc_id and deleted_at is null;
  if not found or d.doc_type <> 'delivery_schedule' then raise exception 'This is not a delivery schedule'; end if;
  if not public.trade_can_write('delivery_schedule') then raise exception 'Not permitted'; end if;
  if d.status <> 'issued' then raise exception 'Issue the schedule before recording deliveries'; end if;
  if p_qty is null or p_qty <= 0 then raise exception 'Enter the quantity delivered'; end if;
  if l.delivered_qty + p_qty > l.quantity then raise exception 'That is more than is still to be delivered (%)', l.quantity - l.delivered_qty; end if;
  update public.trade_doc_lines set delivered_qty = delivered_qty + p_qty where id = p_line;
  perform public.trade_log(d.id, 'delivery recorded', 'line ' || l.line_no || ': ' || p_qty || ' delivered' || coalesce(' (' || nullif(btrim(p_note), '') || ')', ''));
  if not exists (select 1 from public.trade_doc_lines where doc_id = d.id and delivered_qty < quantity) then
    update public.trade_docs set status = 'completed', completed_at = now() where id = d.id;
    perform public.trade_log(d.id, 'completed', 'everything delivered');
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- Wire into issue, approval and cancel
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
  perform public.trade_apply_issue_tenders(p_doc);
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
    elsif d.doc_type in ('tender_bid', 'tender_contract') then
      perform public.trade_apply_issue_tenders(p_record);
    end if;
    if d.doc_type in ('purchase_requisition', 'purchase_approval', 'payment_voucher', 'credit_note', 'debit_note', 'refund', 'stock_adjustment', 'tender_bid', 'tender_contract') then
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
  if d.doc_type = 'tender_award' and d.status in ('issued', 'completed') then
    raise exception 'A recorded tender award cannot be cancelled.';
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

-- Inherit the tender when a document is created automatically from an earlier one is handled by the trigger above.
revoke all on function public.trg_trade_tender_link(), public.trade_apply_issue_tenders(uuid), public.trade_issue_internal(uuid), public.trade_apply_approval(uuid, text),
  public.approval_apply_trade_tender(uuid, text, uuid) from public, anon, authenticated;
revoke all on function public.trade_cancel(uuid, text), public.trade_tender_submitted(uuid, date), public.trade_schedule_record(uuid, numeric, text) from public, anon;
grant execute on function public.trade_cancel(uuid, text), public.trade_tender_submitted(uuid, date), public.trade_schedule_record(uuid, numeric, text) to authenticated;

-- Trading & Operations Documents, phase 2: the sales chain.
--
--   Customer Enquiry -> Sales Quotation -> Customer PO/LPO -> Sales Order -> Stock Reservation -> Picking List
--   -> Packing List -> Delivery Note -> Proof of Delivery -> eTIMS Tax Invoice -> Payment Receipt -> Customer Statement
--
-- Same engine as the purchasing chain (numbering, drafts, issue, audit trail, signatures, PDF). On top of it:
--   * documents are generated automatically as the existing records progress (enquiry received, quotation sent,
--     order placed, delivery in transit / delivered, invoice issued, payment received) - one switchable rule
--   * issuing a Sales Order creates the order record; a Stock Reservation holds stock (it cannot hold more than is
--     available); a Delivery Note takes the stock out; a Proof of Delivery marks the delivery delivered;
--     a Payment Receipt records the payment on the invoice and in the ledger
--   * the eTIMS Tax Invoice is eTIMS-ready: it carries the KRA control-unit invoice number, serial and QR text
--     entered by hand (live KRA integration comes later) and shows the VAT breakdown

-- ---------------------------------------------------------------------
-- Links to the existing sales records
-- ---------------------------------------------------------------------
alter table public.trade_docs
  add column enquiry_id     uuid references public.enquiries(id) on delete set null,
  add column quotation_id   uuid references public.quotations(id) on delete set null,
  add column sales_order_id uuid references public.sales_orders(id) on delete set null,
  add column delivery_id    uuid references public.deliveries(id) on delete set null,
  add column invoice_id     uuid references public.invoices(id) on delete set null;
create index trade_docs_enquiry_idx on public.trade_docs(enquiry_id) where enquiry_id is not null;
create index trade_docs_quotation_idx on public.trade_docs(quotation_id) where quotation_id is not null;
create index trade_docs_order_idx on public.trade_docs(sales_order_id) where sales_order_id is not null;
create index trade_docs_delivery_idx on public.trade_docs(delivery_id) where delivery_id is not null;
create index trade_docs_invoice_idx on public.trade_docs(invoice_id) where invoice_id is not null;

-- A new document inherits the record links of the document it follows.
create or replace function public.trg_trade_inherit_links()
returns trigger language plpgsql security definer set search_path = public as $$
declare p public.trade_docs%rowtype;
begin
  if new.parent_id is null then return new; end if;
  select * into p from public.trade_docs where id = new.parent_id;
  if not found then return new; end if;
  new.enquiry_id := coalesce(new.enquiry_id, p.enquiry_id);
  new.quotation_id := coalesce(new.quotation_id, p.quotation_id);
  new.sales_order_id := coalesce(new.sales_order_id, p.sales_order_id);
  new.delivery_id := coalesce(new.delivery_id, p.delivery_id);
  new.invoice_id := coalesce(new.invoice_id, p.invoice_id);
  return new;
end;
$$;
create trigger trade_docs_inherit_links before insert on public.trade_docs for each row execute function public.trg_trade_inherit_links();

-- ---------------------------------------------------------------------
-- Stock reservations
-- ---------------------------------------------------------------------
create table public.stock_reservations (
  id           uuid primary key default gen_random_uuid(),
  doc_id       uuid not null references public.trade_docs(id) on delete cascade,
  variant_id   uuid not null references public.product_variants(id) on delete restrict,
  warehouse_id uuid not null references public.warehouses(id) on delete restrict,
  quantity     numeric(14,3) not null check (quantity > 0),
  status       text not null default 'active' check (status in ('active', 'fulfilled', 'released')),
  created_at   timestamptz not null default now()
);
create index stock_reservations_active_idx on public.stock_reservations(variant_id, warehouse_id) where status = 'active';
alter table public.stock_reservations enable row level security;
grant select on public.stock_reservations to authenticated;
create policy stock_reservations_read on public.stock_reservations for select to authenticated
  using (public.can('trade.view', 'trade') and (public.can('trade.warehouse', 'trade') or public.can('trade.sales', 'trade') or public.can('trade.manage', 'trade')));

-- Stock that can still be promised: on hand less active reservations (optionally ignoring one document's own).
create or replace function public.trade_available_stock(p_variant uuid, p_warehouse uuid, p_except_doc uuid default null)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select sum(quantity) from public.stock_movements where variant_id = p_variant and warehouse_id = p_warehouse), 0)
       - coalesce((select sum(quantity) from public.stock_reservations where variant_id = p_variant and warehouse_id = p_warehouse and status = 'active' and doc_id is distinct from p_except_doc), 0);
$$;

-- ---------------------------------------------------------------------
-- Catalogue
-- ---------------------------------------------------------------------
insert into public.doc_types (key, name, module_group, chain, prefix, step_no, party, permission, approval_subject, has_lines, has_prices, description, sort_order) values
  ('customer_enquiry',   'Customer Enquiry',        'sales',     'sales', 'CEN', 1,  'customer', 'trade.sales',     null, true,  false, 'What the customer asked for. Created automatically when an enquiry from a known customer is received.', 210),
  ('sales_quotation',    'Sales Quotation',         'sales',     'sales', 'QTN', 2,  'customer', 'trade.sales',     null, true,  true,  'The priced offer to the customer. Created automatically when a quotation is sent.', 220),
  ('customer_lpo',       'Customer PO / LPO',       'sales',     'sales', 'CLP', 3,  'customer', 'trade.sales',     null, true,  true,  'The customer''s own purchase order. Enter their LPO number as the reference.', 230),
  ('sales_order',        'Sales Order',             'sales',     'sales', 'SOD', 4,  'customer', 'trade.sales',     null, true,  true,  'The confirmed order. Issuing it creates the sales order record.', 240),
  ('stock_reservation',  'Stock Reservation',       'warehouse', 'sales', 'RSV', 5,  'customer', 'trade.warehouse', null, true,  false, 'Holds stock for the order. It cannot hold more than is available.', 250),
  ('picking_list',       'Picking List',            'warehouse', 'sales', 'PCK', 6,  'customer', 'trade.warehouse', null, true,  false, 'What the warehouse picks for the order.', 260),
  ('packing_list',       'Packing List',            'warehouse', 'sales', 'PKL', 7,  'customer', 'trade.warehouse', null, true,  false, 'What was packed, and into how many packages.', 270),
  ('delivery_note',      'Delivery Note',           'logistics', 'sales', 'DNT', 8,  'customer', 'trade.logistics', null, true,  false, 'Goes with the goods. Issuing it takes the stock out of the warehouse. No prices.', 280),
  ('proof_of_delivery',  'Proof of Delivery',       'logistics', 'sales', 'POD', 9,  'customer', 'trade.logistics', null, true,  false, 'Signed by the customer on receipt. Issuing it marks the delivery delivered.', 290),
  ('etims_invoice',      'eTIMS Tax Invoice',       'finance',   'sales', 'EIN', 10, 'customer', 'trade.finance',   null, true,  true,  'KRA eTIMS-ready tax invoice with the control-unit invoice number and QR entered by hand.', 300),
  ('payment_receipt',    'Payment Receipt',         'finance',   'sales', 'RCT', 11, 'customer', 'trade.finance',   null, false, true,  'Proof that the customer paid. Issuing it records the payment on the invoice.', 310),
  ('customer_statement', 'Customer Statement',      'finance',   'sales', 'STM', 12, 'customer', 'trade.finance',   null, true,  true,  'Invoices, payments and the balance for a customer over a period.', 320);

insert into public.doc_flow (from_type, to_type, auto) values
  ('customer_enquiry', 'sales_quotation', true), ('sales_quotation', 'customer_lpo', true), ('customer_lpo', 'sales_order', true),
  ('sales_order', 'stock_reservation', true), ('stock_reservation', 'picking_list', true), ('picking_list', 'packing_list', true),
  ('packing_list', 'delivery_note', true), ('delivery_note', 'proof_of_delivery', true), ('proof_of_delivery', 'etims_invoice', true),
  ('etims_invoice', 'payment_receipt', true), ('payment_receipt', 'customer_statement', false);

insert into public.automation_rules
  (key, name, description, category, kind, module, schedule_minutes, params, params_help, email_capable, sort_order) values
  ('trade_sales_sync', 'Create sales documents as orders progress',
   'Creates the matching trade document when an enquiry from a known customer arrives, a quotation is sent, an order is placed, a delivery goes in transit or is delivered, an invoice is issued (eTIMS invoice, waiting for the KRA number) and a payment is recorded.',
   'orders', 'event', 'trade', null, '{}', '{}', false, 74)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------
-- Totals: the eTIMS invoice total includes VAT (lines are entered without VAT)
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
    insert into public.trade_doc_lines (doc_id, line_no, product_id, variant_id, po_item_id, description, quantity, accepted_qty, unit_id, unit_price, note)
    values (p_doc, n, nullif(l ->> 'product_id', '')::uuid, nullif(l ->> 'variant_id', '')::uuid, nullif(l ->> 'po_item_id', '')::uuid,
            left(btrim(l ->> 'description'), 300), q, nullif(l ->> 'accepted_qty', '')::numeric, nullif(l ->> 'unit_id', '')::uuid, pr, nullif(btrim(coalesce(l ->> 'note', '')), ''));
  end loop;
  select * into d from public.trade_docs where id = p_doc;
  select coalesce(round(sum(quantity * unit_price), 2), 0) into net from public.trade_doc_lines where doc_id = p_doc;
  if d.doc_type = 'etims_invoice' then
    vat := coalesce(nullif(d.data ->> 'vat_rate', '')::numeric, 16);
    net := round(net * (1 + vat / 100), 2);
  end if;
  update public.trade_docs set total = net where id = p_doc;
end;
$$;

-- ---------------------------------------------------------------------
-- Effects of issuing a sales document (runs after the purchasing effects)
-- ---------------------------------------------------------------------
create or replace function public.trade_apply_issue_sales(p_doc uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; l record; so uuid; avail numeric; dl uuid; inv public.invoices%rowtype; vat numeric; rec text; mth text; paid date; wh uuid;
begin
  select * into d from public.trade_docs where id = p_doc;

  if d.doc_type = 'customer_lpo' then
    if d.reference is null then raise exception 'Enter the customer''s LPO number as the reference'; end if;

  elsif d.doc_type = 'sales_order' then
    if d.sales_order_id is null then
      perform set_config('app.trade_sync', 'off', true);
      insert into public.sales_orders (customer_id, quotation_id, status, currency, order_date, delivery_address, notes, created_by)
      values (d.customer_id, d.quotation_id, 'submitted', d.currency, current_date, nullif(d.data ->> 'delivery_address', ''), 'Created from ' || d.number, auth.uid())
      returning id into so;
      insert into public.sales_order_items (order_id, line_no, product_id, description, quantity, unit_id, unit_price)
      select so, line_no, product_id, description, quantity, unit_id, unit_price from public.trade_doc_lines where doc_id = d.id;
      perform set_config('app.trade_sync', '', true);
      update public.trade_docs set sales_order_id = so where root_id = d.root_id and sales_order_id is null;
      update public.trade_docs set sales_order_id = so where id = d.id;
      perform public.trade_log(d.id, 'sales order created', (select number from public.sales_orders where id = so));
    end if;

  elsif d.doc_type = 'stock_reservation' then
    wh := d.warehouse_id;
    for l in select * from public.trade_doc_lines where doc_id = d.id and variant_id is not null order by line_no loop
      if wh is null then raise exception 'Choose the warehouse the stock is held in'; end if;
      avail := public.trade_available_stock(l.variant_id, wh, d.id);
      if l.quantity > avail then raise exception 'Line %: only % available to reserve (% asked for)', l.line_no, avail, l.quantity; end if;
      insert into public.stock_reservations (doc_id, variant_id, warehouse_id, quantity) values (d.id, l.variant_id, wh, l.quantity);
    end loop;

  elsif d.doc_type = 'delivery_note' then
    wh := d.warehouse_id;
    -- the reservations of this order are used up by the delivery
    update public.stock_reservations r set status = 'fulfilled'
     where r.status = 'active' and r.doc_id in (select x.id from public.trade_docs x where x.root_id = d.root_id and x.doc_type = 'stock_reservation');
    for l in select * from public.trade_doc_lines where doc_id = d.id and variant_id is not null order by line_no loop
      if wh is null then raise exception 'Choose the warehouse the goods leave from'; end if;
      avail := public.trade_available_stock(l.variant_id, wh, null);
      if l.quantity > avail then raise exception 'Line %: only % in stock (% to deliver)', l.line_no, avail, l.quantity; end if;
      insert into public.stock_movements (variant_id, warehouse_id, movement_type, quantity, reference_type, reference_id, note, created_by)
      values (l.variant_id, wh, 'issue', -l.quantity, case when d.sales_order_id is null then null else 'sales_order' end, d.sales_order_id, d.number, auth.uid());
    end loop;
    if d.delivery_id is null and d.sales_order_id is not null then
      select id into dl from public.deliveries where sales_order_id = d.sales_order_id and status in ('scheduled', 'in_transit', 'delivered') order by created_at desc limit 1;
      if dl is not null then update public.trade_docs set delivery_id = dl where id = d.id; end if;
    end if;

  elsif d.doc_type = 'proof_of_delivery' then
    if length(btrim(coalesce(d.data ->> 'received_by', ''))) < 2 then raise exception 'Enter the name of the person who received the goods'; end if;
    dl := d.delivery_id;
    if dl is not null then
      update public.deliveries set status = 'delivered', delivered_at = coalesce(delivered_at, now()),
             recipient_name = coalesce(recipient_name, left(d.data ->> 'received_by', 120))
       where id = dl and status = 'in_transit';
    end if;

  elsif d.doc_type = 'etims_invoice' then
    if length(btrim(coalesce(d.data ->> 'kra_invoice_no', ''))) < 4 then raise exception 'Enter the KRA control unit invoice number from eTIMS'; end if;
    vat := coalesce(nullif(d.data ->> 'vat_rate', '')::numeric, 16);
    if vat < 0 or vat > 30 then raise exception 'The VAT rate must be between 0 and 30'; end if;
    if d.invoice_id is null and d.sales_order_id is not null then
      select * into inv from public.invoices where sales_order_id = d.sales_order_id and status <> 'void' and deleted_at is null order by created_at desc limit 1;
      if found then update public.trade_docs set invoice_id = inv.id where id = d.id; end if;
    else
      select * into inv from public.invoices where id = d.invoice_id;
    end if;
    if inv.id is not null and inv.status = 'draft' then raise exception 'Invoice % is still a draft. Issue it in Finance first.', inv.number; end if;

  elsif d.doc_type = 'payment_receipt' then
    rec := btrim(coalesce(d.data ->> 'payment_reference', ''));
    if length(rec) < 3 then raise exception 'Enter the payment reference (M-Pesa code, bank reference or cheque number)'; end if;
    if d.total <= 0 then raise exception 'Enter the amount received'; end if;
    mth := case lower(btrim(coalesce(d.data ->> 'method', '')))
             when 'm-pesa' then 'mpesa' when 'mpesa' then 'mpesa' when 'cash' then 'cash' when 'cheque' then 'cheque'
             when 'bank transfer' then 'bank' when 'bank' then 'bank' when '' then 'bank' else 'other' end;
    paid := coalesce(nullif(d.data ->> 'paid_on', '')::date, current_date);
    if d.invoice_id is null and d.sales_order_id is not null then
      select * into inv from public.invoices where sales_order_id = d.sales_order_id and status in ('issued', 'partially_paid') and deleted_at is null order by created_at desc limit 1;
      if found then update public.trade_docs set invoice_id = inv.id where id = d.id; end if;
    elsif d.invoice_id is not null then
      select * into inv from public.invoices where id = d.invoice_id;
    end if;
    if inv.id is not null then
      perform set_config('app.trade_sync', 'off', true);
      perform public.record_invoice_payment(inv.id, d.total, paid, mth, rec);
      perform set_config('app.trade_sync', '', true);
      perform public.trade_log(d.id, 'payment recorded', 'on invoice ' || inv.number);
    end if;
  end if;
end;
$$;

create or replace function public.trade_issue_internal(p_doc uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.trade_docs%rowtype; t public.doc_types%rowtype;
begin
  select * into d from public.trade_docs where id = p_doc for update;
  select * into t from public.doc_types where key = d.doc_type;
  if t.has_lines and not exists (select 1 from public.trade_doc_lines where doc_id = d.id) then raise exception 'Add at least one line before issuing'; end if;
  perform public.trade_apply_issue(p_doc);
  perform public.trade_apply_issue_sales(p_doc);
  update public.trade_docs set status = 'issued', issued_by = auth.uid(), issued_at = now() where id = p_doc;
  perform public.trade_log(p_doc, 'issued', null);
  perform public.trade_auto_advance(p_doc);
end;
$$;

-- Releasing a stock hold is routine: warehouse staff may cancel an issued reservation (anything else issued still needs a manager).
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

-- Cancelling a reservation gives the stock back
create or replace function public.trg_trade_release_reservations()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.stock_reservations set status = 'released' where doc_id = new.id and status = 'active';
  return new;
end;
$$;
create trigger trade_docs_release_reservations after update of status on public.trade_docs
  for each row when (new.status = 'cancelled' and old.status is distinct from 'cancelled') execute function public.trg_trade_release_reservations();

-- ---------------------------------------------------------------------
-- Automatic documents as the existing records progress
-- ---------------------------------------------------------------------
create or replace function public.trade_auto_doc(
  p_type text, p_customer uuid, p_title text, p_parent uuid, p_status text, p_links jsonb, p_lines jsonb, p_data jsonb, p_currency text
) returns uuid language plpgsql security definer set search_path = public as $$
declare nid uuid; num text; root uuid;
begin
  num := public.trade_next_number(p_type);
  select root_id into root from public.trade_docs where id = p_parent;
  insert into public.trade_docs (doc_type, number, status, title, customer_id, parent_id, root_id, currency, data,
                                 enquiry_id, quotation_id, sales_order_id, delivery_id, invoice_id, issued_at)
  values (p_type, num, p_status, left(p_title, 200), p_customer, p_parent, root, coalesce(p_currency, 'KES'), coalesce(p_data, '{}'::jsonb),
          nullif(p_links ->> 'enquiry_id', '')::uuid, nullif(p_links ->> 'quotation_id', '')::uuid, nullif(p_links ->> 'sales_order_id', '')::uuid,
          nullif(p_links ->> 'delivery_id', '')::uuid, nullif(p_links ->> 'invoice_id', '')::uuid,
          case when p_status in ('issued', 'completed') then now() end)
  returning id into nid;
  update public.trade_docs set root_id = coalesce(root_id, nid) where id = nid;
  if p_lines is not null then perform public.trade_set_lines(nid, p_lines); end if;
  insert into public.trade_doc_events (doc_id, actor, action, detail) values (nid, null, 'created', num || ' (automatically)');
  if p_status in ('issued', 'completed') then insert into public.trade_doc_events (doc_id, actor, action, detail) values (nid, null, 'issued', 'automatically'); end if;
  return nid;
end;
$$;

create or replace function public.trade_sync_on()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(current_setting('app.trade_sync', true), '') <> 'off' and public.auto_rule_active('trade_sales_sync');
$$;

-- customer enquiry
create or replace function public.trg_trade_enquiry()
returns trigger language plpgsql security definer set search_path = public as $$
declare q numeric; txt text;
begin
  if new.customer_id is null or not public.trade_sync_on() then return new; end if;
  q := coalesce(nullif(substring(coalesce(new.quantity_text, '') from '[0-9]+(?:\.[0-9]+)?'), '')::numeric, 1);
  if q <= 0 then q := 1; end if;
  txt := coalesce(nullif(btrim(new.product_text), ''), nullif(btrim(left(new.message, 200)), ''), 'Enquiry ' || new.reference);
  perform public.trade_auto_doc('customer_enquiry', new.customer_id, 'Enquiry ' || new.reference, null, 'issued', jsonb_build_object('enquiry_id', new.id),
    jsonb_build_array(jsonb_build_object('description', txt, 'quantity', q, 'product_id', new.product_id)),
    jsonb_build_object('needed_by', coalesce(new.required_by::text, ''), 'delivery_location', coalesce(new.delivery_location, ''), 'message', coalesce(left(new.message, 1000), '')), null);
  perform public.auto_record_event('trade_sales_sync', 1);
  return new;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return new;
end;
$$;
create trigger enquiries_trade_doc after insert on public.enquiries for each row execute function public.trg_trade_enquiry();

-- quotation sent / accepted
create or replace function public.trg_trade_quotation()
returns trigger language plpgsql security definer set search_path = public as $$
declare did uuid; par uuid;
begin
  if new.customer_id is null or not public.trade_sync_on() then return new; end if;
  if new.status not in ('sent', 'accepted') or old.status is not distinct from new.status then return new; end if;
  select id into did from public.trade_docs where quotation_id = new.id and doc_type = 'sales_quotation' and status <> 'cancelled' and deleted_at is null limit 1;
  if did is null then
    select id into par from public.trade_docs where enquiry_id = new.enquiry_id and doc_type = 'customer_enquiry' and deleted_at is null order by created_at limit 1;
    did := public.trade_auto_doc('sales_quotation', new.customer_id, 'Quotation ' || new.number, par, 'issued',
      jsonb_build_object('enquiry_id', new.enquiry_id, 'quotation_id', new.id),
      (select coalesce(jsonb_agg(jsonb_build_object('description', i.description, 'quantity', i.quantity, 'unit_price', i.unit_price, 'product_id', i.product_id, 'unit_id', i.unit_id) order by i.line_no), '[]'::jsonb)
         from public.quotation_items i where i.quotation_id = new.id),
      jsonb_build_object('valid_until', coalesce(new.valid_until::text, ''), 'payment_terms', coalesce(new.payment_terms, ''), 'delivery_terms', coalesce(new.delivery_terms, '')), new.currency);
    perform public.auto_record_event('trade_sales_sync', 1);
  end if;
  if new.status = 'accepted' then
    update public.trade_docs set status = 'completed', completed_at = now() where id = did and status = 'issued';
    insert into public.trade_doc_events (doc_id, actor, action, detail) values (did, null, 'completed', 'quotation accepted by the customer');
  end if;
  return new;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return new;
end;
$$;
create trigger quotations_trade_doc after update of status on public.quotations for each row execute function public.trg_trade_quotation();

-- order placed (deferred, so the order's lines exist when the document is made)
create or replace function public.trg_trade_order()
returns trigger language plpgsql security definer set search_path = public as $$
declare par uuid; cust public.customers%rowtype;
begin
  if not public.trade_sync_on() then return null; end if;
  if exists (select 1 from public.trade_docs where sales_order_id = new.id and doc_type = 'sales_order' and deleted_at is null) then return null; end if;
  select id into par from public.trade_docs where quotation_id = new.quotation_id and doc_type = 'sales_quotation' and new.quotation_id is not null and deleted_at is null order by created_at limit 1;
  perform public.trade_auto_doc('sales_order', new.customer_id, 'Order ' || new.number, par, 'issued',
    jsonb_build_object('sales_order_id', new.id, 'quotation_id', new.quotation_id),
    (select coalesce(jsonb_agg(jsonb_build_object('description', i.description, 'quantity', i.quantity, 'unit_price', i.unit_price, 'product_id', i.product_id, 'unit_id', i.unit_id) order by i.line_no), '[]'::jsonb)
       from public.sales_order_items i where i.order_id = new.id),
    jsonb_build_object('delivery_address', coalesce(new.delivery_address, '')), new.currency);
  perform public.auto_record_event('trade_sales_sync', 1);
  return null;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return null;
end;
$$;
create constraint trigger sales_orders_trade_doc after insert on public.sales_orders deferrable initially deferred for each row execute function public.trg_trade_order();

-- delivery in transit / delivered
create or replace function public.trg_trade_delivery()
returns trigger language plpgsql security definer set search_path = public as $$
declare o public.sales_orders%rowtype; sod uuid; dn uuid; lines jsonb;
begin
  if not public.trade_sync_on() or new.status not in ('in_transit', 'delivered') or old.status is not distinct from new.status then return new; end if;
  select * into o from public.sales_orders where id = new.sales_order_id;
  if not found then return new; end if;
  select id into sod from public.trade_docs where sales_order_id = o.id and doc_type = 'sales_order' and deleted_at is null order by created_at limit 1;
  select id into dn from public.trade_docs where delivery_id = new.id and doc_type = 'delivery_note' and status <> 'cancelled' and deleted_at is null limit 1;
  if dn is null then
    select coalesce(jsonb_agg(jsonb_build_object('description', i.description, 'quantity', i.quantity, 'product_id', i.product_id, 'unit_id', i.unit_id) order by i.line_no), '[]'::jsonb)
      into lines from public.sales_order_items i where i.order_id = o.id;
    dn := public.trade_auto_doc('delivery_note', o.customer_id, 'Delivery ' || new.number, sod, 'issued',
      jsonb_build_object('sales_order_id', o.id, 'delivery_id', new.id), lines,
      jsonb_build_object('vehicle_reg', coalesce(new.vehicle_reg, ''), 'driver_name', coalesce(new.driver_name, ''), 'delivery_address', coalesce(o.delivery_address, '')), o.currency);
    perform public.auto_record_event('trade_sales_sync', 1);
  end if;
  if new.status = 'delivered' and not exists (select 1 from public.trade_docs where delivery_id = new.id and doc_type = 'proof_of_delivery' and status <> 'cancelled' and deleted_at is null) then
    select coalesce(jsonb_agg(jsonb_build_object('description', l.description, 'quantity', l.quantity, 'product_id', l.product_id, 'unit_id', l.unit_id) order by l.line_no), '[]'::jsonb)
      into lines from public.trade_doc_lines l where l.doc_id = dn;
    perform public.trade_auto_doc('proof_of_delivery', o.customer_id, 'Proof of delivery ' || new.number, dn, 'issued',
      jsonb_build_object('sales_order_id', o.id, 'delivery_id', new.id), lines,
      jsonb_build_object('received_by', coalesce(nullif(new.recipient_name, ''), 'Recipient not recorded'), 'received_on', coalesce(to_char(new.delivered_at, 'YYYY-MM-DD'), to_char(now(), 'YYYY-MM-DD'))), o.currency);
    perform public.auto_record_event('trade_sales_sync', 1);
  end if;
  return new;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return new;
end;
$$;
create trigger deliveries_trade_doc after update of status on public.deliveries for each row execute function public.trg_trade_delivery();

-- invoice issued -> eTIMS invoice (draft: waits for the KRA number)
create or replace function public.trg_trade_invoice()
returns trigger language plpgsql security definer set search_path = public as $$
declare par uuid; eid uuid;
begin
  if not public.trade_sync_on() or new.status <> 'issued' or old.status is not distinct from new.status then return new; end if;
  if exists (select 1 from public.trade_docs where invoice_id = new.id and doc_type = 'etims_invoice' and status <> 'cancelled' and deleted_at is null) then return new; end if;
  -- the chain may already have an eTIMS draft (created when the proof of delivery was issued): attach the invoice to it
  select id into eid from public.trade_docs where doc_type = 'etims_invoice' and sales_order_id = new.sales_order_id and new.sales_order_id is not null
     and invoice_id is null and status = 'draft' and deleted_at is null order by created_at desc limit 1;
  if eid is not null then
    update public.trade_docs set invoice_id = new.id, data = data || jsonb_build_object('vat_rate', new.tax_rate::text) where id = eid;
    perform public.trade_set_lines(eid, (select coalesce(jsonb_agg(jsonb_build_object('description', i.description, 'quantity', i.quantity, 'unit_price', i.unit_price) order by i.line_no), '[]'::jsonb)
       from public.invoice_items i where i.invoice_id = new.id));
    perform public.trade_log(eid, 'linked to invoice', new.number);
  else
  select id into par from public.trade_docs where sales_order_id = new.sales_order_id and new.sales_order_id is not null and doc_type in ('proof_of_delivery', 'delivery_note', 'sales_order') and deleted_at is null
    order by case doc_type when 'proof_of_delivery' then 1 when 'delivery_note' then 2 else 3 end, created_at desc limit 1;
  eid := public.trade_auto_doc('etims_invoice', new.customer_id, 'Invoice ' || new.number, par, 'draft',
    jsonb_build_object('sales_order_id', new.sales_order_id, 'invoice_id', new.id),
    (select coalesce(jsonb_agg(jsonb_build_object('description', i.description, 'quantity', i.quantity, 'unit_price', i.unit_price) order by i.line_no), '[]'::jsonb)
       from public.invoice_items i where i.invoice_id = new.id),
    jsonb_build_object('vat_rate', new.tax_rate::text), new.currency);
  end if;
  perform public.auto_notify_perm('trade_sales_sync', 'trade.finance', null, 'eTIMS invoice waiting for the KRA number',
    'Invoice ' || new.number || ' was issued. Enter the KRA control unit invoice number on the eTIMS Tax Invoice and issue it.', '/admin/trade/doc/' || eid, 'warning', 'etims:' || new.id);
  perform public.auto_record_event('trade_sales_sync', 1);
  return new;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return new;
end;
$$;
create trigger invoices_trade_doc after update of status on public.invoices for each row execute function public.trg_trade_invoice();

-- payment recorded -> payment receipt (a payment recorded by a Payment Receipt does not make a second one)
create or replace function public.trg_trade_payment()
returns trigger language plpgsql security definer set search_path = public as $$
declare inv public.invoices%rowtype; par uuid;
begin
  if not public.trade_sync_on() then return new; end if;
  select * into inv from public.invoices where id = new.invoice_id;
  if not found then return new; end if;
  select id into par from public.trade_docs where invoice_id = inv.id and doc_type = 'etims_invoice' and status <> 'cancelled' and deleted_at is null order by created_at desc limit 1;
  perform public.trade_auto_doc('payment_receipt', inv.customer_id, 'Payment for ' || inv.number, par, 'issued',
    jsonb_build_object('sales_order_id', inv.sales_order_id, 'invoice_id', inv.id), null,
    jsonb_build_object('payment_reference', coalesce(new.reference, ''), 'method', coalesce(new.method, ''), 'paid_on', new.paid_on::text), inv.currency);
  update public.trade_docs set total = new.amount
   where id = (select id from public.trade_docs where invoice_id = inv.id and doc_type = 'payment_receipt' order by created_at desc limit 1);
  perform public.auto_record_event('trade_sales_sync', 1);
  return new;
exception when others then
  perform public.auto_record_failure('trade_sales_sync', sqlerrm);
  return new;
end;
$$;
create trigger invoice_payments_trade_doc after insert on public.invoice_payments for each row execute function public.trg_trade_payment();

-- ---------------------------------------------------------------------
-- Customer statement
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
                                  where i.customer_id = p_customer and i.status <> 'void' and i.deleted_at is null and p.paid_on < p_from), 0);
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

revoke all on function
  public.trg_trade_inherit_links(), public.trade_available_stock(uuid, uuid, uuid), public.trade_apply_issue_sales(uuid), public.trg_trade_release_reservations(),
  public.trade_auto_doc(text, uuid, text, uuid, text, jsonb, jsonb, jsonb, text), public.trade_sync_on(), public.trg_trade_enquiry(), public.trg_trade_quotation(),
  public.trg_trade_order(), public.trg_trade_delivery(), public.trg_trade_invoice(), public.trg_trade_payment()
from public, anon, authenticated;
revoke all on function public.trade_build_statement(uuid, date, date) from public, anon;
grant execute on function public.trade_build_statement(uuid, date, date) to authenticated;

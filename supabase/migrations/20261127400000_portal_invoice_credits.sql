-- The customer's invoice view must show credit notes and refunds, otherwise total - paid no longer equals the balance.
create or replace function public.portal_invoice(p_invoice uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare cid uuid := public.portal_customer_id(); i public.invoices%rowtype; t public.invoice_totals%rowtype;
begin
  if cid is null then return null; end if;
  select * into i from public.invoices where id = p_invoice and customer_id = cid and deleted_at is null and status in ('issued', 'partially_paid', 'paid');
  if not found then return null; end if;
  select * into t from public.invoice_totals where invoice_id = i.id;
  return jsonb_build_object(
    'id', i.id, 'number', i.number, 'status', i.status, 'currency', i.currency, 'issue_date', i.issue_date, 'due_date', i.due_date, 'tax_rate', i.tax_rate,
    'notes', i.notes,
    'customer', (select jsonb_build_object('company', c.company_name, 'contact', c.contact_name, 'email', c.email, 'phone', c.phone, 'location', c.location) from public.customers c where c.id = cid),
    'overdue', (i.status in ('issued', 'partially_paid') and i.due_date is not null and i.due_date < current_date),
    'order_id', (select o.id from public.sales_orders o where o.id = i.sales_order_id and o.customer_id = cid),
    'order_number', (select o.number from public.sales_orders o where o.id = i.sales_order_id and o.customer_id = cid),
    'subtotal', t.subtotal, 'tax', t.tax, 'total', t.total, 'paid', t.paid, 'balance', t.balance, 'credited', t.credited, 'refunded', t.refunded,
    'items', coalesce((select jsonb_agg(jsonb_build_object('line_no', x.line_no, 'description', x.description, 'quantity', x.quantity, 'unit_price', x.unit_price,
                'line_total', round(x.quantity * x.unit_price, 2)) order by x.line_no) from public.invoice_items x where x.invoice_id = i.id), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('paid_on', y.paid_on, 'amount', y.amount, 'method', y.method, 'reference', y.reference) order by y.paid_on, y.created_at)
                from public.invoice_payments y where y.invoice_id = i.id), '[]'::jsonb),
    'credits', coalesce((select jsonb_agg(jsonb_build_object('number', d.number, 'date', c2.created_at::date, 'amount', c2.amount) order by c2.created_at)
                from public.invoice_credits c2 join public.trade_docs d on d.id = c2.doc_id where c2.invoice_id = i.id), '[]'::jsonb)
  );
end;
$$;
revoke all on function public.portal_invoice(uuid) from public, anon;
grant execute on function public.portal_invoice(uuid) to authenticated;

-- Central operations dashboard: one call returns every figure the Documents dashboard shows.
-- Money figures need finance access; tender figures need contract or tender access.
create or replace function public.trade_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb; money_ok boolean; tender_ok boolean; m jsonb := null; t jsonb := null;
begin
  if not public.can('trade.view', 'trade') then raise exception 'Not permitted'; end if;
  money_ok := public.can('trade.finance', 'trade') or public.can('trade.manage', 'trade') or public.can('finance.view', 'finance');
  tender_ok := public.can('trade.contracts', 'trade') or public.can('trade.manage', 'trade') or public.can('tenders.view', 'tenders');

  if money_ok then
    m := jsonb_build_object(
      'receivable', (select coalesce(sum(t0.balance), 0) from public.invoices i join public.invoice_totals t0 on t0.invoice_id = i.id
                      where i.status in ('issued', 'partially_paid') and i.deleted_at is null and t0.balance > 0),
      'receivable_overdue', (select coalesce(sum(t0.balance), 0) from public.invoices i join public.invoice_totals t0 on t0.invoice_id = i.id
                      where i.status in ('issued', 'partially_paid') and i.deleted_at is null and t0.balance > 0 and i.due_date < current_date),
      'receivable_overdue_count', (select count(*) from public.invoices i join public.invoice_totals t0 on t0.invoice_id = i.id
                      where i.status in ('issued', 'partially_paid') and i.deleted_at is null and t0.balance > 0 and i.due_date < current_date),
      'payable', (select coalesce(sum(t0.balance), 0) from public.supplier_bills b join public.bill_totals t0 on t0.bill_id = b.id
                      where b.status in ('approved', 'partially_paid') and b.deleted_at is null and t0.balance > 0),
      'payable_overdue', (select coalesce(sum(t0.balance), 0) from public.supplier_bills b join public.bill_totals t0 on t0.bill_id = b.id
                      where b.status in ('approved', 'partially_paid') and b.deleted_at is null and t0.balance > 0 and b.due_date < current_date),
      'payable_overdue_count', (select count(*) from public.supplier_bills b join public.bill_totals t0 on t0.bill_id = b.id
                      where b.status in ('approved', 'partially_paid') and b.deleted_at is null and t0.balance > 0 and b.due_date < current_date),
      'vouchers_unpaid_count', (select count(*) from public.trade_docs where doc_type = 'payment_voucher' and status = 'issued' and deleted_at is null),
      'vouchers_unpaid_amount', (select coalesce(sum(total), 0) from public.trade_docs where doc_type = 'payment_voucher' and status = 'issued' and deleted_at is null),
      'credits_30d', (select coalesce(sum(amount), 0) from public.invoice_credits where created_at > now() - interval '30 days'),
      'refunds_30d', (select coalesce(sum(amount), 0) from public.invoice_refunds where paid_on > current_date - 30)
    );
  end if;

  if tender_ok then
    t := jsonb_build_object(
      'deadlines', coalesce((select jsonb_agg(x order by x.submission_deadline) from (
          select id, reference, title, procuring_entity, submission_deadline, bid_status from public.tenders
           where deleted_at is null and submission_status = 'not_submitted' and bid_status in ('monitoring', 'preparing', 'ready')
             and submission_deadline is not null and submission_deadline between now() and now() + interval '30 days'
           order by submission_deadline limit 6) x), '[]'::jsonb),
      'missed_deadlines', (select count(*) from public.tenders where deleted_at is null and submission_status = 'not_submitted' and bid_status in ('monitoring', 'preparing', 'ready') and submission_deadline < now()),
      'awaiting_award', (select count(*) from public.tenders where deleted_at is null and submission_status in ('submitted', 'late') and award_outcome = 'pending'),
      'won', (select count(*) from public.tenders where deleted_at is null and award_outcome = 'won'),
      'lost', (select count(*) from public.tenders where deleted_at is null and award_outcome = 'lost'),
      'overdue_lines', (select count(*) from public.trade_doc_lines l join public.trade_docs d on d.id = l.doc_id
                         where d.doc_type = 'delivery_schedule' and d.status = 'issued' and d.deleted_at is null and l.delivery_date < current_date and l.delivered_qty < l.quantity),
      'due_soon_lines', (select count(*) from public.trade_doc_lines l join public.trade_docs d on d.id = l.doc_id
                         where d.doc_type = 'delivery_schedule' and d.status = 'issued' and d.deleted_at is null and l.delivery_date between current_date and current_date + 7 and l.delivered_qty < l.quantity)
    );
  end if;

  select jsonb_build_object(
    'pending_approvals', (select count(*) from public.trade_docs where status = 'pending_approval' and deleted_at is null),
    'oldest_pending_days', (select coalesce(max(extract(day from now() - created_at)), 0) from public.trade_docs where status = 'pending_approval' and deleted_at is null),
    'pending_by_type', coalesce((select jsonb_object_agg(doc_type, n) from (select doc_type, count(*) n from public.trade_docs where status = 'pending_approval' and deleted_at is null group by doc_type) x), '{}'::jsonb),
    'drafts', (select count(*) from public.trade_docs where status in ('draft', 'rejected') and deleted_at is null),
    'rejected', (select count(*) from public.trade_docs where status = 'rejected' and deleted_at is null),
    'issued_open', (select count(*) from public.trade_docs where status = 'issued' and deleted_at is null),
    'completed_30d', (select count(*) from public.trade_docs where status = 'completed' and completed_at > now() - interval '30 days' and deleted_at is null),
    'chains', coalesce((select jsonb_object_agg(chain, jsonb_build_object('open', open_n, 'completed', done_n, 'draft', draft_n)) from (
        select t0.chain,
               count(*) filter (where d.status in ('pending_approval', 'approved', 'issued')) open_n,
               count(*) filter (where d.status = 'completed' and d.completed_at > now() - interval '30 days') done_n,
               count(*) filter (where d.status in ('draft', 'rejected')) draft_n
          from public.trade_docs d join public.doc_types t0 on t0.key = d.doc_type
         where d.deleted_at is null and d.status <> 'cancelled' group by t0.chain) c), '{}'::jsonb),
    'activity', coalesce((select jsonb_agg(jsonb_build_object('day', g::date, 'n', coalesce(c.n, 0)) order by g) from generate_series(current_date - 13, current_date, interval '1 day') g
        left join (select created_at::date d, count(*) n from public.trade_docs where created_at > now() - interval '15 days' and deleted_at is null group by 1) c on c.d = g::date), '[]'::jsonb),
    'active_reservations', (select count(*) from public.stock_reservations where status = 'active'),
    'money', m,
    'tenders', t
  ) into r;
  return r;
end;
$$;
revoke all on function public.trade_overview() from public, anon;
grant execute on function public.trade_overview() to authenticated;

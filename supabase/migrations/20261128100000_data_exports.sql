-- CSV exports of transactions, employees and payroll.
-- Each has its own permission that is NOT given to any role by default: the owner assigns them
-- under Settings > Roles & permissions (the super admin always has them). The data is read inside
-- these functions, so the export permission alone is enough and nothing else about the person's
-- access has to be widened.
insert into public.permissions (key, module, description) values
  ('finance.export',        'finance', 'Download the finance transactions as a CSV file'),
  ('people.export',         'people',  'Download the employee directory as a CSV file'),
  ('people.payroll_export', 'people',  'Download payroll records as a CSV file (sensitive)')
on conflict (key) do nothing;

create or replace function public.export_transactions(p_from date, p_to date, p_kind text default null)
returns table (txn_date date, kind text, category text, amount numeric, currency text, description text, counterparty text, reference text, source text, recorded_by text)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.can('finance.export', 'finance') then raise exception 'Not permitted'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  if p_to - p_from > 1830 then raise exception 'Choose a period of five years or less'; end if;
  if p_kind is not null and p_kind not in ('income', 'expense') then raise exception 'Kind must be income or expense'; end if;
  return query
  select t.txn_date, t.kind, c.name, t.amount, t.currency, t.description, t.counterparty, t.reference, t.source, coalesce(p.full_name, p.email)
    from public.finance_transactions t
    join public.finance_categories c on c.id = t.category_id
    left join public.profiles p on p.id = t.created_by
   where t.txn_date between p_from and p_to and (p_kind is null or t.kind = p_kind)
   order by t.txn_date, t.created_at
   limit 100000;
end;
$$;

create or replace function public.export_employees(p_status text default null)
returns table (employee_no text, full_name text, work_email text, phone text, department text, job_title text, manager text, employment_type text, status text, hire_date date, end_date date, location text)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.can('people.export', 'people') then raise exception 'Not permitted'; end if;
  if p_status is not null and p_status not in ('active', 'on_notice', 'left') then raise exception 'Unknown status'; end if;
  return query
  select e.employee_no, e.full_name, e.work_email, e.phone, d.name, e.job_title, m.full_name, e.employment_type, e.status, e.hire_date, e.end_date, e.location
    from public.employees e
    left join public.departments d on d.id = e.department_id
    left join public.employees m on m.id = e.manager_id
   where e.deleted_at is null and (p_status is null or e.status = p_status)
   order by e.employee_no
   limit 20000;
end;
$$;

create or replace function public.export_payroll(p_from date, p_to date)
returns table (run_reference text, period_start date, period_end date, run_status text, paid_on date, payment_reference text, employee_no text, employee_name text, department text, gross_pay numeric, deductions numeric, net_pay numeric, note text)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.can('people.payroll_export', 'people') then raise exception 'Not permitted'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  if p_to - p_from > 1830 then raise exception 'Choose a period of five years or less'; end if;
  return query
  select r.reference, r.period_start, r.period_end, r.status, r.paid_on, r.payment_reference, e.employee_no, e.full_name, d.name, l.gross_pay, l.deductions, l.net_pay, l.note
    from public.payroll_runs r
    join public.payroll_lines l on l.run_id = r.id
    join public.employees e on e.id = l.employee_id
    left join public.departments d on d.id = e.department_id
   where r.status <> 'cancelled' and r.period_start <= p_to and r.period_end >= p_from
   order by r.period_start, r.reference, e.employee_no
   limit 100000;
end;
$$;

revoke all on function public.export_transactions(date, date, text), public.export_employees(text), public.export_payroll(date, date) from public, anon;
grant execute on function public.export_transactions(date, date, text), public.export_employees(text), public.export_payroll(date, date) to authenticated;

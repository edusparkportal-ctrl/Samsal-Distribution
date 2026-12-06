-- =====================================================================
-- EXPENSES MANAGEMENT MODULE
-- Records every business expense with a mandatory signed and stamped PDF, and moves it through three
-- SEPARATE statuses:
--   approval_status  draft -> submitted -> approved | rejected | cancelled        (approval engine, limits are policies)
--   doc_status       missing -> uploaded -> pending_review -> verified | rejected | correction_requested
--   payment_status   unpaid -> pending_approval -> approved -> paid | rejected | cancelled
-- Rules enforced in the database (not just the screens):
--   * submit needs an uploaded PDF version and a confirmation that it is scanned, signed and stamped
--   * the document must be verified before the expense can be approved; approved + verified before payment is requested
--   * the person who records an expense cannot verify it, approve it, approve its payment or record its payment
--   * documents are versioned and append-only: nothing is overwritten or deleted, and new versions are only
--     accepted while the expense is still a draft (after a rejection or a correction request)
--   * every action is written to an append-only event log, and the generic audit log
-- Users have SELECT only on the main tables; every change goes through a checked function.
-- =====================================================================

insert into public.modules (key, name, description, is_core, enabled, sort_order) values
  ('expenses', 'Expenses', 'Record, document, verify, approve and pay business expenses; petty cash, reimbursements, recurring costs and budgets.', false, true, 29)
on conflict (key) do nothing;

insert into public.permissions (key, module, description) values
  ('expenses.view',           'expenses', 'See every expense, the expense dashboard and supplier payment tracking'),
  ('expenses.record',         'expenses', 'Record expenses, upload the signed PDF and submit them (you always see your own)'),
  ('expenses.verify',         'expenses', 'Verify supporting documents: approve, reject or request a correction (Super Admin verification dashboard)'),
  ('expenses.approve',        'expenses', 'Approve expenses (first approval step in the default policy)'),
  ('expenses.approve_senior', 'expenses', 'Give the senior approval on large expenses and payments'),
  ('expenses.pay',            'expenses', 'Request payment of approved expenses and record that they were paid'),
  ('expenses.pay_approve',    'expenses', 'Approve payments of expenses'),
  ('expenses.petty',          'expenses', 'Manage petty cash funds: top-ups, counts and adjustments'),
  ('expenses.budgets',        'expenses', 'See budget status and receive budget threshold alerts'),
  ('expenses.settings',       'expenses', 'Manage expense categories, budgets and recurring expenses'),
  ('expenses.reports',        'expenses', 'Download expense reports as PDF or Excel'),
  ('expenses.audit',          'expenses', 'Read the full expense event trail')
on conflict (key) do nothing;
-- Deliberately not assigned to any role: the owner chooses who gets what. Super administrators hold every permission.

create sequence public.exp_no_seq start 1;

-- ---------------------------------------------------------------------
-- Configuration: categories, budgets, petty cash funds, recurring templates
-- ---------------------------------------------------------------------
create table public.exp_categories (
  id                  uuid primary key default gen_random_uuid(),
  name                text not null unique check (length(name) between 1 and 80),
  code                text unique check (code is null or code ~ '^[A-Z0-9-]{1,12}$'),
  finance_category_id uuid references public.finance_categories(id) on delete set null,   -- ledger category used when paid (falls back to "Operating expenses")
  description         text check (description is null or length(description) <= 300),
  is_active           boolean not null default true,
  sort_order          integer not null default 100,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
insert into public.exp_categories (name, code, sort_order) values
  ('Rent and premises', 'RENT', 10), ('Utilities', 'UTIL', 20), ('Fuel and vehicle running', 'FUEL', 30),
  ('Transport and logistics', 'TRANS', 40), ('Office supplies', 'OFFICE', 50), ('Communication and internet', 'COMMS', 60),
  ('Repairs and maintenance', 'REPAIR', 70), ('Professional fees', 'PROF', 80), ('Marketing', 'MKTG', 90),
  ('Travel and accommodation', 'TRAVEL', 100), ('Staff welfare', 'WELF', 110), ('Insurance and licences', 'INSUR', 120),
  ('Bank charges', 'BANK', 130), ('Other', 'OTHER', 900)
on conflict do nothing;

create or replace function public.guard_exp_category()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.finance_category_id is not null and not exists (select 1 from public.finance_categories f where f.id = new.finance_category_id and f.kind = 'expense') then
    raise exception 'The ledger category must be an expense category';
  end if;
  return new;
end;
$$;
create trigger exp_categories_guard before insert or update on public.exp_categories for each row execute function public.guard_exp_category();

create table public.exp_budgets (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (length(name) between 1 and 120),
  department_id uuid references public.departments(id) on delete restrict,
  category_id   uuid references public.exp_categories(id) on delete restrict,
  period_start  date not null,
  period_end    date not null,
  amount        numeric(16,2) not null check (amount >= 0),
  warn_percent  integer not null default 80 check (warn_percent between 1 and 100),
  enforcement   text not null default 'alert' check (enforcement in ('alert', 'block')),   -- block: refuse submissions that would exceed the limit
  is_active     boolean not null default true,
  notes         text check (notes is null or length(notes) <= 1000),
  created_by    uuid references public.profiles(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  check (period_end >= period_start),
  check (department_id is not null or category_id is not null)
);

create table public.exp_petty_funds (
  id                    uuid primary key default gen_random_uuid(),
  name                  text not null unique check (length(name) between 1 and 80),
  department_id         uuid references public.departments(id) on delete set null,
  custodian_employee_id uuid references public.employees(id) on delete set null,
  float_amount          numeric(16,2) not null default 0 check (float_amount >= 0),
  low_balance_alert     numeric(16,2) not null default 0 check (low_balance_alert >= 0),
  is_active             boolean not null default true,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

create table public.exp_recurring (
  id             uuid primary key default gen_random_uuid(),
  name           text not null check (length(name) between 1 and 120),
  category_id    uuid not null references public.exp_categories(id) on delete restrict,
  department_id  uuid not null references public.departments(id) on delete restrict,
  supplier_id    uuid references public.suppliers(id) on delete set null,
  amount         numeric(16,2) not null check (amount > 0),
  payment_method text not null default 'bank_transfer' check (payment_method in ('cash', 'mpesa', 'bank_transfer', 'cheque', 'card', 'petty_cash')),
  petty_fund_id  uuid references public.exp_petty_funds(id) on delete restrict,
  frequency      text not null default 'monthly' check (frequency in ('weekly', 'monthly', 'quarterly', 'yearly')),
  next_run       date not null,
  end_date       date,
  description    text not null check (length(description) between 1 and 500),
  reference      text check (reference is null or length(reference) <= 120),
  is_active      boolean not null default true,
  last_generated_on date,
  created_by     uuid references public.profiles(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  check (end_date is null or end_date >= next_run),
  check ((payment_method = 'petty_cash') = (petty_fund_id is not null))
);

-- ---------------------------------------------------------------------
-- Expenses
-- ---------------------------------------------------------------------
create table public.exp_expenses (
  id              uuid primary key default gen_random_uuid(),
  number          text not null unique default ('EX-' || to_char(now() at time zone 'Africa/Nairobi', 'YYYY') || '-' || lpad(nextval('public.exp_no_seq')::text, 5, '0')),
  kind            text not null default 'standard' check (kind in ('standard', 'reimbursement', 'petty_cash')),
  expense_date    date not null,
  category_id     uuid not null references public.exp_categories(id) on delete restrict,
  department_id   uuid not null references public.departments(id) on delete restrict,
  amount          numeric(16,2) not null check (amount > 0 and amount <= 1000000000),
  currency        text not null default 'KES' check (currency = 'KES'),
  payment_method  text not null check (payment_method in ('cash', 'mpesa', 'bank_transfer', 'cheque', 'card', 'petty_cash')),
  supplier_id     uuid references public.suppliers(id) on delete set null,
  supplier_name   text check (supplier_name is null or length(supplier_name) <= 160),   -- name at the time, or a one-off payee
  employee_id     uuid references public.employees(id) on delete restrict,              -- who is reimbursed
  petty_fund_id   uuid references public.exp_petty_funds(id) on delete restrict,
  reference       text check (reference is null or length(reference) <= 120),
  description     text not null check (length(description) between 3 and 500),
  due_date        date,
  supplier_bill_id uuid references public.supplier_bills(id) on delete set null,
  trade_doc_id    uuid references public.trade_docs(id) on delete set null,
  recurring_id    uuid references public.exp_recurring(id) on delete set null,
  approval_status text not null default 'draft' check (approval_status in ('draft', 'submitted', 'approved', 'rejected', 'cancelled')),
  doc_status      text not null default 'missing' check (doc_status in ('missing', 'uploaded', 'pending_review', 'verified', 'rejected', 'correction_requested')),
  payment_status  text not null default 'unpaid' check (payment_status in ('unpaid', 'pending_approval', 'approved', 'paid', 'rejected', 'cancelled')),
  doc_note        text check (doc_note is null or length(doc_note) <= 1000),            -- latest verifier reason
  verified_by     uuid references public.profiles(id) on delete set null,
  verified_at     timestamptz,
  verified_version integer,
  submitted_at    timestamptz,
  approved_at     timestamptz,
  paid_on         date,
  payment_reference text check (payment_reference is null or length(payment_reference) <= 120),
  created_by      uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  check ((kind = 'reimbursement') = (employee_id is not null)),
  check ((kind = 'petty_cash') = (petty_fund_id is not null)),
  check ((payment_method = 'petty_cash') = (kind = 'petty_cash'))
);
create index exp_expenses_status_idx on public.exp_expenses(approval_status, doc_status, payment_status);
create index exp_expenses_date_idx on public.exp_expenses(expense_date);
create index exp_expenses_dept_idx on public.exp_expenses(department_id, category_id);
create index exp_expenses_supplier_idx on public.exp_expenses(supplier_id) where supplier_id is not null;
create index exp_expenses_creator_idx on public.exp_expenses(created_by);

-- Versioned, append-only supporting documents (private bucket "expense-docs").
create table public.exp_documents (
  id           uuid primary key default gen_random_uuid(),
  expense_id   uuid not null references public.exp_expenses(id) on delete restrict,
  version      integer not null check (version >= 1),
  storage_path text not null unique check (storage_path ~ '^expense/[0-9]{6}/[0-9a-f-]{36}-[a-z0-9][a-z0-9._-]{0,120}$'),
  file_name    text not null check (length(file_name) between 1 and 200),
  mime_type    text not null check (mime_type = 'application/pdf'),
  size_bytes   bigint not null check (size_bytes between 1024 and 15728640),
  sha256       text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  attested     boolean not null check (attested),   -- the uploader confirmed: clear, scanned, signed and stamped
  note         text check (note is null or length(note) <= 500),
  uploaded_by  uuid references public.profiles(id) on delete set null,
  uploaded_at  timestamptz not null default now(),
  unique (expense_id, version)
);

create table public.exp_payments (
  id          uuid primary key default gen_random_uuid(),
  expense_id  uuid not null unique references public.exp_expenses(id) on delete restrict,
  amount      numeric(16,2) not null check (amount > 0),
  paid_on     date not null,
  method      text not null,
  reference   text not null check (length(reference) between 3 and 120),
  recorded_by uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);

create table public.exp_petty_entries (
  id         uuid primary key default gen_random_uuid(),
  fund_id    uuid not null references public.exp_petty_funds(id) on delete restrict,
  kind       text not null check (kind in ('topup', 'expense', 'adjustment')),
  amount     numeric(16,2) not null check (amount <> 0),     -- signed: money in is positive, money out is negative
  entry_date date not null,
  expense_id uuid references public.exp_expenses(id) on delete restrict,
  note       text check (note is null or length(note) <= 500),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check ((kind = 'topup' and amount > 0) or (kind = 'expense' and amount < 0) or kind = 'adjustment')
);
create index exp_petty_entries_fund_idx on public.exp_petty_entries(fund_id, entry_date);

-- Append-only event trail: who did what, and when, to which expense.
create table public.exp_events (
  id          bigint generated always as identity primary key,
  expense_id  uuid,
  action      text not null check (length(action) between 1 and 60),
  detail      jsonb not null default '{}'::jsonb,
  actor_id    uuid,
  actor_email text,
  at          timestamptz not null default now()
);
create index exp_events_expense_idx on public.exp_events(expense_id, at);

-- Nothing in these tables is ever changed or removed.
create or replace function public.exp_block_changes()
returns trigger language plpgsql as $$
begin
  raise exception '% is append-only: records cannot be changed or deleted', tg_table_name;
end;
$$;
create trigger exp_documents_immutable before update or delete on public.exp_documents for each row execute function public.exp_block_changes();
create trigger exp_payments_immutable before update or delete on public.exp_payments for each row execute function public.exp_block_changes();
create trigger exp_petty_entries_immutable before update or delete on public.exp_petty_entries for each row execute function public.exp_block_changes();
create trigger exp_events_immutable before update or delete on public.exp_events for each row execute function public.exp_block_changes();
create trigger exp_documents_notruncate before truncate on public.exp_documents for each statement execute function public.exp_block_changes();
create trigger exp_payments_notruncate before truncate on public.exp_payments for each statement execute function public.exp_block_changes();
create trigger exp_petty_entries_notruncate before truncate on public.exp_petty_entries for each statement execute function public.exp_block_changes();
create trigger exp_events_notruncate before truncate on public.exp_events for each statement execute function public.exp_block_changes();
create trigger exp_expenses_notruncate before truncate on public.exp_expenses for each statement execute function public.exp_block_changes();

-- An expense is never deleted, and its money fields freeze once it leaves draft.
create or replace function public.guard_exp_expense()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'DELETE' then raise exception 'Expenses cannot be deleted. Cancel the expense instead.'; end if;
  if old.approval_status <> 'draft' and (
       new.amount, new.category_id, new.department_id, new.expense_date, new.supplier_id, new.employee_id, new.payment_method, new.petty_fund_id, new.kind, new.created_by)
     is distinct from
       (old.amount, old.category_id, old.department_id, old.expense_date, old.supplier_id, old.employee_id, old.payment_method, old.petty_fund_id, old.kind, old.created_by) then
    raise exception 'This expense can no longer be changed after it has been submitted';
  end if;
  return new;
end;
$$;
create trigger exp_expenses_guard before update or delete on public.exp_expenses for each row execute function public.guard_exp_expense();

create trigger exp_categories_updated before update on public.exp_categories for each row execute function public.set_updated_at();
create trigger exp_budgets_updated before update on public.exp_budgets for each row execute function public.set_updated_at();
create trigger exp_petty_funds_updated before update on public.exp_petty_funds for each row execute function public.set_updated_at();
create trigger exp_recurring_updated before update on public.exp_recurring for each row execute function public.set_updated_at();
create trigger exp_expenses_updated before update on public.exp_expenses for each row execute function public.set_updated_at();

create trigger exp_categories_audit after insert or update or delete on public.exp_categories for each row execute function public.audit_row('full');
create trigger exp_budgets_audit after insert or update or delete on public.exp_budgets for each row execute function public.audit_row('full');
create trigger exp_petty_funds_audit after insert or update or delete on public.exp_petty_funds for each row execute function public.audit_row('full');
create trigger exp_recurring_audit after insert or update or delete on public.exp_recurring for each row execute function public.audit_row('full');
create trigger exp_expenses_audit after insert or update or delete on public.exp_expenses for each row execute function public.audit_row('full');
create trigger exp_documents_audit after insert on public.exp_documents for each row execute function public.audit_row('full');
create trigger exp_payments_audit after insert on public.exp_payments for each row execute function public.audit_row('full');

-- ---------------------------------------------------------------------
-- Extend the shared engines: approval subjects and ledger source
-- ---------------------------------------------------------------------
alter table public.approval_policies drop constraint approval_policies_subject_check;
alter table public.approval_policies add constraint approval_policies_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment', 'trade_tender', 'exp_txn', 'exp_payment'));
alter table public.approval_requests drop constraint approval_requests_subject_check;
alter table public.approval_requests add constraint approval_requests_subject_check
  check (subject in ('leave', 'expense', 'bill', 'payroll', 'trade_requisition', 'trade_purchase', 'trade_payment', 'trade_credit', 'trade_refund', 'trade_adjustment', 'trade_tender', 'exp_txn', 'exp_payment'));

do $$
declare src text;
begin
  select pg_get_constraintdef(oid) into src from pg_constraint where conrelid = 'public.finance_transactions'::regclass and conname = 'finance_transactions_source_check';
  if src is null then raise exception 'finance_transactions_source_check not found'; end if;
  alter table public.finance_transactions drop constraint finance_transactions_source_check;
  alter table public.finance_transactions add constraint finance_transactions_source_check
    check (source in ('manual', 'invoice_payment', 'bill_payment', 'expense_claim', 'payroll', 'invoice_credit', 'invoice_refund', 'bill_credit', 'expense_payment'));
end $$;

-- Default approval limits (editable in Settings > Approval policies). Amounts from KES 50,000 need a second, senior approval.
do $$
declare pid uuid;
begin
  insert into public.approval_policies (subject, name, min_amount) values ('exp_txn', 'Expenses under KES 50,000: one approval', 0) returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Expense approver', 'permission', 'expenses.approve');
  insert into public.approval_policies (subject, name, min_amount) values ('exp_txn', 'Expenses of KES 50,000 and above: approver then senior', 50000) returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values
    (pid, 1, 'Expense approver', 'permission', 'expenses.approve'), (pid, 2, 'Senior approver', 'permission', 'expenses.approve_senior');
  insert into public.approval_policies (subject, name, min_amount) values ('exp_payment', 'Payments under KES 50,000: one approval', 0) returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values (pid, 1, 'Payment approver', 'permission', 'expenses.pay_approve');
  insert into public.approval_policies (subject, name, min_amount) values ('exp_payment', 'Payments of KES 50,000 and above: approver then senior', 50000) returning id into pid;
  insert into public.approval_policy_steps (policy_id, step_no, label, approver_type, permission_key) values
    (pid, 1, 'Payment approver', 'permission', 'expenses.pay_approve'), (pid, 2, 'Senior approver', 'permission', 'expenses.approve_senior');
end $$;

-- Notification rules (managers can switch each on or off, and in-app / email, in Automation)
insert into public.automation_rules (key, name, description, category, kind, module, schedule_minutes, params, params_help, sort_order, email_capable) values
  ('exp_doc_review', 'Expense documents to verify', 'Tells the verifiers when an expense is submitted with its signed PDF, and tells the person who recorded it when the document is verified, rejected or sent back for correction.', 'reports', 'event', 'expenses', null, '{}', '{}', 140, false),
  ('exp_budget_alerts', 'Expense budget alerts', 'Tells budget owners and the department head when an expense takes a budget to its warning level or past its limit.', 'reports', 'event', 'expenses', null, '{}', '{}', 141, false),
  ('exp_flow', 'Expenses ready for the next step', 'Tells the right people when an expense is approved and verified (ready for a payment request), when a payment is approved (ready to record) and when it has been paid.', 'system', 'event', 'expenses', null, '{}', '{}', 142, false),
  ('exp_recurring', 'Recurring expenses', 'Each day, creates a DRAFT expense for every recurring expense that has come due and tells its owner to upload the signed PDF and submit it. Nothing is approved or paid automatically.', 'reports', 'scheduled', 'expenses', 1440, '{}', '{}', 143, false),
  ('exp_petty_low', 'Petty cash running low', 'Tells the petty cash managers when a fund falls to its low-balance level.', 'reports', 'event', 'expenses', null, '{}', '{}', 144, false)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------
-- Helpers (internal)
-- ---------------------------------------------------------------------
create or replace function public.exp_log(p_expense uuid, p_action text, p_detail jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare em text;
begin
  if auth.uid() is not null then select email into em from public.profiles where id = auth.uid(); end if;
  insert into public.exp_events (expense_id, action, detail, actor_id, actor_email) values (p_expense, p_action, coalesce(p_detail, '{}'::jsonb), auth.uid(), em);
end;
$$;

create or replace function public.exp_notify(p_rule text, p_perm text, p_also uuid, p_title text, p_body text, p_link text, p_sev text, p_dedupe text)
returns integer language plpgsql security definer set search_path = public as $$
begin
  if not public.auto_rule_active(p_rule) then return 0; end if;
  return public.auto_notify_perm(p_rule, p_perm, p_also, p_title, p_body, p_link, p_sev, p_dedupe);
end;
$$;

create or replace function public.exp_notify_user(p_rule text, p_user uuid, p_title text, p_body text, p_link text, p_sev text, p_dedupe text)
returns integer language plpgsql security definer set search_path = public as $$
begin
  if p_user is null or not public.auto_rule_active(p_rule) then return 0; end if;
  return public.auto_notify(p_rule, p_user, p_title, p_body, p_link, p_sev, p_dedupe);
end;
$$;

-- Anyone who works with expenses (used to show the dashboard and the config lists).
create or replace function public.exp_is_member()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    public.can('expenses.view', 'expenses') or public.can('expenses.record', 'expenses') or public.can('expenses.verify', 'expenses')
    or public.can('expenses.approve', 'expenses') or public.can('expenses.approve_senior', 'expenses') or public.can('expenses.pay', 'expenses')
    or public.can('expenses.pay_approve', 'expenses') or public.can('expenses.petty', 'expenses') or public.can('expenses.budgets', 'expenses')
    or public.can('expenses.settings', 'expenses') or public.can('expenses.reports', 'expenses') or public.can('expenses.audit', 'expenses'));
$$;

-- Everyone except "record only" staff may see the whole register; recorders see their own.
create or replace function public.exp_sees_all()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    public.can('expenses.view', 'expenses') or public.can('expenses.verify', 'expenses') or public.can('expenses.approve', 'expenses')
    or public.can('expenses.approve_senior', 'expenses') or public.can('expenses.pay', 'expenses') or public.can('expenses.pay_approve', 'expenses')
    or public.can('expenses.reports', 'expenses') or public.can('expenses.audit', 'expenses'));
$$;

create or replace function public.exp_can_view(p_expense uuid, p_creator uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and public.module_enabled('expenses') and (
    p_creator = auth.uid()
    or public.exp_sees_all()
    or exists (select 1 from public.approval_requests r
               where r.subject in ('exp_txn', 'exp_payment') and r.record_id = p_expense
                 and (public.approval_can_decide(r.id, auth.uid()) or public.approval_user_decided(r.id, auth.uid()))));
$$;

create or replace function public.exp_cancel_requests(p_expense uuid, p_subject text)
returns void language sql security definer set search_path = public as $$
  update public.approval_requests set status = 'cancelled', decided_at = now()
   where subject = p_subject and record_id = p_expense and status = 'pending';
$$;

-- ---------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------
alter table public.exp_categories enable row level security;
alter table public.exp_budgets enable row level security;
alter table public.exp_petty_funds enable row level security;
alter table public.exp_recurring enable row level security;
alter table public.exp_expenses enable row level security;
alter table public.exp_documents enable row level security;
alter table public.exp_payments enable row level security;
alter table public.exp_petty_entries enable row level security;
alter table public.exp_events enable row level security;

revoke all on public.exp_categories, public.exp_budgets, public.exp_petty_funds, public.exp_recurring, public.exp_expenses,
  public.exp_documents, public.exp_payments, public.exp_petty_entries, public.exp_events from anon, authenticated;
revoke all on sequence public.exp_no_seq from anon, authenticated;
grant select on public.exp_expenses, public.exp_documents, public.exp_payments, public.exp_petty_entries, public.exp_events to authenticated;
-- Configuration tables are edited through the admin screens (never deleted: set them inactive).
grant select, insert, update on public.exp_categories, public.exp_budgets, public.exp_petty_funds, public.exp_recurring to authenticated;

create policy exp_categories_read on public.exp_categories for select to authenticated using (public.exp_is_member());
create policy exp_categories_ins on public.exp_categories for insert to authenticated with check (public.can('expenses.settings', 'expenses'));
create policy exp_categories_upd on public.exp_categories for update to authenticated using (public.can('expenses.settings', 'expenses')) with check (public.can('expenses.settings', 'expenses'));

create policy exp_budgets_read on public.exp_budgets for select to authenticated
  using (public.can('expenses.budgets', 'expenses') or public.can('expenses.settings', 'expenses') or public.can('expenses.view', 'expenses') or public.can('expenses.reports', 'expenses'));
create policy exp_budgets_ins on public.exp_budgets for insert to authenticated with check (public.can('expenses.settings', 'expenses') and created_by = auth.uid());
create policy exp_budgets_upd on public.exp_budgets for update to authenticated using (public.can('expenses.settings', 'expenses')) with check (public.can('expenses.settings', 'expenses'));

create policy exp_funds_read on public.exp_petty_funds for select to authenticated using (public.exp_is_member());
create policy exp_funds_ins on public.exp_petty_funds for insert to authenticated with check (public.can('expenses.petty', 'expenses'));
create policy exp_funds_upd on public.exp_petty_funds for update to authenticated using (public.can('expenses.petty', 'expenses')) with check (public.can('expenses.petty', 'expenses'));

create policy exp_recurring_read on public.exp_recurring for select to authenticated using (public.can('expenses.settings', 'expenses') or public.can('expenses.view', 'expenses'));
create policy exp_recurring_ins on public.exp_recurring for insert to authenticated with check (public.can('expenses.settings', 'expenses') and created_by = auth.uid());
create policy exp_recurring_upd on public.exp_recurring for update to authenticated using (public.can('expenses.settings', 'expenses')) with check (public.can('expenses.settings', 'expenses'));

create policy exp_expenses_read on public.exp_expenses for select to authenticated using (public.exp_can_view(id, created_by));
create policy exp_documents_read on public.exp_documents for select to authenticated
  using (exists (select 1 from public.exp_expenses e where e.id = expense_id and public.exp_can_view(e.id, e.created_by)));
create policy exp_payments_read on public.exp_payments for select to authenticated
  using (exists (select 1 from public.exp_expenses e where e.id = expense_id and public.exp_can_view(e.id, e.created_by)));
create policy exp_petty_entries_read on public.exp_petty_entries for select to authenticated using (public.can('expenses.petty', 'expenses') or public.can('expenses.view', 'expenses'));
create policy exp_events_read on public.exp_events for select to authenticated
  using (public.can('expenses.audit', 'expenses') or exists (select 1 from public.exp_expenses e where e.id = expense_id and public.exp_can_view(e.id, e.created_by)));

-- ---------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------
create or replace view public.exp_petty_balances with (security_invoker = true) as
select f.id as fund_id, f.name, f.float_amount, f.low_balance_alert, f.is_active, coalesce(sum(e.amount), 0)::numeric(16,2) as balance
from public.exp_petty_funds f left join public.exp_petty_entries e on e.fund_id = f.id
group by f.id;

-- spent = approved, pending = submitted and waiting for a decision.
create or replace view public.exp_budget_status with (security_invoker = true) as
select b.id as budget_id, b.name, b.department_id, b.category_id, b.period_start, b.period_end, b.amount as budget, b.warn_percent, b.enforcement, b.is_active,
       coalesce(sum(x.amount) filter (where x.approval_status = 'approved'), 0)::numeric(16,2) as spent,
       coalesce(sum(x.amount) filter (where x.approval_status = 'submitted'), 0)::numeric(16,2) as pending
from public.exp_budgets b
left join public.exp_expenses x on (b.department_id is null or x.department_id = b.department_id) and (b.category_id is null or x.category_id = b.category_id)
  and x.expense_date between b.period_start and b.period_end and x.approval_status in ('approved', 'submitted')
group by b.id;

create or replace view public.exp_supplier_summary with (security_invoker = true) as
select coalesce(x.supplier_id::text, 'n:' || coalesce(x.supplier_name, '')) as party_key, x.supplier_id, max(x.supplier_name) as supplier_name,
       count(*)::integer as expenses,
       coalesce(sum(x.amount), 0)::numeric(16,2) as total,
       coalesce(sum(x.amount) filter (where x.payment_status = 'paid'), 0)::numeric(16,2) as paid,
       coalesce(sum(x.amount) filter (where x.payment_status <> 'paid'), 0)::numeric(16,2) as unpaid,
       coalesce(sum(x.amount) filter (where x.payment_status <> 'paid' and x.due_date < (now() at time zone 'Africa/Nairobi')::date), 0)::numeric(16,2) as overdue
from public.exp_expenses x
where x.approval_status = 'approved' and x.kind <> 'reimbursement' and (x.supplier_id is not null or x.supplier_name is not null)
group by 1, x.supplier_id;

grant select on public.exp_petty_balances, public.exp_budget_status, public.exp_supplier_summary to authenticated;
revoke all on public.exp_petty_balances, public.exp_budget_status, public.exp_supplier_summary from anon;

-- ---------------------------------------------------------------------
-- Budget monitoring: alerts at the warning level and at 100%, and an optional hard stop
-- ---------------------------------------------------------------------
create or replace function public.exp_budget_check(p_expense uuid, p_enforce boolean)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; b record; projected numeric; pct numeric; lvl integer; head uuid; dep text; per text;
begin
  select * into e from public.exp_expenses where id = p_expense;
  if not found then return; end if;
  select name into dep from public.departments where id = e.department_id;
  for b in select * from public.exp_budget_status s where s.is_active and e.expense_date between s.period_start and s.period_end
             and (s.department_id is null or s.department_id = e.department_id) and (s.category_id is null or s.category_id = e.category_id) loop
    -- this expense may already be counted (when it is submitted or approved), so count it once
    projected := b.spent + b.pending + case when e.approval_status in ('submitted', 'approved') then 0 else e.amount end;
    if p_enforce and b.enforcement = 'block' and projected > b.budget then
      raise exception 'This would take the budget "%" over its limit (KES % of KES %). Ask a budget owner to raise the limit or reduce the amount.', b.name, to_char(projected, 'FM999,999,999,990.00'), to_char(b.budget, 'FM999,999,999,990.00');
    end if;
    if b.budget > 0 then
      pct := projected / b.budget * 100;
      lvl := case when pct >= 100 then 100 when pct >= b.warn_percent then b.warn_percent else null end;
      if lvl is not null then
        select coalesce(case when d.head_employee_id is not null then (select profile_id from public.employees h where h.id = d.head_employee_id) end, null) into head
          from public.departments d where d.id = e.department_id;
        per := to_char(b.period_start, 'DD Mon YYYY') || ' to ' || to_char(b.period_end, 'DD Mon YYYY');
        perform public.exp_notify('exp_budget_alerts', 'expenses.budgets', head,
          'Budget at ' || round(pct) || '%: ' || b.name,
          'KES ' || to_char(projected, 'FM999,999,999,990.00') || ' of KES ' || to_char(b.budget, 'FM999,999,999,990.00') || ' (' || per || ').',
          '/admin/expenses/budgets', case when lvl >= 100 then 'critical' else 'warning' end, 'expbud:' || b.budget_id || ':' || lvl);
      end if;
    end if;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- Recording and editing a draft
-- ---------------------------------------------------------------------
create or replace function public.exp_check_fields(e public.exp_expenses)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.exp_categories c where c.id = e.category_id and c.is_active) then raise exception 'Choose an active category'; end if;
  if not exists (select 1 from public.departments d where d.id = e.department_id and d.is_active) then raise exception 'Choose an active department'; end if;
  if e.expense_date > public.auto_today() + 1 then raise exception 'The expense date cannot be in the future'; end if;
  if e.expense_date < public.auto_today() - 1100 then raise exception 'The expense date is too far in the past'; end if;
  if e.supplier_id is not null and not exists (select 1 from public.suppliers s where s.id = e.supplier_id) then raise exception 'Supplier not found'; end if;
  if e.kind = 'reimbursement' then
    if not exists (select 1 from public.employees m where m.id = e.employee_id and m.deleted_at is null and m.status <> 'left') then raise exception 'Choose the employee to reimburse'; end if;
  end if;
  if e.kind = 'petty_cash' then
    if not exists (select 1 from public.exp_petty_funds f where f.id = e.petty_fund_id and f.is_active) then raise exception 'Choose an active petty cash fund'; end if;
  end if;
  if e.kind <> 'petty_cash' and e.payment_method = 'petty_cash' then raise exception 'Petty cash payments must use the petty cash type'; end if;
  if e.kind <> 'reimbursement' and e.supplier_id is null and length(btrim(coalesce(e.supplier_name, ''))) = 0 then
    raise exception 'Enter who is being paid (choose a supplier or type the payee)';
  end if;
  if e.due_date is not null and e.due_date < e.expense_date then raise exception 'The due date cannot be before the expense date'; end if;
end;
$$;

create or replace function public.exp_create(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; sname text;
begin
  if auth.uid() is null or not public.can('expenses.record', 'expenses') then raise exception 'Not permitted'; end if;
  e.kind := coalesce(nullif(p ->> 'kind', ''), 'standard');
  e.expense_date := (p ->> 'expense_date')::date;
  e.category_id := (p ->> 'category_id')::uuid;
  e.department_id := (p ->> 'department_id')::uuid;
  e.amount := round((p ->> 'amount')::numeric, 2);
  e.payment_method := p ->> 'payment_method';
  e.supplier_id := nullif(p ->> 'supplier_id', '')::uuid;
  e.employee_id := nullif(p ->> 'employee_id', '')::uuid;
  e.petty_fund_id := nullif(p ->> 'petty_fund_id', '')::uuid;
  e.reference := nullif(btrim(p ->> 'reference'), '');
  e.description := btrim(coalesce(p ->> 'description', ''));
  e.due_date := nullif(p ->> 'due_date', '')::date;
  e.supplier_bill_id := nullif(p ->> 'supplier_bill_id', '')::uuid;
  e.trade_doc_id := nullif(p ->> 'trade_doc_id', '')::uuid;
  e.supplier_name := nullif(btrim(p ->> 'supplier_name'), '');
  if e.kind = 'petty_cash' then e.payment_method := 'petty_cash'; end if;
  if e.supplier_id is not null then select name into sname from public.suppliers where id = e.supplier_id; e.supplier_name := sname; end if;
  perform public.exp_check_fields(e);
  insert into public.exp_expenses (kind, expense_date, category_id, department_id, amount, payment_method, supplier_id, supplier_name, employee_id, petty_fund_id,
                                   reference, description, due_date, supplier_bill_id, trade_doc_id, created_by)
  values (e.kind, e.expense_date, e.category_id, e.department_id, e.amount, e.payment_method, e.supplier_id, e.supplier_name, e.employee_id, e.petty_fund_id,
          e.reference, e.description, e.due_date, e.supplier_bill_id, e.trade_doc_id, auth.uid())
  returning * into e;
  perform public.exp_log(e.id, 'created', jsonb_build_object('number', e.number, 'amount', e.amount));
  return e.id;
end;
$$;

create or replace function public.exp_update(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; sname text;
begin
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if not (e.created_by = auth.uid() or public.can('expenses.settings', 'expenses')) or not public.can('expenses.record', 'expenses') then raise exception 'Not permitted'; end if;
  if e.approval_status <> 'draft' then raise exception 'Only a draft can be edited'; end if;
  e.kind := coalesce(nullif(p ->> 'kind', ''), e.kind);
  e.expense_date := coalesce((p ->> 'expense_date')::date, e.expense_date);
  e.category_id := coalesce((p ->> 'category_id')::uuid, e.category_id);
  e.department_id := coalesce((p ->> 'department_id')::uuid, e.department_id);
  e.amount := coalesce(round((p ->> 'amount')::numeric, 2), e.amount);
  e.payment_method := coalesce(p ->> 'payment_method', e.payment_method);
  e.supplier_id := case when p ? 'supplier_id' then nullif(p ->> 'supplier_id', '')::uuid else e.supplier_id end;
  e.employee_id := case when p ? 'employee_id' then nullif(p ->> 'employee_id', '')::uuid else e.employee_id end;
  e.petty_fund_id := case when p ? 'petty_fund_id' then nullif(p ->> 'petty_fund_id', '')::uuid else e.petty_fund_id end;
  e.reference := case when p ? 'reference' then nullif(btrim(p ->> 'reference'), '') else e.reference end;
  e.description := coalesce(nullif(btrim(p ->> 'description'), ''), e.description);
  e.due_date := case when p ? 'due_date' then nullif(p ->> 'due_date', '')::date else e.due_date end;
  e.supplier_name := case when p ? 'supplier_name' then nullif(btrim(p ->> 'supplier_name'), '') else e.supplier_name end;
  if e.kind = 'petty_cash' then e.payment_method := 'petty_cash'; end if;
  if e.supplier_id is not null then select name into sname from public.suppliers where id = e.supplier_id; e.supplier_name := sname; end if;
  perform public.exp_check_fields(e);
  update public.exp_expenses set kind = e.kind, expense_date = e.expense_date, category_id = e.category_id, department_id = e.department_id, amount = e.amount,
    payment_method = e.payment_method, supplier_id = e.supplier_id, supplier_name = e.supplier_name, employee_id = e.employee_id, petty_fund_id = e.petty_fund_id,
    reference = e.reference, description = e.description, due_date = e.due_date where id = p_id;
  perform public.exp_log(p_id, 'edited', '{}'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------
-- Supporting document versions
-- ---------------------------------------------------------------------
create or replace function public.exp_add_document(p_expense uuid, p_path text, p_file_name text, p_size bigint, p_sha256 text, p_attested boolean, p_note text)
returns integer language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; v integer;
begin
  select * into e from public.exp_expenses where id = p_expense for update;
  if not found then raise exception 'Not found'; end if;
  if not public.can('expenses.record', 'expenses') or not (e.created_by = auth.uid() or public.can('expenses.settings', 'expenses')) then raise exception 'Not permitted'; end if;
  if e.approval_status <> 'draft' then
    raise exception 'The document can only be replaced while the expense is a draft. Ask the verifier to request a correction first.';
  end if;
  if not coalesce(p_attested, false) then raise exception 'Confirm that the PDF is clear, scanned, signed and stamped'; end if;
  select coalesce(max(version), 0) + 1 into v from public.exp_documents where expense_id = p_expense;
  if v > 1 and length(btrim(coalesce(p_note, ''))) < 10 then raise exception 'Say why you are replacing the document (at least 10 characters)'; end if;
  insert into public.exp_documents (expense_id, version, storage_path, file_name, mime_type, size_bytes, sha256, attested, note, uploaded_by)
  values (p_expense, v, p_path, left(p_file_name, 200), 'application/pdf', p_size, lower(p_sha256), true, nullif(btrim(p_note), ''), auth.uid());
  update public.exp_expenses set doc_status = 'uploaded' where id = p_expense;
  perform public.exp_log(p_expense, case when v = 1 then 'document_uploaded' else 'document_replaced' end,
    jsonb_build_object('version', v, 'file', left(p_file_name, 200), 'sha256', lower(p_sha256), 'reason', nullif(btrim(p_note), '')));
  return v;
end;
$$;

-- ---------------------------------------------------------------------
-- Submit: needs the PDF; starts the approval and tells the verifiers
-- ---------------------------------------------------------------------
create or replace function public.exp_submit(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; cat text; emp uuid; uid uuid;
begin
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if not public.can('expenses.record', 'expenses') or not (e.created_by = auth.uid() or public.can('expenses.settings', 'expenses')) then raise exception 'Not permitted'; end if;
  if e.approval_status <> 'draft' then raise exception 'This expense has already been submitted'; end if;
  if not exists (select 1 from public.exp_documents d where d.expense_id = p_id) or e.doc_status not in ('uploaded') then
    raise exception 'Upload the clear, scanned, signed and stamped PDF before submitting';
  end if;
  perform public.exp_check_fields(e);
  perform public.exp_budget_check(p_id, true);
  select name into cat from public.exp_categories where id = e.category_id;
  update public.exp_expenses set approval_status = 'submitted', doc_status = 'pending_review', submitted_at = now(), doc_note = null, verified_by = null, verified_at = null, verified_version = null
   where id = p_id;
  emp := case when e.kind = 'reimbursement' then e.employee_id else null end;
  perform public.approval_submit('exp_txn', p_id, e.amount, emp, auth.uid(), 'Expense ' || e.number || ': ' || cat || ', KES ' || to_char(e.amount, 'FM999,999,999,990.00'),
    left(e.description, 400), '/admin/expenses/' || p_id);
  perform public.exp_notify('exp_doc_review', 'expenses.verify', null, 'Document to verify: ' || e.number,
    cat || ', KES ' || to_char(e.amount, 'FM999,999,999,990.00') || '. The signed PDF is waiting for your review.', '/admin/expenses/verify', 'warning', 'expdoc:' || p_id || ':' || extract(epoch from now())::bigint);
  perform public.exp_log(p_id, 'submitted', jsonb_build_object('amount', e.amount));
  perform public.exp_budget_check(p_id, false);
end;
$$;

-- ---------------------------------------------------------------------
-- Document verification (separate from approval)
-- ---------------------------------------------------------------------
create or replace function public.exp_verify(p_id uuid, p_action text, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; v integer; why text := btrim(coalesce(p_reason, ''));
begin
  if auth.uid() is null or not public.can('expenses.verify', 'expenses') then raise exception 'Not permitted'; end if;
  if p_action not in ('verify', 'reject', 'correct') then raise exception 'Choose verify, reject or request a correction'; end if;
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if e.created_by is not distinct from auth.uid() then raise exception 'You cannot verify the document of an expense you recorded'; end if;
  if e.doc_status <> 'pending_review' or e.approval_status <> 'submitted' then raise exception 'This document is not waiting for review'; end if;
  if p_action in ('reject', 'correct') and length(why) < 10 then raise exception 'Give a reason of at least 10 characters'; end if;
  select max(version) into v from public.exp_documents where expense_id = p_id;

  if p_action = 'verify' then
    update public.exp_expenses set doc_status = 'verified', verified_by = auth.uid(), verified_at = now(), verified_version = v, doc_note = nullif(why, '') where id = p_id;
    perform public.exp_log(p_id, 'document_verified', jsonb_build_object('version', v, 'note', nullif(why, '')));
    perform public.exp_notify_user('exp_doc_review', e.created_by, 'Document verified: ' || e.number, 'The supporting document passed verification. Approval can now proceed.', '/admin/expenses/' || p_id, 'info', 'expver:' || p_id || ':' || v);
  else
    perform public.exp_cancel_requests(p_id, 'exp_txn');
    update public.exp_expenses set doc_status = case p_action when 'reject' then 'rejected' else 'correction_requested' end, approval_status = 'draft',
           doc_note = why, verified_by = null, verified_at = null, verified_version = null where id = p_id;
    perform public.exp_log(p_id, case p_action when 'reject' then 'document_rejected' else 'document_correction_requested' end, jsonb_build_object('version', v, 'reason', why));
    perform public.exp_notify_user('exp_doc_review', e.created_by,
      case p_action when 'reject' then 'Document rejected: ' else 'Correction requested: ' end || e.number, why, '/admin/expenses/' || p_id, 'warning', 'expver:' || p_id || ':' || v || ':' || p_action);
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- Approval engine hooks
-- ---------------------------------------------------------------------
create or replace function public.approval_apply_exp_txn(p_record uuid, p_outcome text, p_request uuid)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype;
begin
  select * into e from public.exp_expenses where id = p_record for update;
  if not found or e.approval_status <> 'submitted' then return; end if;
  if p_outcome = 'approved' then
    if e.doc_status <> 'verified' then raise exception 'The supporting document must be verified before this expense can be approved'; end if;
    update public.exp_expenses set approval_status = 'approved', approved_at = now() where id = p_record;
    perform public.exp_log(p_record, 'approved', '{}'::jsonb);
    perform public.exp_notify('exp_flow', 'expenses.pay', e.created_by, 'Approved and verified: ' || e.number, 'Ready for a payment request.', '/admin/expenses/' || p_record, 'info', 'expflow:' || p_record || ':ready');
    perform public.exp_budget_check(p_record, false);
  elsif p_outcome = 'rejected' then
    update public.exp_expenses set approval_status = 'rejected' where id = p_record;
    perform public.exp_log(p_record, 'rejected', '{}'::jsonb);
  else
    update public.exp_expenses set approval_status = 'cancelled', payment_status = 'cancelled' where id = p_record;
    perform public.exp_log(p_record, 'approval_cancelled', '{}'::jsonb);
  end if;
end;
$$;

create or replace function public.approval_apply_exp_payment(p_record uuid, p_outcome text, p_request uuid)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype;
begin
  select * into e from public.exp_expenses where id = p_record for update;
  if not found or e.payment_status <> 'pending_approval' then return; end if;
  if p_outcome = 'approved' then
    update public.exp_expenses set payment_status = 'approved' where id = p_record;
    perform public.exp_log(p_record, 'payment_approved', '{}'::jsonb);
    perform public.exp_notify('exp_flow', 'expenses.pay', null, 'Payment approved: ' || e.number, 'Make the payment, then record the reference.', '/admin/expenses/' || p_record, 'info', 'expflow:' || p_record || ':payok');
  elsif p_outcome = 'rejected' then
    update public.exp_expenses set payment_status = 'rejected' where id = p_record;
    perform public.exp_log(p_record, 'payment_rejected', '{}'::jsonb);
  else
    update public.exp_expenses set payment_status = 'unpaid' where id = p_record;
    perform public.exp_log(p_record, 'payment_request_cancelled', '{}'::jsonb);
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- Payment: request, approve (engine), record
-- ---------------------------------------------------------------------
create or replace function public.exp_request_payment(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; emp uuid;
begin
  if auth.uid() is null or not public.can('expenses.pay', 'expenses') then raise exception 'Not permitted'; end if;
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if e.approval_status <> 'approved' or e.doc_status <> 'verified' then raise exception 'The expense must be approved and its document verified before payment can be requested'; end if;
  if e.payment_status not in ('unpaid', 'rejected') then raise exception 'A payment has already been requested or made'; end if;
  emp := case when e.kind = 'reimbursement' then e.employee_id else null end;
  update public.exp_expenses set payment_status = 'pending_approval' where id = p_id;
  perform public.approval_submit('exp_payment', p_id, e.amount, emp, auth.uid(), 'Payment of ' || e.number || ': KES ' || to_char(e.amount, 'FM999,999,999,990.00'),
    coalesce(e.supplier_name, 'Reimbursement') || '. ' || left(e.description, 300), '/admin/expenses/' || p_id);
  perform public.exp_log(p_id, 'payment_requested', jsonb_build_object('amount', e.amount));
end;
$$;

create or replace function public.exp_record_payment(p_id uuid, p_reference text, p_paid_on date)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; paid date := coalesce(p_paid_on, public.auto_today()); emp public.employees%rowtype; fcat uuid; bal numeric; party text; low numeric; fname text; ref text := btrim(coalesce(p_reference, ''));
begin
  if auth.uid() is null or not public.can('expenses.pay', 'expenses') then raise exception 'Not permitted'; end if;
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if e.payment_status <> 'approved' or e.approval_status <> 'approved' or e.doc_status <> 'verified' then raise exception 'Only an approved payment on a verified expense can be recorded'; end if;
  if e.created_by is not distinct from auth.uid() then raise exception 'You cannot record the payment of an expense you recorded'; end if;
  if length(ref) < 3 then raise exception 'Enter the payment reference'; end if;
  if paid > public.auto_today() + 1 then raise exception 'The payment date cannot be in the future'; end if;
  if e.kind = 'reimbursement' then
    select * into emp from public.employees where id = e.employee_id;
    if emp.profile_id is not null and emp.profile_id = auth.uid() then raise exception 'You cannot record your own reimbursement'; end if;
    party := emp.full_name;
  else
    party := e.supplier_name;
  end if;
  if e.kind = 'petty_cash' then
    select coalesce(sum(amount), 0) into bal from public.exp_petty_entries where fund_id = e.petty_fund_id;
    if bal < e.amount then raise exception 'The petty cash fund only holds KES % and cannot cover this payment', to_char(bal, 'FM999,999,999,990.00'); end if;
    insert into public.exp_petty_entries (fund_id, kind, amount, entry_date, expense_id, note, created_by)
    values (e.petty_fund_id, 'expense', -e.amount, paid, e.id, left(e.number || ': ' || e.description, 500), auth.uid());
    select name, low_balance_alert into fname, low from public.exp_petty_funds where id = e.petty_fund_id;
    if low > 0 and bal - e.amount <= low then
      perform public.exp_notify('exp_petty_low', 'expenses.petty', null, 'Petty cash running low: ' || fname, 'Balance is now KES ' || to_char(bal - e.amount, 'FM999,999,999,990.00') || '.', '/admin/expenses/petty', 'warning', 'petty-low:' || e.petty_fund_id || ':' || to_char(paid, 'YYYYMMDD'));
    end if;
  end if;
  insert into public.exp_payments (expense_id, amount, paid_on, method, reference, recorded_by) values (p_id, e.amount, paid, e.payment_method, left(ref, 120), auth.uid());
  select coalesce(c.finance_category_id, (select id from public.finance_categories where system_key = 'operating')) into fcat from public.exp_categories c where c.id = e.category_id;
  insert into public.finance_transactions (txn_date, kind, category_id, amount, currency, description, counterparty, reference, source, source_id, created_by)
  values (paid, 'expense', fcat, e.amount, 'KES', left('Expense ' || e.number || ': ' || e.description, 300), left(party, 160), left(ref, 120), 'expense_payment', e.id, auth.uid());
  update public.exp_expenses set payment_status = 'paid', paid_on = paid, payment_reference = left(ref, 120) where id = p_id;
  perform public.exp_log(p_id, 'paid', jsonb_build_object('reference', left(ref, 120), 'paid_on', paid));
  perform public.exp_notify_user('exp_flow', e.created_by, 'Paid: ' || e.number, 'Payment recorded with reference ' || left(ref, 120) || '.', '/admin/expenses/' || p_id, 'info', 'expflow:' || p_id || ':paid');
end;
$$;

create or replace function public.exp_cancel(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare e public.exp_expenses%rowtype; why text := btrim(coalesce(p_reason, ''));
begin
  select * into e from public.exp_expenses where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if not (e.created_by = auth.uid() or public.can('expenses.settings', 'expenses')) then raise exception 'Not permitted'; end if;
  if e.payment_status = 'paid' then raise exception 'A paid expense cannot be cancelled. Record a correcting entry in Finance.'; end if;
  if e.approval_status = 'cancelled' then raise exception 'Already cancelled'; end if;
  if length(why) < 5 then raise exception 'Give a reason'; end if;
  perform public.exp_cancel_requests(p_id, 'exp_txn');
  perform public.exp_cancel_requests(p_id, 'exp_payment');
  update public.exp_expenses set approval_status = 'cancelled', payment_status = 'cancelled', doc_note = why where id = p_id;
  perform public.exp_log(p_id, 'cancelled', jsonb_build_object('reason', why));
end;
$$;

-- ---------------------------------------------------------------------
-- Secure document access: permission check + event, then the app signs a 60-second link
-- ---------------------------------------------------------------------
create or replace function public.exp_doc_open(p_doc uuid, p_download boolean default false)
returns table (storage_path text, file_name text) language plpgsql security definer set search_path = public as $$
declare d public.exp_documents%rowtype; e public.exp_expenses%rowtype;
begin
  select * into d from public.exp_documents where id = p_doc;
  if not found then raise exception 'Not found'; end if;
  select * into e from public.exp_expenses where id = d.expense_id;
  if not public.exp_can_view(e.id, e.created_by) then raise exception 'Not found'; end if;
  perform public.exp_log(e.id, case when p_download then 'document_downloaded' else 'document_viewed' end, jsonb_build_object('version', d.version, 'file', d.file_name));
  return query select d.storage_path, d.file_name;
end;
$$;

-- ---------------------------------------------------------------------
-- Petty cash
-- ---------------------------------------------------------------------
create or replace function public.exp_petty_topup(p_fund uuid, p_amount numeric, p_note text, p_date date)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.can('expenses.petty', 'expenses') then raise exception 'Not permitted'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter an amount above zero'; end if;
  if length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'Say where the money came from (for example the withdrawal reference)'; end if;
  if not exists (select 1 from public.exp_petty_funds where id = p_fund and is_active) then raise exception 'Fund not found'; end if;
  insert into public.exp_petty_entries (fund_id, kind, amount, entry_date, note, created_by) values (p_fund, 'topup', round(p_amount, 2), coalesce(p_date, public.auto_today()), left(btrim(p_note), 500), auth.uid());
  perform public.exp_log(null, 'petty_topup', jsonb_build_object('fund', p_fund, 'amount', p_amount));
end;
$$;

-- A cash count: the difference from the book balance is recorded as an adjustment with a mandatory note.
create or replace function public.exp_petty_count(p_fund uuid, p_counted numeric, p_note text, p_date date)
returns numeric language plpgsql security definer set search_path = public as $$
declare bal numeric; diff numeric;
begin
  if auth.uid() is null or not public.can('expenses.petty', 'expenses') then raise exception 'Not permitted'; end if;
  if p_counted is null or p_counted < 0 then raise exception 'Enter the cash counted'; end if;
  if not exists (select 1 from public.exp_petty_funds where id = p_fund) then raise exception 'Fund not found'; end if;
  select coalesce(sum(amount), 0) into bal from public.exp_petty_entries where fund_id = p_fund;
  diff := round(p_counted, 2) - bal;
  if diff <> 0 then
    if length(btrim(coalesce(p_note, ''))) < 10 then raise exception 'Explain the difference of KES % (at least 10 characters)', to_char(diff, 'FM999,999,999,990.00'); end if;
    insert into public.exp_petty_entries (fund_id, kind, amount, entry_date, note, created_by) values (p_fund, 'adjustment', diff, coalesce(p_date, public.auto_today()), left('Cash count: ' || btrim(p_note), 500), auth.uid());
  end if;
  perform public.exp_log(null, 'petty_count', jsonb_build_object('fund', p_fund, 'counted', p_counted, 'difference', diff));
  return diff;
end;
$$;

-- ---------------------------------------------------------------------
-- Recurring expenses: a daily job creates DRAFTS only
-- ---------------------------------------------------------------------
create or replace function public.exp_next_date(p_from date, p_freq text)
returns date language sql immutable as $$
  select (p_from + case p_freq when 'weekly' then interval '7 days' when 'monthly' then interval '1 month' when 'quarterly' then interval '3 months' else interval '1 year' end)::date;
$$;

create or replace function public.auto_exp_recurring(p jsonb)
returns integer language plpgsql security definer set search_path = public as $$
declare r public.exp_recurring%rowtype; made integer := 0; guard integer; today date := public.auto_today(); eid uuid; sname text; mine integer;
begin
  for r in select * from public.exp_recurring where is_active and next_run <= today and (end_date is null or next_run <= end_date) for update skip locked loop
    guard := 0; mine := 0;
    begin
      select name into sname from public.suppliers where id = r.supplier_id;
      while r.next_run <= today and (r.end_date is null or r.next_run <= r.end_date) and guard < 12 loop
        insert into public.exp_expenses (kind, expense_date, category_id, department_id, amount, payment_method, supplier_id, supplier_name, petty_fund_id, reference, description, recurring_id, created_by)
        values (case when r.payment_method = 'petty_cash' then 'petty_cash' else 'standard' end, r.next_run, r.category_id, r.department_id, r.amount, r.payment_method, r.supplier_id,
                coalesce(sname, r.name), r.petty_fund_id, r.reference, r.description, r.id, r.created_by)
        returning id into eid;
        insert into public.exp_events (expense_id, action, detail) values (eid, 'created', jsonb_build_object('recurring', r.name, 'generated', true));
        r.next_run := public.exp_next_date(r.next_run, r.frequency);
        guard := guard + 1; mine := mine + 1;
      end loop;
      update public.exp_recurring set next_run = r.next_run, last_generated_on = today, is_active = (is_active and (r.end_date is null or r.next_run <= r.end_date)) where id = r.id;
      made := made + mine;
      perform public.exp_notify_user('exp_recurring', r.created_by, 'Recurring expense ready: ' || r.name,
        mine || ' draft expense(s) created. Upload the signed and stamped PDF for each and submit.', '/admin/expenses?status=draft', 'info', 'exprec:' || r.id || ':' || today);
    exception when others then
      perform public.auto_record_failure('exp_recurring', 'Recurring expense "' || r.name || '": ' || sqlerrm, 'schedule');
    end;
  end loop;
  return made;
end;
$$;

-- ---------------------------------------------------------------------
-- Dashboard and report data
-- ---------------------------------------------------------------------
create or replace function public.exp_overview(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t jsonb; depts jsonb; cats jsonb; months jsonb; petty jsonb; today date := public.auto_today();
begin
  if auth.uid() is null or not public.exp_sees_all() and not public.can('expenses.budgets', 'expenses') and not public.can('expenses.petty', 'expenses') then raise exception 'Not permitted'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  select jsonb_build_object(
    'total_spend',     coalesce(sum(amount) filter (where approval_status = 'approved'), 0),
    'total_count',     count(*) filter (where approval_status = 'approved'),
    'pending_count',   count(*) filter (where approval_status = 'submitted'),
    'pending_amount',  coalesce(sum(amount) filter (where approval_status = 'submitted'), 0),
    'verify_count',    count(*) filter (where doc_status = 'pending_review' and approval_status = 'submitted'),
    'draft_count',     count(*) filter (where approval_status = 'draft'),
    'unpaid_count',    count(*) filter (where approval_status = 'approved' and payment_status not in ('paid', 'cancelled')),
    'unpaid_amount',   coalesce(sum(amount) filter (where approval_status = 'approved' and payment_status not in ('paid', 'cancelled')), 0),
    'overdue_count',   count(*) filter (where approval_status = 'approved' and payment_status not in ('paid', 'cancelled') and due_date < today),
    'paid_count',      count(*) filter (where payment_status = 'paid'),
    'paid_amount',     coalesce(sum(amount) filter (where payment_status = 'paid'), 0),
    'payment_pending', count(*) filter (where payment_status = 'pending_approval')
  ) into t from public.exp_expenses where expense_date between p_from and p_to and approval_status <> 'cancelled';
  select coalesce(jsonb_agg(jsonb_build_object('department', d.name, 'spent', x.spent, 'pending', x.pending, 'budget', x.budget) order by d.name), '[]'::jsonb) into depts
  from (select e.department_id, sum(e.amount) filter (where e.approval_status = 'approved') as spent, sum(e.amount) filter (where e.approval_status = 'submitted') as pending,
               (select coalesce(sum(s.budget), 0) from public.exp_budget_status s where s.is_active and s.department_id = e.department_id and s.category_id is null and s.period_start <= p_to and s.period_end >= p_from) as budget
        from public.exp_expenses e where e.expense_date between p_from and p_to and e.approval_status in ('approved', 'submitted') group by e.department_id) x
  join public.departments d on d.id = x.department_id;
  select coalesce(jsonb_agg(jsonb_build_object('category', c.name, 'spent', x.spent) order by x.spent desc), '[]'::jsonb) into cats
  from (select category_id, sum(amount) as spent from public.exp_expenses where expense_date between p_from and p_to and approval_status = 'approved' group by category_id) x
  join public.exp_categories c on c.id = x.category_id;
  select coalesce(jsonb_agg(jsonb_build_object('month', to_char(m, 'YYYY-MM'), 'spent', coalesce((select sum(amount) from public.exp_expenses e where e.approval_status = 'approved' and e.expense_date >= m and e.expense_date < m + interval '1 month'), 0)) order by m), '[]'::jsonb) into months
  from generate_series(date_trunc('month', today) - interval '5 months', date_trunc('month', today), interval '1 month') m;
  select coalesce(jsonb_agg(jsonb_build_object('fund', name, 'balance', balance, 'low', low_balance_alert) order by name), '[]'::jsonb) into petty from public.exp_petty_balances where is_active;
  return t || jsonb_build_object('departments', depts, 'categories', cats, 'months', months, 'petty', petty);
end;
$$;

create or replace function public.exp_report_rows(p_from date, p_to date, p_department uuid default null, p_category uuid default null, p_status text default null)
returns table (number text, expense_date date, kind text, department text, category text, payee text, description text, reference text, payment_method text, amount numeric,
               approval_status text, doc_status text, payment_status text, due_date date, paid_on date, payment_reference text, recorded_by text, verified_by text)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.can('expenses.reports', 'expenses') then raise exception 'Not permitted'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  if p_to - p_from > 1830 then raise exception 'Choose a period of five years or less'; end if;
  return query
    select e.number, e.expense_date, e.kind, d.name, c.name, coalesce(m.full_name, e.supplier_name, ''), e.description, coalesce(e.reference, ''), e.payment_method, e.amount,
           e.approval_status, e.doc_status, e.payment_status, e.due_date, e.paid_on, coalesce(e.payment_reference, ''), coalesce(cp.email, ''), coalesce(vp.email, '')
    from public.exp_expenses e
    join public.departments d on d.id = e.department_id join public.exp_categories c on c.id = e.category_id
    left join public.employees m on m.id = e.employee_id
    left join public.profiles cp on cp.id = e.created_by left join public.profiles vp on vp.id = e.verified_by
    where e.expense_date between p_from and p_to and (p_department is null or e.department_id = p_department) and (p_category is null or e.category_id = p_category)
      and (p_status is null or e.approval_status = p_status or e.payment_status = p_status or e.doc_status = p_status)
    order by e.expense_date, e.number;
end;
$$;

-- ---------------------------------------------------------------------
-- Private storage for the signed PDFs: add-only. There is no update or delete policy, so a stored file can
-- be neither replaced nor removed through the API.
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('expense-docs', 'expense-docs', false, 15728640, array['application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.exp_can_read_files()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and public.exp_sees_all();
$$;

create policy "expense-docs add" on storage.objects for insert to authenticated
  with check (bucket_id = 'expense-docs' and split_part(name, '/', 1) = 'expense' and public.can('expenses.record', 'expenses'));
create policy "expense-docs read" on storage.objects for select to authenticated
  using (bucket_id = 'expense-docs' and (owner = auth.uid() or public.exp_can_read_files()));

-- ---------------------------------------------------------------------
-- Execute rights: the API surface is limited to signed-in staff; internals and engine hooks are private
-- ---------------------------------------------------------------------
revoke all on function
  public.exp_block_changes(), public.guard_exp_category(), public.guard_exp_expense(),
  public.exp_log(uuid, text, jsonb), public.exp_notify(text, text, uuid, text, text, text, text, text), public.exp_notify_user(text, uuid, text, text, text, text, text),
  public.exp_cancel_requests(uuid, text), public.exp_budget_check(uuid, boolean), public.exp_check_fields(public.exp_expenses),
  public.approval_apply_exp_txn(uuid, text, uuid), public.approval_apply_exp_payment(uuid, text, uuid), public.auto_exp_recurring(jsonb), public.exp_next_date(date, text)
from public, anon, authenticated;

revoke all on function
  public.exp_is_member(), public.exp_sees_all(), public.exp_can_view(uuid, uuid), public.exp_can_read_files(),
  public.exp_create(jsonb), public.exp_update(uuid, jsonb), public.exp_add_document(uuid, text, text, bigint, text, boolean, text), public.exp_submit(uuid),
  public.exp_verify(uuid, text, text), public.exp_request_payment(uuid), public.exp_record_payment(uuid, text, date), public.exp_cancel(uuid, text),
  public.exp_doc_open(uuid, boolean), public.exp_petty_topup(uuid, numeric, text, date), public.exp_petty_count(uuid, numeric, text, date),
  public.exp_overview(date, date), public.exp_report_rows(date, date, uuid, uuid, text)
from public, anon;
grant execute on function
  public.exp_is_member(), public.exp_sees_all(), public.exp_can_view(uuid, uuid), public.exp_can_read_files(),
  public.exp_create(jsonb), public.exp_update(uuid, jsonb), public.exp_add_document(uuid, text, text, bigint, text, boolean, text), public.exp_submit(uuid),
  public.exp_verify(uuid, text, text), public.exp_request_payment(uuid), public.exp_record_payment(uuid, text, date), public.exp_cancel(uuid, text),
  public.exp_doc_open(uuid, boolean), public.exp_petty_topup(uuid, numeric, text, date), public.exp_petty_count(uuid, numeric, text, date),
  public.exp_overview(date, date), public.exp_report_rows(date, date, uuid, uuid, text)
to authenticated;

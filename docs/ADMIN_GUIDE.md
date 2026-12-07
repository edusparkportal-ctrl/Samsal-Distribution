# Administrator guide

Sign in at `/admin/login`. The menu shows only the areas your role allows. Everything below can be done without touching source code.

## Roles
| Role | Intended for |
| --- | --- |
| Super Administrator | Everything, including users, roles and module switches. The last active Super Administrator cannot be removed or demoted. |
| HR Manager | Runs the HR Outsourcing module (staffing requests, candidates, placements); read access to enquiries. Has no access while the module is off. |
| Director | Read access to all business modules (including HR Outsourcing when it is on), activity log and reports; approves purchase orders; manages quotations and tenders. |
| Procurement Manager | Suppliers, supplier quotes and purchase orders (cannot approve; approval needs the approve permission, which the Director has). |
| Sales Manager | Enquiries, customers, quotations, sales orders and deliveries. |
| Inventory Manager | Warehouses, stock items, stock movements and balances. |
| Content Editor | Website content, products and the media library only. |

Roles and their permissions can be changed by a Super Administrator in **Settings > Roles**. The menu hides things you cannot use,
but the database enforces permissions regardless.

## Website content (Website menu)
- **Company information**: names, tagline, description, mission, vision, address, hours, quotation settings. Leave a field empty to hide it; nothing is invented.
- **Contact details**: telephones, emails, WhatsApp. WhatsApp buttons appear only when a WhatsApp number exists. Mark one primary per type.
- **Social accounts**: add a profile URL (https only) and choose header, footer and contact-page placement. Nothing appears until you add it.
- **Management team**: add people, order them, upload a photo. Emails show publicly only if you tick "Show email".
- **Homepage**: headline (the last sentence is highlighted), subheading, buttons, hero image, section headings. Featured products and services are ticked on their own records.
- **Products, categories, services, industries, how it works, core values, downloads**: add, edit, reorder (up/down), hide, or delete. Draft products are not shown publicly.
- **Announcements**: a banner across the site, optionally with start and end times (Nairobi time).
- **SEO**: override a page's title, description, sharing image, canonical address, or ask search engines not to index it.
- **Media library**: upload JPG, PNG, WebP (and PDF for downloads) up to 5 MB. SVG is not accepted. A file still used on the site cannot be deleted. Replacing a file updates it everywhere.
Changes appear on the public site within about a minute (usually immediately).

## Enquiries and customers
Website quote requests and messages arrive in **Enquiries** (and by email). Open one to change its status, assign it, set a follow-up date and add notes.
Use **Log an enquiry** for phone or walk-in requests. Statuses: New, Under review, Sourcing, Quotation prepared, Quotation sent, Accepted, Declined, Completed.
Export to CSV needs the export permission. Customer details are not copied into the activity log.

## Quotations
**Prepare quotation** from an enquiry (or **Quotations > New**). Enter lines as `description | quantity | unit price | unit`, set the tax rate, validity and terms,
and **Download PDF**. Totals are calculated by the system. Company registration and tax PIN print only if you entered them in Company information.
The system does not email quotations: send the PDF yourself, then mark the quotation **Sent**. Record **Accepted** or **Declined** with a note.
Once sent, a quotation is locked; to change it, cancel it and prepare a new one.

## Suppliers, procurement, inventory, orders, tenders
- Enable or disable these modules in **Settings > Modules**. Inventory, orders and tenders are off until switched on.
- **Suppliers**: contact details and categories supplied. **Supplier quotes**: prices received. **Purchase orders**: lines as `description | quantity | unit price`.
  Approval needs the approve permission and cannot be done by the creator.
- **Inventory**: add a warehouse and stock items, then record receipts. Issues and transfers out are stored as negative automatically. Movements cannot be edited; fix mistakes with an adjustment and a reason. **Balances** are calculated from movements and flag items at or below their reorder level.
- **Sales orders and deliveries**: record orders, then scheduled/delivered deliveries with driver, vehicle and who received the goods.
- **Tenders**: deadline, eligibility, estimated value, bid status, outcome, responsible person.
- **Documents**: on supplier, supplier quote, purchase order, tender, delivery and quotation pages you can attach private files (PDF, JPG, PNG, DOCX, XLSX, CSV, TXT up to 10 MB). They open through short-lived secure links.

## Users and security
- **Settings > Users**: invite staff by email, assign a role, deactivate (never share logins). Only a Super Administrator can change roles; the database prevents changing your own privileges and prevents removing the last Super Administrator.
- Use long, unique passwords. Deactivate leavers the same day.
- **Two-step verification**: required for sensitive roles. Set it up under Account (scan the QR code with an authenticator app). Sensitive actions ask for a fresh code (valid 15 minutes). If a device is lost, another Super Administrator uses Settings > Users > Reset MFA.
- **Security** (Audit menu): posture checks, MFA coverage and recent security events. See docs/SECURITY.md.
- **Activity log** shows who changed what and when; entries cannot be altered.
- **Reports**: counts and CSV exports.

## Legal pages
The Privacy Policy and Terms are drafts and are marked for review by a qualified Kenyan adviser before they are relied on. They are hidden from search engines until `legal.reviewed` is set to `true` in `src/config/site.ts` after that review.

## HR Outsourcing (a separate business line, off by default)
SAMSAL's HR outsourcing service is built and ready but **switched off**. While it is off, the menu does not show it and the database refuses every read and write on its data, even for a Super Administrator.

**Switching it on:** sign in as a Super Administrator, open **Settings > Modules** and turn on **HR Outsourcing**. No code change or redeploy is needed. Then give people the **HR Manager** role (or the `hr.view` / `hr.manage` permissions) in **Settings > Users**. Switching it off again stops access immediately; nothing is deleted.

**Before you switch it on, settle these with a qualified Kenyan adviser** (this system does not decide them for you):
- Registration or licensing required to run a recruitment or placement agency, and for managed staffing where SAMSAL becomes the employer.
- Employer obligations if SAMSAL employs people: contracts, PAYE, NSSF, SHIF, housing levy, insurance.
- Data protection: registration as a data controller or processor, a privacy notice for candidates, how long candidate details are kept, and how erasure requests are handled.
- Working capital: wages are normally paid before the client pays.

**What it contains**
- **Staffing requests**: a client's request for staff (role, number needed, location, start date, status). The arrangement is either *placement* (we introduce, the client employs) or *managed staffing* (we employ).
- **Candidates**: people available for placement. Only minimal details are stored. Do **not** record ID numbers, KRA PINs, bank details, dates of birth, health information or CV files. Tick "consent" only once the candidate has agreed, and enter the date. Set a "review or delete by" date.
- **Placements**: a candidate put forward for a request, from proposed to interview, offer, active and ended.

**Good to know**
- All HR records are internal. Nothing from this module appears on the public website.
- Staff archive records from the admin. Permanent deletion (for example to honour an erasure request) is reserved for the Super Administrator.
- The activity log records that a candidate record changed and which fields, but never the personal details themselves.
- To advertise the service publicly, add it yourself under **Website > Services** once the legal steps are complete. That is a separate, deliberate step so that nothing goes public by accident.

## Legal documents (Terms and Conditions, Privacy Policy)
Downloadable drafts are in `public/legal/` (PDF and Word) and linked from the website's **Terms** and **Privacy** pages. They are drafts for review by a qualified Kenyan adviser: every item SAMSAL still has to supply is highlighted in yellow in the files, and nothing in them is assumed.

- **To change them:** edit the Markdown in `docs/legal/` (or have the adviser edit the Word file and copy the changes back), then run `python3 scripts/build-legal-docs.py` (needs Python with `python-docx`, and LibreOffice) and commit the regenerated files.
- **When the adviser approves them:** delete the "Drafting notes" section and the draft banner text, update the website pages to match, set `legal.reviewed` to `true` in `src/config/site.ts`, fill in the company number, address and data-protection registration there, and regenerate the files. Until then the draft files are kept out of search results.

## Automation (Control Centre)

Open **Automation > Control Centre**. Each automation can be switched on or off, scheduled and tuned there. Everything works on your real records; nothing is sample data.

| Automation | What it does | Needs |
|---|---|---|
| Assign new enquiries | Gives each new enquiry to the staff member (with the "manage enquiries" permission) who has the fewest open ones | Customers module |
| Alert staff to new enquiries | Bell notification to the assignee and enquiry managers | Customers module |
| Acknowledge enquiries by email | Emails the customer their reference | Email switched on |
| Unanswered enquiry and follow-up reminders | Reminds the assignee after N hours, and on the follow-up date | Customers module |
| Chase quotations | Reminds the preparer when a sent quotation has no decision, before it expires, and when it has expired | Quotations module |
| Compare supplier quotes | Ranks valid quotes for the same enquiry and item by landed cost per unit and names the best value | Procurement module |
| Purchase order notices | Tells approvers a PO needs approval; after approval prompts procurement to send it (and emails the supplier if email is on) | Procurement module |
| Tender checklists and deadline reminders | Builds a document checklist for each tender; reminds at 7, 3 and 1 days (editable) and once if the deadline passes | Tenders module |
| Low-stock, delivery notices | Alerts when stock reaches its reorder level; notifies order staff and, if email is on, the customer | Inventory / Orders modules |
| Daily summary | Morning summary of counts for administrators | none |

Notes
- **Email is off by default.** It needs a verified sending domain. Until then everything still works through the bell in the top bar and nothing is queued. When you have a domain: verify it in Resend, set `RESEND_API_KEY`, `AUTOMATION_FROM_EMAIL` and `CRON_SECRET` in Vercel, then switch email on in the Control Centre.
- Automations for a module that is switched off simply wait; switching the module on activates them.
- **Run log** shows every run, errors included. A failing scheduled automation retries after 5, 10, 20 minutes and so on, and administrators are notified once a day per problem. **Email outbox** shows queued emails with attempts and a Retry button.
- Duplicates are prevented: the same alert is never sent to the same person twice.
- Stock is never changed automatically. Recording stock movements stays a deliberate action by inventory staff; the automation only watches the balances.
- The tender checklist template (Tenders > Document checklists) is a generic starting point, not a statement of what any tender requires. Check each tender document.
- Scheduling runs inside the database (every 5 minutes through pg_cron). If it is ever unavailable, use **Run now**; a daily backup run also happens through Vercel Cron.

## Human Resources and Finance (internal modules, off by default)

Two internal modules sit alongside the existing ones: **Human Resources** (key `people`) and **Finance** (key `finance`). They are separate from **HR Outsourcing** (key `hr`), which is the client-facing business line. A shared **Approvals** module (core, always on) drives every sign-off. Switch the modules on in Control Centre → Modules.

### The rule that matters most
**The system records payroll and payments. It never makes them.** Payroll runs, supplier bills and expense claims can only be marked *paid* after an authorised approval, and never by the person who prepared, submitted or claimed them. Money is moved outside the system (bank, M-Pesa); the record is then updated by an authorised person.

### Human Resources
- **Employees, departments, contracts, compensation:** records are visible only to people with the matching permission. Managers see their own reports. Compensation is a separate permission from the employee record.
- **Recruitment:** vacancies and applicants; *Hire* creates the employee and starts onboarding.
- **Onboarding:** a template of tasks is copied to each new starter.
- **Attendance:** staff clock in and out under My HR; attendance alerts flag missing or late records.
- **Leave:** staff apply; the request goes through the *leave* approval policy; balances update on approval.
- **Payroll:** a run is generated, deductions are typed in by the preparer, then submitted for approval. No statutory rates (PAYE, NSSF, SHIF, housing levy) are built in. Enter them yourself and have an accountant confirm them.
- **Performance reviews:** the employee acknowledges their review.
- **Not stored:** ID numbers, bank details, health data.

### Finance
- **Ledger** (income and expenses), **categories**, **budgets** (with variance).
- **Invoices:** create, issue, print, record receipts. Linked to customers, quotations and orders.
- **Bills (accounts payable):** linked to suppliers and purchase orders; approval needed before payment.
- **Expense claims:** staff submit; approval then payment recording.
- **Reports:** cash flow, receivables and payables ageing, profit and loss, budget vs actual, monthly summary.

### Approvals and roles
- Approvals → Policies lets an administrator choose, per subject (leave, expense, bill, payroll), the steps and who approves (a role, a permission or the line manager). A subject with no active policy cannot be submitted: it fails closed.
- Ready-made roles: `hr_officer`, `payroll_officer`, `finance_manager`, `accountant`. Permissions can be adjusted per role in Users and security.
- Segregation of duties is enforced in the database, not just the screens.

### Documents
Contracts, applicant files, invoices, bills and claims accept attachments in a private bucket (`restricted-docs`). Access follows the record: if you cannot see the record you cannot open its files. Downloads use short-lived links and are logged.

### Automations (Control Centre → Automation)
Leave decision notices, attendance alerts, contract-expiry reminders, onboarding reminders, payroll-due reminders, invoice generation from confirmed orders, overdue payment reminders, expense approval nudges and the monthly financial report. All start in draft; staff notifications work immediately once enabled, email needs the global email switch and a verified sending domain.

### Audit
Every create, update, approval decision and payment record is written to the audit log with who and when.

## Trade documents (Procurement & Supply > Trade documents)

One place for the numbered documents of a transaction. Phase 1 covers the purchasing chain:
Purchase Requisition, RFQ, Supplier Quotation, Comparison Sheet, Purchase Approval, Purchase Order, Proforma Invoice,
Payment Voucher, Payment Confirmation, Supplier Delivery Note, GRN, Inspection Report, Supplier Tax Invoice.

- **Numbers** are automatic (for example PR-2026-00001) and never reused.
- **Next document:** when one is issued or approved, the next in the chain is created as a draft with the details carried over
  (switch off under Automation: "Create the next trade document automatically").
- **Approvals:** requisitions, purchase approvals and payment vouchers need approval (rules under Approvals > Approval rules).
  The person who prepared a document cannot approve it.
- **Links:** issuing a Purchase Order creates the purchase order record; a GRN adds stock and updates the order's received
  quantities (it cannot receive more than ordered); a Supplier Tax Invoice creates the supplier bill.
- **PDF:** every document downloads as a black, blue and gold PDF. Signatures and every change are kept in the audit trail.
- **Permissions:** trade.view, trade.procurement, trade.warehouse, trade.finance, trade.quality, trade.approve,
  trade.approve_payment, trade.manage (others are reserved for the sales and tender phases).

### Trade documents: the sales chain

Customer Enquiry, Sales Quotation, Customer PO/LPO, Sales Order, Stock Reservation, Picking List, Packing List, Delivery Note,
Proof of Delivery, eTIMS Tax Invoice, Payment Receipt, Customer Statement.

- Documents are created for you as the real records progress (switch off under Automation: "Create sales documents as orders
  progress"): enquiry from a known customer, quotation sent, order placed, delivery in transit or delivered, invoice issued,
  payment recorded.
- Issuing a Sales Order creates the order. A Stock Reservation holds stock and cannot hold more than is available. A Delivery Note
  takes the stock out and carries no prices. A Proof of Delivery needs the receiver's name and marks the delivery delivered.
- The eTIMS Tax Invoice follows an issued invoice. Enter the KRA control unit invoice number, serial and QR/verification text
  from eTIMS by hand; the PDF shows the VAT breakdown. (Live KRA connection is a later step.)
- A Payment Receipt needs the M-Pesa/bank reference and records the payment on the invoice and in the ledger.
- A Customer Statement is built from issued invoices and recorded payments for a period (Trade documents > New > Customer Statement).

### Trade documents: returns, credit and debit notes, refunds, adjustments

Open **Trade documents > Returns & adjustments**.

- **Sales Return Note:** goods a customer sends back. Issuing it puts them back in the warehouse (choose "No" under restock for
  damaged goods). A Credit Note draft is created for you.
- **Credit Note:** reduces what the customer owes on an invoice. Enter the invoice number. It needs director approval, cannot be
  more than the invoice, and when approved the invoice balance drops (it may become a negative balance: money owed back).
- **Refund:** pays back a customer who has overpaid. It needs the invoice number, payment method and payment reference, finance
  approval, and cannot be more than the customer is owed. It is posted to the ledger as a "Customer refunds" expense.
- **Inspection Report -> Rejection Report -> Debit Note:** if goods are rejected at inspection, a Rejection Report is created
  automatically. Issuing it takes the rejected stock out. The Debit Note (needs approval) reduces the supplier bill; enter the bill
  number, or it uses the bill of the same purchase order.
- **Stock Adjustment:** corrects stock after a count, damage or loss. Needs a reason and approval, and cannot take out more than is in stock.
- Issued returns documents cannot be cancelled; raise a correcting document instead. Customer statements show credit notes and refunds.

### Trade documents: government and institutional tenders

Register the tender first under **Tenders**, then open **Trade documents > Tender documents**.

- **Tender Bid:** the priced bill of quantities. Choose the tender on the form. It needs director approval; once approved the tender
  shows "ready". After you hand it in, press **Record submission to the tender**: the tender is marked submitted (or late, if
  after the deadline).
- **Tender Award:** record the result (won, lost or cancelled). A won tender needs the award reference and awarded value, and a
  Tender Contract draft is created for you. A recorded award cannot be cancelled.
- **Tender Contract:** contract number (as the reference), start and end dates, performance bond. Needs approval, and the tender must
  be recorded as won. A Delivery Schedule is then created from the contract lines.
- **Delivery Schedule:** give each line a delivery date, issue it, then record each delivery with **Add**. Late lines show "overdue" and
  the schedule completes itself when everything is delivered.

### Operations dashboard

Trade documents > Operations dashboard is the central view: documents awaiting approval (and how long the oldest has waited), drafts,
issued and completed work, how much customers owe and how much we owe suppliers (with overdue amounts), credits and refunds,
progress of each document chain, documents created in the last 14 days, and for tender staff the bid deadlines, awards and
overdue contract deliveries. Money figures show only to finance and document managers; tender figures only to contract and tender staff.

### CSV exports: transactions, employees and payroll

Go to **Reports > Export transactions / Export employees / Export payroll** (they appear only for people who have been given the permission).

- **Who can export:** nobody except the super admin, until you assign it. Under **Settings > Roles & permissions** tick
  **finance.export** (transactions), **people.export** (employee directory) and **people.payroll_export** (payroll records) on the roles you choose.
  They are three separate permissions, so you can give someone one without the others.
- Each download asks for a fresh authenticator code and is written to the security log (who, what, how many rows).
- **Transactions:** choose the period and, if you like, income only or expenses only. **Employees:** all, or by status (salary is not included).
  **Payroll:** one row per employee per payroll run overlapping the period; cancelled runs are left out.
- The files open directly in Excel. Cells that begin with = + - or @ are made safe so a spreadsheet can never run them as a formula.

## Expenses

The Expenses module (menu: **Expenses**) records every business expense and makes sure none is approved or paid without a clear, scanned, **signed and stamped PDF**.

### The three statuses
Every expense carries three separate statuses, shown as badges:

| Status | Values | Who moves it |
|---|---|---|
| **Approval** | Draft → Awaiting approval → Approved / Rejected / Cancelled | The approvers named in the approval policy |
| **Document** | No document → Uploaded → Awaiting verification → Verified / Rejected / Correction requested | The verifier (`expenses.verify`) |
| **Payment** | Unpaid → Payment awaiting approval → Payment approved → Paid | Payment approvers, then whoever records the payment |

### Recording an expense
1. **Record an expense**: choose the type (standard, employee reimbursement or petty cash), date, category, department, amount, payment method, payee, reference and description. It is saved as a draft.
2. On the expense page, **upload the PDF** and tick the confirmation that it is clear, scanned, signed and stamped. Only PDFs up to 15 MB are accepted, and the file is checked to be a real PDF. The system cannot judge whether a stamp is genuine; that is the verifier's job.
3. **Submit.** The details lock. The document goes to the verification queue and the expense to the approvers.

### Verification (Document verification menu)
The verifier opens the PDF (a new tab, through a link that lasts 60 seconds) and chooses one of three actions. Each needs a fresh authenticator code:
- **Verify**: the document is good.
- **Request a correction** or **Reject**: a reason of at least 10 characters is mandatory, and the person who recorded the expense sees it. The expense returns to draft so a corrected PDF can be uploaded as a new version, then submitted again.

Nobody can verify, approve, or record the payment of an expense they recorded. An expense cannot be approved until its document is verified, and a payment cannot be requested until the expense is approved **and** verified.

### Documents are never overwritten
Each upload is a numbered version with its SHA-256 fingerprint. Earlier versions stay. After submission nothing can be replaced; the verifier must request a correction first. The storage bucket is private, has no delete or replace permission, and every opening or download is written to the audit trail.

### Approval limits
Limits are normal approval policies (**Approvals → Policies**), subjects "exp_txn" (expense) and "exp_payment" (payment). The defaults: under KES 50,000 one approval; KES 50,000 and above, an approver (`expenses.approve`) then a senior approver (`expenses.approve_senior`). Change the amounts and steps there.

### Budgets and alerts
**Budgets** can be set for a department, a category, or both, over a period. Spending counts approved expenses; submitted ones show as pending. People holding `expenses.budgets` (and the department head) are alerted when the warning level is passed and again at 100%. Set a budget to **Stop** to refuse submissions that would exceed it.

### Petty cash, recurring expenses, reimbursements, suppliers
- **Petty cash**: funds are topped up (with the source noted) and drawn down only when a petty-cash expense is paid. A cash count records any difference as an adjustment with an explanation.
- **Recurring expenses**: each day a draft expense is created for anything due and its owner is told to upload the PDF. Nothing is approved or paid automatically.
- **Employee reimbursements**: record an expense of type "Employee reimbursement" for the employee. They cannot approve or pay their own. (The older **Finance → Expense claims** screen is unchanged and still works.)
- **Supplier payments**: totals approved, paid, owed and overdue for each payee.

### Reports
**Reports** gives a period and department/category/status filter, with **PDF** and **Excel** downloads (summary by department and category, plus every expense). Each download needs `expenses.reports` and a fresh authenticator code, and is logged. Paid expenses are posted to the Finance ledger automatically.

### Permissions
None is assigned to any role by default; assign them under **Settings → Roles & permissions**. Super administrators hold all of them.

| Permission | Lets the holder |
|---|---|
| `expenses.view` | See every expense, the dashboard and supplier payments |
| `expenses.record` | Record expenses, upload PDFs, submit (sees their own) |
| `expenses.verify` | Verify, reject or send back documents |
| `expenses.approve` / `expenses.approve_senior` | Approve expenses and payments (first / senior step) |
| `expenses.pay` / `expenses.pay_approve` | Request and record payments / approve payments |
| `expenses.petty` | Manage petty cash |
| `expenses.budgets` | See budgets and receive budget alerts |
| `expenses.settings` | Manage categories, budgets and recurring expenses |
| `expenses.reports` | Download reports |
| `expenses.audit` | Read the full event trail |

People who approve or pay but do not hold `expenses.view` reach an expense from the link in their approvals inbox. A single super administrator cannot approve their own expenses; keep a second approver.

## Installing the apps (phone or computer)

SAMSAL has two installable apps. They are the same secure website, opened in its own window with its own icon, so there is nothing to keep updated and nothing to download from an app store.

- **Admin app** (staff): on the staff sign-in page click **Get the SAMSAL Admin app**, or use **Install app** at the top of any admin page. Android and desktop (Chrome/Edge) show the browser's install prompt. On iPhone/iPad use Safari, tap Share, then **Add to Home Screen**.
- **Customer app**: customers use **Get the Customer App** in the website footer (or on the portal sign-in page), which opens `/portal/install`.

Notes: both apps need an internet connection; offline they show a "You are offline" notice. Nothing private is stored on the device by the app (pages and documents are never cached), and signing in still requires the same password and authenticator code. Staff should lock their phone and sign out on shared computers. If the apps ever need to appear in the Google Play or Apple App Store, the same apps can be wrapped later; that is a separate step.

## Automatic sign-out (5 minutes of inactivity)

Every administrator is signed out automatically after 5 minutes without activity. A "Still there?" warning appears for the last 60 seconds; pressing **Stay signed in** (or simply using the page) keeps the session. Typing in a long form counts as activity. The rule is enforced on the server as well as in the browser, so closing the tab or locking the phone does not keep the session open: the next visit after 5 idle minutes asks for sign-in again. Only that device is signed out; other devices are not affected.

## App icons

The app icons (home screen / install) are built automatically from the logo uploaded under Website > Company, so changing the logo changes the icons. Installed apps may take a while, or a reinstall, to show a new icon.

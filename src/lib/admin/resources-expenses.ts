/**
 * Expenses configuration resources (module `expenses`): categories, budgets and recurring expenses.
 * Petty cash funds have their own screen. Nothing here is ever deleted: set it inactive instead, so history stays intact.
 */
import type { ResourceDef } from "./resources";

const opt = (values: string[]) => values.map((v) => ({ value: v, label: v.replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase()) }));
const METHODS = opt(["bank_transfer", "mpesa", "cash", "cheque", "card", "petty_cash"]);

export const EXPENSE_RESOURCES: Record<string, ResourceDef> = {
  exp_categories: {
    key: "exp_categories", base: "/admin/expenses", route: "categories", table: "exp_categories", label: "Expense categories", singular: "Category", pk: "id",
    description: "The categories people choose when they record an expense. Link a category to a Finance ledger category so payments post to the right place; if you leave it blank they post to Operating expenses.",
    permission: "expenses.settings", viewPermission: "expenses.settings", module: "expenses", publicSite: false, orderBy: "sort_order", activeColumn: "is_active", noDelete: true, newLabel: "Add category",
    columns: [{ key: "name", label: "Category" }, { key: "code", label: "Code" }, { key: "finance_category_id", label: "Ledger category", lookup: { table: "finance_categories", labelCol: "name" } }],
    fields: [
      { type: "text", name: "name", label: "Category name", required: true, max: 80 },
      { type: "text", name: "code", label: "Short code", max: 12, pattern: /^[A-Z0-9-]{1,12}$/, patternMessage: "Use capital letters, numbers or dashes.", help: "Optional, e.g. FUEL." },
      { type: "relation", name: "finance_category_id", label: "Finance ledger category", table: "finance_categories", labelCol: "name", orderBy: "name", filter: ["kind", "expense"], help: "Where paid expenses of this category appear in the ledger." },
      { type: "textarea", name: "description", label: "Guidance for staff", max: 300, rows: 2 },
      { type: "number", name: "sort_order", label: "Order in lists", min: 0, max: 10000, default: 100 },
      { type: "checkbox", name: "is_active", label: "Available for new expenses", default: true },
    ],
  },

  exp_budgets: {
    key: "exp_budgets", base: "/admin/expenses", route: "budgets", table: "exp_budgets", label: "Budgets", singular: "Budget", pk: "id",
    description: "A spending limit for a department, a category, or both, over a period. Spending is counted from approved expenses; submitted ones show as pending. People are alerted when the warning level is passed and again at 100%. Choose \"Stop\" to refuse submissions that would go over the limit.",
    permission: "expenses.settings", viewPermission: "expenses.budgets", module: "expenses", publicSite: false, createdBy: "created_by", orderBy: "period_start", activeColumn: "is_active", noDelete: true, newLabel: "Add budget",
    columns: [{ key: "name", label: "Budget" }, { key: "department_id", label: "Department", lookup: { table: "departments", labelCol: "name" } }, { key: "category_id", label: "Category", lookup: { table: "exp_categories", labelCol: "name" } }, { key: "period_start", label: "From" }, { key: "period_end", label: "To" }, { key: "amount", label: "Limit (KES)" }, { key: "enforcement", label: "At the limit", badge: { alert: "amber", block: "red" } }],
    fields: [
      { type: "text", name: "name", label: "Budget name", required: true, max: 120, placeholder: "e.g. Operations fuel, 2027" },
      { type: "relation", name: "department_id", label: "Department", table: "departments", labelCol: "name", orderBy: "name", help: "Leave blank for a budget across all departments (then choose a category)." },
      { type: "relation", name: "category_id", label: "Category", table: "exp_categories", labelCol: "name", orderBy: "name", help: "Leave blank to cover every category in the department." },
      { type: "date", name: "period_start", label: "Period start", required: true },
      { type: "date", name: "period_end", label: "Period end", required: true },
      { type: "number", name: "amount", label: "Spending limit (KES)", required: true, min: 0, max: 1000000000, decimal: true },
      { type: "number", name: "warn_percent", label: "Warn at (% of limit)", required: true, min: 1, max: 100, default: 80 },
      { type: "select", name: "enforcement", label: "When the limit would be exceeded", required: true, default: "alert", options: [{ value: "alert", label: "Alert only" }, { value: "block", label: "Stop: refuse the submission" }] },
      { type: "textarea", name: "notes", label: "Notes", max: 1000, rows: 2 },
      { type: "checkbox", name: "is_active", label: "Active", default: true },
    ],
  },

  exp_recurring: {
    key: "exp_recurring", base: "/admin/expenses", route: "recurring", table: "exp_recurring", label: "Recurring expenses", singular: "Recurring expense", pk: "id",
    description: "Costs that come round regularly, such as rent or subscriptions. When one falls due a DRAFT expense is created and its owner is told to upload the signed and stamped PDF and submit it. Nothing is ever approved or paid automatically.",
    permission: "expenses.settings", viewPermission: "expenses.settings", module: "expenses", publicSite: false, createdBy: "created_by", orderBy: "next_run", activeColumn: "is_active", noDelete: true, newLabel: "Add recurring expense",
    columns: [{ key: "name", label: "Name" }, { key: "amount", label: "Amount (KES)" }, { key: "frequency", label: "Repeats" }, { key: "next_run", label: "Next due" }, { key: "department_id", label: "Department", lookup: { table: "departments", labelCol: "name" } }],
    fields: [
      { type: "text", name: "name", label: "Name", required: true, max: 120, placeholder: "e.g. Office rent" },
      { type: "relation", name: "category_id", label: "Category", required: true, table: "exp_categories", labelCol: "name", orderBy: "name", filter: ["is_active", true] },
      { type: "relation", name: "department_id", label: "Department", required: true, table: "departments", labelCol: "name", orderBy: "name", filter: ["is_active", true] },
      { type: "relation", name: "supplier_id", label: "Supplier", table: "suppliers", labelCol: "name", orderBy: "name" },
      { type: "number", name: "amount", label: "Amount (KES)", required: true, min: 0.01, max: 1000000000, decimal: true },
      { type: "select", name: "payment_method", label: "Paid by", required: true, default: "bank_transfer", options: METHODS },
      { type: "relation", name: "petty_fund_id", label: "Petty cash fund", table: "exp_petty_funds", labelCol: "name", orderBy: "name", help: "Only when paid by petty cash." },
      { type: "select", name: "frequency", label: "Repeats", required: true, default: "monthly", options: opt(["weekly", "monthly", "quarterly", "yearly"]) },
      { type: "date", name: "next_run", label: "Next due date", required: true },
      { type: "date", name: "end_date", label: "Stops after (optional)" },
      { type: "text", name: "description", label: "Description on each expense", required: true, max: 500 },
      { type: "text", name: "reference", label: "Reference", max: 120 },
      { type: "checkbox", name: "is_active", label: "Active", default: true },
    ],
  },
};

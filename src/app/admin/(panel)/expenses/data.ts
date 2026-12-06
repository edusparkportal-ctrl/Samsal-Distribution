import { createSupabaseServerClient } from "@/lib/supabase/server";
import type { FormLookups } from "./ExpenseForm";

/** Lists used by the expense form. Each is read through the person's own access, so they only see what they may. */
export async function loadLookups(): Promise<FormLookups> {
  const sb = await createSupabaseServerClient();
  const [c, d, s, e, f] = await Promise.all([
    sb.from("exp_categories").select("id, name").eq("is_active", true).order("sort_order").order("name"),
    sb.from("departments").select("id, name").eq("is_active", true).order("name"),
    sb.from("suppliers").select("id, name").order("name").limit(500),
    sb.from("employees").select("id, full_name").is("deleted_at", null).neq("status", "left").order("full_name").limit(500),
    sb.from("exp_petty_funds").select("id, name").eq("is_active", true).order("name"),
  ]);
  return {
    cats: (c.data ?? []) as FormLookups["cats"], depts: (d.data ?? []) as FormLookups["depts"], suppliers: (s.data ?? []) as FormLookups["suppliers"],
    employees: (e.data ?? []) as FormLookups["employees"], funds: (f.data ?? []) as FormLookups["funds"],
  };
}

export async function nameMaps() {
  const sb = await createSupabaseServerClient();
  const [c, d] = await Promise.all([sb.from("exp_categories").select("id, name"), sb.from("departments").select("id, name")]);
  return {
    cat: new Map(((c.data ?? []) as { id: string; name: string }[]).map((x) => [x.id, x.name])),
    dept: new Map(((d.data ?? []) as { id: string; name: string }[]).map((x) => [x.id, x.name])),
  };
}

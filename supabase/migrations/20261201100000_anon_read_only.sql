-- The anonymous role must be read-only.
-- Tables and views created after the original hardening picked up Supabase's
-- default grants (INSERT/UPDATE/DELETE/TRUNCATE for anon). RLS already blocked
-- the writes, but the privileges themselves should not exist.

revoke insert, update, delete, truncate on all tables in schema public from anon;

-- Future tables created by the migration role must not grant writes to anon.
alter default privileges for role postgres in schema public
  revoke insert, update, delete, truncate on tables from anon;

do $$
declare n int;
begin
  select count(*) into n from information_schema.role_table_grants
   where grantee = 'anon' and table_schema = 'public'
     and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');
  if n > 0 then raise exception 'anon still holds % write grants', n; end if;
end $$;

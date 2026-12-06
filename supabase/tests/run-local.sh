#!/usr/bin/env bash
# Runs migrations, the RLS suite, then migrations + seed + seed tests on SCRATCH databases.
# Requires a local PostgreSQL where you can create databases and the stub file supabase/tests/stubs.sql.
#   DATABASE_URL=postgres://postgres@localhost:5432/postgres ./supabase/tests/run-local.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${DATABASE_URL:?set DATABASE_URL to a SUPERUSER connection to a scratch server}"
P="psql $DATABASE_URL -v ON_ERROR_STOP=1 -q"
reset() { $P -f supabase/tests/stubs.sql >/dev/null 2>&1; for f in supabase/migrations/*.sql; do $P -f "$f"; done; }
echo "== migrations + RLS suite"; reset
RLS_OUT=$($P -f supabase/tests/rls.test.sql 2>&1) || { echo "$RLS_OUT" | grep -E "ERROR|FAIL|RLS TESTS" ; echo "RLS SUITE FAILED"; exit 1; }
echo "$RLS_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + HR/Finance/approvals suite"; reset
PF_OUT=$($P -f supabase/tests/people_finance.test.sql 2>&1) || { echo "$PF_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "PEOPLE/FINANCE SUITE FAILED"; exit 1; }
echo "$PF_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + customer portal suite"; reset
PT_OUT=$($P -f supabase/tests/portal.test.sql 2>&1) || { echo "$PT_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "PORTAL SUITE FAILED"; exit 1; }
echo "$PT_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + trade documents suite"; reset
TD_OUT=$($P -f supabase/tests/trade.test.sql 2>&1) || { echo "$TD_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "TRADE SUITE FAILED"; exit 1; }
echo "$TD_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + trade sales chain suite"; reset
TS_OUT=$($P -f supabase/tests/trade_sales.test.sql 2>&1) || { echo "$TS_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "TRADE SALES SUITE FAILED"; exit 1; }
echo "$TS_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + trade returns suite"; reset
TR_OUT=$($P -f supabase/tests/trade_returns.test.sql 2>&1) || { echo "$TR_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "TRADE RETURNS SUITE FAILED"; exit 1; }
echo "$TR_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + trade tenders suite"; reset
TT_OUT=$($P -f supabase/tests/trade_tenders.test.sql 2>&1) || { echo "$TT_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "TRADE TENDERS SUITE FAILED"; exit 1; }
echo "$TT_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + data exports suite"; reset
EX_OUT=$($P -f supabase/tests/exports.test.sql 2>&1) || { echo "$EX_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "DATA EXPORTS SUITE FAILED"; exit 1; }
echo "$EX_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + expenses suite"; reset
XP_OUT=$($P -f supabase/tests/expenses.test.sql 2>&1) || { echo "$XP_OUT" | grep -E "ERROR|FAIL|TESTS FAILED"; echo "EXPENSES SUITE FAILED"; exit 1; }
echo "$XP_OUT" | grep -E "^ *[0-9]+ *\| *[0-9]+ *$|passed|FAIL" || true
echo "== migrations + seed (twice) + seed tests"; reset; $P -f supabase/seed.sql; $P -f supabase/seed.sql; $P -f supabase/tests/seed.test.sql
echo "ALL DATABASE TESTS PASSED"

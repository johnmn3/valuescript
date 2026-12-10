/* vs-bridge-sql.h — the vs.host bridge's `sql` family on the native host (vs-bridge.h): a SQLite database the program
 * owns, as a Cloudflare Durable Object's ctx.storage.sql is its object's (src/hosts/cloudflare/wasi.mjs `ops.sql`). One verb:
 *
 *   [rid "sql" "exec" text params]  ->  the statement's rows, each an object {column value}, in order ([] for none)
 *
 * params a JSON array bound by position (?1 …): a number is an INTEGER when it is integral, else a REAL; a string TEXT;
 * true / false 1 / 0; null NULL. A column's value answers as its storage class: INTEGER and REAL a number, TEXT a
 * string, NULL null, BLOB the base64 text of its bytes. A statement that fails answers its error (SQLite's message).
 *
 * THE DATABASE: VS_HOST_SQL names its file (the simulator's broker gives each Coordinator its own, as each Durable
 * Object has its own SQLite); unset, it is in memory and lives as long as the process. Opened on the first statement.
 *
 * Why here (vs/CLAUDE.md, host capabilities): a database file the program keeps is a genuine host capability, served
 * by the native embedder as the Cloudflare host serves it — the program's own code (broker.coordinator.db) is the
 * same on both. MEASURED before (2026-11-26): `vs-aot --host` announced VS_HOST_OPS=proc,net,fetch,timer; the broker's
 * Coordinator (atom.broker atom-broker/services/atom-broker/src/broker/coordinator/db.vs, vs.host/sql-exec) had no
 * host to run on outside workerd. */
#include <sqlite3.h>

static sqlite3 *SQL_DB;

static int sql_open(char *why, size_t cap) {
  if (SQL_DB) return 1;
  const char *path = getenv("VS_HOST_SQL");
  if (!path || !*path) path = ":memory:";
  if (sqlite3_open(path, &SQL_DB) != SQLITE_OK) {
    snprintf(why, cap, "sql: cannot open %s: %s", path, SQL_DB ? sqlite3_errmsg(SQL_DB) : "out of memory");
    if (SQL_DB) { sqlite3_close(SQL_DB); SQL_DB = 0; }
    return 0;
  }
  return 1;
}

/* [rid "sql" "meta" text] -> the statement's result columns, prepared and never stepped: [[label table] …] in column
 * order, table "" for an expression (sqlite3_column_table_name; ResultSetMetaData.getTableName, which next.jdbc
 * qualifies its keys by — K6: usermanager's views read :addressbook/id, :department/name) */
static void serve_sql_meta(jv *rid, jv *args, size_t nargs) {
  char why[600];
  if (nargs < 1 || args[0].t != J_STR) { answer_error(rid, "sql meta: the statement's text is not a string"); return; }
  if (!sql_open(why, sizeof why)) { answer_error(rid, why); return; }
  sqlite3_stmt *st = 0;
  if (sqlite3_prepare_v2(SQL_DB, args[0].s, (int) args[0].len, &st, 0) != SQLITE_OK) {
    snprintf(why, sizeof why, "sql meta: %s", sqlite3_errmsg(SQL_DB));
    answer_error(rid, why);
    return;
  }
  sbuf out = {0};
  sb_c(&out, '[');
  int nc = st ? sqlite3_column_count(st) : 0;
  for (int c = 0; c < nc; c++) {
    const char *name = sqlite3_column_name(st, c), *tab = sqlite3_column_table_name(st, c);
    if (c) sb_c(&out, ',');
    sb_c(&out, '[');
    sb_jstr(&out, name ? name : "", name ? strlen(name) : 0);
    sb_c(&out, ',');
    sb_jstr(&out, tab ? tab : "", tab ? strlen(tab) : 0);
    sb_c(&out, ']');
  }
  if (st) sqlite3_finalize(st);
  sb_c(&out, ']');
  sb_c(&out, 0);
  answer_value(rid, out.p);
  free(out.p);
}

static void serve_sql(jv *rid, const char *verb, jv *args, size_t nargs) {
  char why[600];
  if (!strcmp(verb, "meta")) { serve_sql_meta(rid, args, nargs); return; }
  if (strcmp(verb, "exec")) {
    snprintf(why, sizeof why, "sql: no verb %s (exec, meta)", verb);
    answer_error(rid, why);
    return;
  }
  if (nargs < 1 || args[0].t != J_STR) { answer_error(rid, "sql exec: the statement's text is not a string"); return; }
  if (!sql_open(why, sizeof why)) { answer_error(rid, why); return; }
  sqlite3_stmt *st = 0;
  if (sqlite3_prepare_v2(SQL_DB, args[0].s, (int) args[0].len, &st, 0) != SQLITE_OK) {
    snprintf(why, sizeof why, "sql exec: %s", sqlite3_errmsg(SQL_DB));
    answer_error(rid, why);
    return;
  }
  if (nargs > 1 && args[1].t == J_ARR) {
    for (size_t i = 0; i < args[1].n; i++) {
      jv *p = &args[1].a[i];
      int k = (int) i + 1, rc = SQLITE_OK;
      if (p->t == J_NULL) rc = sqlite3_bind_null(st, k);
      else if (p->t == J_BOOL) rc = sqlite3_bind_int(st, k, p->num != 0);
      else if (p->t == J_STR) rc = sqlite3_bind_text(st, k, p->s, (int) p->len, SQLITE_TRANSIENT);
      else if (p->t == J_NUM) {
        double d = p->num;
        if (d == (double) (long long) d && d > -9007199254740992.0 && d < 9007199254740992.0)
          rc = sqlite3_bind_int64(st, k, (sqlite3_int64) d);
        else rc = sqlite3_bind_double(st, k, d);
      } else {
        snprintf(why, sizeof why, "sql exec: parameter %d is neither a number, a string, a boolean nor null", k);
        sqlite3_finalize(st);
        answer_error(rid, why);
        return;
      }
      if (rc != SQLITE_OK) {
        snprintf(why, sizeof why, "sql exec: parameter %d: %s", k, sqlite3_errmsg(SQL_DB));
        sqlite3_finalize(st);
        answer_error(rid, why);
        return;
      }
    }
  }
  sbuf out = {0};
  sb_c(&out, '[');
  int rows = 0, rc;
  while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
    if (rows++) sb_c(&out, ',');
    sb_c(&out, '{');
    int nc = sqlite3_column_count(st);
    for (int c = 0; c < nc; c++) {
      if (c) sb_c(&out, ',');
      const char *name = sqlite3_column_name(st, c);
      sb_jstr(&out, name, strlen(name));
      sb_c(&out, ':');
      switch (sqlite3_column_type(st, c)) {
        case SQLITE_INTEGER: sb_num(&out, (long long) sqlite3_column_int64(st, c)); break;
        case SQLITE_FLOAT: { char t[40]; snprintf(t, sizeof t, "%.17g", sqlite3_column_double(st, c)); sb_s(&out, t); break; }
        case SQLITE_TEXT: {
          const char *t = (const char *) sqlite3_column_text(st, c);
          sb_jstr(&out, t, (size_t) sqlite3_column_bytes(st, c));
          break;
        }
        case SQLITE_BLOB: {   /* base64 text, as a JSON string (vs-bridge-net.h's sb_b64 writes the quotes) */
          const void *bl = sqlite3_column_blob(st, c);
          sb_b64(&out, (const unsigned char *) (bl ? bl : ""), (size_t) sqlite3_column_bytes(st, c));
          break;
        }
        default: sb_s(&out, "null");
      }
    }
    sb_c(&out, '}');
  }
  if (rc != SQLITE_DONE) {
    snprintf(why, sizeof why, "sql exec: %s", sqlite3_errmsg(SQL_DB));
    sqlite3_finalize(st);
    free(out.p);
    answer_error(rid, why);
    return;
  }
  sqlite3_finalize(st);
  sb_c(&out, ']');
  sb_c(&out, 0);
  answer_value(rid, out.p);
  free(out.p);
}

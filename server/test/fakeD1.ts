// A stand-in for Cloudflare D1 in tests: the same prepare/bind/first/all/
// run/batch calls the server uses, backed by SQLite (sql.js) in memory, with
// the real migrations applied.
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import initSqlJs, { type Database } from "sql.js";

const MIGRATIONS = join(dirname(fileURLToPath(import.meta.url)), "..", "migrations");

class FakeStatement {
  private values: unknown[] = [];
  constructor(private db: Database, private sql: string) {}

  bind(...values: unknown[]): FakeStatement {
    const s = new FakeStatement(this.db, this.sql);
    // D1 takes booleans and undefined; SQLite wants numbers and null
    s.values = values.map((v) => (v === undefined ? null : typeof v === "boolean" ? Number(v) : v));
    return s;
  }

  private rows(): Record<string, unknown>[] {
    const stmt = this.db.prepare(this.sql);
    try {
      stmt.bind(this.values);
      const rows: Record<string, unknown>[] = [];
      while (stmt.step()) rows.push(stmt.getAsObject());
      return rows;
    } finally {
      stmt.free();
    }
  }

  async first<T>(): Promise<T | null> {
    return (this.rows()[0] as T) ?? null;
  }

  async all<T>(): Promise<{ results: T[]; success: true; meta: object }> {
    return { results: this.rows() as T[], success: true, meta: {} };
  }

  async run(): Promise<{ success: true; results: []; meta: { changes: number } }> {
    this.rows();
    return { success: true, results: [], meta: { changes: this.db.getRowsModified() } };
  }
}

export interface FakeD1 {
  prepare(sql: string): FakeStatement;
  batch(statements: FakeStatement[]): Promise<unknown[]>;
  exec(sql: string): void;
}

export async function createFakeD1(): Promise<FakeD1> {
  const SQL = await initSqlJs();
  const db = new SQL.Database();
  for (const file of readdirSync(MIGRATIONS).filter((f) => f.endsWith(".sql")).sort()) {
    db.exec(readFileSync(join(MIGRATIONS, file), "utf8"));
  }
  return {
    prepare: (sql) => new FakeStatement(db, sql),
    async batch(statements) {
      // D1 runs a batch as one transaction
      db.exec("BEGIN");
      try {
        const results = [];
        for (const s of statements) results.push(await s.run());
        db.exec("COMMIT");
        return results;
      } catch (e) {
        db.exec("ROLLBACK");
        throw e;
      }
    },
    exec: (sql) => void db.exec(sql),
  };
}

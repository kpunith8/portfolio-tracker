import { readFile } from "node:fs/promises";
import { neon } from "@neondatabase/serverless";
import nextEnv from "@next/env";

nextEnv.loadEnvConfig(process.cwd());
if (!process.env.DATABASE_URL) throw new Error("DATABASE_URL is missing.");

const migration = await readFile(
  new URL("../db/migrations/016_fyers_catalog_refresh.sql", import.meta.url),
  "utf8",
);

try {
  await neon(process.env.DATABASE_URL).query(migration);
} catch {
  throw new Error(
    "Migration 016 failed. Check migrations 001–015 and the database connection.",
  );
}

console.log("Migration 016 is applied.");

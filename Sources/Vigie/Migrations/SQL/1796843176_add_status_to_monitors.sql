-- Migration: AddStatusToMonitors
-- Created: 2026-12-09 20:06:16

-- migrate:up
-- TODO: Add your migration SQL here
ALTER TABLE "monitors"
  ADD COLUMN "last_status" TEXT,
  ADD COLUMN "last_latency_ms" INTEGER,
  ADD COLUMN "last_checked_at" TIMESTAMPTZ;


-- migrate:down
-- TODO: Add your rollback SQL here
ALTER TABLE "monitors"
  DROP COLUMN "last_status",
  DROP COLUMN "last_latency_ms",
  DROP COLUMN "last_checked_at";

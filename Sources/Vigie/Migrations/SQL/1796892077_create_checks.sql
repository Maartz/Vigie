-- migrate:up
CREATE TABLE "checks" (
    "id" UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    "monitor_id" UUID NOT NULL REFERENCES "monitors"("id") ON DELETE CASCADE,
    "status" TEXT NOT NULL,
    "latency_ms" BIGINT DEFAULT 0,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX "checks_monitor_id_created_at_index" ON "checks" ("monitor_id", "created_at");

-- migrate:down
DROP TABLE "checks";

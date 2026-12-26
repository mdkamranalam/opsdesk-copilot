CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS document_chunks (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_file TEXT NOT NULL,
    chunk_index INT NOT NULL,
    content     TEXT NOT NULL,
    embedding   vector(384) NOT NULL,  -- Matches all-MiniLM-L6-v2
    tsv         tsvector GENERATED ALWAYS AS (to_tsvector('english', content)) STORED,
    created_at  TIMESTAMPTZ DEFAULT now(),
    UNIQUE (source_file, chunk_index)
);

CREATE INDEX IF NOT EXISTS idx_document_chunks_tsv
    ON document_chunks USING GIN (tsv);

-- Note: Add an HNSW vector index (vector_cosine_ops) when scaling past ~50k chunks.

CREATE TABLE IF NOT EXISTS audit_logs (
    id                BIGSERIAL PRIMARY KEY,
    question          TEXT NOT NULL,
    source_used       TEXT NOT NULL,   -- 'direct', 'private_kb', 'web_search', 'insufficient', 'escalate'
    trace             JSONB NOT NULL,
    citations         JSONB NOT NULL DEFAULT '[]'::jsonb,
    latency_ms        INT,
    prompt_tokens     INT,
    completion_tokens INT,
    error             TEXT,
    created_at        TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS tickets (
    id                BIGSERIAL PRIMARY KEY,
    title             TEXT NOT NULL,
    category          TEXT NOT NULL,
    priority          TEXT NOT NULL DEFAULT 'medium',
    summary           TEXT NOT NULL,
    original_question TEXT NOT NULL,
    attempted_sources JSONB NOT NULL DEFAULT '[]'::jsonb,
    status            TEXT NOT NULL DEFAULT 'open',
    created_at        TIMESTAMPTZ DEFAULT now()
);
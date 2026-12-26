# OpsDesk Copilot

An end-to-end IT Support Agentic RAG Copilot that turns a notebook-style workflow into a deployable internal product using **LangGraph, FastAPI, PostgreSQL (`pgvector` + FTS Hybrid Search), Groq, Tavily, and React**.

> See [ARCHITECTURE.md](./ARCHITECTURE.md) for Architecture Decision Records (ADRs), failure modes & mitigations, security posture, cost/latency estimates, and evaluation strategy.

---

## 1. Business Problem

### Customer
**Bridgeway Tech**, a fictional mid-sized company.

### Problem
The internal IT team maintains many documents: VPN instructions, password rules, MFA policy, software installation rules, laptop troubleshooting guides, and service-desk runbooks.

Employees still create repetitive support tickets because:

- They do not know where the correct document is.
- Traditional keyword search returns too many results.
- Pure vector search can miss exact error codes and internal acronyms.
- A normal chatbot may hallucinate an answer when internal docs are incomplete or outdated.
- Some questions require current vendor information from the public web.
- When no reliable answer exists, employees still have to manually write a support ticket.

### Business Goal
Build a secure, auditable IT Support Copilot that:

1. Searches trusted private knowledge first using **hybrid retrieval** (`pgvector` + Postgres FTS via RRF).
2. Grades whether retrieved evidence actually answers the question.
3. Rewrites vague queries and retries the private KB once before calling the public web.
4. Falls back to Tavily web search only when private knowledge remains insufficient, with an external-source warning.
5. Generates grounded answers with consistent citations (`title`, `source`, `url`).
6. Turns dead-end / escalation queries into a **human-in-the-loop (HITL) IT ticket draft** awaiting user approval.
7. Exposes the decision trace, latency, and token usage for transparency and debugging.
8. Lets authorized admins upload/re-index new company documents and inspect audit logs.

---

## 2. Architecture Overview

```text
                   ┌─────────────────────┐
                   │   Employee / Admin  │
                   └──────────┬──────────┘
                              │
                              ▼
                   ┌─────────────────────┐
                   │   React + Vite UI   │
                   │  (TypeScript + TW)  │
                   └──────────┬──────────┘
                              │ /api/chat, /api/tickets, /api/ingest, /api/logs
                              ▼
                   ┌─────────────────────┐
                   │       FastAPI       │
                   └──────────┬──────────┘
                              │
                              ▼
                   ┌─────────────────────┐
                   │     LangGraph       │
                   │ Agentic RAG Control │
                   └──────────┬──────────┘
                              │
            ┌─────────────────┼─────────────────┐
            │                 │                 │
            ▼                 ▼                 ▼
    ┌───────────────┐ ┌──────────────┐ ┌────────────────┐
    │ Private KB    │ │ Tavily Web   │ │ HITL Ticket    │
    │ PostgreSQL    │ │ Search       │ │ Draft ->       │
    │ pgvector+FTS  │ │ (fallback)   │ │ Approve & Save │
    └───────┬───────┘ └──────┬───────┘ └────────────────┘
            │                │
            └───────┬────────┘
                    ▼
           ┌────────────────┐
           │ Groq LLM       │
           │ Grounded Answer│
           └────────────────┘
```

---

## 3. Agentic RAG Workflow

```text
Question
   ↓
[1] Route Question
   ├── Greeting / simple chat ─────────────→ Direct Answer
   ├── Explicit escalation request ────────→ Generate Ticket Draft → User Approves
   │
   └── IT support question
                ↓
[2] Hybrid Retrieve from PostgreSQL (pgvector + FTS via RRF)
                ↓
[3] Grade Private Evidence
       ┌────────┴────────┐
       │                 │
     GOOD               WEAK
       │                 │
       ▼                 ▼
Generate from KB   retries < max_retries?
                     ├── Yes → [4] Rewrite Query (retries += 1, clear stale docs) → Repeat [2]
                     └── No  → [5] Tavily Web Search
                                       ↓
                               [6] Grade Web Evidence
                                 ┌────┴─────┐
                                 │          │
                               GOOD        WEAK
                                 │          │
                                 ▼          ▼
                           Generate Web  Insufficient Evidence
                           (+ Warning)   + Structured Ticket Draft
                                                 ↓
                                         User Approves → POST /api/tickets
```

### Why Rewrite Before Web Search?
Vague internal questions often miss the private KB on the first try. Rewriting and retrying the private KB once before calling Tavily avoids unnecessary external searches, reduces leakage of internal phrasing, and ensures the retry loop terminates cleanly via `max_retries`.

---

## 4. Main Technology Stack

| Layer | Technology | Purpose |
|---|---|---|
| Agent workflow | LangGraph | Stateful routing, bounded retries, HITL ticket drafting |
| LLM | Groq (`openai/gpt-oss-20b`) | Routing, grading, rewriting, answer & ticket-draft generation |
| Embeddings | HuggingFace `all-MiniLM-L6-v2` | Local 384-dimensional embeddings (loaded once at startup) |
| Vector + FTS + Audit DB | PostgreSQL 16 (`pgvector` + `tsvector`) | Hybrid private KB, query audit logs, and escalated tickets |
| External search | Tavily | Fallback when company KB remains insufficient |
| API | FastAPI | REST endpoints, admin key auth, upload hardening |
| Frontend | React + TypeScript + Tailwind CSS | Chat, live trace, ticket approval card, admin upload & logs |
| Packaging | Docker Compose | Reproducible local stack (DB + backend + frontend) |

---

## 5. Project Structure

```text
opsdesk-copilot/
│
├── backend/
│   ├── app/
│   │   ├── api/
│   │   │   └── routes.py          # Health, chat, tickets, ingest, and protected logs APIs
│   │   ├── core/
│   │   │   ├── config.py          # Pydantic environment settings
│   │   │   ├── logging.py         # Structured logging
│   │   │   └── security.py        # Constant-time X-Admin-Key guard
│   │   ├── db/
│   │   │   ├── database.py        # PostgreSQL connection pool (psycopg_pool)
│   │   │   └── schema.sql         # document_chunks (vector+FTS), audit_logs, tickets
│   │   ├── rag/
│   │   │   ├── state.py           # LangGraph state + Pydantic structured outputs
│   │   │   ├── vectorstore.py     # Local embeddings + transactional upsert + hybrid RRF search
│   │   │   └── workflow.py        # Complete Agentic RAG graph
│   │   ├── services/
│   │   │   ├── audit.py           # Audit logging (trace, latency, tokens, errors)
│   │   │   ├── ingestion.py       # PDF/TXT/MD/DOCX extraction, validation, chunking
│   │   │   └── tickets.py         # HITL ticket persistence & lookup
│   │   └── main.py                # FastAPI app, lifespan pool init, CORS allowlist
│   ├── data/
│   │   └── sample_kb/
│   │       ├── bridgeway_it_handbook.md
│   │       └── service_desk_runbook.md
│   ├── tests/
│   │   ├── test_ingestion.py
│   │   └── eval_questions.json
│   ├── uploads/                   # Sanitized runtime uploads (gitignored)
│   ├── .env.example
│   ├── Dockerfile
│   ├── ingest_sample_kb.py
│   ├── requirements.txt
│   └── run_evals.py               # Automated eval harness & Markdown report
│
├── frontend/
│   ├── src/
│   │   ├── components/
│   │   │   ├── ChatPanel.tsx      # Chat, source badges, warnings, citations, ticket card
│   │   │   ├── TracePanel.tsx     # Step-by-step LangGraph decision trace + metrics
│   │   │   └── UploadSidebar.tsx  # Admin upload + protected recent logs viewer
│   │   ├── lib/
│   │   │   └── api.ts             # Typed API client
│   │   └── App.tsx
│   ├── Dockerfile
│   ├── package.json
│   └── vite.config.ts
│
├── docker-compose.yml             # One-command Postgres + backend + frontend
├── .gitignore
├── LICENSE
├── ARCHITECTURE.md                # ADRs, failure modes, security, cost/scale, evals
├── README.md
├── roadmap.md
└── steps.md
```

---

## 6. Database Schema (`backend/app/db/schema.sql`)

```sql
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
```

---

## 7. Setup

### Option A — One-Command Docker Compose (recommended once built)
```bash
cp backend/.env.example backend/.env
# Fill in GROQ_API_KEY, TAVILY_API_KEY, and ADMIN_API_KEY
docker compose up --build
```

### Option B — Local Development

#### Step 1 — Start PostgreSQL with `pgvector`
```bash
docker run -d \
  --name opsdesk-postgres \
  -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=postgres \
  -e POSTGRES_DB=opsdesk \
  -p 5432:5432 \
  pgvector/pgvector:pg16
```

Apply the schema:
```bash
psql "postgresql://postgres:postgres@localhost:5432/opsdesk" -f backend/app/db/schema.sql
```

#### Step 2 — Configure backend environment
Create `backend/.env`:
```env
# Database
DATABASE_URL=postgresql://postgres:postgres@localhost:5432/opsdesk

# LLM (Groq)
GROQ_API_KEY=your_groq_api_key_here
GROQ_MODEL=openai/gpt-oss-20b

# External Search
TAVILY_API_KEY=your_tavily_api_key_here

# Local Embeddings (no API key required)
EMBEDDING_MODEL=sentence-transformers/all-MiniLM-L6-v2

# Security
ADMIN_API_KEY=change-me-in-production

# Frontend CORS origins (comma-separated)
FRONTEND_ORIGINS=http://localhost:5173,http://127.0.0.1:5173

# Upload limits
MAX_UPLOAD_MB=10
```

#### Step 3 — Install backend dependencies & ingest sample KB
```bash
cd backend
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt
python ingest_sample_kb.py
```

#### Step 4 — Run the backend
```bash
uvicorn app.main:app --reload --port 8000
```
FastAPI docs: `http://127.0.0.1:8000/docs`

#### Step 5 — Run the frontend
```bash
cd ../frontend
npm install
npm run dev
```
Open: `http://localhost:5173`

---

## 8. Demo Scenarios

| Scenario | Example Question | Expected Path |
|---|---|---|
| **A — Private KB Success** | *"How do I connect to the company VPN from home?"* | `Router → KB` → `Hybrid Retrieve` → `KB Grade: GOOD` → `Private KB Answer` |
| **B — Company Policy / Exact Term** | *"Can IT ask for my MFA code, or what fixes error VPN-403?"* | `Router → KB` → `Hybrid Retrieve (FTS+Vector)` → `KB Grade: GOOD` → `Private KB Answer` |
| **C — External / Current Info** | *"What is the latest Microsoft Teams outage guidance?"* | `Router → KB` → `Weak` → `Rewrite` → `Retry KB (Weak)` → `Tavily Web Search` → `Web Answer + Warning` |
| **D — Vague Query Rewrite Hit** | *"My work communication app is acting strange after the update."* | `Router → KB` → `Weak` → `Rewrite` → `Hybrid Retrieve` → `KB Grade: GOOD` (or fallback if still weak) |
| **E — Insufficient + HITL Ticket** | *"Please unlock my hardware security token assigned to asset #9941."* | `Router → KB/Escalate` → `Ticket Draft` → User clicks **Approve & Create Ticket** → `POST /api/tickets` |
| **F — Direct Conversation** | *"Hello!"* | `Router → DIRECT` → `Direct Answer` |

---

## 9. API Endpoints

### `GET /api/health`
Health check for the API and PostgreSQL connection pool.

### `POST /api/chat`
Request:
```json
{
  "question": "How do I reset my company password?"
}
```

Response:
```json
{
  "answer": "...",
  "source_used": "private_kb",
  "trace": [
    "Router -> KB",
    "Hybrid retrieval -> 4 chunks",
    "KB evidence grade -> GOOD",
    "Answer generation -> PRIVATE KB"
  ],
  "citations": [
    {
      "title": "bridgeway_it_handbook.md",
      "source": "internal_kb",
      "url": null
    }
  ],
  "ticket_draft": null,
  "latency_ms": 1140,
  "prompt_tokens": 1240,
  "completion_tokens": 185
}
```

### `POST /api/tickets`
Persists a human-approved IT escalation ticket drafted by the copilot (from `ticket_draft`).

### `GET /api/tickets` *(Protected: `X-Admin-Key`)*
Lists recent escalated tickets.

### `POST /api/ingest` *(Protected: `X-Admin-Key`)*
Validates extension (`.pdf`, `.txt`, `.md`, `.docx`) and max size (`MAX_UPLOAD_MB`), sanitizes filename, atomically replaces existing chunks for the same `source_file`, chunks, embeds locally, and indexes into PostgreSQL.

### `GET /api/logs` *(Protected: `X-Admin-Key`)*
Returns recent entries from `audit_logs` (including trace, latency, tokens, and errors).

---

## 10. Evaluation Results

Run the automated evaluation suite once the backend is up:
```bash
cd backend
python run_evals.py
```

| Metric | Target | Latest Result |
|---|---|---|
| Routing accuracy | ≥ 85% | *Pending first run* |
| Citation hit rate (KB) | ≥ 80% | *Pending first run* |
| Median latency (p50) | < 2.5 s | *Pending first run* |
| Tail latency (p95) | < 6.0 s | *Pending first run* |

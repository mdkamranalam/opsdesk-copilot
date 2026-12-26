# OpsDesk Copilot — Build Roadmap

A phased build plan for **OpsDesk Copilot** using **FastAPI, LangGraph, PostgreSQL (`pgvector` + FTS Hybrid Search), Groq, Tavily, local HuggingFace embeddings (`all-MiniLM-L6-v2`), React + TypeScript + Tailwind CSS, and Docker Compose**.

Architecture rationale, ADRs, failure modes, security notes, and cost estimates live in [ARCHITECTURE.md](./ARCHITECTURE.md).

**Estimated total time:** ~14–18 hours for an architect-grade end-to-end version.

---

## Phase 0 — Environment & Repo Setup (30 mins)

- [ ] Initialize Git (`git init`), add `.gitignore` (ignore `.env`, `.venv/`, `node_modules/`, `backend/uploads/`, `__pycache__/`, `.pytest_cache/`), and add an `MIT` `LICENSE`.
- [ ] Create folder skeleton: `backend/` and `frontend/`.
- [ ] Move root `requirements.txt` → `backend/requirements.txt`, pin all versions cleanly (including `langchain-groq`, `psycopg[binary]`, `psycopg-pool`, `pgvector`, `sentence-transformers`), and add test/eval deps (`pytest`, `httpx`).
- [ ] Get two free API keys ready: `GROQ_API_KEY` and `TAVILY_API_KEY`.
- [ ] Create `backend/.env` and `backend/.env.example` with `DATABASE_URL`, `GROQ_API_KEY`, `GROQ_MODEL`, `TAVILY_API_KEY`, `EMBEDDING_MODEL`, `ADMIN_API_KEY`, `FRONTEND_ORIGINS`, and `MAX_UPLOAD_MB`.

**Done when:** Git is initialized, `.env` is ignored, and `backend/requirements.txt` is clean and pinned.

---

## Phase 1 — Database Schema & Sample Knowledge Base (1–1.5 hours)

- [ ] Start PostgreSQL 16 with `pgvector` via Docker:
  ```bash
  docker run -d \
    --name opsdesk-postgres \
    -e POSTGRES_USER=postgres \
    -e POSTGRES_PASSWORD=postgres \
    -e POSTGRES_DB=opsdesk \
    -p 5432:5432 \
    pgvector/pgvector:pg16
  ```
- [ ] Write `backend/app/db/schema.sql` with:
  - `CREATE EXTENSION IF NOT EXISTS vector;`
  - `document_chunks` (`id`, `source_file`, `chunk_index`, `content`, `embedding vector(384)`, generated `tsv tsvector`, `GIN` index, `UNIQUE (source_file, chunk_index)`).
  - `audit_logs` (`id`, `question`, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, `error`, `created_at`).
  - `tickets` (`id`, `title`, `category`, `priority`, `summary`, `original_question`, `attempted_sources`, `status`, `created_at`).
- [ ] Write `backend/app/db/database.py` with `psycopg_pool` connection pooling and a DB health check helper.
- [ ] Write realistic sample KB docs in `backend/data/sample_kb/`:
  - `bridgeway_it_handbook.md` (VPN setup + error codes like `VPN-403`, password reset, MFA policy, software approval).
  - `service_desk_runbook.md` (laptop troubleshooting, email/SSO fixes, escalation SLAs/categories).

**Done when:** All three tables exist in Postgres and Python connects via the pool without errors.

---

## Phase 2 — Ingestion Pipeline & Hybrid Retrieval (2–2.5 hours)

- [ ] Write `backend/app/core/config.py` (Pydantic settings) and `backend/app/core/logging.py` (structured logging).
- [ ] Write `backend/app/rag/vectorstore.py`:
  - Load `sentence-transformers/all-MiniLM-L6-v2` **once** at startup.
  - `replace_document_chunks(source_file, chunks)` — delete old rows for `source_file` and insert new embedded chunks in a single transaction (no duplicates on re-ingest).
  - `hybrid_search(query, top_k=4)` — combine `pgvector` cosine similarity (`<=>`) and Postgres FTS (`ts_rank_cd` on `tsv`) via Reciprocal Rank Fusion (RRF, `k=60`).
- [ ] Write `backend/app/services/ingestion.py`:
  - Enforce allowed extensions (`.pdf`, `.txt`, `.md`, `.docx`) and max size (`MAX_UPLOAD_MB`).
  - Sanitize filenames (`Path(name).name` + UUID prefix when storing to `backend/uploads/`).
  - Extract text (`pypdf`, `python-docx`, plain read for `.txt`/`.md`), reject empty documents with `400`.
  - Chunk with `RecursiveCharacterTextSplitter` (~500–700 chars, ~100 overlap).
- [ ] Write `backend/ingest_sample_kb.py` and run it twice to verify idempotency (no duplicate rows).

**Done when:** `hybrid_search("VPN-403 error")` and `hybrid_search("how to connect to VPN")` both return the right chunks, and re-running ingestion does not duplicate rows.

---

## Phase 3 — LangGraph Workflow & HITL Ticket Drafting (3 hours)

- [ ] Write `backend/app/rag/state.py`:
  - `TypedDict` state with `Annotated[list[str], operator.add]` for `trace` and token counters (`prompt_tokens`, `completion_tokens`).
  - Pydantic models: `RouteDecision` (`direct` | `kb` | `escalate`), `GradeDecision` (`GOOD` | `WEAK`), `Citation` (`title`, `source`, `url`), and `TicketDraft` (`title`, `category`, `priority`, `summary`, `attempted_sources`).
- [ ] Write `backend/app/rag/workflow.py` with Groq (`openai/gpt-oss-20b`) and Tavily:
  1. `route_question` — classify as `direct`, `kb`, or `escalate` (safe fallback to `kb` on parse error).
  2. `direct_answer` — concise reply without hitting Postgres or Tavily.
  3. `retrieve_kb` — call `hybrid_search(working_query, top_k=4)`.
  4. `grade_kb` — grade chunk relevance (`GOOD` / `WEAK`), delimiting retrieved text as untrusted data.
  5. `rewrite_query` — rewrite vague query when `kb_grade == "WEAK"` and `retries < max_retries`; increment `retries` and clear stale docs.
  6. `web_search` — call Tavily only after KB retries are exhausted; catch timeouts gracefully.
  7. `grade_web` — grade web snippets (`GOOD` / `WEAK`), guarding against prompt injection.
  8. `generate_kb` / `generate_web` (with external-source warning) / `generate_ticket_draft` (for `escalate` or `insufficient_evidence`).
- [ ] Test all 6 demo paths from a small CLI check before wiring FastAPI.

**Done when:** Direct skips DB/web, exact error code hits hybrid KB, vague query rewrites once before Tavily, and dead-end/escalation produces a clean `ticket_draft`.

---

## Phase 4 — FastAPI Backend, Security & Persistence (2 hours)

- [ ] Write `backend/app/core/security.py` — constant-time `X-Admin-Key` header dependency (`hmac.compare_digest`).
- [ ] Write `backend/app/services/audit.py` — log `question`, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, and `error`; query recent logs.
- [ ] Write `backend/app/services/tickets.py` — insert approved tickets and list recent tickets.
- [ ] Write `backend/app/api/routes.py`:
  - `GET /api/health`
  - `POST /api/chat` (handles Groq `429`/timeout cleanly, logs audit record even on error)
  - `POST /api/tickets` (save user-approved ticket draft)
  - `GET /api/tickets` *(protected by `X-Admin-Key`)*
  - `POST /api/ingest` *(protected by `X-Admin-Key`)*
  - `GET /api/logs` *(protected by `X-Admin-Key`)*
- [ ] Write `backend/app/main.py` with lifespan DB pool management and CORS allowlist from `FRONTEND_ORIGINS` (`localhost:5173` and `127.0.0.1:5173`).

**Done when:** All endpoints work in `/docs`, and `/api/ingest`, `/api/logs`, and `/api/tickets` reject missing/wrong `X-Admin-Key` with `401`.

---

## Phase 5 — React + TypeScript Frontend (3 hours)

- [ ] Scaffold Vite app in `frontend/` with React, TypeScript, and Tailwind CSS.
- [ ] Create `frontend/src/lib/api.ts` typed for chat, tickets, ingest, logs, and health using `VITE_API_BASE_URL` (default `http://127.0.0.1:8000`).
- [ ] Build components:
  - `ChatPanel.tsx` — messages, source badges (`Internal KB`, `Web Search`, `Direct`, `Insufficient`, `Escalated`), external-source warning, structured citations, and **HITL Ticket Draft approval card** (`Approve & Create Ticket`).
  - `TracePanel.tsx` — step-by-step trace, `latency_ms`, and token counts for the selected message.
  - `UploadSidebar.tsx` — `X-Admin-Key` input, validated file upload, upload status, and expandable protected **Recent Logs** & **Tickets** panels.
- [ ] Wire everything in `App.tsx`.

**Done when:** You can chat, inspect traces/tokens, approve an escalated ticket, upload a doc and immediately search it, and inspect admin logs with the admin key.

---

## Phase 6 — Docker Compose, Tests & Eval Harness (2 hours)

- [ ] Write `backend/Dockerfile`, `frontend/Dockerfile`, and root `docker-compose.yml` (Postgres `pgvector` with schema init + healthcheck, backend, frontend).
- [ ] Write `backend/tests/test_ingestion.py` (chunking bounds, invalid extension rejection, oversized file rejection, empty PDF/TXT handling, filename sanitization).
- [ ] Create `backend/tests/eval_questions.json` (15+ prompts across `direct`, `private_kb`, exact error code, `rewrite`, `web_search`, and `escalate`/`insufficient`).
- [ ] Write `backend/run_evals.py` to hit `/api/chat` and print a Markdown summary table: routing accuracy, KB citation hit rate, `p50`/`p95` latency, and avg tokens/query.

**Done when:** `pytest` passes, `docker compose up --build` boots cleanly, and `run_evals.py` outputs metrics you can paste into `README.md`.

---

## Phase 7 — Final Polish & Portfolio Packaging (45 mins)

- [ ] Paste real `run_evals.py` results into the Evaluation table in `README.md`.
- [ ] Capture 3 clean screenshots (hybrid KB hit + trace, web fallback + warning, HITL ticket approval / admin upload).
- [ ] Record a 90-second walkthrough covering KB hit, Tavily fallback, HITL ticket approval, and live doc upload.
- [ ] Audit git history to confirm no `.env`, API keys, or uploaded test files are committed.

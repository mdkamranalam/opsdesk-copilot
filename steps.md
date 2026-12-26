# OpsDesk Copilot — Step-by-Step Build Guide

Build **OpsDesk Copilot** in this order so every dependency is ready before the file that uses it. See [ARCHITECTURE.md](./ARCHITECTURE.md) for ADRs, security rules, and failure-mode design.

---

### Repo Setup & Backend Config

1. **Git, `.gitignore`, `LICENSE`** — Run `git init`, ignore `.env`, `.venv/`, `node_modules/`, `backend/uploads/`, `__pycache__/`, and `.pytest_cache/`, and add an `MIT` `LICENSE`.

2. **`backend/requirements.txt`** — Move the root `requirements.txt` into `backend/requirements.txt`, pin **all** dependencies (including `langchain-groq`, `psycopg[binary]`, `psycopg-pool`, `pgvector`, `sentence-transformers`), and add `pytest` + `httpx`.

3. **`backend/.env` & `backend/.env.example`** — Configure `DATABASE_URL`, `GROQ_API_KEY`, `GROQ_MODEL` (`openai/gpt-oss-20b`), `TAVILY_API_KEY`, `EMBEDDING_MODEL` (`sentence-transformers/all-MiniLM-L6-v2`), `ADMIN_API_KEY`, `FRONTEND_ORIGINS` (`http://localhost:5173,http://127.0.0.1:5173`), and `MAX_UPLOAD_MB` (`10`).

4. **`backend/app/core/config.py`** — Load `.env` variables into a centralized Pydantic settings class.

5. **`backend/app/core/logging.py`** — Add structured logging for API requests, ingestion, workflow steps, and errors.

6. **`backend/app/core/security.py`** — Add a FastAPI dependency checking `X-Admin-Key` with constant-time comparison (`hmac.compare_digest`).

---

### Database & Hybrid Knowledge Base

7. **PostgreSQL (`pgvector`) + `backend/app/db/schema.sql`** — Start `pgvector/pgvector:pg16` with Docker, enable the `vector` extension, and create:
   - `document_chunks` (`id`, `source_file`, `chunk_index`, `content`, `embedding vector(384)`, generated `tsv tsvector`, GIN index, `UNIQUE (source_file, chunk_index)`, `created_at`)
   - `audit_logs` (`id`, `question`, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, `error`, `created_at`)
   - `tickets` (`id`, `title`, `category`, `priority`, `summary`, `original_question`, `attempted_sources`, `status`, `created_at`)

8. **`backend/app/db/database.py`** — Set up the PostgreSQL connection pool (`psycopg_pool`) and a DB health check helper.

9. **`backend/data/sample_kb/`** — Add sample **Bridgeway Tech** IT docs:
   - `bridgeway_it_handbook.md` (VPN setup, error codes like `VPN-403`, password reset, MFA policy, software rules)
   - `service_desk_runbook.md` (laptop troubleshooting, email/SSO fixes, ticket escalation SLAs & categories)

10. **`backend/app/services/ingestion.py`** — Validate extension (`.pdf`, `.txt`, `.md`, `.docx`) and max size (`MAX_UPLOAD_MB`), sanitize filenames (`Path(name).name` + UUID prefix), extract text (`pypdf`, `python-docx`, plain text), reject empty docs, and split using `RecursiveCharacterTextSplitter` (~500–700 chars, ~100 overlap).

11. **`backend/app/rag/vectorstore.py`** — Load `sentence-transformers/all-MiniLM-L6-v2` (384-dim) once at startup; implement transactional `replace_document_chunks(source_file, chunks)` (no duplicates on re-ingest) and `hybrid_search(query, top_k=4)` combining `pgvector` cosine (`<=>`) and Postgres FTS (`ts_rank_cd`) via Reciprocal Rank Fusion (RRF).

12. **`backend/ingest_sample_kb.py`** — Read `backend/data/sample_kb/`, chunk, embed, and upsert into PostgreSQL. Run it twice to confirm idempotency.

---

### LangGraph Agentic RAG Workflow

13. **`backend/app/rag/state.py`** — Define LangGraph state (with `Annotated[list[str], operator.add]` for `trace`, plus `prompt_tokens` / `completion_tokens` and `ticket_draft`) and Pydantic models: `RouteDecision` (`direct` | `kb` | `escalate`), `GradeDecision` (`GOOD` | `WEAK`), `Citation`, and `TicketDraft`.

14. **`backend/app/rag/workflow.py`** — Build the LangGraph state machine using Groq (`openai/gpt-oss-20b`) and Tavily:
    - **Route** (`direct` vs. `kb` vs. `escalate`) with safe fallback on parse error
    - **Direct Answer** (greetings / small talk)
    - **Hybrid Retrieve Private KB** (`pgvector` + FTS via RRF)
    - **Grade KB Evidence** (`GOOD` vs. `WEAK`, delimiting retrieved text as untrusted)
    - **Rewrite Query & Retry KB** (when `kb_grade == "WEAK"` and `retries < max_retries`; clear stale docs)
    - **Tavily Web Search** (only after KB retry is exhausted; handle timeouts gracefully)
    - **Grade Web Evidence** (`GOOD` vs. `WEAK`)
    - **Generate Output** (KB grounded answer, Web answer + external warning, or Insufficient Evidence + structured `ticket_draft`)

---

### Audit Logging, Tickets & FastAPI Backend

15. **`backend/app/services/audit.py`** — Insert chat runs (`question`, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, `error`) into `audit_logs` and query recent logs.

16. **`backend/app/services/tickets.py`** — Insert human-approved ticket drafts into `tickets` and list recent tickets.

17. **`backend/app/api/routes.py`** — Create the REST endpoints:
    - `GET /api/health` — API and database pool health check
    - `POST /api/chat` — runs LangGraph workflow, handles Groq `429`/timeout cleanly, logs to `audit_logs`, returns answer, `source_used`, `trace`, structured `citations`, `ticket_draft`, `latency_ms`, and token counts
    - `POST /api/tickets` — saves a user-approved IT escalation ticket
    - `GET /api/tickets` *(protected by `X-Admin-Key`)* — lists recent escalated tickets
    - `POST /api/ingest` *(protected by `X-Admin-Key`)* — validates, sanitizes, saves to `backend/uploads/`, and atomically replaces/indexes chunks
    - `GET /api/logs` *(protected by `X-Admin-Key`)* — returns recent entries from `audit_logs`

18. **`backend/app/main.py`** — Create the FastAPI app, include router, manage DB pool in lifespan, and enable CORS for `FRONTEND_ORIGINS`. Start with:
    ```bash
    uvicorn app.main:app --reload --port 8000
    ```

---

### React + TypeScript Frontend

19. **`frontend/` scaffold** — Initialize a React + TypeScript + Tailwind CSS project using Vite.

20. **`frontend/src/lib/api.ts`** — Typed API helper calling `VITE_API_BASE_URL` (default `http://127.0.0.1:8000`) for `/api/chat`, `/api/tickets`, `/api/ingest`, `/api/logs`, and `/api/health`.

21. **`frontend/src/components/ChatPanel.tsx`** — Chat UI with source badges (`Internal KB`, `Web Search`, `Direct`, `Insufficient`, `Escalated`), external-source warnings, structured citations, and an **Approve & Create Ticket** card when `ticket_draft` is returned.

22. **`frontend/src/components/TracePanel.tsx`** — Displays step-by-step LangGraph decision trace, `latency_ms`, and token counts for the selected/latest reply.

23. **`frontend/src/components/UploadSidebar.tsx`** — Admin panel (`X-Admin-Key` input, validated file upload, status feedback, plus toggles for protected **Recent Logs** and **Tickets**).

24. **`frontend/src/App.tsx`** — Connect `ChatPanel`, `TracePanel`, and `UploadSidebar`. Start with:
    ```bash
    npm run dev
    ```

---

### Packaging, Tests & Evals

25. **`backend/Dockerfile`, `frontend/Dockerfile`, `docker-compose.yml`** — One-command reproducible stack with Postgres `pgvector` schema initialization and health checks.

26. **`backend/tests/test_ingestion.py`** — Unit tests for chunking, invalid extensions, oversized files, empty documents, and filename sanitization.

27. **`backend/tests/eval_questions.json` & `backend/run_evals.py`** — 15+ prompts across all paths (`direct`, `private_kb`, exact error code, `rewrite`, `web_search`, `escalate`/`insufficient`); print Markdown report with routing accuracy, citation hit rate, `p50`/`p95` latency, and avg tokens/query.

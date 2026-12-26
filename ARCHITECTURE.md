# OpsDesk Copilot — Architecture & Delivery Guide

This document captures the architectural decisions, failure-mode handling, security posture, cost/latency envelope, and evaluation strategy for **OpsDesk Copilot** (built for the fictional **Bridgeway Tech** IT support scenario).

---

## 1. System Context & Data Flow

```mermaid
flowchart LR
    U["Employee / Admin (React + Vite UI)"] --> API["FastAPI Backend"]
    API --> G["LangGraph State Machine"]
    G --> PG["PostgreSQL 16 (pgvector + FTS tsvector)"]
    G --> T["Tavily Web Search"]
    G --> LLM["Groq LLM (openai/gpt-oss-20b)"]
    API --> A["audit_logs (trace, latency, tokens)"]
    API --> TK["tickets (HITL escalated IT tickets)"]
```

### Key Runtime Components
- **Frontend (`frontend/`)**: React + TypeScript + Tailwind CSS (Vite). Provides chat with source badges & citations, live LangGraph decision trace, human-in-the-loop ticket escalation approval, admin document upload, and protected audit-log viewer.
- **API (`backend/app/api/`)**: FastAPI REST layer with Pydantic validation, CORS allowlist (`localhost:5173` and `127.0.0.1:5173`), and `X-Admin-Key` protection on privileged endpoints (`/api/ingest`, `/api/logs`, and ticket status updates).
- **Orchestrator (`backend/app/rag/workflow.py`)**: Stateful LangGraph workflow enforcing evidence grading, controlled query rewriting, Tavily fallback, and structured ticket-draft generation.
- **Data Store (`backend/app/db/`)**: Single PostgreSQL 16 instance hosting:
  - `document_chunks` (`vector(384)` + `tsvector` GIN index + `UNIQUE (source_file, chunk_index)`)
  - `audit_logs` (question, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, `error`)
  - `tickets` (human-approved escalation drafts linked to source trace)

---

## 2. Upgraded Agentic Workflow

```mermaid
flowchart TD
    Q["User Question"] --> R["1. Route Question (direct vs. kb vs. escalate)"]
    R -->|direct| D["Direct Answer"]
    R -->|kb| RET["2. Hybrid Search (pgvector + FTS via RRF)"]
    RET --> GKB["3. Grade KB Evidence (GOOD / WEAK)"]
    GKB -->|GOOD| GENKB["Generate Grounded KB Answer"]
    GKB -->|WEAK| RW{"retries < max_retries?"}
    RW -->|Yes| REW["Rewrite Query (retries += 1, clear stale docs)"]
    REW --> RET
    RW -->|No| WEB["4. Tavily Web Search"]
    WEB --> GWEB["5. Grade Web Evidence (GOOD / WEAK)"]
    GWEB -->|GOOD| GENWEB["Generate Web Answer + External Warning"]
    GWEB -->|WEAK| INSUF["Insufficient Evidence + Ticket Draft"]
    R -->|escalate| DRAFT["Generate Structured Ticket Draft"]
    INSUF --> HITL["User Approves: POST /api/tickets"]
    DRAFT --> HITL
```

### Why Rewrite Before Tavily?
In IT support, vague internal queries (e.g., *"My work chat app broke after the update"*) often miss the private KB on the first pass. Rewriting and retrying the **private KB once** before hitting Tavily:
- Reduces unnecessary external API calls and data leakage.
- Keeps internal policy questions grounded in trusted company documents.
- Guarantees termination via `retries < max_retries` without re-grading stale chunks.

---

## 3. Architecture Decision Records (ADRs)

### ADR-001: Use LangGraph Instead of Linear RAG or Free-Form Agent Loops
- **Context:** Support queries require conditional branching (direct chat, KB, rewrite retry, web fallback, ticket draft).
- **Decision:** Use LangGraph with typed state (`TypedDict`), explicit reducer for `trace` (`Annotated[list[str], operator.add]`), and Pydantic structured outputs (`RouteDecision`, `GradeDecision`, `TicketDraft`).
- **Trade-off:** Slightly more boilerplate than a simple chain, but deterministic transitions, bounded retries, and inspectable decision traces outweigh the cost.

### ADR-002: Hybrid Retrieval in PostgreSQL (`pgvector` + FTS `tsvector` + RRF)
- **Context:** Pure dense embeddings struggle with exact IT identifiers (VPN error codes, software names, ticket prefixes, acronyms like `SSO` / `MFA`).
- **Decision:** Combine `pgvector` cosine similarity (`<=>`) with PostgreSQL full-text search (`ts_rank_cd` on a generated `tsv` column with GIN index) using Reciprocal Rank Fusion (RRF, `k=60`).
- **Trade-off:** Zero additional infrastructure (no separate Elasticsearch/Qdrant cluster) while markedly improving precision on keyword-heavy IT queries. Add an HNSW vector index once chunk count exceeds ~50k.

### ADR-003: Local 384-Dim Embeddings (`all-MiniLM-L6-v2`)
- **Context:** Minimize external API dependencies and per-chunk embedding costs for internal docs.
- **Decision:** Load `sentence-transformers/all-MiniLM-L6-v2` once at app startup (singleton).
- **Trade-off:** Slower cold start and larger backend container image (PyTorch), so production deployments should pre-bake the model cache into the Docker image or switch to a lightweight inference endpoint if scaling horizontally.

### ADR-004: Groq (`openai/gpt-oss-20b`) with Resilient Error Handling
- **Context:** Fast inference and free-tier availability for demos, while guarding against strict RPM/TPM limits.
- **Decision:** Keep chunks compact (500–700 chars, ~100 overlap), cap `top_k=4`, bound `max_retries=1`, and wrap LLM calls to handle `429` rate-limit errors gracefully (clean HTTP `429`/`503` response + audit log entry).
- **Trade-off:** Free-tier limits constrain concurrent throughput; swap to a paid Groq tier, Azure OpenAI, or Bedrock behind the same `langchain-core` interface for production.

### ADR-005: Human-in-the-Loop (HITL) Ticket Escalation
- **Context:** When neither internal docs nor web search provide reliable answers, silently hallucinating creates operational risk.
- **Decision:** Return a structured `ticket_draft` (`title`, `category`, `priority`, `summary`, `attempted_sources`) and require explicit user confirmation via `POST /api/tickets` before persisting the ticket.
- **Trade-off:** Adds one UI step, but turns a failure path into an auditable IT workflow and prevents junk/automated ticket floods.

---

## 4. Failure Modes & Mitigations

| Failure Mode | Impact | Mitigation |
|---|---|---|
| **Groq `429` / timeout** | Request fails or hangs | Bounded retry/timeout; return clean `429`/`503` JSON; record error in `audit_logs`. |
| **Tavily timeout / outage** | Web fallback unavailable | Catch exception inside `web_search` node; append trace note; fall through cleanly to `insufficient_evidence` + ticket draft. |
| **Prompt injection in web snippets or uploaded docs** | Manipulated answer or leaked instructions | Delimit retrieved context as untrusted data in system prompts; never execute tool calls from retrieved text; require human approval for ticket creation. |
| **Structured output parsing failure** | Graph crash during route/grade | Validate with Pydantic; fall back to conservative defaults (`route="kb"`, `grade="WEAK"`) and log warning. |
| **Duplicate / stale KB chunks** | Skewed top-`k` retrieval, outdated answers | `UNIQUE (source_file, chunk_index)` constraint; delete existing chunks for a `source_file` inside a transaction before re-inserting on re-ingest. |
| **DB connection exhaustion / outage** | API errors | `psycopg_pool` with min/max pool limits and timeouts; exposed in `GET /api/health`. |

---

## 5. Security & Governance

- **Authentication:** `POST /api/ingest` and `GET /api/logs` both require `X-Admin-Key` verified with constant-time comparison (`hmac.compare_digest`). Note: Replace static API key with OIDC/JWT + RBAC before multi-team production rollout.
- **Upload Hardening:** Sanitize filenames (`Path(filename).name`), prefix saved files with UUIDs to avoid collisions/path traversal, enforce extension allowlist (`.pdf`, `.txt`, `.md`, `.docx`) and max file size (e.g., 10 MB), and reject empty extracted text with `400`.
- **CORS:** Explicitly allow configured `FRONTEND_ORIGINS` (comma-separated, default `http://localhost:5173,http://127.0.0.1:5173`).
- **Secrets & Logs:** Never commit `.env` or API keys. Avoid logging raw API keys or full uploaded document bodies; document a PII-redaction step for `audit_logs` before production use.

---

## 6. Cost, Latency & Scaling Envelope (Estimates)

Assumptions for a typical IT question (~4 LLM calls on KB hit, ~5–6 on retry + web fallback, ~600–900 tokens per call):

| Path | Typical LLM Calls | Est. Latency | External Search Calls |
|---|---|---|---|
| `direct` | 2 (route + reply) | 0.5–1.2 s | 0 |
| `private_kb` (1st pass) | 3 (route + grade + answer) | 1.0–2.5 s | 0 |
| `private_kb` (after 1 rewrite) | 5 | 2.0–4.0 s | 0 |
| `web_search` fallback | 5–6 | 2.5–5.5 s | 1 (Tavily) |

- **Per 1,000 queries:** Roughly 3k–5k LLM calls (~2.5M–4M total tokens). Using local embeddings keeps embedding cost at \$0; compute is dominated by LLM tokens and Tavily search credits.
- **Scaling path:**
  1. Add `pgvector` HNSW index (`vector_cosine_ops`) above ~50k chunks.
  2. Externalize embedding service / enable async batch ingestion for large PDF corpora.
  3. Add Redis/rate limiting per user and OpenTelemetry/Langfuse tracing for multi-instance deployments.

---

## 7. Evaluation & Observability

- **`audit_logs` telemetry:** Every `/api/chat` call records `question`, `source_used`, `trace`, `citations`, `latency_ms`, `prompt_tokens`, `completion_tokens`, and `error` (nullable).
- **Automated eval harness (`backend/run_evals.py`):** Runs `backend/tests/eval_questions.json` (15+ prompts across `direct`, `private_kb`, `web_search`, `rewrite`, and `insufficient`/escalation paths) and outputs a Markdown report with:
  - Routing accuracy (`expected_source` vs. `actual_source`)
  - Citation hit rate (expected source file present in `citations`)
  - Latency `p50` / `p95`
  - Average tokens per query
  - Pass/fail breakdown by scenario

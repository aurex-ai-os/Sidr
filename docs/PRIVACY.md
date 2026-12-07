# Sidr Privacy & Local-First Guarantees

Sidr (`ai-native-shell`) is architected so user files, screen captures, voice audio, persistent memories, indexed documents, and credentials stay strictly under user control.

---

## 1. `safety.local_only` Mode (Default: `true`)

When `ShellConfig.safety.local_only` is `true`:
- **LLM Routing (`services/sidr_ai/providers/`)**: External cloud providers (`openai`, `anthropic`, `gemini`, `openrouter`) and cloud OmniRoute combos are strictly blocked; only local runtimes (`ollama`, `llamacpp`, local `omniroute`, or `offline`) are permitted.
- **MCP Transports (`services/sidr_ai/mcp/`)**: Remote `streamable-http` and `sse` MCP URLs are blocked while local `stdio` subprocesses and explicitly loopback endpoints stay permitted.
- **Web Research (`services/sidr_ai/research/`)**: External internet search (`duckduckgo`, `brave`, remote `searxng`) and external `fetch_webpage` requests are blocked cleanly. Only an explicitly configured **loopback SearXNG** endpoint (`http://127.0.0.1:...` / `http://localhost:...`) is permitted for private self-hosted search.
- **Document Intelligence (`services/sidr_ai/documents/`)**: Local document parsing and SQLite FTS5 indexing run 100% offline. Local document contents are never uploaded to external cloud services under `local_only=true`.

---

## 2. SSRF & Prompt-Injection Defenses for Web Content

- **URL & DNS Validation (`services/sidr_ai/research/fetch.py`)**:
  - Only `http` and `https` schemes are permitted (`file://`, `ftp://`, `gopher://`, etc. are rejected).
  - DNS resolution is verified on **every redirect hop** (`follow_redirects=False` with bounded `MAX_REDIRECTS=5`).
  - Private RFC1918 ranges, loopback (unless matching an explicitly configured loopback SearXNG endpoint), link-local/cloud metadata IPs (`169.254.169.254`, `fe80::/10`, `metadata.google.internal`), unspecified, and multicast addresses raise `SSRFBlockedError`.
  - Streamed responses enforce `ResearchConfig.max_fetch_bytes` (default `1 MiB`) and bounded request timeouts.
- **Delimiter-Safe Extraction (`services/sidr_ai/research/extraction.py`)**:
  - Strips `<script>`, `<style>`, `<noscript>`, `<nav>`, `<footer>`, and `<aside>` boilerplate via stdlib `HTMLParser`.
  - Escapes embedded delimiter tags and wraps external text in `<untrusted_external_content source="..." title="..." fetched_at="...">...</untrusted_external_content>`.

---

## 3. Local Document Policy Enforcement (`PathPolicy` & Exclusions)

- Every scanned document passes through `PathPolicy.resolve_path()` (`services/sidr_ai/security/paths.py`), blocking:
  - Strict protected system roots (`/root`, `/boot`, `/sys`, `/proc`, `/dev`) and configured `safety.protected_paths`
  - Credential files and directories (`.ssh`, `.gnupg`, `.aws`, `.env*`, `secrets.env`, `*.pem`, `*.key`, `.approval_hmac.key`)
  - Symlinks attempting to traverse outside the target root directory
- `ResearchConfig.excluded_paths` and default ignore globs (`.git`, `node_modules`, `.venv`, `__pycache__`) skip unwanted paths before reading.
- `ResearchConfig.max_index_file_mb` (default `20 MB`) bounds RAM usage before file reads.
- `redact_secrets()` scrubs API keys, bearer tokens, URL userinfo credentials, and private keys before chunks enter `~/.local/share/sidr/documents.db`.

---

## 4. Secret Redaction & Audit Integrity

- Outbound prompts, tool outputs, HTTP MCP arguments, search snippets, memory records, and HMAC-chained `~/.local/share/sidr/audit.jsonl` entries pass through `services/sidr_ai/security/redaction.py`.
- Triggering `sidr stop` (`EmergencyStopLatch`) immediately halts active agents, voice capture/TTS, MCP child processes, and in-flight web fetches/indexing.

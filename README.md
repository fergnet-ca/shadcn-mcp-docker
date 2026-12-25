# shadcn MCP Docker

Versioned Docker images of [Jpisnice/shadcn-ui-mcp-server](https://github.com/Jpisnice/shadcn-ui-mcp-server) (MIT) — a Model Context Protocol server that gives AI assistants access to shadcn/ui v4 component source, demos, blocks and theme metadata for React, Svelte, Vue and React Native — built automatically from upstream stable releases starting at **v3.0.0**.

This repository contains only the build/release automation and examples. The server itself, its tools, configuration and security model are upstream's; see the [upstream README](https://github.com/Jpisnice/shadcn-ui-mcp-server#readme) and its [HTTP transport guide](https://github.com/Jpisnice/shadcn-ui-mcp-server/blob/master/HTTP_TRANSPORT.md) for full details.

- An hourly GitHub Actions workflow (plus manual dispatch) checks upstream release tags and builds any stable version not yet published, on GitHub-hosted `ubuntu-latest` runners.
- Every image is built from the exact upstream release tag using the upstream `Dockerfile`, and labelled with OCI `source`, `revision`, `version` and `url` provenance.
- Before publishing, each image is smoke-tested in an isolated container: non-root UID check, package version check, `GET /health` (200), and MCP `initialize` + `tools/list`.
- The workflow never deploys or restarts anything: it only publishes images.

## Images and tags

| Tag | Meaning |
| --- | --- |
| `ghcr.io/clsferguson/shadcn-mcp-docker:<version>` (e.g. `3.0.0`) | Immutable build of one upstream release. **Pin these.** |
| `ghcr.io/clsferguson/shadcn-mcp-docker:latest` | Tracks the newest stable release; re-published by the workflow when a newer one appears. Convenient, but mutable. |

The GHCR package is currently private — configure a registry credential for pulls until visibility is changed deliberately:

```bash
echo "$CR_PAT" | docker login ghcr.io -u <your-github-username> --password-stdin
docker pull ghcr.io/clsferguson/shadcn-mcp-docker:3.0.0
```

## What the image is

Built from the upstream `Dockerfile` at the release tag:

- Base `node:22-alpine`; dependencies installed with `npm ci`, the app built with `tsc`.
- Runs as the non-root user `mcpserver` (UID 1001).
- `EXPOSE 7423`; the image's default command starts **HTTP mode** on `0.0.0.0:7423`.
- Upstream ships a `HEALTHCHECK` against `GET /health`.

The server holds no database. Read-only tools fetch component sources and the GitHub API and return results to the client; the one exception is `apply_theme`, which writes the generated theme files into the container's project directory (backing up any existing file as a `.mcp-backup-*` copy) unless you pass `dryRun: true`. Those writes stay inside the container — mount a volume if you need to keep them.

## Transports (verified against upstream v3.0.0)

| Transport | How it works | Notes |
| --- | --- | --- |
| `http` (image default) | Streamable HTTP at `POST /mcp`; `GET /health` for liveness. | Stateless — no sessions, no sticky routing, scales horizontally. |
| `stdio` | The container is the MCP process; no listening port. | Override the default command (see below). |
| `dual` | Both at once (`MCP_TRANSPORT_MODE=dual`). | |

`GET /health` returns `{"status":"healthy","transport":"streamable-http","endpoint":"/mcp","protocol":...,"serverInfo":{...}}`. It is an unauthenticated liveness probe — unlike a config-aware server it reports nothing about whether your token or framework selection is correct.

The 2026-07-28 MCP protocol revision is served, with automatic fallback for 2025-era clients. Set `MCP_PROTOCOL=modern` to accept only 2026-07-28.

## Tool surface

Upstream v3.0.0 registers 10 tools (`get_component`, `get_component_demo`, `list_components`, `get_component_metadata`, `get_directory_structure`, `get_block`, `list_blocks`, `apply_theme`, `list_themes`, `get_theme`), 5 prompts, 2 resources and 2 resource templates.

## Trust boundary

- **The HTTP endpoint is unauthenticated.** Anyone who can reach the port can call every tool. CORS allows all origins by default; tighten it with `MCP_CORS_ORIGINS` and keep the port off public interfaces — bind to loopback and terminate TLS at your reverse proxy, or put it behind your identity-aware proxy.
- **`FRAMEWORK` and `UI_LIBRARY` select the upstream component set** (`react` default, `svelte`, `vue`, `react-native`; `radix` or `base` for React). They change what the server reads, not what it may do.
- **`GITHUB_PERSONAL_ACCESS_TOKEN` is optional.** Without it, GitHub API calls are rate-limited to 60 requests/hour per IP; with a token (no scopes needed for public repositories) the limit rises to 5000/hour. Pass it as container environment rather than a CLI argument so it does not appear in `ps` output.

## Running the image

HTTP deployment, exposed only to your reverse proxy or MCP client (all values fictional):

```bash
docker run -d --rm -p 127.0.0.1:7423:7423 \
  -e GITHUB_PERSONAL_ACCESS_TOKEN=*** \
  ghcr.io/clsferguson/shadcn-mcp-docker:3.0.0
```

Point an MCP client at `http://127.0.0.1:7423/mcp`.

stdio deployment for a client that launches the container itself:

```bash
docker run -i --rm \
  -e GITHUB_PERSONAL_ACCESS_TOKEN=*** \
  ghcr.io/clsferguson/shadcn-mcp-docker:3.0.0 npm start -- --mode stdio
```

A generic Docker Compose deployment lives in [`docker-compose.example.yml`](docker-compose.example.yml), with [`.env.example`](.env.example). Copy the examples, fill in real values locally, and keep the filled-in files out of git (see `.gitignore`).

## Build automation

- **Schedule:** hourly check of upstream releases (`37 * * * *`), GitHub-hosted `ubuntu-latest`, no self-hosted fallback.
- **Manual:** *Actions → Build shadcn MCP images → Run workflow*. The optional `publish` input (default `true`) runs a test build that compiles and smoke-tests the newest release **without pushing** anything or touching `:latest`.
- **Scope:** one `GITHUB_TOKEN` with `contents: read` and `packages: write`; the job refuses to run outside `clsferguson/shadcn-mcp-docker`, so no fork-supplied code executes with the write token.
- **Idempotence:** versions already present in GHCR are skipped, and `:latest` is re-pointed only when it differs from the newest release.

## License

MIT — see [LICENSE](LICENSE). Upstream [Jpisnice/shadcn-ui-mcp-server](https://github.com/Jpisnice/shadcn-ui-mcp-server) is MIT, and its license and copyright notices are preserved inside the built images.

# shadcn MCP Docker

Private automated builds of stable releases of [Jpisnice/shadcn-ui-mcp-server](https://github.com/Jpisnice/shadcn-ui-mcp-server), beginning at v3.0.0.

The hourly workflow builds missing release tags on Fergnet's existing private Linux x64 runner. It checks the package version, non-root user, HTTP health and MCP initialize/tools/list before pushing versioned images to GHCR and promoting the highest stable release to `latest`. No deployment credentials or host configurations are committed.

Image: `ghcr.io/fergnet-ca/shadcn-mcp-docker:latest`. Streamable HTTP: port 7423, path /mcp. Only the existing LAN reverse proxy and Cloudflare Access OAuth should provide external access. Keep this repository and its package private. The workflow does not deploy or restart any container.

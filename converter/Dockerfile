# Document converter for the NAS file MCP: Xberg core, pinned by digest.
# No Xberg source lives here. The daily sync workflow copies each upstream
# ghcr.io/xberg-io/xberg:core build unchanged into ghcr.io/jacobzong/xberg-core
# and bumps the digest below; it publishes only after the integration test passes.
FROM ghcr.io/xberg-io/xberg:core@sha256:36b2612f5c17a62430d5b240ab1ee3b939c76f6a1ceea1c79cb06bbf69798a8b

LABEL org.opencontainers.image.source="https://github.com/JacobZong/nas-ai-bridge" \
      org.opencontainers.image.description="nas-ai-bridge converter: Xberg core pinned by digest" \
      org.opencontainers.image.licenses="MIT"

# Xberg builds from 2026-11-25 refuse to bind 0.0.0.0 without a bearer token.
# The converter is reachable only from filesystem-mcp on an internal Docker
# network with no published port (deploy/nas compose, tests/integration.py),
# so keep it open there, as earlier builds were.
ENV XBERG_ALLOW_UNAUTHENTICATED=true

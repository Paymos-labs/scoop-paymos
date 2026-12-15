# Paymos Scoop Bucket

Official [Scoop](https://scoop.sh) bucket for [Paymos](https://paymos.io) Windows developer tools.

Paymos is a custodial crypto payment processor for merchants, supporting 4 stablecoins (`USDT`, `USDC`, `USD1`, `DAI`) and gold-backed `XAUT` across 13 mainnet deposit networks (11 withdrawal networks; `NEAR` and `SUI` are deposit-only) on a single API host (`https://api.paymos.io`), with a 1.0% standard incoming processing fee (reduced down to 0.3% on request for high-volume merchants) and 0% Paymos withdrawal commission (disclosed network fee only).

## Available Packages

| Package | Version | Description | Docs |
| --- | --- | --- | --- |
| `paymos-cli` | `1.0.0` | Zero-dependency standalone Go CLI (`paymos-cli` shim) for `https://api.paymos.io` and offline `X-Webhook-Signature` verification | [Testing Docs](https://paymos.io/docs/testing) |
| `paymos-mcp` | `1.12.1` | Official Paymos Model Context Protocol (MCP) server CLI (`@paymos/mcp`, native `paymos-mcp` and `paymos` shims) | [MCP Docs](https://paymos.io/docs/mcp) |
| `paymos-cpp-sdk` | `1.0.3` | Header-only C++17 SDK for `https://api.paymos.io` and `X-Webhook-Signature` verification | [Server SDKs](https://paymos.io/docs/server-sdks) |

## Quick Start

Add the Paymos Scoop bucket and install packages:

```powershell
scoop bucket add paymos https://github.com/Paymos-labs/scoop-paymos
scoop install paymos/paymos-cli
scoop install paymos/paymos-mcp
scoop install paymos/paymos-cpp-sdk
```

> **Note (`paymos-mcp`):** Requires Node.js `>= 22.12` (`scoop install nodejs-lts`). Scoop verifies the SHA-256 hash of the `@paymos/mcp` npm tarball, installs its production runtime dependencies with `npm install --omit=dev --ignore-scripts --no-audit --no-fund --no-package-lock` from the npm registry, and creates native executable shims directly targeting `node.exe` without `cmd.exe` or PowerShell wrappers.

## Configuration

### `paymos-cli` (Standalone Go CLI)

- **Single API host (Production & Sandbox):** `https://api.paymos.io`
- **API keys:** Set `PAYMOS_API_KEY` and `PAYMOS_API_SECRET` (`pk_test_*` / `pk_live_*` for Payment endpoints; `rk_test_*` / `rk_live_*` for Payout endpoints).
- **Offline webhook verification:** Set `PAYMOS_WEBHOOK_SECRET` (and optional `PAYMOS_WEBHOOK_SECRET_SECONDARY` during key rotation) and run `paymos-cli webhook verify --signature ... --payload @body.json`.
- **Shim name:** Exposed as `paymos-cli` so it installs cleanly side by side with `paymos-mcp`.

### `paymos-mcp` (MCP Server & CLI)

- **Recommended (OAuth 2.1 PKCE):** Run `paymos-mcp setup` or `paymos-mcp connect`, or point your MCP client at the hosted Merchant MCP endpoint `https://app.paymos.io/connect/merchant-mcp`.
- **Local Sandbox mode (`--sandbox`):** Set `PAYMOS_API_KEY_ID` (`pk_test_*`) and `PAYMOS_API_SECRET` (`sk_test_*`), or `PAYMOS_CREDENTIALS_FILE`, targeting `https://api.paymos.io`. Local Sandbox mode intentionally rejects production (`pk_live_*` / `sk_live_*`) and payout (`rk_*`) keys.

### `paymos-cpp-sdk` (Merchant API & Webhooks)

- **Single API host (Production & Sandbox):** `https://api.paymos.io`
- **API keys:** Use Payment keys (`pk_test_*` for Sandbox, `pk_live_*` for Production) for invoices, payment channels, refunds, and `/v1/time`, and Payout keys (`rk_test_*` / `rk_live_*`) for withdrawals and balances.
- **Webhook verification header:** `X-Webhook-Signature` (`t=<unix>,v1=<hex>`)

## Links

- Website: [paymos.io](https://paymos.io)
- Documentation Overview: [paymos.io/docs/overview](https://paymos.io/docs/overview)
- MCP Server Documentation: [paymos.io/docs/mcp](https://paymos.io/docs/mcp)
- Server SDKs: [paymos.io/docs/server-sdks](https://paymos.io/docs/server-sdks)
- Webhook Verification: [paymos.io/docs/webhooks/verify](https://paymos.io/docs/webhooks/verify)
- Testing & Sandbox: [paymos.io/docs/testing](https://paymos.io/docs/testing)
- Supported Currencies: [paymos.io/docs/supported-currencies](https://paymos.io/docs/supported-currencies)
- Pricing: [paymos.io/pricing](https://paymos.io/pricing)

## License

MIT — © 2026 Paymos Labs

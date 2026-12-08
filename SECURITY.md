# Security policy

Lumen Bridge connects to LM Studio on the local network/relay and to external
OpenAI- or Anthropic-compatible APIs over HTTPS. LM Studio itself must not be
exposed directly to the internet; use the relay or a VPN instead.

Lumen Bridge adds colibri support. A colibri server is an ordinary local HTTP
endpoint and must follow the same rules: keep it on a private network, use the
relay or a VPN for remote access, and never publish its API token.

Release tags follow `v2.5.0-FC4` (base, type, area, update number). Only
releases from `Lumen-Bridge/Lumen-Bridge-App` are accepted by the updater.
Relay code and binaries live in `Lumen-Bridge/Lumen-Bridge-Relay`.

The companion LM Studio plugin is
[lm-computer](https://github.com/creator-mine/lm-computer).

## Reporting a vulnerability

Please use GitHub's **Security advisories** for this repository. Do not open a
public issue with working credentials, private keys or a reproducible exploit
against someone else's machine.

## Secrets in this repository

The source tree must never contain live credentials:

- LM Studio, OpenAI and Anthropic API keys, plus bridge tokens, are entered by
  the user and stored in the platform keystore (`flutter_secure_storage`),
  never in `lm_chat_data.json`.
- The `lm-computer` plugin generates its own token at first launch and stores it
  in `~/.config/lm-computer/token.txt` with mode `0600`.
- The `lms-gpu-bridge` service reads `BRIDGE_TOKEN` and `LMS_API_KEY` from
  `/etc/lm-gpu-bridge.env` (mode `0600`); the systemd unit contains no token.
- Test fixtures such as `test-token` and `secret-token` are not real
  credentials and are limited to `test/`.
- Build outputs (`dist/`, `build/`, plugin zips, keystores) are ignored by
  `.gitignore` and must not be committed.

If a real token was committed or shared, rotate it first, then remove it from
the repository history. Removing the file alone is not enough.

## Updates

Auto-update uses the public GitHub Releases API for
`Lumen-Bridge/Lumen-Bridge-App`. The app accepts only an allowlisted asset name
and an HTTPS `github.com` URL, caps the download at 400 MB, applies an overall
deadline, verifies the SHA-256 digest from the GitHub API, and deletes a
partial file on failure.

Android releases contain the signed `lumen-bridge-*.apk` and the official
unmodified `lm-chat-universal.apk` from `creator-mine/lm-chat`; only the signed
fork APK is offered as an update. The Windows installer is verified with
Authenticode before it runs; an unsigned installer is rejected for automatic
updates and can only be installed manually.

## Cleartext HTTP

Android's network security config cannot express "cleartext only for RFC1918
addresses", and the app must reach arbitrary LAN IPs over HTTP. The manifest
therefore keeps cleartext enabled, while every network call validates the host
in `lib/models.dart` of `Lumen-Bridge-App`: public HTTP endpoints are rejected
and only HTTPS is allowed outside the local network. API keys and bridge tokens
are never sent to a public cleartext host.

## CI checks

Every push to the application repository (`Lumen-Bridge-App`) runs Flutter
tests, gitleaks, an OSV dependency scan and an SBOM job (SPDX). The CB
repository runs the bridge self-tests, Python compilation, gitleaks and CodeQL
for the Python tools. The relay repository runs its own Go tests and CodeQL.
Pull requests also run dependency review with a high-severity threshold.
Results are uploaded to the repository's **Security → Code scanning** tab where
the integration supports SARIF.

## Local network

The app, bridge and plugin are intended for a trusted LAN. If you expose ports
`1234`, `1235`, `1236` or `1237` outside the LAN, put them behind a VPN or an
authenticated reverse proxy. The plugin intentionally requires a bearer token
for `/api` and `/mcp`.

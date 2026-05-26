# Changelog

All notable changes to the `pii-scrub` skill are recorded here.

The format is loosely based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-05-26

### Initial release

- Six-step procedure for sanitizing files before external sharing: scope confirmation → substitution → audit → re-audit on fix → human-skim prompt → archive-filename and -contents handling.
- 14 baseline regex patterns covering: full UUIDs, IPv4, IPv6 (strict and compressed), email, JWT, Anthropic / OpenAI / GitHub / AWS credentials, generic `key=value` and `key: value` credentials (including JSON-quoted key names such as `"api_key": "value"`), US phone / SSN / credit card.
- 2 audit-only patterns (flagged, not auto-substituted): PEM private key markers (including `-----BEGIN ENCRYPTED PRIVATE KEY-----`), suspiciously long base64 blobs.
- User-supplied context tokens via literal-string (case-insensitive) and regex (word-bounded) substitution.
- Cross-platform: PowerShell 7+ engine (`scrub.ps1`) and Python 3.8+ engine (`scrub.py`), shared `patterns.json` config.
- Test suite: 37 cases verifying both engines produce identical output on the same inputs, plus standalone edge-case tests (UTF-16 LE skip detection, empty-file handling, empty-key guard).
- All credential-shaped patterns redact to `<credential>` (not type-specific placeholders) to avoid leaking which type of credential was in the source.
- Apache 2.0 licensed.

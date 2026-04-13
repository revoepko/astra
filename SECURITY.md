# Security Policy

[한국어](SECURITY.ko.md)

## Reporting a Vulnerability

Please do not report security issues through public GitHub Issues.

Use GitHub's private vulnerability reporting for this repository if it is available. Include:

- affected version or commit
- macOS version
- steps to reproduce
- expected impact
- any relevant logs or screenshots

Please avoid sharing exploit details publicly until the issue has been reviewed.

## Supported Versions

Only the latest public release is supported for security fixes.

## Project Boundaries

Astra is a local macOS menu bar app. It does not intentionally collect remote telemetry, user accounts, or network-backed analytics.

Current builds read local power estimates through macOS SMC/IOKit interfaces. Because that access path is not compatible with App Sandbox for Astra's current scope, release builds are intentionally unsandboxed. The compensating release boundary is Developer ID signing, hardened runtime, notarization, stapled DMG distribution, and local-only data storage.

This public repository contains reviewable app source and user documentation only. Build, test, signing, notarization, and release configuration is kept outside this repository. Security fixes are distributed through signed and notarized DMG releases.

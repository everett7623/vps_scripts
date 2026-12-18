# Versioning

## Current State

The repository currently exposes version metadata through `version.json`, with the active project version listed as `1.1.35`.

The public tag history starts at `v1.0.0`. Version `1.1.35` is a backward-compatible patch release that overhauls `scripts/network_test/bandwidth_test.sh` (non-interactive Speedtest EULA flags, multi-source HTTPS GeoIP fallback, deterministic 5-node quick mode, fixed CDN URL parsing and live endpoints, POSIX `sed`/`awk` extraction, zero-Mbps summary guard, and single-header `neon-shell` menu) with behavioral regression tests. Release tags and GitHub Releases are published as explicit release operations.

## Recommended Policy

Use semantic versioning for code releases:

- `MAJOR`: incompatible behavior or architecture changes
- `MINOR`: new backward-compatible features
- `PATCH`: backward-compatible fixes, documentation corrections, and safety improvements

## Documentation Policy

- `version.json` is the machine-readable source for launcher metadata
- `CHANGELOG.md` is the human-readable change log
- `update_log.sh` is a legacy compatibility viewer; `CHANGELOG.md` is the canonical historical record
- Every published release must bump and synchronize version metadata, README badge, CHANGELOG section, VERSIONING current state, and release checklist expectations in the same commit

## Release Rule Of Thumb

- Menu mapping fixes, validation additions, and safer command execution usually qualify for a patch release
- New script groups or substantial new capabilities qualify for a minor release
- Breaking launcher behavior or removing legacy paths qualifies for a major release

# Code Review

This file captures current review status, resolved historical findings, and the next engineering priorities.

## Current State (2027-01-02, v1.1.37)

All 49 first-party scripts across `system_tools`, `network_test`, `performance_test`, `service_install`, `other_tools`, and `uninstall_scripts` enforce `set -euo pipefail`, non-interactive `DEBIAN_FRONTEND` for apt callers, isolated `mktemp` downloads and `0600` install logs, `signed-by` apt keyrings, verified checksums/ELF/PGP checks where upstream publishes digests, loopback-by-default database bindings, zero CLI/log plaintext DB passwords, and repo-wide Alpine/BusyBox portability gates. All 5 `network_test` scripts and all 4 `performance_test` scripts have behavioral regression tests.

## Open Engineering Priorities

### Medium (open)

- **Shared library adoption in `service_install/`**: 20 of 21 `service_install/` scripts still inline legacy `0;3x` colors, `log()`, `error_exit()`, and OS detection instead of sourcing `lib/common_functions.sh` (`neon-shell` bright ANSI + shared helpers). (All 12 predictable `/tmp/*_install_*.log` paths were migrated to `0600` `mktemp` in `1.1.37`.)
- **`--dry-run` / `--status` parity in `service_install/`**: Currently only `docker.sh` supports `--dry-run` and only `docker.sh` / `ldnmp.sh` support `--status`.
- **Mocked real-path coverage for remaining `service_install/` modules**: `tests/validate_mocked_pkg_systemd.sh` covers `system_tools` mutators, `other_tools` (all 6 including `modern_cli.sh`), `uninstall_scripts` (all 4), and initial `service_install` apt/keyring flows (`jenkins`, `nginx`, `postgresql`), while the remaining 18 service installers still rely primarily on static safety gates.
- **Multi-distro container E2E CI**: GitHub Actions currently runs `ShellCheck` and the offline validation suite on `ubuntu-latest`; adding lightweight Debian 12 / Ubuntu 24.04 / Rocky 9 / Alpine 3.22 container smoke checks (`--help` / `--dry-run`) would validate the canonical compatibility matrix end-to-end.
- **Kubernetes baseline modernization**: `kubernetes.sh` still defaults to `1.28.4` (EOL) with `Metrics Server v0.7.2`, `Dashboard v2.7.0`, and `ingress-nginx v1.8.2` while preserving the CRI-O `<=1.28` guard.

### Low (open)

- `streaming_unlock_test.sh` still falls back to `http://ip-api.com/json/` for read-only GeoIP lookup when HTTPS GeoIP sources fail (free tier limitation; not an executable download).

## Resolved Historical Findings (v1.1.2 - v1.1.37)

- `bbr.sh`: Migrated to project-owned `/etc/sysctl.d/99-vps-bbr.conf` drop-in with reversible rollback (`1.1.2` / `1.1.8`).
- `swap.sh`: Idempotent `/etc/fstab` rewrite, `VPS_SWAP_FILE`-only `swapoff` (never `swapoff -a`), disk-space precheck, abort on `swapoff` failure (`1.1.2` / `1.1.9`).
- `fail2ban.sh`: Preserves existing jail configs via drop-in, distro-aware SSH logging, `--yes` non-interactive mode (`1.1.2` / `1.1.8`).
- `nezha.sh` & `frp.sh`: Upstream release SHA-256 verification, `600` config files, no secrets in systemd CLI, validated inputs and mocked real-path tests (`1.1.3` / `1.1.5` / `1.1.15`).
- Third-party launcher entries: Isolated temp download + `[y/N]` confirmation + `bash -n`; architecture-aware ELF-verified wrappers for Caddy, cloudflared, Speedtest CLI, and LDNMP Compose (`1.1.2` - `1.1.27`).
- `install_deps.sh`: Scoped third-party repositories (Docker/NodeSource added only when selected), `--dry-run`, `--yes`, `resolve_log_dir`, and mocked real-path tests (`1.1.7` / `1.1.9` / `1.1.10`).
- Supply-chain hardening: Zero `curl -k` / `--no-check-certificate`, zero `apt-key add`, `signed-by` keyrings across all apt installers, verified checksums/PGP for Go/Node/Python/Ruby/Rust/Java/Maven/Gradle/Redis/Nginx/WP-CLI/Jenkins WAR (`1.1.8` - `1.1.32`).
- `system_tools/` strict mode & `modern_cli`/installer mocked real-path tests (`1.1.33`).
- `TEMP_DIR` config-clobber & `EXIT`-trap fix across all 8 net/perf scripts; `streaming_unlock_test.sh` & `bandwidth_test.sh` overhauls with behavioral mock tests (`1.1.34` - `1.1.35`).
- Eliminated all 9 `set -e` zero-based `((var++))` crash traps; overhauled `ip_quality_test.sh`, `network_quality_test.sh`, and `backhaul_route_test.sh`; removed all 35 `grep -P` and 12 `date +%s.%N` calls repo-wide for Alpine/BusyBox portability with static regression guards and behavioral mocks (`1.1.36`).
- Hardened MySQL/PostgreSQL/Jenkins/CyberPanel/WordPress credential hygiene and loopback-by-default MySQL bind (`--remote-access` opt-in); migrated all 12 predictable `/tmp/*_install_*.log` paths to `0600` `mktemp`; fixed `wordpress.sh` MySQL 8 / PHP 8.2 / multisite / quoting bugs and `set -e` dead `$?` branches (`1.1.37`).

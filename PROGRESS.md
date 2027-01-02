# Progress

## Current Phase

Version 1.1.37 hardens database/panel/WordPress credential and bind defaults (`mysql.sh` loopback default + `--remote-access`, zero plaintext DB/Jenkins password logging, `--defaults-extra-file` in `wordpress.sh`, `chmod 600` on `cyberpanel_info.txt`), migrates all 12 predictable `service_install` `/tmp` logs to `0600` `mktemp`, fixes `wordpress.sh` MySQL 8 / PHP 8.2 / multisite bugs and `set -e` dead `$?` branches, and adds anti-regression gates.

Next work: periodic catalog URL re-check each release; kernel rollback stays interactive-only.

## Catalog Review Status

| Menu | Status | Release |
|---|---|---|
| Other tools | Reviewed: Beszel hub + agent; Uptime Kuma 2; FileBrowser labelled archived | 1.1.5 / 1.1.22 |
| Service install | Reviewed: Coolify, Dokploy, Dockge, Nginx Proxy Manager added; AMH and CyberPanel labelled niche and listed last | 1.1.5 / 1.1.22 |
| Community | Reviewed: NextTrace URL fixed; JCNF, BlueSkyXN, i-abc Speedtest, offline NodeLoc (`abc.sd`) moved to legacy submenu | 1.1.5 / 1.1.32 |
| Proxy tools | Reviewed: S-UI, v2ray-agent, official Hysteria2/Xray added; x-ui-yg and X-Panel URLs updated | 1.1.6 |
| Network test | First-party; `--skip-install` on auto-installing scripts | 1.1.7 |
| Performance test | First-party; soft-fail installs, `--skip-install`, CLI validation | 1.1.7 |
| System tools | First-party; `install_deps` dry-run/yes/log-dir aligned with other mutators | 1.1.7 |

## Completed

### Launcher and framework

- Rebuilt `vps.sh` around real repository modules with local-file and remote download paths
- Added temporary-file isolation, syntax checks, download fallbacks, and confirmation for third-party commands
- Added responsive terminal widths, CJK-aware alignment, compact narrow-screen rows, and shared UI helpers
- Added persistent `vps` command installation and a legacy-only `vps_scripts.sh` compatibility handoff
- Added idempotent automatic `vps` command installation for first interactive root launches without overwriting unrelated commands
- Removed the synchronous third-party usage-counter request from launcher startup

### Menus and tools

- Added Hysteria2, WP Panel, Caddy, Portainer, Komari, acme.sh, tmux, oh-my-zsh, Uptime Kuma, Tailscale, FRP, cloudflared, FileBrowser, and additional community diagnostics
- Added `scripts/other_tools/modern_cli.sh` for btop, ripgrep, fd, bat, fzf, jq, ncdu, and restic
- Added `--status`, `--install`, and `--help` to the modern CLI toolkit
- Kept the toolkit on configured distribution repositories without adding remote installer pipelines

### Maintained script hardening

- Fixed Issue #2 across all five `scripts/network_test/` modules with `${1:-}` guards, soft-fail probes, and `init_script_dirs` log/report fallback
- Added shared `init_script_dirs()` and `run_soft()` helpers plus `tests/validate_network_test_resilience.sh`
- Hardened all four `performance_test/` modules with the same log-dir and soft-fail patterns
- Added `--status`/`--dry-run` to swap/fail2ban, CLI modes to bbr, and interrupt-aware launcher messaging
- Added `resolve_log_dir()` and wired system_tools log/backup fallbacks; `full_uninstall.sh --dry-run`; `ldnmp.sh --status`
- Added `validate_category_resilience.sh` and `validate_mocked_runtime_smoke.sh`
- Enabled `set -euo pipefail` across all 21 service installers and all network/performance scripts
- Replaced predictable temporary paths with `mktemp` in the affected maintained scripts
- Removed first-party `curl | sh` patterns from the hardened service installers
- Fixed installer quoting, input validation, cleanup, package-manager, strict-mode, and build concurrency defects
- Moved PostgreSQL WAL archives outside the primary data directory
- Added shared `die()` and build-from-source helpers
- Hardened the Nezha agent installer with input validation, isolated archive verification, systemd escaping, and unit verification
- Moved the Nezha agent to the current `nezhahq/agent` v1+ release with upstream `checksums.txt` SHA-256 verification and a `600` config file
- Added `--dry-run`/`--target`/`--yes` to the three legacy uninstall helpers with `/var/backups/vps_scripts` backups, in-process batch mode, `/swapfile`-only swap rollback, and `sshd -t`-guarded SSH restore
- Added `--status`/`--dry-run` to the Docker installer wrappe
- Harden MySQL/PostgreSQL/Jenkins/CyberPanel/WordPress credential hygiene & bind defaults; migrate 12 predictable `/tmp` install logs to `0600` `mktemp`; fix `set -e` dead `$?` branches + static guards (1.1.37)
- Eliminate all 9 `set -e` `((var++))` crash traps; overhaul `ip_quality_test` / `network_quality_test` / `backhaul_route_test`; full Alpine/BusyBox portability (zero `grep -P` / `date +%s.%N` repo-wide) + behavioral mock tests & static guards (1.1.36)
- Overhaul `bandwidth_test.sh` (EULA flags, GeoIP fallback, 5-node quick cap, CDN URL fix, POSIX parsing, single-header UI) + behavioral mock tests (1.1.35)
- Fix `TEMP_DIR` config clobber & `EXIT` trap 1 in all 8 net/perf scripts; overhaul `streaming_unlock_test.sh` + behavioral mock tests (1.1.34)
- All 9 `system_tools` scripts on `set -euo pipefail`; `modern_cli` & `jenkins`/`nginx`/`postgresql` apt keyring mocks; `.gitignore`; `code_review.md` & `DEVELOPMENT_GUIDE.md` refresh (1.1.33)
- Jenkins 2026 key + drop TUNA apt 404; Oracle JDK 21 archive + GraalVM `gu` guard; Redis `redis-hashes` lookup; BT beta fallback; runtime & OS matrix refresh; demote offline `abc.sd` (1.1.32)
- neon-shell polish; hub/submenu menus; shared helpers; PRODUCT.md/DESIGN.md (1.1.31)
- Docker CE yum validate; LDNMP RPM/key temp paths; DaoCloud mirror; wppanel bash -n (1.1.30)
- Kubernetes RHEL yum → pkgs.k8s.io / kubernetes-new with GPG (1.1.29)
- Jenkins yum repo validate; drop dead TUNA RHEL mirror; 1Panel/AMH mktemp (1.1.28)
- CRI-O yum repo temp validate; Speedtest CLI ELF check (1.1.27)
- Metrics Server pinned v0.7.2 via shared helper; Jenkins Maven/Gradle checksums (1.1.26)
- Kubernetes manifests fetched locally and checked for `kind` before apply; catalog short URLs re-checked (1.1.25)
- Nginx source PGP verify; WP-CLI SHA-256 sidecar (1.1.24)
- RVM/Helm/wasm-pack bash -n; LDNMP Compose ELF check; Beszel hub pin (1.1.23)
- Beszel Agent catalog entry; CyberPanel demoted; panel installer bash -n gates (1.1.22)
- Python source digest via python.org API; bash -n on pyenv/NVM/Go remote installers; nginx/apache/mysql/php clean mocks (1.1.21)
- BT cleanup `VPS_BT_*` overrides, local-only vendor uninstall, bt/1panel mocked coverage; catalog URL re-check (1.1.20)
- Nginx/MariaDB/PostgreSQL apt signed-by; last first-party apt-key add removed (1.1.19)
- Jenkins/Kubernetes apt signed-by keyrings; k8s pkgs.k8s.io migration (1.1.18)
- Catalog URL pins + liveness re-check; Oracle 8/11 OTN refuse; CRI-O 1.29+ guard; Caddy/cloudflared ELF checks (1.1.17)
- Uninstall rollback/clear/clean/full_uninstall mocked real-path coverage; swap fstab rollback honors VPS_SWAP_FILE (1.1.16)
- Nezha/FRP mocked real-path overrides; Jenkins WAR SHA-256 before install (1.1.15)
- Rust rustup-init SHA-256; seedloc blog replaced with project docs; catalog URL liveness re-check (1.1.14)
- update_system mocked real paths; Oracle JDK 17 archive + GraalVM live tags (1.1.13)
- Ruby `releases.yml` SHA-256; hostname/timezone mocked real paths; `VPS_HOSTNAME_*` / `VPS_TIMEZONE_*` overrides (1.1.12)
- aaPanel TLS bypass removed; Jenkins / PostgreSQL / K8s CRI-O / Azure Helm HTTPS; tighter TLS/HTTP hardening guards (1.1.11)
- Redis `redis-hashes` SHA-256; AMH / BT beta HTTPS; optimize/clean mocked real paths; `VPS_APT_*` install_deps overrides (1.1.10)
- Non-interactive apt everywhere; Java toolchain checksums; TLS/HTTP download guard; swap `--size/--yes/--remove`; scoped `install_deps` repositories; swap and install_deps mocked real paths (1.1.9)
- Added mocked pkg/systemd real-path tests for BBR/Fail2ban; Go `.sha256` and Node.js `SHASUMS256.txt` verification (1.1.8)
- Hardened first-party tools (1.1.7): install_deps `--dry-run`/`--yes`/`resolve_log_dir`; performance soft-fail installs; `--skip-install` for network/performance auto-install paths; disk `--size` and network `--client` validation
- Refreshed the proxy tools menu (1.1.6): added S-UI, mack-a v2ray-agent, official Hysteria2/Xray-core installers; moved x-ui-yg and X-Panel to current upstream URLs
- Refreshed the service install, other tools, and community menus (1.1.5): added Coolify, Dokploy, Dockge, Nginx Proxy Manager, Beszel; replaced the dead FRP entry with a first-party checksum-verified installer; moved archived/stale entries to the end
- Added `--dry-run` to optimize/hostname/timezone/update system tools; fixed timezone path traversal, unvalidated SSH baseline reloads, inverted yum/dnf reboot detection, and stdin-EOF menu loops
- Replaced first-party remote shell pipelines in LDNMP, dependency installation, Jenkins build tooling, and bandwidth testing with validated temporary scripts
- Routed third-party project installer entries through launcher confirmation, isolated download, syntax validation, and execution
- Made the LDNMP compatibility installer validate requested PHP/database choices, protect generated credentials, and require explicit demo-site opt-in
- Separated non-interactive system-update confirmation from reboots, which now require explicit `--reboot` opt-in

### Validation and CI

- Repository validation scripts now cover paths, categories, UI, strict mode, installers, release metadata, privacy, execution safety, upgrade-hardening, network/performance resilience, and mocked helper smoke checks
- Release metadata validation keeps the version, date, changelog, README, version policy, config, and launcher synchronized
- ShellCheck error findings now fail CI instead of being ignored
- Fixed `validate_update_scripts_legacy.sh` to match the removed legacy directory
- Launcher path, core asset, menu coverage, and line-ending policies remain enforced

### Documentation and release metadata

- Updated `version.json`, config, launcher, README badge, and version policy to 1.1.37
- Updated `CHANGELOG.md`, `TASKS.md`, `PROGRESS.md`, `PRIVACY.md`, and development guidance
- Recorded the next safety round around the four first-party `other_tools` scripts

## Next Modernization Round

- Re-run the third-party catalog check (URL liveness, archived/stale upstreams) each release
- Keep catalog URL liveness checks each release; extend mocks only where residual risk remains

## Success Criteria For Next Release

- No first-party utility overwrites a whole shared system configuration file
- All destructive utility actions offer a clear preview, confirmation, and rollback path
- Third-party installers use architecture-aware, temporary-file wrappers where practical
- Behavioral tests supplement the existing syntax and pattern validation

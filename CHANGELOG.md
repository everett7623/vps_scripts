# Changelog

All notable changes to this repository are documented here.

## Unreleased

## 1.1.37 - 2027-01-02

### Security
- Hardened `scripts/service_install/mysql.sh`: changed default `bind-address` from `0.0.0.0` to `127.0.0.1` (added explicit `--remote-access` opt-in; master mode still binds `0.0.0.0`), scoped `secure_installation` admin user to `'admin'@'localhost'` unless `--remote-access` is set, passed credential SQL via stdin instead of `-e` CLI args, and removed plaintext root/admin/replication passwords from install logs (storing admin credentials in `0600` `/root/.mysql_admin_info`).
- Hardened `scripts/service_install/postgresql.sh` and `scripts/service_install/jenkins.sh`: stopped logging plaintext database and initial admin passwords into install logs, passed PostgreSQL password SQL via stdin instead of `psql -c` CLI args, and expanded PostgreSQL version validation to `12`–`18`.
- Added `chmod 600 /root/cyberpanel_info.txt` in `scripts/service_install/cyberpanel.sh`.
- Migrated all 12 predictable `/tmp/<name>_install_$(date ...).log` paths across `scripts/service_install/` (`1panel`, `aapanel`, `btpanel`, `go`, `java`, `kubernetes`, `mysql`, `postgresql`, `python`, `redis`, `ruby`, `rust`) to caller-overridable `0600` `mktemp` files.

### Fixed
- Fixed 5 defects in `scripts/service_install/wordpress.sh`: replaced removed MySQL 8 `PASSWORD()` with `ALTER USER` (with MariaDB fallback) via stdin, replaced all `mysql -p"$PASS"` / `mysqldump -p"$db_pass"` CLI password args with `0600` `--defaults-extra-file` temp files + `0600` backup archives, updated default `PHP_VERSION` from EOL `8.1` to `8.2`, fixed literal `'$DOMAIN'` in single-quoted multisite heredoc, quoted path/credential variables, and guarded optional plugin/theme/a2dissite/certbot deletions with `|| true`.
- Fixed `set -e` unreachable `if [ $? ... ]` branches and `iperf3 -s` background process leak in `scripts/performance_test/network_throughput_test.sh`, guarded `/sys/class/net/.../queues` counting on virtual NICs, guarded `openssl speed` pipeline in `scripts/performance_test/cpu_benchmark.sh`, and replaced dead `if [[ $? -ne 0 ]]` in `scripts/service_install/amh.sh`.

### Added
- Static anti-regression guards in `tests/validate_upgrade_hardening.sh`, `tests/validate_mysql_installer_safety.sh`, and `tests/validate_postgresql_installer_safety.sh` blocking CLI `mysql -p"$VAR"`, predictable `/tmp/*_install_$(date` log paths, unconditional MySQL `0.0.0.0` binds, plaintext DB password logging, `psql -c "...PASSWORD..."`, missing `chmod 600` on `cyberpanel_info.txt`, removed `PASSWORD()`, and literal `'$DOMAIN'` heredoc.

## 1.1.36 - 2026-12-27

### Fixed
- Eliminated all 9 `set -e`-fatal zero-based post-increment `((var++))` traps across first-party scripts (`jenkins.sh`, `aapanel.sh`, `wordpress.sh`, `ip_quality_test.sh`, `network_quality_test.sh`, `cpu_benchmark.sh`).
- Overhauled the remaining 3 `network_test` scripts (`ip_quality_test.sh`, `network_quality_test.sh`, `backhaul_route_test.sh`) to v2.0.0:
  - Replaced Cloudflare-blocked HTTP 403 AbuseIPDB scraping (`grep -c` crash) and fragile report-text scraping in `ip_quality_test.sh` with structured counters, multi-source HTTPS GeoIP, guarded `dig`/`whois` checks, Tor exit-list lookup, and single-report output.
  - Fixed duplicate `8.8.8.8` targets, unbound `$country` crash on empty IPv4, broken `avg_latency` scoring (`grep "平均延迟"` mismatch), and `dig +stats` latency measurement (no `date +%s.%N`/`bc`) in `network_quality_test.sh`.
  - Switched `backhaul_route_test.sh` traceroute execution from unquoted command string to Bash array, added safe `TEMP_DIR`/`cleanup`, multi-source HTTPS GeoIP, guarded DNS resolution, and removed unnecessary root requirement in `--fast` ping-only mode.
  - Unified all 3 scripts onto EOF-safe `while true` menus using `neon-shell` helpers and TTY-guarded screen clears.
- Hardened all 4 `performance_test` scripts (`cpu_benchmark.sh`, `disk_io_benchmark.sh`, `memory_benchmark.sh`, `network_throughput_test.sh`) plus `ldnmp.sh` and `nodejs.sh` for Alpine/BusyBox portability: removed all 35 `grep -P`/`-oP`/`-Po` calls and 12 `date +%s.%N` calls (replaced with POSIX `sed`/`awk` and `/proc/uptime`), removed hard `bc` dependencies, switched HTTP probe URLs to HTTPS, and replaced recursive menus with EOF-safe loops.
- Updated OS compatibility advisories in `cyberpanel.sh` (added Ubuntu 24.04) and `kubernetes.sh` (Ubuntu 22.04/24.04, Debian 11+/12+, AlmaLinux/Rocky 8+), and refreshed `code_review.md`.

### Added
- Repo-wide static regression guards in `tests/validate_upgrade_hardening.sh` blocking unguarded `((var++))`/`((var--))`, non-POSIX `grep -P`, and BusyBox-incompatible `date +%s.%N` across all first-party scripts.
- Behavioral mocked tests for `ip_quality_test.sh`, `network_quality_test.sh`, and `backhaul_route_test.sh` in `tests/validate_network_test_resilience.sh` (all 5 `network_test` scripts now covered) and interactive EOF smoke tests for all 4 `performance_test` scripts in `tests/validate_performance_test_resilience.sh`.

## 1.1.35 - 2026-12-19

### Fixed
- Overhauled `scripts/network_test/bandwidth_test.sh` (v2.1.0):
  - Passed `--accept-license --accept-gdpr </dev/null` on every Ookla Speedtest run (fixing 45s per-node hang on pre-installed CLI EULA prompts), added Python `speedtest-cli` incompatibility detection, and added automatic nearest-server (`auto`) support.
  - Added multi-source HTTPS GeoIP fallback (`ipapi.co` → `api.ip.sb` → `ipinfo.io`) using POSIX `sed` extraction, fixing `位置: 未知 | 运营商: 未知` when datacenter IPs hit `ipapi.co` rate limits.
  - Fixed Quick Test (`1` / `--quick`) running all 13 associative-array keys (`echo ... | head -5` on a single line) so it deterministically runs 5 nodes (auto nearest + 4 regional nodes) plus CDN tests.
  - Fixed `test_cdn_download()` using `IFS=':'` on `https://` URLs (which truncated every URL to `https`), replaced dead AWS/Linode/DigitalOcean URLs with live Cloudflare/OVH/Vultr endpoints, and switched measurements to `curl -w` + `awk`.
  - Replaced all GNU-only `grep -oP` calls and `date +%s.%N` / `bc` math with POSIX `sed`/`awk` for Alpine/BusyBox compatibility, guarded `generate_summary()` when zero `Mbps` entries exist, and fixed `custom_speedtest()` (`--servers` + `|| true`).
  - Replaced stacked double `print_header` banners and recursive `show_menu` calls with a single `neon-shell` header, `print_title` sub-sections, cached startup detection, and an EOF-safe `while true` loop.

### Added
- Behavioral mocked tests for `bandwidth_test.sh` in `tests/validate_network_test_resilience.sh` covering GeoIP rate-limit fallback, non-interactive EULA flags, 5-node quick-test limit, CDN URL parsing, zero-Mbps summary resilience, and interactive EOF exit.

## 1.1.34 - 2026-12-19

### Fixed
- Prevented `config/vps_scripts.conf` (`TEMP_DIR`) from overwriting `mktemp -d` temporary directories in all 8 `network_test` and `performance_test` scripts (`bandwidth_test`, `ip_quality_test`, `network_quality_test`, `streaming_unlock_test`, `cpu_benchmark`, `disk_io_benchmark`, `memory_benchmark`, `network_throughput_test`), eliminating `/tmp/vps_scripts_cache/...: No such file or directory` errors and `/tmp` directory leaks.
- Fixed `cleanup()` `EXIT` traps across those 8 scripts so a missing temp directory no longer causes the script to exit with code `1` after finishing successfully.
- Overhauled `scripts/network_test/streaming_unlock_test.sh`:
  - Replaced broken report regex scraping, `((...++))` under `set -e`, and zero-division risk with explicit structured counters (`record_service_result`), fixing missing `YouTube Premium:` counts and misclassified partial/unlocked results.
  - Updated live detection logic for Netflix (HTTP 200/404/403 + `X-Originating-URL`/region), YouTube Premium (check unavailable banner vs GL region), Disney+ (`physical-location` header), HBO Max, Spotify, BBC iPlayer, Bilibili (numeric `country_code`), and Steam (`store.steampowered.com` header).
  - Replaced GNU-only `grep -oP` with POSIX `sed` extraction for Alpine/BusyBox compatibility, guarded all `curl`/`grep` calls under `set -euo pipefail`, replaced recursive menus with EOF-safe `while true` loops, and avoided creating duplicate report files.

### Added
- Behavioral mocked tests for `streaming_unlock_test.sh --basic` (full-unlock and mixed results) plus `TEMP_DIR`/cleanup-trap regression guards in `tests/validate_network_test_resilience.sh` and `tests/validate_performance_test_resilience.sh`.

## 1.1.33 - 2026-12-18

### Added
- `.gitignore` to keep local audit reports (`reports/`), sync conflict artifacts (`*.sync-conflict-*`), and OS/editor files out of accidental commits.
- Mocked real-path coverage in `tests/validate_mocked_pkg_systemd.sh` for `modern_cli.sh` (`--status` / `--install`) and apt `signed-by` keyring flows in `jenkins.sh`, `nginx.sh`, and `postgresql.sh`.
- Strict-mode (`set -euo pipefail`) enforcement for all 9 `scripts/system_tools/*.sh` modules in `tests/validate_system_tools.sh`.

### Changed
- Enabled `set -euo pipefail` with safe probe/conditional guards across the remaining 7 `scripts/system_tools/` modules (`change_hostname.sh`, `clean_system.sh`, `health_check.sh`, `optimize_system.sh`, `security_audit.sh`, `set_timezone.sh`, `system_info.sh`); all 49 first-party scripts now run under strict mode.
- Added `VPS_OS_TYPE` / `VPS_SKIP_ROOT_CHECK` test-hook parity to `scripts/other_tools/modern_cli.sh`.
- Refreshed `code_review.md` and `DEVELOPMENT_GUIDE.md` to reflect the current `1.1.33` baseline and full 52-test validation suite.

## 1.1.32 - 2026-12-10

### Changed
- Jenkins apt installs rotate to `jenkins.io-2026.key` (replacing the expired 2023 key), drop the retired TUNA `debian-stable` apt mirror (404) in favor of `pkg.jenkins.io`, align RHEL key import to `rpm-stable/repodata/repomd.xml.key`, and default `JAVA_VERSION` to `17` (with Java `21` support).
- Java installer pins Oracle JDK 21 to `archive/jdk-21.0.12` (replacing the retired `/java/21/latest/` 404 path) and guards GraalVM `gu` invocation when `gu` is absent on JDK 21+.
- Redis installer resolves the latest stable release from official `redis/redis-hashes` instead of the 404 `redis-stable/VERSION` endpoint, with fallback updated to `8.12.2`.
- BT Panel `--beta` falls back to official `download.bt.cn` instead of the expired-certificate `io.bt.sy` mirror.
- Refreshed runtime defaults: Node.js `24` LTS (was EOL `20`), Go fallback `1.27.5`, Python source fallback `3.13.18`, aaPanel defaults PHP `8.2` / MySQL `8.0`, and `config/vps_scripts.conf` Nginx `1.30.9` / Redis `8.12`.
- Refreshed canonical OS compatibility matrix in `version.json` and docs to actively maintained releases (`Ubuntu 22.04+`, `Debian 12+`, `AlmaLinux 8+`, `Rocky Linux 8+`, `Alpine 3.22+`).
- Moved offline NodeLoc benchmark (`https://abc.sd`, DNS removed) into the community legacy/archived submenu; updated `DOCKER_REQUIRED_CHECK` menu hint to `服务安装 → 1 → 1`.
- Removed UTF-8 BOM from `SESSION.md` and fixed minor inventory drift in `CLAUDE.md` and `PROGRESS.md`.

## 1.1.31 - 2026-11-19

### Changed
- Launcher and shared library unify on bright `neon-shell` ANSI roles; `lib/common_functions.sh` exports shared menu helpers (`print_menu_item`, `print_menu_section`, `read_menu_choice`, `invalid_choice`, `pause_for_menu`, `print_panel_title`).
- Service install, community scripts, and other tools use grouped hub + submenu navigation; proxy tools keep flat numbers with panel / script / core section labels.
- Interactive menus in system tools, swap/BBR/FRP/modern CLI, LDNMP, and uninstall helpers align to the shared menu helpers where practical.
- Health check and security audit help/headers use Chinese copy consistent with the rest of the toolkit.
- Catalog URL spot-check (Coolify, Dokploy, 3x-ui, S-UI, Beszel, Komari, Tailscale, Hysteria2, YABS, Check.Place, acme.sh, Bench.sh, X-Panel, Xray) — no URL changes required.
- Launcher style version bumped to `1.1.1`; product/design context captured in `PRODUCT.md` and `DESIGN.md`.

## 1.1.30 - 2026-11-12

### Changed
- Kubernetes and `install_deps` install Docker CE yum repos via `install_yum_repo_file` instead of `yum-config-manager --add-repo`; China Docker registry mirror switches to `docker.m.daocloud.io`.
- `install_deps` Docker apt keys download to a temp file before `gpg --dearmor`.
- LDNMP downloads MySQL/Remi release RPMs to temp before `rpm -Uvh`, and installs Nginx/Sury apt keys without `curl | gpg`.
- WP Panel no longer suppresses `bash -n` diagnostics.

## 1.1.29 - 2026-11-12

### Changed
- Kubernetes RHEL/CentOS installs use `pkgs.k8s.io` (or Aliyun `kubernetes-new`) RPM streams with `gpgcheck=1` / `repo_gpgcheck=1`, replacing the retired Google/`kubernetes-el7` paths and the China-mirror `gpgcheck=0` fallback.

## 1.1.28 - 2026-11-11

### Changed
- Jenkins RHEL installs download the yum `.repo` to a temp file, require a section header, then `install -m 0644`; the retired TUNA `redhat-stable` mirror (404) falls back to `pkg.jenkins.io`.
- 1Panel and AMH download official installers via `mktemp` paths instead of fixed `quick_start.sh` / `amh.sh` basenames.

## 1.1.27 - 2026-10-28

### Changed
- CRI-O RHEL/CentOS yum `.repo` files download to a temp path, must contain a section header, then `install -m 0644` into `/etc/yum.repos.d/`.
- Bandwidth Speedtest CLI tarball installs require ELF magic (`7f454c46`) before writing `/usr/local/bin/speedtest`.

## 1.1.26 - 2026-10-27

### Changed
- Metrics Server installs through `download_k8s_manifest` with a pinned `v0.7.2` release instead of `wget` against `/releases/latest/`.
- Jenkins Maven and Gradle downloads use temp directories and verify Apache `.sha512` / Gradle `.sha256` before extract.
- Fixed `show_title` calling `clea` instead of `clear` in the Jenkins installer.

## 1.1.25 - 2026-10-24

### Changed
- Kubernetes Calico, Flannel, Weave, Dashboard, and Ingress manifests download to a temp file and must contain a `kind` field before `kubectl apply`. Calico no longer uses `curl -O` in the working directory.
- Metrics Server rejects a downloaded components file that is not Kubernetes YAML.
- Catalog short URLs (Coolify, Dokploy, Check.Place, abc.sd, NodeQuality, media unlock, NodeSeek, Hysteria2, Beszel hub, acme.sh, Tailscale) still return shell installers; no URL changes.

## 1.1.24 - 2026-10-24

### Changed
- Nginx source builds verify the official `.tar.gz.asc` signature with `nginx_signing.key` in an isolated `GNUPGHOME` before extract.
- WP-CLI installs download to a temp directory and require the published `wp-cli.phar.sha256` sidecar before install.

## 1.1.23 - 2026-10-24

### Changed
- RVM, Helm `get-helm-3`, and wasm-pack installers run `bash -n` before executing downloaded scripts; RVM uses an explicit argv list instead of unquoted `$rvm_args`.
- LDNMP Docker Compose binary installs require ELF magic (`7f454c46`) before `install`.
- Upgrade-hardening pins Beszel hub (`get.beszel.dev/hub`) alongside the agent URL.

## 1.1.22 - 2026-10-22

### Added
- Other tools menu includes Beszel Agent via the upstream `install-agent.sh` (raw GitHub), next to the existing Beszel Hub entry.

### Changed
- CyberPanel is labelled as a niche panel and listed after AMH.
- 1Panel, aaPanel, AMH, BT Panel, and CyberPanel installers run `bash -n` before executing downloaded vendor scripts. 1Panel downloads use `curl -fsSL`.

## 1.1.21 - 2026-10-17

### Added
- Python source installs verify `Python-*.tgz` against the official python.org downloads API digest (SHA-256 when published, otherwise MD5).
- `bash -n` syntax checks before executing downloaded installers in Python (pyenv), Node.js (NVM/NodeSource), and Go (golangci-lint) helpers.
- Mocked real-path coverage for `clean_service_residues --target nginx|apache|mysql|php`.

### Changed
- Document `VPS_VAR_LOG_MYSQL` override for MySQL cleanup tests.

## 1.1.20 - 2026-10-17

### Changed
- BT Panel cleanup uses `VPS_BT_ROOT` / `VPS_BT_PANEL_DIR` / `VPS_BT_WWWROOT_DEFAULT` path overrides and only runs local vendor uninstall helpers under the panel directory (never downloads remote `bt-uninstall` scripts).
- BT cleanup also removes `init.d/bt` and `bt.service` under the overridden etc/systemd roots.

### Added
- Mocked real-path coverage for `clean_service_residues --target bt` (vendor uninstall invocation + residue removal) and `--target 1panel`.
- Catalog URL liveness re-check: all probed third-party `run_remote_script_url` targets remain reachable and pass `bash -n`.

## 1.1.19 - 2026-10-17

### Changed
- Nginx apt installs use `signed-by` keyrings (`nginx-signing.gpg`) instead of `apt-key add`.
- MariaDB apt installs write `signed-by` sources (`mariadb-keyring.gpg`) instead of `apt-key` + `add-apt-repository`.
- PostgreSQL apt installs require `signed-by` keyrings and no longer fall back to `apt-key add`.

### Fixed
- Removed the last `apt-key add` call sites from first-party service installers (nginx, mysql/mariadb, postgresql).

## 1.1.18 - 2026-10-17

### Changed
- Jenkins apt installs use `signed-by` keyrings (`jenkins.io-2023.key`); signing key always from `pkg.jenkins.io` (TUNA packages still used with `--china-mirror`).
- Kubernetes apt installs migrate from retired `kubernetes-xenial` + `apt-key` to `pkgs.k8s.io` / Aliyun `kubernetes-new` with `signed-by` keyrings; package revisions use `-1.1` style suffixes.
- Kubernetes Docker CE and CRI-O apt repos also use `signed-by` keyrings instead of `apt-key add`.

### Fixed
- Removed deprecated `apt-key add` pipelines from Jenkins and Kubernetes Debian/Ubuntu install paths.

## 1.1.17 - 2026-10-17

### Added
- Caddy and cloudflared launcher installs download to a temp file and require ELF magic (`7f454c46`) before install.
- Kubernetes CRI-O path refuses OpenSUSE kubic streams for 1.29+ (404) and points users at containerd or 1.28.x.

### Changed
- Catalog: pin `bench.sh` / `kejilion.sh` to raw GitHub URLs to avoid UA-dependent HTML landers; third-party catalog URL liveness re-check (all probed entries still reachable).

### Fixed
- Oracle JDK `--type oracle --version 8|11` no longer follows OTN soft-404 login HTML; refuse with guidance to `--type openjdk`.

## 1.1.16 - 2026-10-17

### Added
- Mocked real-path coverage for uninstall helpers: rollback (bbr/swap/fail2ban/hostname/timezone), clear (nginx/security), clean (wordpress/docker), and `full_uninstall` managed install removal.
- Path overrides `VPS_ETC_ROOT`, `VPS_SSHD_DIR`, `VPS_FAIL2BAN_DIR`, `VPS_VAR_LIB_ROOT`, `VPS_SYSTEMD_DIR`, `VPS_1PANEL_DIR` (plus existing mutator overrides reused by rollback).

### Fixed
- Swap environment rollback no longer hardcodes `/swapfile` in fstab edits; it filters by `VPS_SWAP_FILE` via awk.

## 1.1.15 - 2026-10-17

### Added
- Mocked real-path coverage for Nezha and FRP status/uninstall via `VPS_NEZHA_*` / `VPS_FRP_*` path overrides.
- Jenkins WAR installs download to a temp file, verify SHA-256 against the official `get.jenkins.io` `.sha256` sidecar, then install; `tests/validate_jenkins_installer_safety.sh`.

### Changed
- Nezha and FRP install/unit/config paths are overridable for tests without changing production defaults.

## 1.1.14 - 2026-10-17

### Added
- Rust installer downloads architecture-specific `rustup-init` from `static.rust-lang.org` (or the USTC mirror) and verifies SHA-256 before execution; `tests/validate_rust_installer_safety.sh`.

### Changed
- Launcher "博客推荐" link replaced with "项目文档" pointing at the repository README after `seedloc.com` went offline.
- Third-party catalog URL liveness re-check: Coolify, Dokploy, 3x-ui, S-UI, Hysteria2, Xray, Beszel, Tailscale, WARP, community diagnostics, and proxy entries remain reachable; cloudflared/caddy template URLs OK when expanded.

### Fixed
- Removed the dead `https://seedloc.com` launcher link.

## 1.1.13 - 2026-10-17

### Added
- Mocked real-path coverage for `update_system.sh --auto` / `--reboot` via `VPS_UPDATE_BACKUP_DIR`, `VPS_REBOOT_REQUIRED_FILE`, `VPS_APT_CACHE_FILE`, and `VPS_SKIP_NETWORK_CHECK`; reboot is skipped under test hooks.

### Fixed
- Oracle JDK 17 downloads use `https://download.oracle.com/java/17/archive/jdk-17.0.12_...` (the `/latest/` path returned 404).
- GraalVM community installs pin to published tags `jdk-17.0.9` and `jdk-21.0.2` instead of the broken `jdk-${version}.0.2` template.

## 1.1.12 - 2026-10-17

### Added
- Ruby source installs verify SHA-256 against the official `ruby/www.ruby-lang.org` `releases.yml` list before compile; default version is `3.3.12`.
- Mocked real-path coverage for `change_hostname.sh --yes` and `set_timezone.sh --yes` via `VPS_HOSTNAME_*` / `VPS_TIMEZONE_*` overrides.
- `tests/validate_ruby_installer_safety.sh`.

### Changed
- Hostname and timezone backup path overrides are applied after sourcing `vps_scripts.conf` so they are not overwritten by the shared `BACKUP_DIR` config key.
- Under path overrides, hostname/timezone mutators skip host-shared side effects (cloud-init, postfix, NTP, hwclock).

## 1.1.11 - 2026-10-17

### Changed
- aaPanel installer download uses `curl -fsSL` (no TLS bypass).
- Jenkins WAR installs download from `https://get.jenkins.io/` (HTTPS CDN); China mirror unchanged.
- PostgreSQL apt repository uses HTTPS and prefers `signed-by=` keyrings over deprecated `apt-key` (`VPS_APT_KEYRINGS_DIR` / `VPS_APT_PGDG_LIST` overrides for tests).
- Kubernetes CRI-O apt line and Azure Helm China mirror use HTTPS.

### Fixed
- Upgrade-hardening test now catches `curl -k` when combined with other short flags (e.g. `-ksSL`) and plain-HTTP `.war`/`.rpm`/`.deb` payload downloads.

## 1.1.10 - 2026-10-14

### Added
- Redis installer verifies the source tarball against the official `redis/redis-hashes` README SHA-256 list before compile; default version is `7.2.16`.
- Mocked real-path coverage for `optimize_system.sh --kernel --limits --yes` and `clean_system.sh --auto --yes` via `VPS_OPTIMIZE_*`, `VPS_OS_TYPE`, and `VPS_SKIP_ROOT_CHECK`.
- `VPS_APT_KEYRINGS_DIR` / `VPS_APT_DOCKER_LIST` overrides so `install_deps.sh` can configure the Docker apt repository under stubs without writing host `/usr` or `/etc`.
- Shared `check_root` honors `VPS_SKIP_ROOT_CHECK=1` for mocked real-path tests.

### Changed
- AMH installer downloads use `https://dl.amh.sh/`; BT Panel beta installers use `https://io.bt.sy/`.
- `optimize_system.sh` always writes the systemd limits drop-in (creating the directory when needed) instead of skipping when `/etc/systemd/system.conf.d` is absent.
- Mocked / dry-run tests build a PATH from stubs plus `/usr/bin` and `/bin` (excluding host docker/node) instead of scanning the whole host PATH (avoids hangs on Windows Git Bash; hides CI-preinstalled docker).

### Fixed
- Upgrade-hardening test no longer allowlists plain-HTTP AMH / io.bt.sy URLs; Redis / AMH / BT HTTPS endpoints are asserted.

## 1.1.9 - 2026-10-12

### Added
- `swap.sh --size <N>G|M`, `--yes`, `--remove`, and `--dry-run` combinations for non-interactive use; disk-space precheck (keeps 512 MB free); `VPS_SWAP_FILE`, `VPS_FSTAB_FILE`, `VPS_PROC_SWAPS`, `VPS_SWAPPINESS_DROPIN` overrides for tests.
- Java installer verifies Apache Maven (`.sha512`), Gradle (`.sha256`), Oracle JDK 17/21 (`.sha256`), and GraalVM CE (`.sha256`) archives before extract via a shared `verify_archive_checksum` helper.
- `run_all_tests.sh` runs the whole validation suite and prints a pass/fail summary.
- `tests/validate_noninteractive_package_ops.sh` keeps every first-party apt caller non-interactive.
- Mocked real-path coverage for swap (create, resize, swapoff failure, low disk, remove) and `install_deps.sh` (`--basic`/`--security`/`--dev` with stubbed apt/dpkg); `VPS_OS_TYPE` and `VPS_SKIP_ROOT_CHECK` test hooks for `install_deps.sh`.
- `VPS_SSHD_DIR` override for the system optimizer SSH baseline (dry-run test no longer depends on the host having `/etc/ssh/sshd_config`).
- Upgrade-hardening test now rejects `--no-check-certificate` / `curl -k` and plain-HTTP installer or archive downloads anywhere in first-party code.

### Changed
- All first-party scripts that call apt export `DEBIAN_FRONTEND=noninteractive` (a caller-provided value is kept), so debconf prompts can no longer hang `--yes` or headless runs; `ensure_command` does the same.
- `update_system.sh` apt upgrade / dist-upgrade pass `--force-confdef --force-confold`, keeping locally modified configuration files instead of prompting.
- `install_deps.sh` only adds the Docker CE repository when the selected packages include Docker, and only runs the NodeSource setup when they include Node.js/npm; `--basic`, `--monitor`, and `--security` no longer touch third-party repositories.
- Swap fstab handling matches the swap file path exactly and rewrites `/etc/fstab` in place, preserving unrelated entries.
- Maven/Gradle `/opt` symlinks use `ln -sfn` so re-runs replace the link instead of nesting a new one inside the old directory.

### Fixed
- Swap no longer deletes an active swapfile when `swapoff` fails (for example under memory pressure); it aborts instead.
- Oracle JDK downloads no longer disable TLS certificate verification.
- aaPanel installer download no longer disables TLS verification and uses HTTPS; BT Panel (`download.bt.cn`) and Redis source downloads use HTTPS.

## 1.1.8 - 2026-10-10

### Added
- `tests/validate_mocked_pkg_systemd.sh`: executes real (non-dry-run) BBR install/uninstall and Fail2ban `--yes` paths with succeeding package/systemd stubs and asserts call logs plus written configs.
- `fail2ban.sh --yes` for non-interactive install; `VPS_FAIL2BAN_JAIL_FILE` and `VPS_OS_TYPE` overrides for tests.
- `VPS_BBR_DROPIN` override so BBR drop-in writes are testable outside `/etc`.
- Go installer verifies `dl.google.com` `*.tar.gz.sha256` before extract (also when the archive came from a mirror).
- Node.js binary installer downloads from the versioned `nodejs.org/dist/<ver>/` path, verifies `SHASUMS256.txt`, and uses `mktemp` instead of a fixed `/tmp` working directory.
- `tests/validate_nodejs_installer_safety.sh`.

### Changed
- BBR writes through `${VPS_BBR_DROPIN:-/etc/sysctl.d/99-vps-bbr.conf}` instead of a hard-coded path only.

## 1.1.7 - 2026-10-10

### Added
- `scripts/system_tools/install_deps.sh`: `--dry-run` preview, `--yes`, `--monitor`/`--security` non-interactive modes, and `resolve_log_dir` logging (no longer writes under `/tmp` by default).
- `--skip-install` on auto-installing network and performance test scripts so missing tools are skipped instead of package-manager side effects.

### Changed
- Performance benchmarks (`cpu`/`memory`/`disk_io`/`network_throughput`) soft-fail package installs under `set -e` and continue with available tools.
- Network bandwidth / backhaul / quality tests accept `--skip-install` alongside their existing mode flags.
- Disk IO `--size` requires an integer 1–64; network throughput `--client` requires a present IPv4 or hostname.

### Fixed
- Performance test scripts no longer abort the whole run when `apt-get`/`yum`/`apk` install fails.

## 1.1.6 - 2026-10-09

### Added
- Proxy tools menu: S-UI (sing-box panel, `alireza0/s-ui`), mack-a v2ray-agent multi-protocol script, the official Hysteria2 server installer (`get.hy2.sh`), and the official Xray-core installer (`XTLS/Xray-install`, run with `install`). The two official installers only install the core and a systemd unit; configuration is left to the user.

### Changed
- Proxy tools menu is grouped as panels (3x-ui, S-UI, X-Panel) first, then one-click scripts, then official core installers. **Proxy menu numbers changed.**
- yonggekkk x-ui now downloads from the GitHub repository the author documents (`yonggekkk/x-ui-yg`) instead of the older GitLab copy.
- xeefei's panel entry is renamed X-Panel and uses its current repository URL (`xeefei/X-Panel`; the old `xeefei/3x-ui` path only redirected).

## 1.1.5 - 2026-10-09

### Added
- Service install menu: Coolify and Dokploy (self-hosted PaaS, official installers), Dockge (compose stack manager), and Nginx Proxy Manager (visual reverse proxy with certificates).
- Other tools menu: Beszel hub (lightweight monitoring, official installer).
- `scripts/other_tools/frp.sh`: first-party frpc/frps installer from official `fatedier/frp` releases with `frp_sha256_checksums.txt` verification, token auth enabled by default for frps, existing configs never overwritten, `frp verify` before start, and `--status`/`--dry-run`/`--uninstall`/non-interactive flags.

### Changed
- Reordered the service install, other tools, and community menus so commonly used entries come first and related items are grouped (web servers, databases, runtimes, panels, self-hosted platforms). **Menu numbers in these three submenus changed.**
- Moved entries whose upstream is archived or unmaintained since 2023 to the end and labelled them: FileBrowser, multi-line speedtest (`i-abc/Speedtest`), JCNF toolbox, BlueSkyXN toolbox. AMH moved to the end of the service menu.
- Uptime Kuma now installs the current `louislam/uptime-kuma:2` image (was `:1`).
- Docker-based entries (Portainer, Dockge, Nginx Proxy Manager, Uptime Kuma) check that Docker is installed first and point to the Docker installer if not.
- NextTrace entry points to its canonical `nxtrace/NTrace-core` repository.

### Fixed
- FRP menu entry downloaded a script that no longer exists (`funnyzak/frpc/.../frpc_linux_install.sh` returns 404); it now runs the first-party installer.

## 1.1.4 - 2026-10-09

### Added
- `--dry-run` for `optimize_system.sh`, `change_hostname.sh` (change and `--rollback`), `set_timezone.sh` (timezone, `--ntp`, `--sync`), and `update_system.sh`; previews run without root and write no logs, backups, or config.
- `tests/validate_dry_run_behavior.sh` now executes these system-tool previews with stubbed `systemctl`, `hostnamectl`, `timedatectl`, and package managers.

### Fixed
- `set_timezone.sh` rejected nothing but missing files, so input such as `../../../etc/passwd` could point `/etc/localtime` at an arbitrary file; timezone names are now restricted to zoneinfo path characters.
- `optimize_system.sh` SSH baseline now runs `sshd -t` after writing and restores the previous file instead of reloading SSH with an invalid config.
- `update_system.sh` treated `needs-restarting -r` exit codes backwards on yum/dnf, and answering "n" to the reboot prompt aborted the run under `set -e` before the report was written.
- Interactive menus in `optimize_system.sh`, `change_hostname.sh`, and `set_timezone.sh` no longer loop forever when stdin closes.
- The inline `read_input` fallback in `change_hostname.sh` and `set_timezone.sh` ignored the target variable name, so menu input was silently dropped when the shared library was unavailable.

## 1.1.3 - 2026-10-09

### Added
- `--help`, `--list`, `--dry-run`, `--yes`, and `--target` for `clean_service_residues.sh`, `clear_configuration_files.sh`, and `rollback_system_environment.sh`; plus `--wp-dir`/`--purge-data` and `--hostname` where relevant.
- `--status`, `--dry-run`, `--uninstall`, `--yes`, and `--server`/`--port`/`--secret`/`--tls` (or `NZ_CLIENT_SECRET`) for `nezha.sh`.
- `--help`, `--status`, and `--dry-run` for `scripts/service_install/docker.sh`.
- `tests/validate_dry_run_behavior.sh`: runs preview paths as non-root with stubbed `systemctl`, package managers, `rm`, `swapoff`, and downloads, and fails if any is invoked or a backup directory is created.

### Changed
- Uninstall helpers back up to `/var/backups/vps_scripts/` (override with `VPS_BACKUP_ROOT`) instead of the launcher's temporary runtime directory, which was deleted after each run.
- Batch ("全部") cleanup runs targets in-process instead of re-executing the script through piped answers.
- Service cleanup keeps `/var/lib/docker` and `/var/lib/mysql` unless `--purge-data` is given, no longer deletes `/var/www/html`, and refuses to remove protected system paths.
- Nezha agent now installs the current `nezhahq/agent` v1+ release with a `600` config file instead of passing the client secret on the command line, and the secret is no longer echoed after install.

### Fixed
- Uninstall helpers no longer abort midway under `set -e` when a service, package, or optional file is missing; packages are only removed if installed.
- Swap rollback now only disables and removes `/swapfile` and its fstab line, instead of `swapoff -a` and deleting every fstab line containing "swap".
- BBR rollback removes the project's `/etc/sysctl.d/99-vps-bbr.conf` drop-in; swap rollback removes the swappiness drop-in.
- Hostname rollback validates the hostname and replaces only whole-word matches in `/etc/hosts`.
- Restoring `sshd_config.bak` is validated with `sshd -t` and reverted if invalid before restarting SSH.
- Nezha installer downloaded a retired release asset (`naiba/nezha` `.tar.gz`); it now uses `nezhahq/agent` zip assets verified against upstream `checksums.txt`.

## 1.1.2 - 2026-10-09

### Added
- `init_script_dirs()`, `resolve_log_dir()`, and `run_soft()` helpers in `lib/common_functions.sh` for writable log/report paths and soft-fail diagnostic probes.
- `tests/validate_network_test_resilience.sh` regression coverage for Issue #2 network-test failures.
- `tests/validate_performance_test_resilience.sh` for performance_test log-dir soft-fail and other_tools status/dry-run flags.
- `tests/validate_category_resilience.sh` and `tests/validate_mocked_runtime_smoke.sh` for full-repo footgun scans and mocked helper behavior.
- `tests/validate_bootstrap_command.sh` to keep public one-line bootstrap commands synchronized.
- `--status` / `--dry-run` / `--help` non-interactive modes for `swap.sh` and `fail2ban.sh`; `--status` / `--install` / `--uninstall` for `bbr.sh`.
- `full_uninstall.sh --dry-run` and `ldnmp.sh --status` facade handoff to focused installers.

### Changed
- Standardized public bootstrap commands to the common one-line form: `curl -fsSL .../vps.sh -o /tmp/vps.sh && bash /tmp/vps.sh` (README, `vps.sh`, `vps_scripts.sh`).
- Network and performance test modules now fall back to a user-writable temp log directory when `/var/log/vps_scripts` is unavailable.
- System tools resolve log directories through `resolve_log_dir` instead of assuming `/var/log/vps_scripts` is always writable.
- Launcher `run_repo_script` reports Ctrl+C (exit 130) as cancellation instead of a generic module failure.
- Replaced the custom Docker repository and Compose installation flow with a safely downloaded and syntax-checked `get.docker.com` official installer.
- Kept third-party menu entries on their official project scripts while routing them through launcher confirmation, isolated temporary download, Bash syntax validation, and cleanup.

### Fixed
- Fixed Issue #2: network-test menu modules (backhaul, bandwidth, IP quality, network quality, streaming unlock) no longer exit with code 1 on unbound `$1`, single-node timeouts, or non-writable `/var/log` under `set -euo pipefail`.
- Fixed recursive backup failure in the isolated full-uninstall runtime and limited removal to verified first-party commands, launcher files, and logs.
- Propagated third-party command and script failures through the launcher, and added ARM architecture detection for Caddy and cloudflared downloads.
- Replaced predictable BT Panel helper scripts and CyberPanel option records under `/tmp` with heredoc execution or `mktemp`, and cleaned up the CyberPanel installer after execution failures.
- Prevented the BBR tool from overwriting `/etc/sysctl.conf`, made Swap configuration idempotent in `/etc/fstab`, and validated Fail2ban configuration before restarting the service.
- Repaired legacy cleanup batch actions so confirmation and menu input reach child invocations, excluded interactive WordPress and hostname actions from batch execution, and validated the WordPress deletion target.
- Hardened the Nezha agent installer with validated inputs, verified archive contents, systemd escaping, and unit-file verification.
- Replaced remaining first-party remote shell pipelines in LDNMP, dependency setup, Jenkins build tooling, and bandwidth testing; added upgrade-hardening regression coverage.
- Made shared confirmation and input helpers cancel cleanly on stdin EOF, and stopped hostname rollback from sourcing backup metadata as shell code.
- Made the LDNMP compatibility installer validate PHP versions and conflicting database selections, protect generated credentials, and require an explicit flag before creating a phpinfo demo site.
- Separated system-update confirmation from reboot behavior: automatic updates now require explicit `--reboot` before restarting the host.

## 1.1.1 - 2026-07-15

### Fixed
- Fixed the persistent-command startup gap from Issue #1 by creating the managed `vps` shortcut automatically on the first interactive root launch.

### Changed
- Added `VPS_AUTO_INSTALL_COMMAND=true` for non-interactive installation attempts and `VPS_AUTO_INSTALL_COMMAND=false` to disable automatic installation.
- Kept automatic installation idempotent and prevented it from overwriting an unrelated `/usr/local/bin/vps` command.

## 1.1.0 - 2026-07-15

### Added
- `die()` helper function in `lib/common_functions.sh` to consolidate `print_error; exit 1` patterns.
- `scripts/service_install/wppanel.sh` first-party wrapper for WP Panel (replaces inline `run_remote_command`).
- `tests/validate_service_install_strict_mode.sh` to enforce strict-mode coverage across all service installers.
- `.github/workflows/shellcheck.yml` GitHub Actions CI: bash -n syntax check, shellcheck lint, strict-mode test.
- `scripts/other_tools/modern_cli.sh` for btop, ripgrep, fd, bat, fzf, jq, ncdu, and restic using distribution repositories.
- `tests/validate_modern_cli_tools.sh`, `tests/validate_launcher_privacy.sh`, and `tests/validate_release_metadata.sh` safety boundaries.
- Caddy, Portainer, Komari, acme.sh, tmux, oh-my-zsh, Uptime Kuma, Tailscale, FRP, cloudflared, FileBrowser, and additional community diagnostics to launcher menus.

### Changed
- Added `set -euo pipefail` to all 8 remaining service_install scripts (1panel, aapanel, amh, btpanel, cyberpanel, jenkins, ruby, rust).
- Added `set -euo pipefail` to all 5 network_test scripts (backhaul_route_test, bandwidth_test, ip_quality_test, network_quality_test, streaming_unlock_test).
- Added `set -euo pipefail` to all 4 performance_test scripts (cpu_benchmark, disk_io_benchmark, memory_benchmark, network_throughput_test).
- Replaced predictable `/tmp` paths with `mktemp -d` across all network_test and performance_test scripts.
- Replaced `curl | sh` / `curl | bash` process-substitution patterns with download-to-tempfile-then-execute in cyberpanel.sh, rust.sh, ruby.sh.
- Made ShellCheck error findings fail CI instead of being swallowed by `|| true`.
- Removed the launcher's implicit usage-counter request and its startup latency/privacy cost.
- Updated project and launcher UI metadata to `1.1.0`.
- Made the full validation suite gate CI for release-related scripts and documents.

### Fixed
- cyberpanel.sh: Fixed `TOTAL_MEM` unbound variable in `prepare_system()`, fixed `PKG_MANAGER` unbound when `prepare_system()` called directly, quoted `$service` and `$port` in loops.
- jenkins.sh: Quoted all `$JENKINS_USER` in `chown` calls (5 occurrences), quoted `$VER` in `detect_system()`, added error handling to wget/install operations, fixed predictable log file path.
- amh.sh: Removed duplicate `set -e`, replaced predictable temp dir with `mktemp -d`, guarded cleanup against unset `TEMP_DIR`.
- 1panel.sh: Replaced predictable temp dir with `mktemp -d`, guarded cleanup against unset `TEMP_DIR`.
- aapanel.sh: Replaced unsafe `curl -O`/`ls install*.sh` download pattern with explicit temp file.
- btpanel.sh: Replaced unsafe `wget -O install.sh` download pattern with explicit temp file.
- rust.sh: Fixed `.zshrc` append when file doesn't exist, guarded all `cargo install` calls against `set -e`, replaced `curl | sh` for wasm-pack and rustup.
- ruby.sh: Guarded `gem sources` and `bundle config` against `set -e`, replaced `curl | bash` for RVM, guarded GPG keyserver import.
- postgresql.sh: Moved WAL archive directory from `${DATA_DIR}/archive` to `/var/lib/postgresql/archive` to prevent single-disk-failure data loss.
- Repaired `validate_update_scripts_legacy.sh` after the obsolete directory was removed.

## 1.0.0 - 2026-06-12

### Added
- Modular `vps.sh` launcher with system, network, performance, service, community, proxy, utility, and uninstall menus.
- First-party module loading with local-repository support, isolated temporary runtime directories, syntax validation, and download fallbacks.
- Responsive terminal UI with centered headings, CJK-aware alignment, compact narrow-screen rows, and UTF-8 locale fallback.
- Shared UI, logging, configuration, input, download, service, and cleanup helpers.
- System health and security audit tools.
- Persistent `vps` command installation and removal.
- Legacy-only `vps_scripts.sh` compatibility handoff.
- 30 repository validation scripts covering launchers, assets, UI, syntax, runtime layout, input contracts, and installer safety.

### Changed
- Standardized project, launcher UI, and project-owned module versions at `1.0.0`.
- Standardized system-tool output and hardened core service installers.
- Updated README, development guidance, release checklist, task tracking, progress, and review documentation for the initial stable baseline.

### Fixed
- Corrected launcher paths that referenced missing modules.
- Added confirmation and syntax checks before third-party script execution.
- Fixed non-interactive menu EOF handling and terminal clearing behavior.
- Fixed mixed Chinese/ASCII alignment, narrow-terminal overflow, malformed terminal width handling, and `LC_ALL=C` display-width behavior.
- Hardened temporary-file cleanup, quoting, input validation, package-manager handling, and strict-mode edge cases across maintained scripts.

## Optimization notes - 2026-07-28

### Fixed
- Hardened generated temporary files and execution hints across launchers, panel installers, Kubernetes setup, and WordPress cleanup paths.
- Added safer deletion boundaries to uninstall scripts by using `rm --`, quoted variables, and directory-scoped cleanup helpers instead of direct glob deletion.
- Tightened recursive ownership and permission operations in selected service installers with explicit option terminators and quoted path arguments.

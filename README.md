# OwO Workshop Homebrew Tap

Official Apple Silicon (`arm64`) Homebrew tap for **The OwO Line** (`OwO-Workshop`).

Every Formula and Cask in this tap follows the non-negotiable guarantees in [`.owo-spec/CHARTER.md`](.owo-spec/CHARTER.md):

- **One-CLI `$PATH` boundary (`bin/owo` only):** Only `Formula/owo.rb` links `bin/owo` onto `$PATH`. Every product daemon and helper (`owod`, `owo-fetch`, `owo-hw-broker`, `owo-printd`, `owo-maker`, `owo-roomd`, `owo-monitor`, `owo-harness-init`, `owo-statusline`) is staged off `$PATH` in `libexec/` and invoked through `owo <service> <action>`, `owo ui <surface>`, `owo mcp`, `owo daemon`, and `owo update`. Casks never declare top-level `binary` stanzas.
- **Mandatory Shared Runtime Core + zero forced sibling installs:** Under the Mandatory Shared Runtime Core Rule, every OwO product Formula (`depends_on "owo-workshop/owo/owo"`) and Cask (`depends_on formula: "owo-workshop/owo/owo"`) depends on the lightweight `owo` runtime core (`Formula/owo.rb`) so `owo ui <surface>`, `owo config`, `owo mcp`, and Micro-Approval Cards always work out of the box, while every other OwO product stays 100% à-la-carte with zero forced sibling installs.
- **Apple Silicon M-series (`arm64`) only:** Every Formula and Cask explicitly declares `depends_on arch: :arm64` (`aarch64-apple-darwin`). Intel (`x86_64`) and universal fat binaries are out of scope.
- **Zero-network runtime:** Installed OwO binaries and core `.app` bundles initiate zero telemetry, zero update checks, and zero background network connections (`owo-printd` is strictly LAN-only RFC 1918; `owo-roomd` binds zero idle ports and uses user-initiated direct P2P with zero cloud relay).
- **Zero silent mutation & opt-in socket activation:** Installing or upgrading never modifies `~/.claude`, `~/.codex`, `~/.gemini`, `~/.zshrc`, `$OWO_HOME`, or `~/Library/LaunchAgents`. Daemon formulas stage canonical socket-activated `launchd` plist templates under `pkgshare/launchd/*.plist.tmpl` (0% idle CPU/RAM, `KeepAlive=false`, `RunAtLoad=false`, `SockPathMode=384`) activated explicitly via `owo daemon install` — never via Homebrew `service do`, because Homebrew's `service do` DSL does not support `AF_UNIX` `SockPathName` / `SockPathMode=384`.
- **Clean removal:** Every Cask defines complete `uninstall` and `zap trash:` stanzas (never `sha256 :no_check`).

---

## Quick Start

```bash
brew tap OwO-Workshop/owo
```

Pick only the tools you want:

```bash
# Live Formulae (prebuilt Apple Silicon arm64; only `owo` links into PATH)
brew install OwO-Workshop/owo/owo            # Unified CLI (`owo`), `owo ui`, `owo mcp`, `owo daemon`, `owo update` + libexec daemons/helpers (`owod`, `owo-hw-broker`, `owo-fetch`)
brew install OwO-Workshop/owo/owo-monitor    # Native Apple Silicon Rust TUI (`libexec/owo-monitor`, invoked via `owo monitor`)
brew install OwO-Workshop/owo/owo-statusline # Stdlib Python agent status line (`libexec/owo-statusline`)
brew install OwO-Workshop/owo/owo-harness    # Read-only staged rules/skills in `pkgshare` + opt-in `libexec/owo-harness-init`
brew install OwO-Workshop/owo/owo-print      # LAN-only 3D printer daemon (`libexec/owo-printd`, invoked via `owo print` / `owo ui print` / `owo mcp --service print`)
brew install OwO-Workshop/owo/owo-maker      # Local-only CAD/ECAD/Blender/DFM daemon (`libexec/owo-maker`, invoked via `owo maker` / `owo ui maker` / `owo mcp --service maker`)
brew install OwO-Workshop/owo/owo-room       # Zero-cloud direct P2P WebRTC room daemon (`libexec/owo-roomd`, invoked via `owo room` / `owo ui room` / `owo mcp --service room`)

# GUI Apps — Casks activate automatically once signed, notarized arm64 .dmg releases cut
# brew install --cask OwO-Workshop/owo/owo-mux
# brew install --cask OwO-Workshop/owo/owo-speak
# brew install --cask OwO-Workshop/owo/owo-macros
```

Or install one of the **3 Persona Suite meta-formulae** (`owo-suite-dev`, `owo-suite-maker`, `owo-suite-hardware`), which bundle each persona's live formula dependencies and print explicit `owo mcp --profile` + companion Cask instructions in `caveats`:

```bash
brew install OwO-Workshop/owo/owo-suite-dev      # OwO Dev suite (owo, owo-harness, owo-monitor + Dev Cask caveats)
brew install OwO-Workshop/owo/owo-suite-maker    # OwO Maker suite (owo, owo-maker, owo-print + Figma MCP caveats)
brew install OwO-Workshop/owo/owo-suite-hardware # OwO Hardware suite (owo / owo ui hardware / owo-hw-broker)
```

Common unified CLI commands after install:

```bash
owo status                   # Inspect installed OwO components and daemon health
owo <service> <action>       # Dispatch service commands (e.g. `owo print status`, `owo maker doctor`, `owo monitor`)
owo ui <surface>             # Open a local WebView surface (`config`, `harness`, `print`, `maker`, `room`, `hardware`, `macros`, `mux`, `speak`)
owo mcp --profile dev        # Unified stdio MCP gateway (replaces standalone MCP binaries)
owo daemon install           # Opt in to socket-activated launchd agents (0% idle CPU/RAM)
owo update                   # Coordinated update workflow via `owod` / Homebrew
```

---

## Persona Suites

| Persona Suite | Formula Token | Live Formula Dependencies | MCP Profile | Companion Casks / Staged Notes |
|---|---|---|---|---|
| **OwO Dev** | `owo-suite-dev` | `owo`, `owo-harness`, `owo-monitor` | `owo mcp --profile dev` | Homebrew formulae cannot depend on Casks; install `owo-mux`, `owo-speak`, and `owo-macros` Casks explicitly via `brew install --cask` once signed `.dmg` releases ship (printed in `caveats`) |
| **OwO Maker** | `owo-suite-maker` | `owo`, `owo-maker`, `owo-print` | `owo mcp --profile maker` | Pair alongside the official Figma MCP directly (no wrapper) |
| **OwO Hardware** | `owo-suite-hardware` | `owo` | `owo mcp --profile hardware` | OwO Terminal (`ESP32-S3`) and OwO Pad (`RP2040`) host tooling (`owo ui hardware`, `libexec/owo-hw-broker`) is hosted by `owo`, with static web fallback in `OwO-Workshop/owo-hardware` (`host/web/`) |

---

## Product Matrix

| Token | Kind | Status | Source Repository | Runtime Network | Layout & Notes |
|---|---|---|---|---|---|
| `owo` | Formula | **Live** | [`OwO-Workshop/owo-control`](https://github.com/OwO-Workshop/owo-control) | None | Single `$PATH` binary (`bin/owo`); stages `libexec/{owod,owo-hw-broker,owo-fetch}` and `pkgshare/launchd/dev.constdecimalserrno.{owod,owo-hw-broker}.plist.tmpl` |
| `owo-monitor` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Prebuilt `arm64` Rust TUI staged off `$PATH` at `libexec/owo-monitor` (invoked via `owo monitor`) |
| `owo-statusline` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Stdlib Python agent status line staged off `$PATH` at `libexec/owo-statusline` (wire harness hooks directly to `$(brew --prefix owo-statusline)/libexec/owo-statusline`) |
| `owo-harness` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Stages harness read-only in `pkgshare/` + opt-in initializer off `$PATH` at `libexec/owo-harness-init` (`0700`, `--dry-run`) |
| `owo-print` | Formula | **Live** | [`OwO-Workshop/owo-print`](https://github.com/OwO-Workshop/owo-print) | LAN-only (RFC 1918) | Prebuilt `arm64` daemon at `libexec/owo-printd` + `pkgshare/launchd/dev.constdecimalserrno.owo-printd.plist.tmpl` (invoked via `owo print`, `owo ui print`, `owo mcp --service print`) |
| `owo-maker` | Formula | **Live** | [`OwO-Workshop/owo-maker`](https://github.com/OwO-Workshop/owo-maker) | None | Prebuilt `arm64` local-only CAD/ECAD/Blender/DFM daemon at `libexec/owo-maker` + `pkgshare/launchd/dev.constdecimalserrno.owo-maker.plist.tmpl` (invoked via `owo maker`, `owo ui maker`, `owo mcp --service maker`) |
| `owo-room` | Formula | **Live** | [`OwO-Workshop/owo-room`](https://github.com/OwO-Workshop/owo-room) | None at idle (user-initiated P2P; zero cloud relay) | Prebuilt `arm64` daemon at `libexec/owo-roomd` + `pkgshare/launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl` + `share/owo/ui/room` (invoked via `owo room`, `owo ui room`, `owo mcp --service room`) |
| `owo-mux` | Cask | Staged template | [`OwO-Workshop/owo-mux`](https://github.com/OwO-Workshop/owo-mux) | None (PTY children only) | Activates on first Developer-ID-signed, notarized `arm64` `.dmg` (`Casks/templates/owo-mux.rb.tmpl`; no top-level `binary` stanza) |
| `owo-speak` | Cask | Staged template | [`OwO-Workshop/owo-speak`](https://github.com/OwO-Workshop/owo-speak) | None (sandboxed XPC) | Activates on first signed `arm64` `.dmg`; macOS 15+ (`Casks/templates/owo-speak.rb.tmpl`; no top-level `binary` stanza) |
| `owo-macros` | Cask | Staged template | [`OwO-Workshop/owo-macros`](https://github.com/OwO-Workshop/owo-macros) | None | Headless `OwO Macros.app` daemon; activates on first signed `arm64` `.dmg` (`Casks/templates/owo-macros.rb.tmpl`; no top-level `binary` stanza) |

> **Why are unreleased Casks in `Casks/templates/*.rb.tmpl`?**
> Homebrew discovers every `*.rb` file recursively under `Formula/` and `Casks/`. Keeping unreleased Casks as `.rb.tmpl` templates ensures `brew tap OwO-Workshop/owo` never breaks on placeholder digests (and CI renders and audits every Cask template on every push).

### Retired Legacy Formulas & Migration

The following legacy formulas/templates were retired under the One-CLI architecture (`scripts/audit-tap.sh` fails closed if standalone MCP formulas are reintroduced):

| Retired Token | Replacement |
|---|---|
| `owo-mcp` (template) | Bundled in `Formula/owo.rb` as `owo mcp` (`owo mcp --profile <dev\|maker\|hardware>`) |
| `owo-cad-mcp` | Routed through `owo mcp --service maker` (backed by `Formula/owo-maker.rb`) |
| `control-panel` (formula) | Superseded by `owo ui config` / `owo ui harness` (hosted by `Formula/owo.rb`) |
| `owo-macros` (legacy shell formula) | Superseded by `brew install --cask OwO-Workshop/owo/owo-macros` (`OwO Macros.app`) + `owo ui macros` |

---

## Socket-Activated `launchd` Daemons

Daemon formulas (`owo`, `owo-print`, `owo-maker`, `owo-room`) stage canonical plist templates under `$(brew --prefix <formula>)/share/<formula>/launchd/*.plist.tmpl`:

- `dev.constdecimalserrno.owod.plist.tmpl` (`owo`)
- `dev.constdecimalserrno.owo-hw-broker.plist.tmpl` (`owo`)
- `dev.constdecimalserrno.owo-printd.plist.tmpl` (`owo-print`)
- `dev.constdecimalserrno.owo-maker.plist.tmpl` (`owo-maker`)
- `dev.constdecimalserrno.owo-roomd.plist.tmpl` (`owo-room`)

Each template enforces `KeepAlive = false`, `RunAtLoad = false`, `SockPathMode = 384` (decimal `0o600`), and `ProgramArguments[0]` under `opt_libexec/`. Install or remove them explicitly via `owo daemon install` / `owo daemon uninstall` (Homebrew `service do` is intentionally unused because it cannot express `AF_UNIX` `SockPathName` / `SockPathMode=384`).

---

## Activating or Bumping a Cask Release

When a product repository tags and publishes a signed, notarized `arm64` `.dmg` with its verified SHA-256 digest, activate (or bump) its Cask in one atomic step:

```bash
# Preview first without modifying disk
./scripts/bump-cask.sh --cask owo-mux --version 0.1.0 --sha256 <64-hex-sha256> --dry-run

# Activate Casks/owo-mux.rb (or bump in place if already live)
./scripts/bump-cask.sh --cask owo-mux --version 0.1.0 --sha256 <64-hex-sha256>
```

`scripts/bump-cask.sh` fails closed unless:
- `--cask` is valid kebab-case and has a live Cask or template
- `--version` is strict semver without a leading `v`
- `--sha256` is 64 lowercase hex characters (never `:no_check`)
- The rendered Cask passes `ruby -c`, declares `depends_on arch: :arm64` and `depends_on formula: "owo-workshop/owo/owo"`, has zero forced sibling `owo-*` dependencies, has zero `preflight`/`postflight`/`uninstall_preflight`/`uninstall_postflight` hooks (either `do` or `{` blocks), declares no top-level `binary` stanza, never mutates `.app/Contents/Resources/`, and defines both `uninstall` and `zap trash:`.

---

## Clean Uninstall & Zap

```bash
# Unload opt-in launchd agents first if you enabled them
owo daemon uninstall

# Remove a Formula
brew uninstall owo-monitor

# Remove a Cask (app bundle)
brew uninstall --cask owo-mux

# Remove a Cask plus its local app support, caches, preferences, and config files
brew uninstall --cask --zap owo-mux
```

For `owo-speak`, encrypted transcripts use a device-only macOS Keychain key (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`); run `owo uninstall owo-speak --purge-data` (or delete the OwO Speak Keychain item first before running `brew uninstall --cask --zap owo-speak`) for `SecItemDelete`-first crypto-shredding.

---

## Sync Checklist for Local Builds & `owod`

Maintainer scripts outside this tap that build, stage, or update OwO binaries locally must stay aligned with the One-CLI + `libexec/` + `pkgshare/launchd/` layout:

- **Single `$PATH` binary:** Only `owo` should be installed/linked onto `$PATH` (`$HOME/.local/bin/owo` or `$(brew --prefix)/bin/owo`). Stop linking standalone per-product binaries (`owo-printd`, `owo-maker`, `owo-hw-broker`, `owo-fetch`, `owo-mux`, `owo-speak`) onto `$PATH`.
- **Stage daemons & helpers in `libexec/`:** Place `owod`, `owo-hw-broker`, `owo-fetch`, `owo-printd`, `owo-maker`, `owo-roomd`, `owo-monitor`, `owo-harness-init`, and `owo-statusline` in `libexec/` (e.g. `$(brew --prefix <formula>)/libexec/<bin>`) rather than `bin/`.
- **Include `owod` in `owo-control` builds:** Build and stage `owod` alongside `owo`, `owo-hw-broker`, and `owo-fetch` in `owo-control`, and resolve `pkgshare/launchd/*.plist.tmpl` templates via `owo daemon install`.
- **Update orchestrator paths (`owod` / `owo update`):** Discover installed formulas via `$(brew --prefix <formula>)/libexec/` and `$(brew --prefix <formula>)/share/<formula>/launchd/` rather than `bin/` or `brew services`.

---

## Local Verification & CI Invariants

CI runs on Apple Silicon (`macos-15`) and enforces:
1. `.owo-spec/` zero-drift check via `OwO-Workshop/.github/.github/workflows/check-owo-spec.yml@main`
2. `shellcheck scripts/*.sh`
3. Tap script TDD unit tests (`scripts/test-audit-tap.sh`, `scripts/test-bump-cask.sh`, `scripts/test-bump-formula.sh`, `scripts/test-verify-release-artifact.sh`)
4. Tap security, One-CLI, `launchd`, and privacy audit (`scripts/audit-tap.sh`): `bash -n`, `ruby -c`, `depends_on arch: :arm64`, Mandatory Shared Runtime Core (`depends_on "owo"` / `depends_on formula: "owo-workshop/owo/owo"`) with zero forced sibling `owo-*` deps (allowlisting only the 3 Persona Suite meta-formulae), One-CLI `$PATH` policy (`bin/owo` only; zero `bin/` installs in other formulae; zero Cask `binary` stanzas), retired standalone MCP rejection (`owo-mcp`, `owo-cad-mcp`), `plutil -lint` + socket-activated `launchd` policy (`KeepAlive=false`, `RunAtLoad=false`, `SockPathMode=384`, `opt_libexec/`), zero `preflight`/`postflight` or agent-home mutations, verbatim governance files, and `ADR-0002` privacy leak gate (`0` hits)
5. `brew style` and `brew audit --tap owo-workshop/owo` plus `brew style` on all rendered Cask templates
6. End-to-end `brew install` + `brew test` + `brew uninstall` smoke check on `owo-harness`

Run locally:

```bash
shellcheck scripts/*.sh
/bin/bash scripts/test-audit-tap.sh
/bin/bash scripts/test-bump-cask.sh
/bin/bash scripts/test-bump-formula.sh
/bin/bash scripts/test-verify-release-artifact.sh
/bin/bash scripts/audit-tap.sh
```

---

## Governance & License

- **License:** [MIT](LICENSE)
- **Contributing (No CLA, Inbound = Outbound):** [CONTRIBUTING.md](CONTRIBUTING.md)
- **Security Policy:** [SECURITY.md](SECURITY.md)
- **Trademark Policy:** [TRADEMARK.md](TRADEMARK.md)

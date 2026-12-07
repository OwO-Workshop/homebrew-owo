# OwO Workshop Homebrew Tap

Official Apple Silicon (`arm64`) Homebrew tap for **The OwO Line** (`OwO-Workshop`).

Every Formula and Cask in this tap follows the non-negotiable guarantees in [`.owo-spec/CHARTER.md`](.owo-spec/CHARTER.md):

- **Mandatory Shared Runtime Core + zero forced sibling installs:** Under the Mandatory Shared Runtime Core Rule, every OwO product Formula (`depends_on "owo-workshop/owo/owo"`) and Cask (`depends_on formula: "owo-workshop/owo/owo"`) depends on the lightweight `owo` runtime core (`Formula/owo.rb`) so `owo ui <product>`, `owo config`, `owo mcp`, and Micro-Approval Cards always work out of the box, while every other OwO product stays 100% à-la-carte with zero forced sibling installs.
- **Apple Silicon M-series (`arm64`) only:** Every Formula and Cask explicitly declares `depends_on arch: :arm64` (`aarch64-apple-darwin`). Intel (`x86_64`) and universal fat binaries are out of scope.
- **Zero-network runtime:** Installed OwO binaries and core `.app` bundles initiate zero telemetry, zero update checks, and zero background network connections.
- **Zero silent mutation:** Installing or upgrading never modifies `~/.claude`, `~/.codex`, `~/.gemini`, `~/.zshrc`, or `$OWO_HOME`. Any workspace setup requires an explicit user-run command (e.g. `owo-harness-init`).
- **Clean removal:** Every Cask defines complete `uninstall` and `zap trash:` stanzas (never `sha256 :no_check`).

---

## Quick Start

```bash
brew tap OwO-Workshop/owo
```

Pick only the tools you want:

```bash
# Live today (builds / stages from verified source archives)
brew install OwO-Workshop/owo/owo            # Apple Silicon CLI (owo), local WebView UI (owo ui), MCP gateway, owo-hw-broker & owo-fetch
brew install OwO-Workshop/owo/owo-monitor    # Native Apple Silicon Rust TUI (prebuilt, no Rust needed)
brew install OwO-Workshop/owo/owo-statusline # Agent status line (owo-statusline)
brew install OwO-Workshop/owo/control-panel  # Local control panel (prebuilt)
brew install OwO-Workshop/owo/owo-macros     # Hotkey launcher macros
brew install OwO-Workshop/owo/owo-harness    # Read-only staged rules/skills + opt-in owo-harness-init
brew install OwO-Workshop/owo/owo-print      # LAN-only Apple Silicon 3D printer CLI (owo-print), daemon (owo-printd) & MCP bridge

# Activates once upstream standalone crates cut tagged releases
# brew install OwO-Workshop/owo/owo-mcp
# brew install OwO-Workshop/owo/owo-maker

# Activates automatically once first signed arm64 .dmg releases cut
# brew install --cask OwO-Workshop/owo/owo-mux
# brew install --cask OwO-Workshop/owo/owo-speak
# brew install --cask OwO-Workshop/owo/owo-macros
```

Or install one of the **3 Persona Suite meta-formulae** (`owo-suite-dev`, `owo-suite-maker`, `owo-suite-hardware`), which bundle each persona's live formula dependencies and print explicit `owo mcp --profile` + companion Cask instructions in `caveats`:

```bash
brew install OwO-Workshop/owo/owo-suite-dev      # OwO Dev suite (owo, owo-harness, owo-monitor + Dev Cask caveats)
brew install OwO-Workshop/owo/owo-suite-maker    # OwO Maker suite (owo, owo-print + staged owo-maker & Figma MCP caveats)
brew install OwO-Workshop/owo/owo-suite-hardware # OwO Hardware suite (owo / owo ui hardware / owo-hw-broker)
```

---

## Persona Suites

| Persona Suite | Formula Token | Live Formula Dependencies | MCP Profile | Companion Casks / Staged Notes |
|---|---|---|---|---|
| **OwO Dev** | `owo-suite-dev` | `owo`, `owo-harness`, `owo-monitor` | `owo mcp --profile dev` | Homebrew formulae cannot depend on Casks; install `owo-mux`, `owo-speak`, and `owo-macros` Casks explicitly via `brew install --cask` once signed `.dmg` releases ship (printed in `caveats`) |
| **OwO Maker** | `owo-suite-maker` | `owo`, `owo-print` | `owo mcp --profile maker` | `owo-maker` is staged at `Formula/templates/owo-maker.rb.tmpl` and joins as a direct dependency once tagged; pair alongside the official Figma MCP directly (no wrapper) |
| **OwO Hardware** | `owo-suite-hardware` | `owo` | `owo mcp --profile hardware` | OwO Terminal (`ESP32-S3`) and OwO Pad (`RP2040`) host tooling (`owo ui hardware`, `owo-hw-broker`) is hosted by `owo`, with static web fallback in `OwO-Workshop/owo-hardware` (`host/web/`) |

---

## Product Matrix

| Token | Kind | Status | Source Repository | Runtime Network | Notes |
|---|---|---|---|---|---|
| `owo` | Formula | **Live** | [`OwO-Workshop/owo-control`](https://github.com/OwO-Workshop/owo-control) | None | Native `arm64` control-plane bundle: `owo` CLI / `owo ui` / `owo mcp`, `owo-hw-broker`, and `owo-fetch` (`-C target-cpu=apple-m1`) |
| `owo-monitor` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Prebuilt `arm64` Rust TUI from the `companions-v0.2.0` release (no Rust toolchain) |
| `owo-statusline` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Stdlib Python agent status line (`owo-statusline`); split out of `owo-monitor` in 0.2.0 |
| `control-panel` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None (loopback only) | Prebuilt `arm64` local control panel from the `companions-v0.2.0` release |
| `owo-macros` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Hotkey launcher macros (`new-chat`, `new-ticket`) from the `companions-v0.2.0` release |
| `owo-harness` | Formula | **Live** | [`OwO-Workshop/owo-harness`](https://github.com/OwO-Workshop/owo-harness) | None | Stages harness read-only in `pkgshare` + opt-in `owo-harness-init` (`0700`, `--dry-run`) |
| `owo-print` | Formula | **Live** | [`OwO-Workshop/owo-print`](https://github.com/OwO-Workshop/owo-print) | LAN-only (RFC 1918) | Native `arm64` 3D printer CLI (`owo-print`), daemon (`owo-printd`), MCP bridge, and `owo ui print` (`-C target-cpu=apple-m1`) |
| `owo-mcp` | Formula | Staged template | [`OwO-Workshop/owo-control`](https://github.com/OwO-Workshop/owo-control) | None | Standalone `arm64` Rust MCP stdio router (`crates/owo-mcp`, `-C target-cpu=apple-m1`); activates when `crates/owo-mcp` is tagged (`Formula/templates/owo-mcp.rb.tmpl`) |
| `owo-maker` | Formula | Staged template | [`OwO-Workshop/owo-maker`](https://github.com/OwO-Workshop/owo-maker) | None | Local-only `arm64` CAD/ECAD/Blender/DFM CLI & MCP (`crates/owo-maker-cli`, `-C target-cpu=apple-m1`); activates on first tagged release (`Formula/templates/owo-maker.rb.tmpl`) |
| `owo-mux` | Cask | Staged template | [`OwO-Workshop/owo-mux`](https://github.com/OwO-Workshop/owo-mux) | None (PTY children only) | Activates on first Developer-ID-signed, notarized `arm64` `.dmg` (`Casks/templates/owo-mux.rb.tmpl`) |
| `owo-speak` | Cask | Staged template | [`OwO-Workshop/owo-speak`](https://github.com/OwO-Workshop/owo-speak) | None (sandboxed XPC) | Activates on first signed `arm64` `.dmg`; macOS 15+ (`Casks/templates/owo-speak.rb.tmpl`) |
| `owo-macros` | Cask | Staged template | [`OwO-Workshop/owo-macros`](https://github.com/OwO-Workshop/owo-macros) | None | Headless `OwO Macros.app` daemon; activates on first signed `arm64` `.dmg` (`Casks/templates/owo-macros.rb.tmpl`) |

> **Why are unreleased Formulae and Casks in `Formula/templates/*.rb.tmpl` and `Casks/templates/*.rb.tmpl`?**
> Homebrew discovers every `*.rb` file recursively under `Formula/` and `Casks/`. Keeping unreleased Formulae and Casks as `.rb.tmpl` templates ensures `brew tap OwO-Workshop/owo` never breaks on placeholder digests (and CI renders and audits every Cask template on every push).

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
- The rendered Cask passes `ruby -c`, declares `depends_on arch: :arm64` and `depends_on formula: "owo-workshop/owo/owo"`, has zero forced sibling `owo-*` dependencies, has zero `preflight`/`postflight` hooks, and defines both `uninstall` and `zap trash:`.

---

## Clean Uninstall & Zap

```bash
# Remove a Formula
brew uninstall owo-monitor

# Remove a Cask (app bundle + CLI symlink)
brew uninstall --cask owo-mux

# Remove a Cask plus its local app support, caches, preferences, and config files
brew uninstall --cask --zap owo-mux
```

For `owo-speak`, encrypted transcripts use a device-only macOS Keychain key (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`); delete the Keychain item first (or run `owo-speak shred` once available) for crypto-shredding before zapping disk state.

---

## Local Verification & CI Invariants

CI runs on Apple Silicon (`macos-15`) and enforces:
1. `.owo-spec/` zero-drift check via `OwO-Workshop/.github/.github/workflows/check-owo-spec.yml@main`
2. Unit tests for `scripts/bump-cask.sh` (`scripts/test-bump-cask.sh`)
3. Tap security & policy audit (`scripts/audit-tap.sh`): `ruby -c`, `depends_on arch: :arm64`, Mandatory Shared Runtime Core (`depends_on "owo"` / `depends_on formula: "owo-workshop/owo/owo"`) with zero forced sibling `owo-*` deps on individual formulae/casks (allowlisting only the 3 Persona Suite meta-formulae), zero `postflight` / agent-home mutations, verbatim governance files, and `ADR-0002` privacy leak gate (`0` hits)
4. `brew style` and `brew audit` on the tap plus `brew style` on all rendered Cask templates
5. End-to-end `brew install` + `brew test` smoke check on `owo-harness`

Run locally:

```bash
./scripts/test-bump-cask.sh
./scripts/audit-tap.sh
```

---

## Governance & License

- **License:** [MIT](LICENSE)
- **Contributing (No CLA, Inbound = Outbound):** [CONTRIBUTING.md](CONTRIBUTING.md)
- **Security Policy:** [SECURITY.md](SECURITY.md)
- **Trademark Policy:** [TRADEMARK.md](TRADEMARK.md)

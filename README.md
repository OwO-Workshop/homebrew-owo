# homebrew-owo

Official Homebrew tap for **The OwO Line** (`OwO-Workshop/owo`) on Apple Silicon macOS.

## Requirements

- **Hardware:** Apple Silicon (`aarch64-apple-darwin` / `arm64`)
- **OS:** macOS Sequoia (15) or newer
- **Package manager:** Homebrew (`brew`)

## Check availability before installing

**The v2.0.0 packages are pending publication.** Adding this tap registers the definitions. Downloads return 404 until the signed archives appear in [Releases](https://github.com/OwO-Workshop/homebrew-owo/releases). Check the release page or use GitHub CLI.

```bash
gh release view v2.0.0 --repo OwO-Workshop/homebrew-owo --json assets --jq '.assets[].name'
```

Wait for the Core and Buddy tarballs, the Mux, Buddy, Speak, Macros and Print ZIPs, and `SHA256SUMS.txt`. If the tag is missing or any of those files are absent, stop here. Maintainers must [verify and pin the candidate](#pinning-a-release-candidate) before publishing.

## Install after publication

Run each code block separately. The tap command takes only the tap name. If combining commands on one line, join them with `&&` so the shell runs each step only after the previous step succeeds.

```bash
brew tap OwO-Workshop/owo
```

### 1. Boring-by-Default Core (`owo-core`)

Installs the 100% Boring control plane and core daemons (`owo`, `owod`, `owo-ptyd`, `owo-authd` and its `libexec/owo-auth-probe` refresh helper, `owo-hw-broker`, `owo-stats`, `owo-ssh-bridge`) with zero Fun assets and zero companion daemon:

```bash
brew install owo-core && owo activate --from-homebrew && owo doctor --fix && owo daemon install
```

State lives under `~/.owo/` (mode `0700`) with `0600` SQLite databases, sockets (`owod.sock`), and keys.

### 2. Desktop Apps (Casks)

Install the native Apple Silicon desktop apps:

```bash
brew install --cask owo-mux owo-speak owo-macros owo-print
```

| Cask | App | Source Repository |
| --- | --- | --- |
| `owo-mux` | `OwO Mux.app` — 120Hz terminal multiplexer & control-plane shell | [`OwO-Workshop/owo-core`](https://github.com/OwO-Workshop/owo-core) |
| `owo-buddy` | `OwO Buddy.app` — optional Fun companion menu-bar & Studio app | [`OwO-Workshop/owo-core`](https://github.com/OwO-Workshop/owo-core) |
| `owo-speak` | `OwO Speak.app` — local voice dictation & meeting transcription | [`OwO-Workshop/owo-core`](https://github.com/OwO-Workshop/owo-core) (`swift/owo-speak`) |
| `owo-macros` | `OwO Macros.app` — global hotkey & hardware input macro router | [`OwO-Workshop/owo-core`](https://github.com/OwO-Workshop/owo-core) (`swift/owo-macros`) |
| `owo-print` | `OwO Print.app` — LAN-only Bambu Lab H2C 3D printer daemon, slicer & camera bridge | [`OwO-Workshop/owo-core`](https://github.com/OwO-Workshop/owo-core) (`apps/owo-print`) |

### 3. Optional Fun Companion (`owo-buddy`)

Strictly optional Option A Fun plugin (`owo-buddyd`, default buddy sprites, and all 10 shipped biome packs, plus optional `OwO Buddy.app` cask and optional local Metal LLM chat with a user-supplied Qwen2.5-1.5B GGUF model). Does not modify `owo-core` binaries and self-exits to `0 MB` RAM when `display.mode = "boring"`:

```bash
brew install --formula owo-buddy && brew install --cask owo-buddy && owo activate --from-homebrew && owo doctor --fix
```

## Security & Architecture Guarantees

- **Zero-Network Zone B1:** Every release binary and `.app` bundle (except the explicit Zone B2 `owo-ssh-bridge` and LAN-only `OwO Print.app`) ships with Hardened Runtime, zero network entitlements (`com.apple.security.network.client` / `server`), and zero debug/JIT relaxations — enforced in CI by `scripts/lint-entitlements.sh`.
- **Signed, Notarized & Attested:** Release archives are Developer ID signed, Apple notarized/stapled, checksum-pinned (`SHA256SUMS.txt`), and accompanied by keyless SLSA `.sigstore.json` provenance bundles.
- **Hardware Status:** `OwO-Workshop/owo-hardware` is paused post-MVP and is not distributed in this tap.

## Upgrade & Uninstall

### Upgrade

```bash
brew update
brew upgrade --formula owo-core owo-buddy
brew upgrade --cask owo-mux owo-buddy owo-speak owo-macros owo-print
```

### Uninstall

```bash
owo daemon stop || true
brew uninstall --cask owo-mux owo-buddy owo-speak owo-macros owo-print
brew uninstall --formula owo-buddy owo-core
brew untap OwO-Workshop/owo
```

To also remove per-app local state and preferences for casks, pass `--zap` to `brew uninstall --cask`.

### Pinning a release candidate

1. Use a matching numeric tag such as `v2.0.0` on `OwO-Workshop/owo-core` and `OwO-Workshop/homebrew-owo`. Missing source tags stop the build. Dispatching the workflow also requires the existing tap tag.
2. Download the signed candidate from the build run. Check its provenance, notarization and `SHA256SUMS.txt`. The publish job rejects provisional or mismatched tap pins.
3. In a tap PR, update both formulas and all five casks to the candidate version, URLs and verified SHA-256 values. Remove the pending markers. From the tap root, run `python3 scripts/release.py verify 2.0.0 <candidate-directory>` with the release version and extracted directory.
4. After the pin PR lands, rerun only the failed **publish** job in the same run. It reads the reviewed definitions on main and checks the original candidate bytes before creating the release. A new signing or notarization pass can change the bytes and requires a fresh pin review.

Run `python3 scripts/test-release.py` to exercise the gate entirely offline.

# Agent Guide — OwO-Workshop/homebrew-owo

Homebrew tap for **The OwO Line v2 ("Playfully Powerful")** covering `owo-core`, optional `owo-buddy`, `owo-mux`, `owo-speak`, `owo-macros`, and `owo-print` (`aarch64-apple-darwin`).

## Before Making Any Change

1. **Zero Personal/Machine Paths (`ADR-0002`):** Never commit personal usernames, home directory paths, volume paths, hardcoded package-manager prefixes, Tailscale IPs, or secrets into tracked files. Use Homebrew's `prefix`, `libexec`, and `bin` helpers exclusively.
2. **Option A Packaging & `owod` Boundaries:** Keep `owo-buddy` strictly optional (never a required dependency of `owo-core` or `owo-mux`), preserve fail-closed `0700`/`0600` `$OWO_HOME` (`~/.owo/`) permissions, and pin every formula/cask artifact to verified SHA-256 checksums.
3. **Verify before opening or merging any PR:** Run `brew audit --strict` / `brew style` on changed formulas and confirm zero `ADR-0002` path leaks.

## Ticket runbook

- Merge level: Free rein. Agents may merge after reviews and checks pass (`RULE-013`).
- Deploy: no deploy. Merging to `main` updates formula definitions in the tap; release tarballs are built and published separately.
- Merge deploys: no.
- Autonomous deploy: no.
- Deploy window and freeze: none.

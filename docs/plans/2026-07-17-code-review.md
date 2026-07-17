# Code Review — devpreferences

**Date:** 2026-07-17
**Scope:** Full repository (dotfiles / dev-environment preferences). No app code, build, or tests —
every file is config copied/symlinked into `$HOME`, so "bugs" mean silent behavior changes on the
next machine provisioned from this repo.
**Method:** Read of all 17 tracked files; `shellcheck` (v0.9.0) + `git config` parse run locally.
Verified claims are marked ✅.

## Summary

The repo is in good shape after the recent hardening pass (CI, de-vendoring, AGENTS.md). This
review found **2 correctness footguns** worth fixing soon, a cluster of **unguarded shell startup
lines that contradict the repo's own hard rule**, and a handful of hygiene items. `shellcheck` and
`git config --list` both pass clean today.

---

## Findings

### High — correctness footguns

#### H1. `git bd` silently force-deletes branches (alias name collision) ✅
**File:** `git/.gitconfig:8-9`

```ini
bd = branch -d      # intended: safe delete (refuses unmerged)
bD = branch -D      # force delete
```

Git config variable names are **case-insensitive**, so `bd` and `bD` are the *same key*. The last
definition wins for both. Verified:

```
$ git config -f git/.gitconfig --get alias.bd   → branch -D
$ git config -f git/.gitconfig --get alias.bD   → branch -D
```

So `git bd`, meant as the *safe* delete, actually runs `branch -D` and force-deletes an unmerged
branch with no warning. The safe variant is unreachable.

**Fix:** case can't disambiguate — pick distinct names, e.g. `bd = branch -d` and `bdf = branch -D`
(drop `bD`).

#### H2. Global LFS filter with `required = true` breaks clones on machines without git-lfs
**File:** `git/.gitconfig:135-138` (comment already says *"This part needs further tests"*)

```ini
[filter "lfs"]
  ...
  required = true
```

In a *global* config, `required = true` makes any clone/checkout of an LFS-using repo **hard-fail**
on a machine where `git-lfs` isn't installed. Since this file is provisioned onto fresh machines,
that's a likely failure mode.

**Fix:** set `required = false` globally (git-lfs still smudges when present), or move the LFS block
to per-repo config, or make `git-lfs` a documented provisioning prerequisite.

---

### Medium

#### M1. Unguarded startup lines violate AGENTS.md hard rule #5
AGENTS.md rule 5: *"Anything sourced at shell startup must be guarded… A missing optional file must
never break the shell."* Three lines break this:

- `zsh/.zshrc:81` — `source $ZSH/oh-my-zsh.sh` (unguarded; the aliases line 8 rows below *is*
  guarded, so the pattern is known)
- `zsh/.zshrc:155` — `eval "$(starship init zsh)"`
- `bash/.bash_profile:127` — `eval "$(starship init bash)"`

On a freshly-provisioned machine before Oh My Zsh / starship are installed, these emit
`command not found` / broken-shell errors on every login — exactly what rule 5 exists to prevent.

**Fix:**
```sh
[ -f "$ZSH/oh-my-zsh.sh" ] && source "$ZSH/oh-my-zsh.sh"
command -v starship >/dev/null && eval "$(starship init zsh)"
```

#### M2. Global gitignore hides `*.sql` / `*.log` / archives
**File:** `git/.gitignore_global:20-33`

Globally ignoring `*.sql`, `*.log`, `*.jar`, `*.iso`, `*.tar`, `*.zip`, `*.gz` means `git add .`
silently skips them **in every repo**, and `git add migration.sql` refuses without `-f`. Projects
that legitimately track SQL migrations or fixture logs will be surprised.

**Fix:** keep truly-global noise (`.DS_Store`, `*.swp`, `*~`, IDE dirs) in the global ignore; move
build-artifact/archive/SQL patterns into per-project `.gitignore` where they belong.

---

### Low — hygiene / portability

#### L1. Missing final newline (repo violates its own `.editorconfig`) ✅
`.editorconfig:7` sets `insert_final_newline = true`, but these lack one:
`lsd/config.yaml`, `starship/starship.toml`, `zsh/.zshenv`. Nothing in CI enforces editorconfig, so
it drifts silently. **Fix:** add trailing newlines; optionally add an editorconfig-checker CI step.

#### L2. `-G` ls flag is wrong on Linux and diverges bash↔zsh
**File:** `bash/.bash_aliases:5-9`. The comment itself notes `-G` = colorize on BSD/macOS but
*"no group names"* on GNU/Linux — yet `ll`/`la`/`l` still ship `-G`, so on Linux they suppress the
group column and produce **no color**. Worse, zsh aliases `ls='lsd'` (`.zshrc:145`), so `ll`
expands to `lsd -alFG` and passes `-G` to lsd (different flag set) — behavior differs per shell.
**Fix:** use `--color=auto` and drop `-G`, or branch on OS.

#### L3. `terminator/config` is machine-specific
Hardcodes `directory = /home/niketpathak` (lines 59, 67, 75, 83), fixed monitor coords
(`position = 1985:24`), pane sizes, and per-terminal UUIDs — a saved *session layout*, not a
portable config. Won't provision cleanly under a different username/display. **Fix:** trim to the
`[global_config]`/`[profiles]` preferences you actually want portable; drop the `[layouts]` session
dump (or document it as host-specific).

#### L4. CI push trigger only covers `master`
**File:** `.github/workflows/shellcheck.yml:4-6`. `on: push: branches: [master]`, but active work
is on `develop`. Direct pushes to `develop` run no push-CI (PRs are still covered by
`pull_request:`). **Fix:** add `develop` to the push branch list, or rely on PR-only CI knowingly.

#### L5. `update-git-prompt.sh` fetches an executable from a mutable ref, unpinned
**File:** `scripts/update-git-prompt.sh:15,33`. Downloads a script that gets **sourced into every
login shell** from `git/git@master` (moving target) with the only integrity check being
`grep __git_ps1`. Low risk (canonical source, documented tradeoff) but worth noting for a
security-minded setup. **Fix (optional):** pin to a release tag, or record and verify an expected
SHA-256.

#### L6. Minor consistency nits
- `zsh/.zshrc:2` prepends to `PATH` without dedup, so nested interactive shells accumulate duplicate
  entries — while the `PNPM_HOME` block right below (lines 118-121) *does* dedup. Apply the same
  guard to the top line.
- `git/.gitconfig:80` `init.defaultBranch = main`, but this repo itself uses `master` — harmless,
  just an internal inconsistency.
- `git/.gitconfig:78` `help.autocorrect = 1` auto-runs the corrected command after 0.1s; combined
  with the destructive aliases, `prompt` (or a larger delay) is a touch safer.
- `bash/.bash_profile:55` sources `~/.bash_aliases`, and `~/.bashrc` (sourced at line 23) typically
  does too — a harmless double-source.

---

## Suggested remediation order

1. **H1** rename `bD` → `bdf` (one-line, prevents accidental force-delete). 
2. **H2** flip LFS `required` to `false` (or scope it per-repo).
3. **M1** guard the three startup lines — closes the rule-5 gap.
4. **M2 / L1 / L2** narrow the global gitignore, add final newlines, fix the `-G` aliases.
5. **L3–L6** portability/consistency cleanups as time permits.

Items H1, H2, M1 are the ones that can silently bite on a freshly-provisioned machine, so they're
the highest value for a dotfiles repo. None require new tooling.

## What's already good

- ShellCheck + zsh-syntax CI, Dependabot, `.editorconfig`, AGENTS.md — solid hygiene baseline.
- git-prompt.sh de-vendored with a validating fetch script (fails loudly, checks content, atomic).
- `.gitconfig` is a well-curated, well-commented set of sane defaults.
- `scripts/update-git-prompt.sh` uses `set -euo pipefail`, traps its temp file, and sanity-checks
  the download.

#!/usr/bin/env bash
#
# Fetch the latest git-prompt.sh from the canonical git/git repository and
# install it to ~/.git-prompt.sh (sourced by bash/.bash_profile when present).
#
# This replaces vendoring the file in this repo, which proved to drift:
# see docs/plans/2026-06-10-improvement-plan.md (section 4).
#
# Usage:
#   scripts/update-git-prompt.sh            # install/update ~/.git-prompt.sh
#   GIT_PROMPT_DEST=/path scripts/update-git-prompt.sh   # custom destination

set -euo pipefail

URL="https://raw.githubusercontent.com/git/git/master/contrib/completion/git-prompt.sh"
DEST="${GIT_PROMPT_DEST:-$HOME/.git-prompt.sh}"

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

echo "Downloading git-prompt.sh from git/git@master ..."
if command -v curl >/dev/null 2>&1; then
  curl --fail --silent --show-error --location "$URL" --output "$tmp"
elif command -v wget >/dev/null 2>&1; then
  wget --quiet --output-document="$tmp" "$URL"
else
  echo "Error: neither curl nor wget is available." >&2
  exit 1
fi

# Sanity check: make sure we actually got the prompt script and not an
# error page, truncated download, or redirect body.
if ! grep -q '__git_ps1' "$tmp"; then
  echo "Error: downloaded file does not look like git-prompt.sh (missing __git_ps1)." >&2
  exit 1
fi

if [ -f "$DEST" ] && cmp -s "$tmp" "$DEST"; then
  echo "Already up to date: $DEST"
  exit 0
fi

# Atomic install: mv within the same filesystem only if mktemp shares it;
# otherwise cat-through. Keep it simple and portable.
chmod 644 "$tmp"
mv "$tmp" "$DEST" 2>/dev/null || { cat "$tmp" > "$DEST"; rm -f "$tmp"; }
trap - EXIT

echo "Installed latest git-prompt.sh to $DEST"

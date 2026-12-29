#!/usr/bin/env bash
# Copyright (c) 2026 The Brave Authors. All rights reserved.
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this file,
# You can obtain one at https://mozilla.org/MPL/2.0/.

set -euo pipefail

# Standalone brave-core environment setup (Node/JS/TS/WebUI scripts & tooling).
# Does NOT run `pnpm run init` / Chromium checkout, which requires tens of GB
# of source + 100+ GB of build output.

REPO_ROOT="$(git rev-parse --show-toplevel)"
NODE_TARGET_VERSION="26.15.1"
PNPM_TARGET_VERSION="11.28.11"

has_node26() {
  command -v node >/dev/null 2>&1 && node -e '
    const [M, m, p] = process.versions.node.split(".").map(Number)
    process.exit(M === 26 && (m > 13 || (m === 13 && p >= 1)) ? 0 : 1)
  '
}

has_pnpm() {
  local v
  v="$(pnpm -v 2>/dev/null || true)"
  [ -n "$v" ] && node -e '
    const [M, m, p] = process.argv[1].split(".").map(Number)
    process.exit(M > 11 || (M === 11 && (m > 28 || (m === 28 && p >= 11))) ? 0 : 1)
  ' "$v"
}

if ! has_node26; then
  NVM_SCRIPT=""
  for candidate in "${NVM_DIR:-/opt/nvm}/nvm.sh" "$HOME/.nvm/nvm.sh"; do
    if [ -f "$candidate" ]; then
      NVM_SCRIPT="$candidate"
      break
    fi
  done
  if [ -z "$NVM_SCRIPT" ]; then
    echo "Error: Node >=26.13.1 <27.0.0 is required, and nvm was not found." >&2
    exit 1
  fi
  # shellcheck source=/dev/null
  source "$NVM_SCRIPT"
  nvm install "$NODE_TARGET_VERSION"
  NODE_BIN="$(dirname "$(nvm which "$NODE_TARGET_VERSION")")"
  export PATH="$NODE_BIN:$PATH"
  if [ -f "$HOME/.bashrc" ]; then
    sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
    PATH_LINE="export PATH=\"$NODE_BIN:\$PATH\""
    grep -qxF "$PATH_LINE" "$HOME/.bashrc" || echo "$PATH_LINE" >> "$HOME/.bashrc"
  fi
fi

if ! has_pnpm; then
  npm install -g "pnpm@${PNPM_TARGET_VERSION}"
fi

# build/commands/lib/config.ts resolves braveCoreDir as <rootDir>/src/brave,
# where rootDir is two directories above brave-core (rootDir.ts).
PARENT_ROOT="$(dirname "$(dirname "$REPO_ROOT")")"
if [ "$REPO_ROOT" != "$PARENT_ROOT/src/brave" ] \
  && [ "$PARENT_ROOT" != "/" ] \
  && [ -w "$PARENT_ROOT" ] \
  && [ ! -e "$PARENT_ROOT/src/brave" ]; then
  mkdir -p "$PARENT_ROOT/src"
  ln -sfn "$REPO_ROOT" "$PARENT_ROOT/src/brave"
fi

pnpm --dir "$REPO_ROOT" install --frozen-lockfile --yes

if [ ! -d "$REPO_ROOT/vendor/depot_tools/.git" ]; then
  git clone --depth=1 \
    https://chromium.googlesource.com/chromium/tools/depot_tools.git \
    "$REPO_ROOT/vendor/depot_tools"
fi

if [ ! -f "$REPO_ROOT/vendor/depot_tools/python3_bin_reldir.txt" ] \
  || [ ! -d "$REPO_ROOT/vendor/depot_tools/.cipd_bin" ]; then
  env -C "$REPO_ROOT/vendor/depot_tools" ./ensure_bootstrap
fi

if [ "$(uname -s)" = "Linux" ] \
  && [ "$(uname -m)" = "x86_64" ] \
  && [ ! -x "$REPO_ROOT/third_party/pixz/bin/pixz" ]; then
  PIXZ_VER="$(python3 -c '
import re, sys
text = open(sys.argv[1]).read()
m = re.search(
    r"\"package\":\s*\"chromiumos/infra/tools/pixz\".*?\"version\":\s*\"([^\"]+)\"",
    text,
    re.S,
)
print(m.group(1) if m else "")
' "$REPO_ROOT/DEPS")"
  if [ -n "$PIXZ_VER" ]; then
    mkdir -p "$REPO_ROOT/third_party/pixz"
    printf 'chromiumos/infra/tools/pixz %s\n' "$PIXZ_VER" \
      | "$REPO_ROOT/vendor/depot_tools/cipd" ensure \
          -root "$REPO_ROOT/third_party/pixz" \
          -ensure-file -
  fi
fi

python3 "$REPO_ROOT/agents/skills/setup.py" link

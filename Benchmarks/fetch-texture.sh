#!/bin/bash
# Makes sure the upstream Texture source used by the AsyncDisplayKit target exists at
# <repo>/.upstream/Texture, checked out at the commit Kime was ported from (v3.2.0 @ d8aa8c7).
#
#   Benchmarks/fetch-texture.sh
#
# Environment:
#   TEXTURE_SRC  an existing Texture checkout to link to instead of cloning (for example the main
#                checkout's .upstream/Texture when running from a git worktree).
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT=d8aa8c796dd7770ea177989253ef1cf8878cd50a
DEST=.upstream/Texture

if [[ ! -e $DEST && -n ${TEXTURE_SRC:-} ]]; then
  mkdir -p .upstream
  ln -s "$TEXTURE_SRC" "$DEST"
fi

# A git worktree of this repo: reuse the main checkout's clone if it has one.
if [[ ! -e $DEST ]]; then
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
  main_checkout=${common%/.git}
  if [[ -n $common && -d $main_checkout/.upstream/Texture && $main_checkout != "$PWD" ]]; then
    mkdir -p .upstream
    ln -s "$main_checkout/.upstream/Texture" "$DEST"
  fi
fi

if [[ ! -e $DEST ]]; then
  echo "Cloning Texture into $DEST"
  mkdir -p .upstream
  git clone --quiet https://github.com/TextureGroup/Texture.git "$DEST"
  git -C "$DEST" checkout --quiet "$COMMIT"
fi

head=$(git -C "$DEST" rev-parse HEAD)
if [[ $head != "$COMMIT" ]]; then
  echo "warning: $DEST is at $head, expected $COMMIT" >&2
fi
echo "Texture: $DEST @ ${head:0:7}"

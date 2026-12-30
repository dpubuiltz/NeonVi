#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds our app. The source here keeps Silvex's names, so that its updates can be taken over; the copy that is built
# gets our name. NAME=Something bash build-ours.sh [--dmg]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P); NAME=${NAME:-NeonVi}; work=${WORK:-/Users/Shared/silvex-build/app}
# A fresh copy each time; only the compiler's own cache is kept.
if [[ -d "$work/src/$NAME/build/ModuleCache" ]]; then rm -rf "$work/ModuleCache.kept"; mv "$work/src/$NAME/build/ModuleCache" "$work/ModuleCache.kept"; fi
rm -rf "$work/src"; mkdir -p "$work/src"; rsync -a --exclude build --exclude .git "$here/" "$work/src/"; cd "$work/src"
{ grep -rIl Silvex Silvex; ls ./*.command ./*.zsh menu.py; } | while IFS= read -r f; do
    NAME=$NAME perl -pi -e 's/(Built on |own_folder=|static let folder = ")Silvex/$1\@S\@/g; s/Silvex Engine/\@S\@ Engine/g; s/io\.github\.zidhuship\.[Ss]ilvex/io.github.dpubuiltz.$ENV{NAME}/g; s/Silvex/$ENV{NAME}/g; s/\@S\@/Silvex/g' "$f"
done
find . -depth -name '*Silvex*' | while IFS= read -r f; do b=${f##*/}; mv "$f" "${f%/*}/${b//Silvex/$NAME}"; done
mkdir -p "$NAME/build"; if [[ -d "$work/ModuleCache.kept" ]]; then mv "$work/ModuleCache.kept" "$NAME/build/ModuleCache"; fi
if [[ ${CHECK:-0} == 1 ]]; then cd "$NAME"; exec swiftc -typecheck -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 -module-cache-path "$PWD/build/ModuleCache" ./*.swift; fi
exec bash "$NAME/build.sh" "$@"

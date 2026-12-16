#!/bin/bash
# Package a release build without bundling the app, user data or model weights.
set -euo pipefail
cd "$(dirname "$0")/.."
name=digup-cli-macos-arm64
out="$PWD/build.noindex/cli"
mkdir -p "$out"
stage=$(mktemp -d "$out/stage.XXXXXXXX")
cleanup_stage() {
  local resolved
  resolved=$(cd "$stage" && pwd -P) || return
  [[ -n "$resolved" && "$resolved" == "$(cd "$out" && pwd -P)"/stage.* && ! -L "$stage" ]] || return 1
  echo "Removing temporary package directory $resolved"
  rm -rf -- "$resolved"
}
trap cleanup_stage EXIT
bundle="$stage/$name"
mkdir -p "$bundle/skills"
install -m 755 .build/release/digup "$bundle/digup"
cp LICENSE Resources/Acknowledgements.txt "$bundle/"
cp docs/cli.md "$bundle/README.md"
mkdir -p "$bundle/skills/digup/agents"
cp skills/digup/SKILL.md "$bundle/skills/digup/"
cp skills/digup/agents/openai.yaml "$bundle/skills/digup/agents/"
git rev-parse HEAD > "$bundle/COMMIT"

[[ "$(lipo -archs "$bundle/digup")" == arm64 ]]
[[ "$(otool -l "$bundle/digup" | awk '$1 == "minos" {print $2}')" == 14.0 ]]
codesign --verify --strict "$bundle/digup"
# Fail on non-system dependencies, such as Homebrew or build-tree dylibs.
otool -L "$bundle/digup" | awk 'NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// { print; bad=1 } END { exit bad }'

export COPYFILE_DISABLE=1
tar -czf "$out/$name.tar.gz" -C "$stage" "$name"
mkdir "$stage/check"
tar -xzf "$out/$name.tar.gz" -C "$stage/check"
test -s "$stage/check/$name/skills/digup/SKILL.md"
python3 scripts/test-cli-search.py "$stage/check/$name/digup"
cp docs/cli.md "$out/notes.md"
(cd "$out" && shasum -a 256 "$name.tar.gz" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)

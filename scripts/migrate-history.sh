#!/bin/zsh
# Copies an earlier chat history into the sandboxed app's container: from the development builds
# (~/Library/Application Support/MeshMac) or from the app's previous bundle ID (app.meshmac.MeshMac).
# Run once, after launching the packaged MeshMac.app once (so macOS has created its container), with the app quit.
set -euo pipefail
id=io.github.robydrupo.MeshMac
container=~/Library/Containers/$id/Data/Library/Application\ Support/MeshMac
candidates=(
  ~/Library/Containers/app.meshmac.MeshMac/Data/Library/Application\ Support/MeshMac/history.bin
  ~/Library/Application\ Support/MeshMac/history.bin
)
[[ -d ~/Library/Containers/$id ]] || { echo "launch MeshMac.app once first, then quit it"; exit 1; }
for old in "${candidates[@]}"; do
  [[ -f "$old" ]] || continue
  mkdir -p "$container"
  if [[ -f "$container/history.bin" ]]; then echo "the app already has a history; not overwriting"; exit 1; fi
  cp "$old" "$container/history.bin"
  echo "copied history from $old"
  exit 0
done
echo "no earlier history found"

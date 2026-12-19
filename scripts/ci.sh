#!/bin/bash
# Builds the app on GitHub without making this repository public: the current ios/ tree (tracked and
# new files, minus ignored ones) goes to a throwaway public repo with a random name as one snapshot
# commit, with no history and a generic author. Delete the repo when the round is done.
#   ci.sh push           create the repo if needed and push the snapshot (starts a build)
#   ci.sh wait           wait for the latest run and print its result
#   ci.sh fetch DIR      download the run's artifacts (IPA, screenshots, logs) into DIR
#   ci.sh delete         delete the throwaway repo (needs the delete_repo scope)
# CI_REPO=owner/name uses that repo (e.g. from another worktree); CI_BRANCH=name builds on that branch,
# so several checkouts can build at once without cancelling each other.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
state="$here/build/ci-repo"
owner=$(gh api user -q .login)
repo() { if [ -n "${CI_REPO:-}" ]; then echo "$CI_REPO"; else cat "$state"; fi; }
branch="${CI_BRANCH:-main}"
case "${1:-}" in
  push)
    mkdir -p "$here/build"
    if [ -z "${CI_REPO:-}" ] && [ ! -s "$state" ]; then
      name="b-$(openssl rand -hex 6)"
      gh repo create "$owner/$name" --public --disable-issues --disable-wiki >/dev/null
      echo "$owner/$name" > "$state"
    fi
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    # Only what the build needs: no README or install notes describing the app on a public page.
    (cd "$here" && git ls-files -co --exclude-standard . | grep -vE '^(README|INSTALL)\.md$' | while IFS= read -r f; do
      [ -f "$f" ] && mkdir -p "$tmp/$(dirname "$f")" && cp "$f" "$tmp/$f"; done)
    git -C "$tmp" init -q -b main
    git -C "$tmp" add -A
    git -C "$tmp" -c user.name=build -c user.email=build@localhost commit -qm "Build"
    git -C "$tmp" -c credential.helper='!gh auth git-credential' push -qf "https://github.com/$(repo).git" "main:$branch"
    echo "Pushed to $(repo) ($branch)"
    ;;
  wait)
    sleep 8
    id=$(gh run list -R "$(repo)" -b "$branch" -L 1 --json databaseId -q '.[0].databaseId')
    gh run watch -R "$(repo)" "$id" --interval 20 >/dev/null 2>&1 || true
    gh run view -R "$(repo)" "$id" --json conclusion,jobs -q '"run \(.conclusion)", (.jobs[] | "  \(.name): \(.conclusion)")'
    ;;
  fetch)
    dir="${2:?directory}"
    id=$(gh run list -R "$(repo)" -b "$branch" -L 1 --json databaseId -q '.[0].databaseId')
    rm -rf "$dir" && mkdir -p "$dir"
    gh run download -R "$(repo)" "$id" -D "$dir" || true
    gh run view -R "$(repo)" "$id" --log-failed 2>/dev/null | grep -E "error:|::error|failed|Test Case .* failed" | sed 's/^[^\t]*\t[^\t]*\t//' | sort -u | head -n 80 || true
    ls -R "$dir" | head -n 100
    ;;
  delete)
    gh repo delete "$(repo)" --yes && rm -f "$state"
    ;;
  *) sed -n 2,9p "$0"; exit 1 ;;
esac

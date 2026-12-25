#!/bin/bash
# Builds the app on GitHub without making this repository public: the current ios/ tree (tracked and
# new files, minus ignored ones) goes to a throwaway public repo with a random name as one snapshot
# commit, with no history and a generic author. Delete the repo when the round is done.
#   ci.sh push           create the repo if needed and push the snapshot (starts a build)
#   ci.sh wait           wait for the pushed snapshot's run and print its result; fails when it failed
#   ci.sh fetch DIR      download that run's artifacts (IPA, screenshots, logs) into DIR and print its
#                        errors; fails when it failed
#   ci.sh delete         delete the throwaway repo (needs the delete_repo scope)
# CI_REPO=owner/name uses that repo (e.g. from another worktree); CI_BRANCH=name builds on that branch,
# so several checkouts can build at once without cancelling each other.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
state="$here/build/ci-repo"
owner=$(gh api user -q .login)
repo() { if [ -n "${CI_REPO:-}" ]; then echo "$CI_REPO"; else cat "$state"; fi; }
branch="${CI_BRANCH:-main}"
pushed="$here/build/ci-pushed-${branch//\//-}"
# The run of the commit `push` made. GitHub lists a new run some seconds after the push; the newest one
# until then is the run before, whose old app would look like the new one.
run_id() {
  local sha id
  sha=$(cat "$pushed" 2>/dev/null) || { echo "Nothing pushed yet: ci.sh push" >&2; return 1; }
  for _ in $(seq "${CI_TRIES:-40}"); do
    id=$(gh run list -R "$(repo)" -b "$branch" -L 20 --json databaseId,headSha \
      -q "map(select(.headSha == \"$sha\"))[0].databaseId // \"\"")
    if [ -n "$id" ]; then echo "$id"; return; fi
    sleep 3
  done
  echo "GitHub shows no run for the pushed commit" >&2
  return 1
}
conclusion() { gh run view -R "$(repo)" "$1" --json conclusion -q .conclusion; }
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
    git -C "$tmp" rev-parse HEAD > "$pushed"
    echo "Pushed to $(repo) ($branch)"
    ;;
  wait)
    id=$(run_id)
    # `watch` also ends when the connection does: only the run itself says that it is over.
    until [ -n "$(conclusion "$id" || true)" ]; do
      gh run watch -R "$(repo)" "$id" --interval 20 >/dev/null 2>&1 || sleep "${CI_PAUSE:-10}"
    done
    gh run view -R "$(repo)" "$id" --json conclusion,jobs -q '"run \(.conclusion)", (.jobs[] | "  \(.name): \(.conclusion)")'
    [ "$(conclusion "$id")" = success ] || { echo "ci.sh fetch DIR shows the errors" >&2; exit 1; }
    ;;
  fetch)
    dir="${2:?directory}"
    id=$(run_id)
    result=$(conclusion "$id")
    rm -rf "$dir" && mkdir -p "$dir"
    if [ "$result" = success ]; then
      gh run download -R "$(repo)" "$id" -D "$dir"
    else
      gh run download -R "$(repo)" "$id" -D "$dir" || echo "No artifacts" >&2
      gh run view -R "$(repo)" "$id" --log-failed 2>/dev/null | grep -E "error:|::error|failed|Test Case .* failed" | sed 's/^[^\t]*\t[^\t]*\t//' | sort -u | head -n 80 || true
    fi
    find "$dir" -type f | sort | head -n 100
    [ "$result" = success ] || { echo "The run ended with: ${result:-not finished}" >&2; exit 1; }
    ;;
  delete)
    gh repo delete "$(repo)" --yes && rm -f "$state"
    ;;
  *) sed -n 2,10p "$0"; exit 1 ;;
esac

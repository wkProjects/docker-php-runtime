#!/usr/bin/env bash
# Moves an app's Dockerfile (FROM ghcr.io/wkprojects/docker-php-runtime:main@sha256:...) to the image just built, in a
# pull request on the branch runtime-update. Runs from docker-image.yml after every build of main, once per app; needs
# GH_TOKEN (a token of the runtime-update GitHub App for that repository), APP_REPO (owner/name), DIGEST (of the image),
# optionally COMMIT_MESSAGE, and the GITHUB_* variables of the run.
# The commit is made with the API, not git: no checkout, and GitHub signs it.
set -euo pipefail

image=ghcr.io/wkprojects/docker-php-runtime
branch=runtime-update
from="FROM $image:main@$DIGEST"
# The line to replace; also without a digest
pattern="^FROM ${image//./\\.}:main(@sha256:[0-9a-f]{64})?\$"

if [[ ! $DIGEST =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "::error::DIGEST is not a sha256 digest: '$DIGEST'"
    exit 1
fi

dockerfile=$(mktemp)
gh api "repos/$APP_REPO/contents/Dockerfile?ref=main" -H 'Accept: application/vnd.github.raw' >"$dockerfile"
if ! grep -qE "$pattern" "$dockerfile"; then
    echo "::error::No 'FROM $image:main' line in the Dockerfile of $APP_REPO"
    exit 1
fi
if grep -qxF "$from" "$dockerfile"; then
    echo "$APP_REPO already uses $DIGEST"
    exit 0
fi
# The pull request is already up to date (or was closed with this digest): leave it
if gh api "repos/$APP_REPO/contents/Dockerfile?ref=$branch" -H 'Accept: application/vnd.github.raw' 2>/dev/null |
    grep -qxF "$from"; then
    echo "$branch in $APP_REPO already moves to $DIGEST"
    exit 0
fi
sed -i -E "s|$pattern|$from|" "$dockerfile"

short=${GITHUB_SHA:0:7}
title="Update docker-php-runtime to $short"
# One commit on top of main, then the branch is moved to it (also when it was on an older build)
main=$(gh api "repos/$APP_REPO/git/ref/heads/main" --jq .object.sha)
mode=$(gh api "repos/$APP_REPO/git/trees/$main" --jq '.tree[] | select(.path == "Dockerfile") | .mode')
tree=$(jq -n --arg base "$main" --arg mode "$mode" --rawfile content "$dockerfile" \
    '{base_tree: $base, tree: [{path: "Dockerfile", mode: $mode, type: "blob", content: $content}]}' |
    gh api "repos/$APP_REPO/git/trees" --input - --jq .sha)
commit=$(jq -n --arg message "$title" --arg tree "$tree" --arg parent "$main" \
    '{message: $message, tree: $tree, parents: [$parent]}' |
    gh api "repos/$APP_REPO/git/commits" --input - --jq .sha)
if gh api "repos/$APP_REPO/git/ref/heads/$branch" >/dev/null 2>&1; then
    gh api -X PATCH "repos/$APP_REPO/git/refs/heads/$branch" -f sha="$commit" -F force=true >/dev/null
else
    gh api -X POST "repos/$APP_REPO/git/refs" -f ref="refs/heads/$branch" -f sha="$commit" >/dev/null
fi

subject=${COMMIT_MESSAGE%%$'\n'*}
body="Moves to the runtime image built from $GITHUB_REPOSITORY@$GITHUB_SHA${subject:+ (\"$subject\")}:

\`$image:main@$DIGEST\`

Build: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID

Opened by \`.github/runtime-update.sh\` (docker-image.yml) in docker-php-runtime after every build of main; a newer build replaces the commit of this pull request."
pr=$(gh pr list --repo "$APP_REPO" --head "$branch" --state open --json number --jq '.[0].number // empty')
if [[ -n $pr ]]; then
    gh pr edit "$pr" --repo "$APP_REPO" --title "$title" --body "$body"
else
    gh pr create --repo "$APP_REPO" --base main --head "$branch" --title "$title" --body "$body"
fi

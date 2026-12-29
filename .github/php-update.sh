#!/usr/bin/env bash
# Moves the Dockerfile to the next PHP minor/major version in a pull request, but only once the image builds with it,
# i.e. once all extensions in php_extensions support it. Dependabot ignores these updates and only does the patch
# updates (.github/dependabot.yaml). Runs from php-update.yml; needs GH_TOKEN (a token of the runtime-update
# GitHub App for this repository) and GITHUB_REPOSITORY.
# DRY_RUN=1: only builds and shows the change, without pushing or opening the pull request.
set -euo pipefail

image=amd64/php # as in the Dockerfile
current=$(sed -n -E "s|^FROM $image:([0-9][0-9.]*)-apache(@sha256:[0-9a-f]{64})?\$|\1|p" Dockerfile)
if [[ -z $current ]]; then
    echo "::error::No 'FROM $image:X.Y.Z-apache@sha256:...' line in the Dockerfile"
    exit 1
fi
IFS=. read -r major minor _ <<<"$current"

next=
for candidate in "$major.$((minor + 1))" "$((major + 1)).0"; do
    if docker manifest inspect "$image:$candidate-apache" >/dev/null 2>&1; then
        next=$candidate
        break
    fi
done
if [[ -z $next ]]; then
    echo "No PHP version after $current yet"
    exit 0
fi

version=$(docker run --rm --pull always "$image:$next-apache" php -r 'echo PHP_VERSION;')
# Pinned by digest like the current version, so Dependabot keeps updating it
digest=$(docker buildx imagetools inspect "$image:$version-apache" --format '{{json .Manifest}}' | jq -r .digest)
branch="php-update/$next"
from="FROM $image:$version-apache@$digest"
title="Bump php from $current-apache to $version-apache"

open_pull_request() {
    local body pr
    body="The image builds with PHP $version and all extensions in \`php_extensions\`.

Changes: https://www.php.net/ChangeLog-${version%%.*}.php#$version

Opened by \`.github/php-update.sh\` (php-update.yml). Dependabot only does the patch updates."
    pr=$(gh pr list --repo "$GITHUB_REPOSITORY" --head "$branch" --state open --json number --jq '.[0].number // empty')
    if [[ -n $pr ]]; then
        gh pr edit "$pr" --repo "$GITHUB_REPOSITORY" --title "$title" --body "$body"
    else
        gh pr create --repo "$GITHUB_REPOSITORY" --base main --head "$branch" --title "$title" --body "$body"
    fi
}

# The branch is already up to date: don't build it again. It has no pull request if opening that failed in an earlier run;
# a closed one isn't opened again
if [[ -z ${DRY_RUN:-} ]] &&
    gh api "repos/$GITHUB_REPOSITORY/contents/Dockerfile?ref=$branch" -H 'Accept: application/vnd.github.raw' 2>/dev/null |
    grep -qxF "$from"; then
    echo "$branch already moves to PHP $version"
    if [[ $(gh pr list --repo "$GITHUB_REPOSITORY" --head "$branch" --state all --json number --jq length) == 0 ]]; then
        open_pull_request
    fi
    exit 0
fi

sed -i -E "s|^FROM $image:${current//./\\.}-apache(@sha256:[0-9a-f]{64})?\$|$from|" Dockerfile
if ! docker build --pull --progress=plain .; then
    echo "::notice::PHP $version doesn't build yet (see the log above), so there's no pull request"
    git checkout -- Dockerfile
    exit 0
fi

if [[ -n ${DRY_RUN:-} ]]; then
    echo "DRY_RUN: would push $branch and open \"$title\":"
    git diff
    git checkout -- Dockerfile
    exit 0
fi

# The github-actions[bot] account: {id}+{login}@users.noreply.github.com, see https://api.github.com/users/github-actions%5Bbot%5D
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git switch -c "$branch"
git commit -q -m "$title" Dockerfile
auth=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)
git -c "http.https://github.com/.extraheader=AUTHORIZATION: basic $auth" push --force origin "HEAD:refs/heads/$branch"

open_pull_request

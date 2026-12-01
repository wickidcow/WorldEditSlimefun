#!/usr/bin/env bash
# Release only a separately authorized, previously tagged, source-pinned build.
# Do not mutate an existing GitHub Release or its assets.
set -euo pipefail

fail() {
    echo "::error::$*" >&2
    exit 1
}

: "${VERSION:?VERSION must be set}"
: "${JAR:?JAR must be set}"
: "${GITHUB_SHA:?GITHUB_SHA must be set}"
: "${EXPECTED_SOURCE_SHA+x}"

[[ "${GITHUB_REPOSITORY:-}" == "wickidcow/WorldEditSlimefun" ]] || fail "Unexpected repository identity"
marker=false
if [[ "${GITHUB_EVENT_NAME:-}" == push && "${GITHUB_REF:-}" == refs/heads/main && "${GITHUB_REF_NAME:-}" == main && "$VERSION" == '1.0.7' ]]; then
    [[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || fail "Checkout differs from approved source"
    git log -1 --format=%B | grep -Fq '[release-worldeditslimefun-1.0.7]' || fail "Missing explicit version marker"
    RELEASE_CONFIRMED=true
    EXPECTED_SOURCE_SHA="$GITHUB_SHA"
    marker=true
else
    [[ "${GITHUB_EVENT_NAME:-}" == "workflow_dispatch" ]] || fail "Publication requires explicit workflow dispatch or exact version marker"
fi
[[ "${RELEASE_CONFIRMED:-}" == "true" ]] || fail "Publication must be explicitly confirmed"
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]] || fail "GITHUB_SHA must be a full lowercase commit SHA"
[[ "$EXPECTED_SOURCE_SHA" == "$GITHUB_SHA" ]] || fail "Source SHA differs from the authorized commit"
if [[ "$marker" != true ]]; then
    [[ "${GITHUB_REF:-}" == "refs/tags/v${VERSION}" && "${GITHUB_REF_NAME:-}" == "v${VERSION}" ]] ||
        fail "Release tag must exactly match project version v${VERSION}"
fi
[[ -s "$JAR" ]] || fail "Release JAR is missing or empty"

TAG="v${VERSION}"
if gh release view "$TAG" >/dev/null 2>&1; then
    fail "Release $TAG already exists: its bytes, assets, and metadata must remain unchanged"
fi

if [[ "$marker" == true ]]; then
    unzip -tqq "$JAR"
    [[ "$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)" == "$GITHUB_SHA" ]] || fail "Main moved"
    for endpoint in "releases/tags/$TAG" "git/ref/tags/$TAG"; do
        error_file="$(mktemp)"
        if gh api "repos/$GITHUB_REPOSITORY/$endpoint" >/dev/null 2>"$error_file"; then
            rm -f "$error_file"
            fail "Existing release or tag is immutable"
        elif ! grep -Fq 'HTTP 404' "$error_file"; then
            cat "$error_file" >&2
            rm -f "$error_file"
            fail "Cannot establish absence"
        fi
        rm -f "$error_file"
    done
    [[ "$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)" == "$GITHUB_SHA" ]] || fail "Main moved"
    gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" -f "ref=refs/tags/$TAG" -f "sha=$GITHUB_SHA" >/dev/null
fi

# gh release create without --clobber cannot overwrite an existing release even
# if a concurrent run creates one between the existence check and this call.
# --verify-tag also prevents this workflow from inventing an unreviewed tag.
gh release create "$TAG" "$JAR" --verify-tag \
    --title "SFWorldEdit ${VERSION}" \
    --notes "Verified Java 21 WorldEditSlimefun ${VERSION} for Minecraft 1.21.11 and newer. Requires a compatible WorldEdit/FAWE and Slimefun Legacy installation."
if [[ "$marker" == true ]]; then
    verified="$(mktemp -d)"
    gh release download "$TAG" --repo "$GITHUB_REPOSITORY" --pattern "$(basename "$JAR")" --dir "$verified"
    cmp "$JAR" "$verified/$(basename "$JAR")"
fi

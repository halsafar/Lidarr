#!/bin/bash
# Builds the fork image from the checked-out commit and pushes it to ghcr.io.
# Pass --no-push to only build.
set -euo pipefail

CREDS_FILE=".ghcr_creds"
REGISTRY="ghcr.io"
IMAGE_NAME="lidarr"
DOCKER_CMD="${DOCKER_CMD:-podman}"
PUSH=1

for arg in "$@"; do
    case "$arg" in
        --no-push) PUSH=0 ;;
        *) echo "Unknown argument: $arg"; exit 1 ;;
    esac
done

# Version is <nearest reachable upstream tag>-hal.<commits above upstream>.g<sha>.
# The sha keeps it unique across rebases, which reset the commit count.
UPSTREAM_TAG=$(git describe --tags --match 'v*.*.*.*' --abbrev=0 HEAD 2>/dev/null) || {
    echo "ERROR: No upstream release tag reachable from HEAD. Run: git fetch upstream --tags"
    exit 1
}
git rev-parse --verify -q upstream/develop >/dev/null || {
    echo "ERROR: upstream/develop not found. Add the upstream remote and fetch it."
    exit 1
}
ASSEMBLY_VERSION="${UPSTREAM_TAG#v}"
FORK_REV=$(git rev-list --count upstream/develop..HEAD)
SHA=$(git rev-parse --short HEAD)
VERSION="${ASSEMBLY_VERSION}-hal.${FORK_REV}.g${SHA}"

if ! git diff --quiet HEAD -- src frontend package.json yarn.lock; then
    echo "WARNING: uncommitted source changes; the image will not match commit ${SHA}."
    VERSION="${VERSION}.dirty"
fi

echo "Version: ${VERSION}"

if [ ! -f "$CREDS_FILE" ]; then
    echo "ERROR: Credential file '$CREDS_FILE' not found!"
    echo "Please create it with the following content:"
    echo "  GH_USER=your_username"
    echo "  GH_TOKEN=your_pat_token"
    exit 1
fi
source "$CREDS_FILE"
if [ -z "${GH_USER:-}" ] || [ -z "${GH_TOKEN:-}" ]; then
    echo "ERROR: $CREDS_FILE is missing GH_USER or GH_TOKEN."
    exit 1
fi

LOWER_USER=$(echo "$GH_USER" | tr '[:upper:]' '[:lower:]')
IMAGE_URL="$REGISTRY/$LOWER_USER/$IMAGE_NAME"
TAGS=("$VERSION" "$ASSEMBLY_VERSION" "latest")

echo "Building $IMAGE_URL with tags: ${TAGS[*]}"
TAG_ARGS=()
for tag in "${TAGS[@]}"; do
    TAG_ARGS+=(-t "$IMAGE_URL:$tag")
done
"$DOCKER_CMD" build \
    --build-arg VERSION="$VERSION" \
    --build-arg ASSEMBLY_VERSION="$ASSEMBLY_VERSION" \
    "${TAG_ARGS[@]}" \
    -f Dockerfile.prod .

if [ "$PUSH" -eq 0 ]; then
    echo "Built $IMAGE_URL:$VERSION (not pushed)"
    exit 0
fi

echo "Logging into $REGISTRY as $GH_USER..."
echo "$GH_TOKEN" | "$DOCKER_CMD" login "$REGISTRY" -u "$GH_USER" --password-stdin

for tag in "${TAGS[@]}"; do
    echo "Pushing $IMAGE_URL:$tag"
    "$DOCKER_CMD" push "$IMAGE_URL:$tag"
done
echo "Published $IMAGE_URL:$VERSION"

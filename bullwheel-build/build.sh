#!/usr/bin/env bash
# Builds the Bullwheel image with a pinned Frappe version, checks it, and gives it a unique tag.
set -euo pipefail

usage() {
  echo "Usage: $0 [--push] [--dry-run]"
  echo "  --push     Push the unique tag and then latest. Production pulls latest on its next 'up'."
  echo "  --dry-run  Check the inputs and print the build command without building."
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

push=false
dry_run=false
for argument in "$@"; do
  case "$argument" in
  --push) push=true ;;
  --dry-run) dry_run=true ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
  esac
done

script_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$script_directory/.."

# shellcheck source=bullwheel-build/versions.env
source "$script_directory/versions.env"
: "${FRAPPE_VERSION:?}" "${FRAPPE_PATH:?}" "${IMAGE:?}"

apps_file=gitops/apps.json
candidate="$IMAGE:candidate"

[[ "$FRAPPE_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  fail "FRAPPE_VERSION must be a release tag such as v16.67.1, not '$FRAPPE_VERSION'."
[[ -s "$apps_file" ]] || fail "$apps_file is missing or empty."

# Sets tag_state to "exists" or "free". Any other answer stops the script, so an
# outage or a rate limit is never mistaken for a free tag.
check_docker_hub() {
  local repository=$1 tag=$2 status
  status=$(curl --silent --max-time 30 --output /dev/null --write-out '%{http_code}' \
    "https://hub.docker.com/v2/repositories/$repository/tags/$tag") || status="no response"
  case "$status" in
  200) tag_state=exists ;;
  404) tag_state=free ;;
  *) fail "Could not check $repository:$tag on Docker Hub ($status)." ;;
  esac
}

for base_image in frappe/build frappe/base; do
  check_docker_hub "$base_image" "$FRAPPE_VERSION"
  [[ "$tag_state" == exists ]] || fail "$base_image:$FRAPPE_VERSION is not on Docker Hub."
done

build_command=(
  docker build
  --pull
  --platform=linux/amd64
  --build-arg="FRAPPE_PATH=$FRAPPE_PATH"
  --build-arg="FRAPPE_BRANCH=$FRAPPE_VERSION"
  --build-arg="CACHE_BUST=$(date +%s)"
  --secret="id=apps_json,src=$apps_file"
  --tag="$candidate"
  --file=images/layered/Containerfile
  .
)

echo "Building with Frappe $FRAPPE_VERSION and these apps:"
cat "$apps_file"
echo

if [[ "$dry_run" == true ]]; then
  printf '%q ' "${build_command[@]}"
  echo
  exit 0
fi

"${build_command[@]}"

# The Containerfile deletes the apps' .git folders, so `bench version` can't be used here.
versions=$(docker run --rm --pull=never --platform=linux/amd64 \
  --entrypoint=/home/frappe/frappe-bench/env/bin/python "$candidate" \
  -c 'import frappe, bullwheel; print(frappe.__version__, bullwheel.__version__)') ||
  fail "Could not read the versions from $candidate. Do not push it. latest was not changed."
read -r frappe_version bullwheel_version <<<"$versions"

[[ -n "$bullwheel_version" && "v$frappe_version" == "$FRAPPE_VERSION" ]] ||
  fail "$candidate contains Frappe '$frappe_version', expected $FRAPPE_VERSION. Do not push it. latest was not changed."

# Never reuse a tag, whether it was pushed or only built on this machine.
base_tag="$bullwheel_version-f$frappe_version-$(date +%Y%m%d)"
unique_tag=$base_tag
suffix=2
while true; do
  check_docker_hub "$IMAGE" "$unique_tag"
  local_image=$(docker image ls --quiet "$IMAGE:$unique_tag")
  [[ "$tag_state" == free && -z "$local_image" ]] && break
  unique_tag="$base_tag.$suffix"
  suffix=$((suffix + 1))
done

docker tag "$candidate" "$IMAGE:$unique_tag"
docker tag "$candidate" "$IMAGE:latest"
docker image rm "$candidate" >/dev/null
echo "Built $IMAGE:$unique_tag (Frappe $frappe_version, Bullwheel $bullwheel_version)."

if [[ "$push" == true ]]; then
  # The unique tag goes first, so latest never points at an image without a rollback tag.
  docker push "$IMAGE:$unique_tag"
  docker push "$IMAGE:latest"
else
  echo "Not pushed. When you are ready to deploy, run:"
  echo "  docker push $IMAGE:$unique_tag && docker push $IMAGE:latest"
fi

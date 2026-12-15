#!/usr/bin/env bash
#
# Run this script to quickly answer the question "What version of
# conforma/policy do we think is being used right now in Konflux?"
#
# Do it by looking in the applicable git repos, rather than inspecting
# the cluster/clusters directly, which would probably be more dependable
# but would require some extra effort to make cluster credentials available.
#
set -o errexit
set -o nounset
set -o pipefail

APPLICABLE_REPOS="
  git@github.com:redhat-appstudio/infra-deployments.git
  git@gitlab.cee.redhat.com:releng/konflux-release-data.git
"

EC_POLICIES="${PWD}/../policy"

OPT_RAW="${1:-""}"

for repo in $APPLICABLE_REPOS; do
  echo "$repo:"
  echo "$repo:" | tr '[:print:]' '-'

  TMP_DIR=$(mktemp -d)
  cd $TMP_DIR
  git clone --quiet --depth 1 "$repo" .

  POLICY_PATTERN='quay\.io/(conforma/release-policy|enterprise-contract/ec-release-policy)'
  GREP_OUTPUT=$(git grep -E "$POLICY_PATTERN" || true)
  POLICY_REFS=$(git grep -h -o -E "${POLICY_PATTERN}(:[[:alnum:]_.-]+)?(@sha256:[[:xdigit:]]+)?" | sort -u || true)

  if [[ -z "$POLICY_REFS" ]]; then
    echo "No release-policy references found."

  elif [[ $OPT_RAW == "--raw" ]]; then
    # Show the raw grep results
    echo "$GREP_OUTPUT"

  elif [[ $OPT_RAW == "--short" ]]; then
    # Show the unique image references without file and line details.
    echo "$POLICY_REFS"

  else
    # Resolve Git commit tags directly. Floating tags such as :konflux carry
    # their commit in the OCI manifest's org.opencontainers.image.revision annotation.
    while IFS= read -r image_ref; do
      tag_ref="${image_ref%%@*}"
      tag="${tag_ref##*:}"

      if [[ "$tag" == git-* ]]; then
        revision="${tag#git-}"
      elif command -v skopeo >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        revision=$(skopeo inspect --raw "docker://${image_ref}" 2>/dev/null \
          | jq -r '.annotations["org.opencontainers.image.revision"] // empty' 2>/dev/null || true)
      else
        revision=""
      fi

      if [[ -z "$revision" ]]; then
        printf '    %s (could not resolve a Git revision from the image reference)\n' "$image_ref"
      elif git -C "$EC_POLICIES" cat-file -e "${revision}^{commit}" 2>/dev/null; then
        git -C "$EC_POLICIES" log -n1 "$revision" | sed 's/^/    /'
      else
        printf '    %s resolves to policy commit %s, which is not present in %s\n' \
          "$image_ref" "$revision" "$EC_POLICIES"
      fi
    done <<< "$POLICY_REFS"

  fi

  rm -rf $TMP_DIR

  echo ""
  echo ""

done

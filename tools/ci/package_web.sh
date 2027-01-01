#!/bin/bash
# The website a release carries, as <out>.zip: the splash page (site/) at the
# top, and P2PRC's web client (//applications/p2prc_web), built with the given
# flags, in app/. release.yml (`kind: pages`) deploys it to p2prc.org when the
# release is published. The client's data belongs to the site, not to its address
# (docs/website.md).
#
#   tools/ci/package_web.sh <out.zip> [<bazel flags>…]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
out="${1:?usage: tools/ci/package_web.sh <out.zip> [<bazel flags>…]}"
shift
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
cd "$ROOT"
bazel build "$@" //applications/p2prc_web:p2prc_web
client="$(bazel info "$@" execution_root)/$(bazel cquery "$@" --output=files //applications/p2prc_web:p2prc_web 2> /dev/null | head -1)"
[ -f "$client/index.html" ] || { echo "package_web: no index.html in $client" >&2; exit 1; }
work="$(mktemp -d)"
trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
mkdir "$work/site"
cp -R site/. "$work/site/"
mkdir "$work/site/app"
cp -RL "$client/." "$work/site/app/"
rm -f "$out"
(cd "$work/site" && python3 -I -m zipfile -c "$out" .)
echo "package_web: $(basename "$out"), $(du -h "$out" | cut -f1)"

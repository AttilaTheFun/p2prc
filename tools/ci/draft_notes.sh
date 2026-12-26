#!/bin/bash
# The notes of the draft release a proposal makes (release.yml's `release`
# job, run by hand on main), printed: the run that made it, what is in it,
# and the changes since the release before. build_tools' `release draft`
# makes the draft itself, tag v<version> on this run's commit, which
# publishing it makes (no agent publishes a draft or makes a tag).
#
#   tools/ci/draft_notes.sh <version> prerelease|release
#
# From the job: GITHUB_SHA and GITHUB_RUN_ID, and a checkout with its
# history and tags.
set -euo pipefail
version="${1:?usage: draft_notes.sh <version> prerelease|release}"
kind="${2:?usage: draft_notes.sh <version> prerelease|release}"
case "$kind" in prerelease | release) ;; *) echo "draft_notes.sh: prerelease or release, not $kind" >&2; exit 2 ;; esac
sha="${GITHUB_SHA:?}"
run="${GITHUB_RUN_ID:?}"
previous="$(git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD^ 2> /dev/null || true)"
if [ "$kind" = release ]; then
    echo "P2PRC $version, proposed for release by run $run on $sha. Its verify (every app built, the protocol's tests) and its proof (two clients paired and messaging through the nodes, their link relayed by TURN: the run's \`proof\` artifact, proof.zip here) passed."
else
    echo "P2PRC $version, a pre-release made by run $run on $sha (no tests or proof)."
fi
echo
echo "P2PRC $version for the iPhone, the Mac and Android, in Applications. The web client (P2PRC-$version-web.zip) goes to p2prc.org (this repository's Pages) when the release is published."
if [ -n "$previous" ]; then
    echo
    echo "## Changes since $previous"
    echo
    git log --first-parent --format='- %s' "$previous..HEAD"
fi

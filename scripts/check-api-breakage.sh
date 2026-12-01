#!/bin/bash
# Fails when the public API breaks against the last release before HEAD's parent (so a release
# commit, tagged or not, compares with the release before it). A deliberate break, with its
# Migration row, is listed one per line in scripts/api-breakage-allowlist.txt, as the check prints
# it after its mark: `API breakage: func CharacterEncoding.encodes(_:) has been removed`.
set -euo pipefail
base=$(git describe --tags --abbrev=0 HEAD^)
allowlist=scripts/api-breakage-allowlist.txt
echo "Public API against $base"
if [ -s "$allowlist" ]; then
    swift package diagnose-api-breaking-changes "$base" --breakage-allowlist-path "$allowlist"
else
    swift package diagnose-api-breaking-changes "$base"
fi

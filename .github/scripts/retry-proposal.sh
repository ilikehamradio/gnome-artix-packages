#!/bin/bash
# retry-proposal.sh <branch>
# For a pull request watch.yml opened earlier and that is still open: start its
# test run again when none is running. A run that fails for a passing reason
# would otherwise leave the pull request stuck. After three runs it is left
# alone, red, for a person to look at.
# Needs GH_TOKEN and GH_REPO.
branch=$1
state=$(gh pr view "$branch" --json state --jq .state 2>/dev/null)
[ "$state" = OPEN ] || { echo "Already proposed (pull request: ${state:-none})."; exit 0; }
runs=$(gh run list --workflow build-test.yml --branch "$branch" --event workflow_dispatch --limit 20 --json status) || exit 1
busy=$(echo "$runs" | jq '[.[] | select(.status != "completed")] | length')
tried=$(echo "$runs" | jq length)
[ "$busy" = 0 ] || { echo "Already proposed; its test run is in progress."; exit 0; }
[ "$tried" -lt 3 ] || { echo "Already proposed; $tried test runs did not get it merged. Left for a person."; exit 0; }
echo "Already proposed; test run $((tried + 1)) of 3 started."
gh workflow run build-test.yml --ref "$branch"

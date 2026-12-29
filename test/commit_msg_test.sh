#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
commit_msg_hook="$repo_root/commit-msg"
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

run_hook() {
	local expected_status="$1"
	local message="$2"
	local msg_file="$tmpdir/commit message.txt"

	printf '%s\n' "$message" > "$msg_file"

	set +e
	output=$(bash "$commit_msg_hook" "$msg_file" 2>&1)
	status=$?
	set -e

	if [ "$status" -ne "$expected_status" ]; then
		echo "expected exit $expected_status for message: $message" >&2
		echo "got exit $status" >&2
		echo "$output" >&2
		exit 1
	fi
}

assert_rejected() {
	local message="$1"

	run_hook 1 "$message"
	if ! printf '%s' "$output" | grep -Fq "ERROR: Commit message does not follow Conventional Commits format."; then
		echo "expected rejection output for message: $message" >&2
		echo "$output" >&2
		exit 1
	fi
}

run_hook 0 "feat: add checkout hook"
run_hook 0 "docs:   clarify installation   "
run_hook 0 $'fix: \tkeep a meaningful description'
run_hook 0 "fix(shell/hooks): preserve lfs args"
run_hook 0 "feat(api)!: change hook contract"
run_hook 0 "Merge pull request #6 from taigrr/cd/clear-conflicting-hook-config"
run_hook 0 "fixup! fix(shell): preserve lfs args"
run_hook 0 "squash! test(shell): add regression coverage"

assert_rejected "update hook behavior"
assert_rejected "feature: add checkout hook"
assert_rejected "fix(shell):"
assert_rejected "fix: "
assert_rejected "fix(shell):    "
assert_rejected $'feat(api)!: \t\t'
assert_rejected $'docs: \t \r'

# Exercise every documented type with and without scope/breaking markers.
for commit_type in feat fix docs style refactor perf test build ci chore revert; do
	run_hook 0 "$commit_type: describe change"
	run_hook 0 "$commit_type!: describe breaking change"
	run_hook 0 "$commit_type(API_v2/hooks-core): describe scoped change"
	run_hook 0 "$commit_type(API_v2/hooks-core)!: describe scoped breaking change"
done

# Only the subject is validated; bodies cannot invalidate or rescue it.
run_hook 0 $'docs: explain usage\n\nThis body is not a conventional subject.\nBREAKING CHANGE: remove legacy usage'
assert_rejected $'invalid subject\n\nfeat: this body cannot rescue the subject'
assert_rejected $'\nfeat: a blank subject cannot be rescued'

# Prefix exemptions must begin at the start of the subject.
for message in "prefix feat: misplaced type" "prefix Merge branch" "prefix fixup! fix: change" "prefix squash! fix: change"; do
	assert_rejected "$message"
done

for message in "Feat: uppercase type" "fix(): empty scope" "fix(two words): spaced scope" "fix(api.v2): dotted scope" "fix:missing separator space" "fix!!: duplicate marker" "fix(api)!!: duplicate marker" ""; do
	assert_rejected "$message"
done

echo "commit-msg regression tests passed"

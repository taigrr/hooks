#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
pre_commit="$repo_root/pre-commit"
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

run() {
	local expected_status="$1"
	shift
	set +e
	output=$("$@" 2>&1)
	status=$?
	set -e
	if [ "$status" -ne "$expected_status" ]; then
		echo "expected exit $expected_status, got $status" >&2
		echo "$output" >&2
		exit 1
	fi
	printf '%s' "$output"
}

assert_contains() {
	local haystack="$1"
	local needle="$2"
	if ! printf '%s' "$haystack" | grep -Fq "$needle"; then
		echo "expected output to contain: $needle" >&2
		echo "$haystack" >&2
		exit 1
	fi
}

assert_file_contains() {
	local file="$1"
	local needle="$2"
	if ! grep -Fq "$needle" "$file"; then
		echo "expected $file to contain: $needle" >&2
		cat "$file" >&2
		exit 1
	fi
}

# Exercise the inclusive size limit both with and without a HEAD commit.
check_size_boundary() {
	local boundary_file="boundary.bin"
	local limit_bytes=$((5 * 2**20))

	dd if=/dev/zero of="$boundary_file" bs=1M count=5 status=none
	git add "$boundary_file"
	run 0 env PATH="$no_lfs_bin" bash "$pre_commit"

	# An unstaged byte must not change the accepted index size.
	printf x >> "$boundary_file"
	run 0 env PATH="$no_lfs_bin" bash "$pre_commit"
	git add "$boundary_file"
	local result
	result=$(run 1 env PATH="$no_lfs_bin" bash "$pre_commit")
	assert_contains "$result" "File $boundary_file is 5MiB ($((limit_bytes + 1)) bytes)"
	assert_contains "$result" "Commit too large"
	git rm --cached --quiet "$boundary_file"
}

cd "$tmpdir"
git init --quiet
git config user.email test@example.com
git config user.name "Test User"

no_lfs_bin="$tmpdir/no-lfs-bin"
mkdir -p "$no_lfs_bin"
ln -s "$(command -v bash)" "$no_lfs_bin/bash"
ln -s "$(command -v git)" "$no_lfs_bin/git"
ln -s "$(command -v stat)" "$no_lfs_bin/stat"
check_size_boundary

printf 'small\n' > small.txt
git add small.txt
run 0 bash "$pre_commit"
git commit --quiet -m "test: add small file"
check_size_boundary

run 0 env PATH="$no_lfs_bin" bash "$pre_commit"

gitleaks_bin="$tmpdir/gitleaks-bin"
mkdir -p "$gitleaks_bin"
ln -s "$(command -v bash)" "$gitleaks_bin/bash"
ln -s "$(command -v git)" "$gitleaks_bin/git"
ln -s "$(command -v stat)" "$gitleaks_bin/stat"
cat >"$gitleaks_bin/gitleaks" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$tmpdir/gitleaks.log"
exit "\${GITLEAKS_EXIT:-0}"
EOF
chmod +x "$gitleaks_bin/gitleaks"
run 0 env PATH="$gitleaks_bin" bash "$pre_commit"
assert_file_contains "$tmpdir/gitleaks.log" "protect --staged --verbose --no-banner --no-color"
run 42 env PATH="$gitleaks_bin" GITLEAKS_EXIT=42 bash "$pre_commit"

rm small.txt
git add small.txt
run 0 bash "$pre_commit"
git commit --quiet -m "test: remove small file"

dd if=/dev/zero of=large.bin bs=1M count=6 status=none
git add large.bin
output=$(run 1 bash "$pre_commit")
assert_contains "$output" "File large.bin is 6MiB"
assert_contains "$output" "Commit too large"

# The index, not unstaged edits or removal, determines committed size.
printf 'small\n' > large.bin
output=$(run 1 bash "$pre_commit")
assert_contains "$output" "File large.bin is 6MiB"
rm large.bin
run 1 bash "$pre_commit"
git add large.bin

# A large unstaged version must not reject a small staged blob.
printf 'small\n' > partial.bin
git add partial.bin
dd if=/dev/zero of=partial.bin bs=1M count=6 status=none
run 0 bash "$pre_commit"

# Git-quoted paths (spaces, newlines, and glob characters) remain literal.
odd_path=$'odd space*\nfile.bin'
dd if=/dev/zero of="$odd_path" bs=1M count=6 status=none
git add "$odd_path"
output=$(run 1 bash "$pre_commit")
assert_contains "$output" "File $odd_path is 6MiB"

echo "pre-commit regression tests passed"

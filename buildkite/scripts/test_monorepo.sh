#!/bin/bash

# Unit tests for monorepo.sh
# Usage: ./test_monorepo.sh

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MONOREPO_SCRIPT="$SCRIPT_DIR/monorepo.sh"

# Test temp directory
TEST_DIR=""

# Mainline branches for excludeIf/includeIf tests
MAINLINE_BRANCHES=(mesa compatible develop master)
MAINLINE_BRANCHES_COMMA_SEPARATED="$(IFS=,; echo "${MAINLINE_BRANCHES[*]}")"
TEST_CLOSEST_ANCESTOR="develop"
TEST_NONMATCH_ANCESTOR="nonmatchingbranch"
TEST_CLOSEST_ANCESTOR_UPPER=$(echo "$TEST_CLOSEST_ANCESTOR" | tr '[:lower:]' '[:upper:]')
# Setup function
setup() {
  TEST_DIR=$(mktemp -d)
  mkdir -p "$TEST_DIR/jobs"
  mkdir -p "$TEST_DIR/.git"
  echo "test content" > "$TEST_DIR/git_diff.txt"
}



# Teardown function
teardown() {
  if [[ -n "$TEST_DIR" && -d "$TEST_DIR" ]]; then
    rm -rf "$TEST_DIR"
  fi
}

# Assert functions
assert_equals() {
  local expected="$1"
  local actual="$2"
  local message="${3:-}"

  TESTS_RUN=$((TESTS_RUN + 1))

  if [[ "$expected" == "$actual" ]]; then
    TESTS_PASSED=$((TESTS_PASSED + 1))
    echo -e "${GREEN}✓${NC} $message"
    return 0
  else
    TESTS_FAILED=$((TESTS_FAILED + 1))
    echo -e "${RED}✗${NC} $message"
    echo -e "  Expected: ${GREEN}$expected${NC}"
    echo -e "  Actual:   ${RED}$actual${NC}"
    return 1
  fi
}

# The assertions give the text to grep as a here-string, not through a pipe
# from echo. grep -q stops at the first match, and an echo that still writes
# then gets SIGPIPE; with pipefail the pipeline fails although the text is
# there.
assert_contains() {
  local haystack="$1"
  local needle="$2"
  local message="${3:-}"

  TESTS_RUN=$((TESTS_RUN + 1))

  if grep -aqF "$needle" <<< "$haystack"; then
    TESTS_PASSED=$((TESTS_PASSED + 1))
    echo -e "${GREEN}✓${NC} $message"
    return 0
  else
    TESTS_FAILED=$((TESTS_FAILED + 1))
    echo -e "${RED}✗${NC} $message"
    echo -e "  Expected to find: ${GREEN}$needle${NC}"
    echo -e "  In: ${RED}$haystack${NC}"
    return 1
  fi
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local message="${3:-}"

  TESTS_RUN=$((TESTS_RUN + 1))

  if ! grep -qF "$needle" <<< "$haystack"; then
    TESTS_PASSED=$((TESTS_PASSED + 1))
    echo -e "${GREEN}✓${NC} $message"
    return 0
  else
    TESTS_FAILED=$((TESTS_FAILED + 1))
    echo -e "${RED}✗${NC} $message"
    echo -e "  Expected NOT to find: ${RED}$needle${NC}"
    echo -e "  In: $haystack"
    return 1
  fi
}

# Source the functions from monorepo_lib.sh for unit testing
source_monorepo_functions() {
  source "$SCRIPT_DIR/monorepo_lib.sh"
}

# find_closest_ancestor in a throwaway repo: master's commit is also the tip of
# compatible and develop (the state after a forward merge), and develop has one
# commit more.
test_find_closest_ancestor() {
  local repo="$TEST_DIR/ancestry"
  git init -q "$repo"
  (
    cd "$repo"
    git -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
    git update-ref refs/remotes/origin/master HEAD
    git update-ref refs/remotes/origin/compatible HEAD
    git -c user.name=t -c user.email=t@t commit -q --allow-empty -m develop-only
    git update-ref refs/remotes/origin/develop HEAD
    git update-ref refs/remotes/origin/mesa HEAD~1
    git checkout -q --detach HEAD~1
  )

  local MAINLINE_BRANCHES=(master compatible mesa develop)
  closest() {
    (cd "$repo" && BUILDKITE_BRANCH="$1" BUILDKITE_PULL_REQUEST_BASE_BRANCH="$2" \
      find_closest_ancestor 2>/dev/null)
  }

  assert_equals "master" "$(closest master "")" \
    "find_closest_ancestor: a master build wins the tie"
  assert_equals "compatible" "$(closest compatible "")" \
    "find_closest_ancestor: a compatible build wins the tie"
  assert_equals "compatible" "$(closest my-feature compatible)" \
    "find_closest_ancestor: a PR's base branch wins the tie"
  # develop contains this commit, so it ties too, and it is listed last.
  assert_equals "develop" "$(closest my-feature "")" \
    "find_closest_ancestor: with no preference the last tied branch wins"

  (cd "$repo" && git checkout -q --detach origin/develop)
  assert_equals "develop" "$(closest master "")" \
    "find_closest_ancestor: a strictly closer branch beats the preference"

  # A listed branch with no origin ref has no merge-base; it is skipped, so it
  # does not read as distance 0 and win over the real base of the PR.
  (
    cd "$repo"
    git checkout -q --detach origin/compatible
    git -c user.name=t -c user.email=t@t commit -q --allow-empty -m pr-change
  )
  local MAINLINE_BRANCHES=(master compatible gone develop)
  assert_equals "compatible" "$(closest my-feature compatible)" \
    "find_closest_ancestor: a branch missing from origin is skipped"
  # compatible and develop tie here; with no usable preference the last wins.
  assert_equals "develop" "$(closest my-feature gone)" \
    "find_closest_ancestor: a PR base missing from origin falls back to distance"

  # A merge-back into develop: develop merged into compatible after compatible
  # gained three commits, so compatible is 2 commits away and develop 4.
  (
    cd "$repo"
    git checkout -q --detach origin/compatible
    for i in 1 2 3; do
      git -c user.name=t -c user.email=t@t commit -q --allow-empty -m "compatible-$i"
    done
    git update-ref refs/remotes/origin/compatible HEAD
    git -c user.name=t -c user.email=t@t merge -q --no-ff --no-edit origin/develop
  )
  local MAINLINE_BRANCHES=(master compatible develop)
  assert_equals "compatible" "$(closest merge-back "")" \
    "find_closest_ancestor: by distance a merge-back is closest to compatible"
  assert_equals "develop" "$(closest merge-back develop)" \
    "find_closest_ancestor: a PR's mainline base branch beats a closer branch"
  assert_equals "compatible" "$(closest merge-back my-parent-pr)" \
    "find_closest_ancestor: a non-mainline PR base falls back to distance"
}

# Test: has_matching_tags with filter_any mode
test_has_matching_tags_any() {
  echo -e "\n${YELLOW}Testing: has_matching_tags (any mode)${NC}"

  local tags="- 'Lint'
- 'Stable'
- 'Mesa'"

  # Test matching one tag
  local result
  result=$(has_matching_tags "$tags" true false "lint")
  assert_equals "1" "$result" "Should match when one tag matches (any mode)"

  result=$(has_matching_tags "$tags" true false "stable")
  assert_equals "1" "$result" "Should match case-insensitive (any mode)"

  result=$(has_matching_tags "$tags" true false "unknown")
  assert_equals "0" "$result" "Should not match when no tags match (any mode)"

  result=$(has_matching_tags "$tags" true false "lint" "unknown")
  assert_equals "1" "$result" "Should match when at least one tag matches (any mode)"
}

# Test: has_matching_tags with filter_all mode
test_has_matching_tags_all() {
  echo -e "\n${YELLOW}Testing: has_matching_tags (all mode)${NC}"

  local tags="- 'Lint'
- 'Stable'
- 'Mesa'"

  local result
  result=$(has_matching_tags "$tags" false true "lint" "stable")
  assert_equals "1" "$result" "Should match when all tags match (all mode)"

  result=$(has_matching_tags "$tags" false true "lint" "unknown")
  assert_equals "0" "$result" "Should not match when not all tags match (all mode)"

  result=$(has_matching_tags "$tags" false true "lint" "stable" "mesa")
  assert_equals "1" "$result" "Should match case-insensitive all tags (all mode)"
}

# Test: scope_matches
test_scope_matches() {
  echo -e "\n${YELLOW}Testing: scope_matches${NC}"

  local scope="- 'PullRequest'
- 'Nightly'
- 'MainlineNightly'"

  local result
  result=$(scope_matches "$scope" "pullrequest")
  assert_equals "1" "$result" "Should match scope case-insensitive"

  result=$(scope_matches "$scope" "nightly")
  assert_equals "1" "$result" "Should match scope 'nightly'"

  result=$(scope_matches "$scope" "release")
  assert_equals "0" "$result" "Should not match when scope not present"

  result=$(scope_matches "$scope" "pullrequest" "release")
  assert_equals "1" "$result" "Should match when at least one scope matches"
}

# Test: select_job with full selection
test_select_job_full() {
  echo -e "\n${YELLOW}Testing: select_job (full mode)${NC}"

  local result
  result=$(select_job true false "/tmp/test.yml" "TestJob" "/tmp/diff.txt")
  assert_equals "1" "$result" "Should select all jobs in full mode"
}

# Test: select_job with triaged selection
test_select_job_triaged() {
  echo -e "\n${YELLOW}Testing: select_job (triaged mode)${NC}"

  # Create test files
  cat > "$TEST_DIR/TestJob.yml" << 'EOF'
spec:
  name: TestJob
EOF

  # Test when dirty pattern matches
  echo "^src/.*\.rs$" > "$TEST_DIR/TestJob.dirtywhen"
  echo "src/main.rs" > "$TEST_DIR/diff_match.txt"

  local result
  result=$(select_job false true "$TEST_DIR/TestJob.yml" "TestJob" "$TEST_DIR/diff_match.txt")
  assert_equals "1" "$result" "Should select job when dirty pattern matches"

  # Test when dirty pattern doesn't match
  echo "docs/README.md" > "$TEST_DIR/diff_nomatch.txt"
  result=$(select_job false true "$TEST_DIR/TestJob.yml" "TestJob" "$TEST_DIR/diff_nomatch.txt")
  assert_equals "0" "$result" "Should not select job when dirty pattern doesn't match"
}

# Test: check_exclude_if with no excludeIf
test_check_exclude_if_no_conditions() {
  echo -e "\n${YELLOW}Testing: check_exclude_if (no conditions)${NC}"

  cat > "$TEST_DIR/NoExclude.yml" << 'EOF'
spec:
  name: NoExclude
  tags: [Lint]
  scope: [PullRequest]
EOF

  local result
  result=$(check_exclude_if "$TEST_DIR/NoExclude.yml" "NoExclude" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "Should not exclude when no excludeIf present"
}

# Test: check_exclude_if with matching ancestor
test_check_exclude_if_matching() {
  echo -e "\n${YELLOW}Testing: check_exclude_if (matching ancestor)${NC}"

  cat > "$TEST_DIR/ExcludeMatch.yml" << EOF
spec:
  name: ExcludeMatch
  tags: [Lint]
  scope: [PullRequest]
  excludeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Test exclusion"
EOF

  local result output
  output=$(check_exclude_if "$TEST_DIR/ExcludeMatch.yml" "ExcludeMatch" "$TEST_CLOSEST_ANCESTOR" 2>&1)
  result=$(echo "$output" | tail -1)

  assert_equals "1" "$result" "Should exclude when ancestor matches"
  assert_contains "$output" "excluded based on excludeIf condition" "Should show exclusion message"
}

# Test: check_exclude_if with non-matching ancestor
test_check_exclude_if_not_matching() {
  echo -e "\n${YELLOW}Testing: check_exclude_if (non-matching ancestor)${NC}"

  cat > "$TEST_DIR/ExcludeNoMatch.yml" << EOF
spec:
  name: ExcludeNoMatch
  tags: [Lint]
  scope: [PullRequest]
  excludeIf:
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Test exclusion"
EOF

  local result
  result=$(check_exclude_if "$TEST_DIR/ExcludeNoMatch.yml" "ExcludeNoMatch" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "Should not exclude when ancestor doesn't match"
}

# Test: check_exclude_if with non-ancestor excludeIf items
test_check_exclude_if_skip_non_ancestor() {
  echo -e "\n${YELLOW}Testing: check_exclude_if (skip non-ancestor items)${NC}"

  cat > "$TEST_DIR/ExcludeMixed.yml" << EOF
spec:
  name: ExcludeMixed
  tags: [Lint]
  scope: [PullRequest]
  excludeIf:
    - someOtherField: value
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Test exclusion"
    - futureType: something
EOF

  local result output
  output=$(check_exclude_if "$TEST_DIR/ExcludeMixed.yml" "ExcludeMixed" "$TEST_CLOSEST_ANCESTOR" 2>&1)
  result=$(echo "$output" | tail -1)

  assert_equals "0" "$result" "Should not exclude when no ancestor matches"
  assert_contains "$output" "Skipping excludeIf" "Should show skip messages for non-ancestor items"
}

# Test: check_exclude_if case-insensitive matching
# Note: dhall produces branch names with capital letters (e.g., "Mesa")
# while git branch names may be lowercase (e.g., "mesa"), so comparison must be case-insensitive
test_check_exclude_if_exact_case() {
  echo -e "\n${YELLOW}Testing: check_exclude_if (case-insensitive matching)${NC}"

  cat > "$TEST_DIR/ExcludeCase.yml" << EOF
spec:
  name: ExcludeCase
  tags: [Lint]
  scope: [PullRequest]
  excludeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR_UPPER
      reason: "Test case insensitive"
EOF

  local result
  result=$(check_exclude_if "$TEST_DIR/ExcludeCase.yml" "ExcludeCase" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "Should exclude with case-insensitive matching"
}

# Test: check_include_if with no includeIf
test_check_include_if_no_conditions() {
  echo -e "\n${YELLOW}Testing: check_include_if (no conditions)${NC}"

  cat > "$TEST_DIR/NoInclude.yml" << 'EOF'
spec:
  name: NoInclude
  tags: [Lint]
  scope: [PullRequest]
EOF

  local result
  result=$(check_include_if "$TEST_DIR/NoInclude.yml" "NoInclude" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "Should include by default when no includeIf present"
}

# Test: check_include_if with matching ancestor
test_check_include_if_matching() {
  echo -e "\n${YELLOW}Testing: check_include_if (matching ancestor)${NC}"

  cat > "$TEST_DIR/IncludeMatch.yml" << EOF
spec:
  name: IncludeMatch
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Only run on Mesa descendants"
EOF

  local result output
  output=$(check_include_if "$TEST_DIR/IncludeMatch.yml" "IncludeMatch" "$TEST_CLOSEST_ANCESTOR" 2>&1)
  result=$(echo "$output" | tail -1)

  assert_equals "1" "$result" "Should include when ancestor matches"
  assert_contains "$output" "included based on includeIf condition" "Should show inclusion message"
}

# Test: check_include_if with non-matching ancestor
test_check_include_if_not_matching() {
  echo -e "\n${YELLOW}Testing: check_include_if (non-matching ancestor)${NC}"

  cat > "$TEST_DIR/IncludeNoMatch.yml" << EOF
spec:
  name: IncludeNoMatch
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Only run on Develop descendants"
EOF

  local result output
  output=$(check_include_if "$TEST_DIR/IncludeNoMatch.yml" "IncludeNoMatch" "$TEST_CLOSEST_ANCESTOR" 2>&1)
  result=$(echo "$output" | tail -1)

  assert_equals "0" "$result" "Should exclude when ancestor doesn't match any includeIf condition"
  assert_contains "$output" "none of the includeIf conditions matched" "Should show exclusion message"
}

# Test: check_include_if with multiple conditions (one matches)
test_check_include_if_multiple_one_matches() {
  echo -e "\n${YELLOW}Testing: check_include_if (multiple conditions, one matches)${NC}"

  cat > "$TEST_DIR/IncludeMultiple.yml" << EOF
spec:
  name: IncludeMultiple
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Run on closest"
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Run on non-matching"
    - ancestor: nonexistent
      reason: "Run on nonexistent"
EOF

  local result
  result=$(check_include_if "$TEST_DIR/IncludeMultiple.yml" "IncludeMultiple" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "Should include when at least one includeIf condition matches"
}

# Test: check_include_if with multiple conditions (none match)
test_check_include_if_multiple_none_match() {
  echo -e "\n${YELLOW}Testing: check_include_if (multiple conditions, none match)${NC}"

  cat > "$TEST_DIR/IncludeNoneMatch.yml" << EOF
spec:
  name: IncludeNoneMatch
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Run on non-matching"
    - ancestor: nonexistent
      reason: "Run on nonexistent"
EOF

  local result
  result=$(check_include_if "$TEST_DIR/IncludeNoneMatch.yml" "IncludeNoneMatch" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "Should exclude when no includeIf conditions match"
}

# Test: check_include_if case-insensitive matching
# Note: dhall produces branch names with capital letters (e.g., "Mesa")
# while git branch names may be lowercase (e.g., "mesa"), so comparison must be case-insensitive
test_check_include_if_exact_case() {
  echo -e "\n${YELLOW}Testing: check_include_if (case-insensitive matching)${NC}"

  cat > "$TEST_DIR/IncludeCase.yml" << EOF
spec:
  name: IncludeCase
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR_UPPER
      reason: "Test case insensitive"
EOF

  local result
  result=$(check_include_if "$TEST_DIR/IncludeCase.yml" "IncludeCase" "$TEST_CLOSEST_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "Should include with case-insensitive matching"
}

# Test: check_include_if with non-ancestor includeIf items
test_check_include_if_skip_non_ancestor() {
  echo -e "\n${YELLOW}Testing: check_include_if (skip non-ancestor items)${NC}"

  cat > "$TEST_DIR/IncludeMixed.yml" << EOF
spec:
  name: IncludeMixed
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - someOtherField: value
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Run on Mesa"
    - futureType: something
EOF

  local result output
  output=$(check_include_if "$TEST_DIR/IncludeMixed.yml" "IncludeMixed" "$TEST_CLOSEST_ANCESTOR" 2>&1)
  result=$(echo "$output" | tail -1)

  assert_equals "1" "$result" "Should include when at least one ancestor condition matches"
  assert_contains "$output" "Skipping includeIf" "Should show skip messages for non-ancestor items"
}

# Write the network files that codebase_targets_unreleased_network reads.
write_network_files() {
  echo "$1" > "$TEST_DIR/MINA_CODEBASE_NETWORK"
  echo "$2" > "$TEST_DIR/MINA_MAINNET_NETWORK"
}

# Test: codebase_targets_unreleased_network
test_codebase_targets_unreleased_network() {
  echo -e "\n${YELLOW}Testing: codebase_targets_unreleased_network${NC}"

  local result
  write_network_files starlight mesa
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" codebase_targets_unreleased_network 2>/dev/null)
  assert_equals "true" "$result" "Targets an unreleased network when the networks differ"

  write_network_files mesa mesa
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" codebase_targets_unreleased_network 2>/dev/null)
  assert_equals "false" "$result" "Targets mainnet when the networks are the same"

  rm "$TEST_DIR/MINA_CODEBASE_NETWORK"
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" codebase_targets_unreleased_network 2>/dev/null)
  assert_equals "false" "$result" "Targets mainnet when a network file is missing"
  rm -f "$TEST_DIR/MINA_MAINNET_NETWORK"
}

# Test: includeIf and excludeIf on the network the codebase targets
test_check_network_conditions() {
  echo -e "\n${YELLOW}Testing: includeIf/excludeIf on the targeted network${NC}"

  local flag
  for flag in true false; do
    cat > "$TEST_DIR/Network_${flag}.yml" << EOF
spec:
  name: Network_${flag}
  tags: [Lint]
  scope: [PullRequest]
  includeIf:
    - codebaseTargetsUnreleasedNetwork: ${flag}
      reason: "Test network condition"
  excludeIf:
    - codebaseTargetsUnreleasedNetwork: ${flag}
      reason: "Test network condition"
EOF
  done

  local result
  write_network_files starlight mesa
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_include_if "$TEST_DIR/Network_true.yml" "Network_true" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "includeIf true holds on an unreleased network"
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_include_if "$TEST_DIR/Network_false.yml" "Network_false" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "includeIf false fails on an unreleased network"
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_exclude_if "$TEST_DIR/Network_true.yml" "Network_true" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "excludeIf true holds on an unreleased network"

  write_network_files mesa mesa
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_include_if "$TEST_DIR/Network_true.yml" "Network_true" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "includeIf true fails on mainnet's network"
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_include_if "$TEST_DIR/Network_false.yml" "Network_false" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "1" "$result" "includeIf false holds on mainnet's network"
  result=$(MINA_NETWORK_FILES_DIR="$TEST_DIR" check_exclude_if "$TEST_DIR/Network_true.yml" "Network_true" "$TEST_NONMATCH_ANCESTOR" 2>/dev/null)
  assert_equals "0" "$result" "excludeIf true fails on mainnet's network"

  rm -f "$TEST_DIR/MINA_CODEBASE_NETWORK" "$TEST_DIR/MINA_MAINNET_NETWORK"
}

# Test: Integration test - full script execution
test_integration_full_selection() {
  echo -e "\n${YELLOW}Testing: Integration - full selection${NC}"

  cat > "$TEST_DIR/jobs/IntegrationTest.yml" << 'EOF'
spec:
  name: IntegrationTest
  path: Test
  tags:
    - Lint
  scope:
    - PullRequest
EOF
  echo "^.*$" > "$TEST_DIR/jobs/IntegrationTest.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "Including job IntegrationTest" "Should include matching job"
  assert_contains "$output" "Dry run enabled" "Should show dry run message"
}

# Test: Integration test - tag filtering
test_integration_tag_filtering() {
  echo -e "\n${YELLOW}Testing: Integration - tag filtering${NC}"

  cat > "$TEST_DIR/jobs/TagFilterTest.yml" << 'EOF'
spec:
  name: TagFilterTest
  path: Test
  tags:
    - Build
  scope:
    - PullRequest
EOF
  echo "^.*$" > "$TEST_DIR/jobs/TagFilterTest.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "rejected job due to tags mismatch" "Should reject job with non-matching tags"
}

# Test: Integration test - scope filtering
test_integration_scope_filtering() {
  echo -e "\n${YELLOW}Testing: Integration - scope filtering${NC}"

  cat > "$TEST_DIR/jobs/ScopeFilterTest.yml" << 'EOF'
spec:
  name: ScopeFilterTest
  path: Test
  tags:
    - Lint
  scope:
    - Release
EOF
  echo "^.*$" > "$TEST_DIR/jobs/ScopeFilterTest.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "rejected job due to scope mismatch" "Should reject job with non-matching scope"
}

# Test: Integration test - includeIf with matching ancestor
test_integration_include_if_matching() {
  echo -e "\n${YELLOW}Testing: Integration - includeIf matching${NC}"

  cat > "$TEST_DIR/jobs/IncludeIfMatch.yml" << EOF
spec:
  name: IncludeIfMatch
  path: Test
  tags:
    - Lint
  scope:
    - PullRequest
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Only run on Develop descendants"
EOF
  echo "^.*$" > "$TEST_DIR/jobs/IncludeIfMatch.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "included based on includeIf condition" "Should show includeIf inclusion message"
  assert_contains "$output" "Including job IncludeIfMatch" "Should include job when includeIf matches"
}

# Test: Integration test - includeIf with non-matching ancestor
test_integration_include_if_not_matching() {
  echo -e "\n${YELLOW}Testing: Integration - includeIf not matching${NC}"

  cat > "$TEST_DIR/jobs/IncludeIfNoMatch.yml" << 'EOF'
spec:
  name: IncludeIfNoMatch
  path: Test
  tags:
    - Lint
  scope:
    - PullRequest
  includeIf:
    - ancestor: nonexistent
      reason: "Only run on Nonexistent descendants"
EOF
  echo "^.*$" > "$TEST_DIR/jobs/IncludeIfNoMatch.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "none of the includeIf conditions matched" "Should show includeIf exclusion message"
  assert_not_contains "$output" "Including job IncludeIfNoMatch" "Should not include job when includeIf doesn't match"
}

# Test: Integration test - dependency resolution
# A job selected by dirty-when must pull in the build jobs it depends on, even
# when those builds' own dirty-when did not match the change set. This is the
# case that used to break: modifying a bench file triggers the bench but not the
# apps/package build it needs.
test_integration_dependency_resolution() {
  echo -e "\n${YELLOW}Testing: Integration - dependency resolution${NC}"

  # Bench job: selected by dirty-when, depends on a build job's package step.
  cat > "$TEST_DIR/jobs/DepBench.yml" << 'EOF'
spec:
  name: DepBench
  path: Bench
  tags:
    - DepTest
  scope:
    - PullRequest
pipeline:
  steps:
    - key: dep-bench-run
      depends_on:
        - step: _DepBuild-build-deb-pkg
EOF
  echo "bench" > "$TEST_DIR/jobs/DepBench.dirtywhen"

  # Package build: dirty-when does NOT match the bench change; depends on apps.
  cat > "$TEST_DIR/jobs/DepBuild.yml" << 'EOF'
spec:
  name: DepBuild
  path: Release
  tags:
    - DepTest
  scope:
    - PullRequest
pipeline:
  steps:
    - key: _DepBuild-build-deb-pkg
      depends_on:
        - step: _DepBuildApps-build-apps
EOF
  echo "^src/" > "$TEST_DIR/jobs/DepBuild.dirtywhen"

  # Apps build: transitive dependency, also not matched by the change.
  cat > "$TEST_DIR/jobs/DepBuildApps.yml" << 'EOF'
spec:
  name: DepBuildApps
  path: Release
  tags:
    - DepTest
  scope:
    - PullRequest
pipeline:
  steps:
    - key: _DepBuildApps-build-apps
EOF
  echo "^src/" > "$TEST_DIR/jobs/DepBuildApps.dirtywhen"

  # Change set touches only a bench file: matches DepBench, not the builds.
  echo "buildkite/scripts/bench/run.sh" > "$TEST_DIR/dep_diff.txt"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags deptest \
    --filter-mode any \
    --selection-mode triaged \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/dep_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "Including job DepBench" "Bench job selected by dirty-when"
  assert_contains "$output" "Including dependency job DepBuild" "Package build pulled in as a dependency"
  assert_contains "$output" "Including dependency job DepBuildApps" "Transitive apps build pulled in"
  assert_contains "$output" "skipping upload for job: DepBuild" "Dependency build is in the upload set"
  assert_contains "$output" "skipping upload for job: DepBuildApps" "Transitive dependency is in the upload set"
}

# Test: Integration test - dependency deduplication
# When two selected jobs share a dependency, that dependency is uploaded once.
test_integration_dependency_dedup() {
  echo -e "\n${YELLOW}Testing: Integration - dependency dedup (no duplicate uploads)${NC}"

  # Second bench that also depends on the same DepBuild package step.
  cat > "$TEST_DIR/jobs/DepBench2.yml" << 'EOF'
spec:
  name: DepBench2
  path: Bench
  tags:
    - DepTest
  scope:
    - PullRequest
pipeline:
  steps:
    - key: dep-bench2-run
      depends_on:
        - step: _DepBuild-build-deb-pkg
EOF
  echo "bench" > "$TEST_DIR/jobs/DepBench2.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags deptest \
    --filter-mode any \
    --selection-mode triaged \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/dep_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  # DepBuild is a shared dependency of DepBench and DepBench2, uploaded once.
  local build_uploads
  build_uploads=$(echo "$output" | grep -c "skipping upload for job: DepBuild$" || true)
  assert_equals "1" "$build_uploads" "Shared dependency DepBuild uploaded exactly once"
}

# Test: Integration test - dependency NOT pulled when it is selectable on its own.
# In full mode (and in multi-phase runs generally) a dependency is uploaded by
# its own triage step, so pulling it here would duplicate the step key. Only
# dependencies that triage would reject (e.g. dirty-when miss) should be pulled.
test_integration_dependency_skip_when_selectable() {
  echo -e "\n${YELLOW}Testing: Integration - dependency not pulled when selectable${NC}"

  # A test that depends on a build carrying a different tag (its own "phase").
  cat > "$TEST_DIR/jobs/FullDepTest.yml" << 'EOF'
spec:
  name: FullDepTest
  path: Test
  tags:
    - FullDep
  scope:
    - PullRequest
pipeline:
  steps:
    - key: full-dep-test-run
      depends_on:
        - step: _FullDepBuild-build-deb-pkg
EOF
  echo "^.*$" > "$TEST_DIR/jobs/FullDepTest.dirtywhen"

  cat > "$TEST_DIR/jobs/FullDepBuild.yml" << 'EOF'
spec:
  name: FullDepBuild
  path: Release
  tags:
    - BuildOnly
  scope:
    - PullRequest
pipeline:
  steps:
    - key: _FullDepBuild-build-deb-pkg
EOF
  echo "^.*$" > "$TEST_DIR/jobs/FullDepBuild.dirtywhen"

  # Full selection: every job is selected on its own, so the build is uploaded
  # by its own step and must NOT be pulled as a dependency.
  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags fulldep \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "Including job FullDepTest" "Dependent test is selected"
  assert_not_contains "$output" "Including dependency job FullDepBuild" "Selectable build is NOT pulled as a dependency"
}

# Test: Integration test - both excludeIf and includeIf (includeIf matches, excludeIf doesn't)
test_integration_both_include_exclude_include_wins() {
  echo -e "\n${YELLOW}Testing: Integration - includeIf matches, excludeIf doesn't${NC}"

  cat > "$TEST_DIR/jobs/BothIncludeWins.yml" << EOF
spec:
  name: BothIncludeWins
  path: Test
  tags:
    - Lint
  scope:
    - PullRequest
  excludeIf:
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Exclude on Mesa"
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Include on Develop"
EOF
  echo "^.*$" > "$TEST_DIR/jobs/BothIncludeWins.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "Including job BothIncludeWins" "Should include job when includeIf matches and excludeIf doesn't"
}

# Test: Integration test - both excludeIf and includeIf (excludeIf matches)
test_integration_both_include_exclude_exclude_wins() {
  echo -e "\n${YELLOW}Testing: Integration - excludeIf matches (takes priority)${NC}"

  cat > "$TEST_DIR/jobs/BothExcludeWins.yml" << EOF
spec:
  name: BothExcludeWins
  path: Test
  tags:
    - Lint
  scope:
    - PullRequest
  excludeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Exclude on Develop"
  includeIf:
    - ancestor: $TEST_CLOSEST_ANCESTOR
      reason: "Include on Develop"
    - ancestor: $TEST_NONMATCH_ANCESTOR
      reason: "Include on Mesa"
EOF
  echo "^.*$" > "$TEST_DIR/jobs/BothExcludeWins.dirtywhen"

  local output
  output=$(FORCE_CLOSEST_ANCESTOR="$TEST_CLOSEST_ANCESTOR" "$MONOREPO_SCRIPT" \
    --scopes pullrequest \
    --tags lint \
    --filter-mode any \
    --selection-mode full \
    --jobs "$TEST_DIR/jobs" \
    --git-diff-file "$TEST_DIR/git_diff.txt" \
    --mainline-branches "$MAINLINE_BRANCHES_COMMA_SEPARATED" \
    --dry-run 2>&1 || true)

  assert_contains "$output" "excluded based on excludeIf condition" "Should show excludeIf message"
  assert_not_contains "$output" "Including job BothExcludeWins" "Should not include job when excludeIf matches (even if includeIf also matches)"
}

# Main test runner
main() {
  echo -e "${YELLOW}========================================${NC}"
  echo -e "${YELLOW}Running monorepo.sh Unit Tests${NC}"
  echo -e "${YELLOW}========================================${NC}"

  # Check if monorepo.sh exists
  if [[ ! -f "$MONOREPO_SCRIPT" ]]; then
    echo -e "${RED}Error: monorepo.sh not found at $MONOREPO_SCRIPT${NC}"
    exit 1
  fi

  # Check for required tools
  for tool in yq git; do
    if ! command -v "$tool" &> /dev/null; then
      echo -e "${RED}Error: Required tool '$tool' is not installed${NC}"
      exit 1
    fi
  done

  setup

  # Source functions for unit testing
  source_monorepo_functions

  # Run unit tests
  test_has_matching_tags_any
  test_has_matching_tags_all
  test_scope_matches
  test_select_job_full
  test_select_job_triaged
  test_check_exclude_if_no_conditions
  test_check_exclude_if_matching
  test_check_exclude_if_not_matching
  test_check_exclude_if_skip_non_ancestor
  test_check_exclude_if_exact_case
  test_check_include_if_no_conditions
  test_check_include_if_matching
  test_check_include_if_not_matching
  test_check_include_if_multiple_one_matches
  test_check_include_if_multiple_none_match
  test_check_include_if_exact_case
  test_check_include_if_skip_non_ancestor
  test_codebase_targets_unreleased_network
  test_check_network_conditions
  test_find_closest_ancestor

  # Run integration tests
  test_integration_full_selection
  test_integration_tag_filtering
  test_integration_scope_filtering
  test_integration_include_if_not_matching
  test_integration_dependency_resolution
  test_integration_dependency_dedup
  test_integration_dependency_skip_when_selectable

  teardown

  # Print summary
  echo -e "\n${YELLOW}========================================${NC}"
  echo -e "${YELLOW}Test Summary${NC}"
  echo -e "${YELLOW}========================================${NC}"
  echo -e "Tests run:    $TESTS_RUN"
  echo -e "${GREEN}Tests passed: $TESTS_PASSED${NC}"

  if [[ $TESTS_FAILED -gt 0 ]]; then
    echo -e "${RED}Tests failed: $TESTS_FAILED${NC}"
    exit 1
  else
    echo -e "${GREEN}All tests passed!${NC}"
    exit 0
  fi
}

# Run tests
main "$@"

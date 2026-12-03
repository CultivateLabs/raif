#!/usr/bin/env bash
# Sets a PR's ci:, ai-review: and "Ready to merge" labels from its live state.
#
#   .github/scripts/pr_state.sh <pr-number> [--dry-run]
#
# Env: REPO (owner/name), GH_TOKEN.
#
# Every call re-reads everything and writes the full result, so calls that land out
# of order still leave the right labels. Labels are written with GITHUB_TOKEN, which
# raises no `labeled` event: pr-state.yml starts from workflow_run instead.
set -uo pipefail

pr="${1:-}"
dry_run=false
[[ "${2:-}" == "--dry-run" ]] && dry_run=true

if ! [[ "$pr" =~ ^[0-9]+$ ]]; then
  echo "::error::usage: pr_state.sh <pr-number> [--dry-run]"
  exit 1
fi
: "${REPO:?REPO must be set to owner/name}"

# GraphQL reports bot logins without the [bot] suffix. A login missing here means
# its threads do not close the merge gate.
ai_reviewers='["claude", "chatgpt-codex-connector", "copilot-pull-request-reviewer"]'

pr_json="$(gh pr view "$pr" -R "$REPO" --json state,isDraft,headRefOid,reviewDecision,labels)" || {
  echo "::error::Could not read PR #${pr}."
  exit 1
}

if [[ "$(jq -r '.state' <<<"$pr_json")" != "OPEN" ]]; then
  echo "PR #${pr} is not open. Nothing to do."
  exit 0
fi

head_sha="$(jq -r '.headRefOid' <<<"$pr_json")"
is_draft="$(jq -r '.isDraft' <<<"$pr_json")"
review_decision="$(jq -r '.reviewDecision // ""' <<<"$pr_json")"
labels="$(jq -r '.labels[].name' <<<"$pr_json")"

has_label() { grep -qxF "$1" <<<"$labels"; }

# CI: the newest pull_request run of ci.yml at the head commit for this PR. Another PR
# can share the head commit, so a run that lists this PR wins. A fork's run lists no
# PR at all, so the newest run that lists none comes next. A cancelled run with no
# successor gives no verdict, so it clears the family rather than claim failure.
ci_run="$(gh api "repos/${REPO}/actions/workflows/ci.yml/runs?head_sha=${head_sha}&event=pull_request&per_page=30" \
  --jq ".workflow_runs as \$runs
        | [\$runs[] | select(any(.pull_requests[]; .number == ${pr}))][0]
          // [\$runs[] | select(.pull_requests | length == 0)][0]
          // {}
        | \"\\(.status // \"\")\\t\\(.conclusion // \"\")\"")" || {
  echo "::error::Could not read CI runs for ${head_sha}."
  exit 1
}
IFS=$'\t' read -r ci_status ci_conclusion <<<"$ci_run"
case "${ci_status}:${ci_conclusion}" in
  ":") ci_label="" ;;
  completed:success) ci_label="ci:passed" ;;
  completed:cancelled | completed:skipped) ci_label="" ;;
  completed:*) ci_label="ci:failed" ;;
  *) ci_label="ci:running" ;;
esac

# A thread belongs to whoever wrote its first comment; replies are often human.
# --paginate follows pageInfo, so a PR with more than 100 threads is read in full.
# A failed page must stop the script: `jq -s` turns no input into [], which would
# count as "no unresolved threads" and open the gate. So the gh status is checked
# before the pages are joined.
raw_threads="$(gh api graphql --paginate -F owner="${REPO%/*}" -F repo="${REPO#*/}" -F number="$pr" -f query='
  query($owner: String!, $repo: String!, $number: Int!, $endCursor: String) {
    repository(owner: $owner, name: $repo) {
      pullRequest(number: $number) {
        reviewThreads(first: 100, after: $endCursor) {
          nodes { isResolved comments(first: 1) { nodes { author { login } } } }
          pageInfo { hasNextPage endCursor }
        }
      }
    }
  }' --jq '.data.repository.pullRequest.reviewThreads.nodes[]
           | {resolved: .isResolved, author: .comments.nodes[0].author.login}')" || {
  echo "::error::Could not read review threads for #${pr}."
  exit 1
}
threads="$(jq -s '.' <<<"$raw_threads")" || {
  echo "::error::Could not parse review threads for #${pr}."
  exit 1
}
read -r ai_total ai_unresolved < <(jq -r --argjson bots "$ai_reviewers" '
  [.[] | select(.author as $a | $bots | index($a))]
  | "\(length) \([.[] | select(.resolved == false)] | length)"' <<<"$threads")

# claude-code-review.yml owns ai-review:running and puts ai-review:complete on when
# its review ends. While running is on, inline comments of a review in flight land
# one at a time, so the family stays as it is.
ai_label="keep"
if has_label "ai-review:running"; then
  ai_label="keep"
elif ((ai_unresolved > 0)); then
  ai_label="ai-review:issues-found"
elif ((ai_total > 0)) || grep -q '^ai-review:' <<<"$labels"; then
  ai_label="ai-review:complete"
fi

gate_failures=()
[[ "$is_draft" == "true" ]] && gate_failures+=("draft")
[[ "$review_decision" == "APPROVED" ]] || gate_failures+=("review decision is ${review_decision:-none}")
[[ "$ci_label" == "ci:passed" ]] || gate_failures+=("CI is ${ci_label:-not reported}")
((ai_unresolved == 0)) || gate_failures+=("${ai_unresolved} unresolved AI thread(s)")

echo "PR #${pr} at ${head_sha:0:7}: CI ${ci_status:-none}/${ci_conclusion:-none}, AI threads ${ai_unresolved}/${ai_total} unresolved, review ${review_decision:-none}"

write_failed=0
edit() {
  echo "  $*"
  [[ "$dry_run" == true ]] && return 0
  gh issue edit "$pr" -R "$REPO" "$@" >/dev/null || {
    echo "::error::gh issue edit $* failed on #${pr}."
    write_failed=1
  }
}

# Sets one member of a prefix: family (or none, when target is empty) and removes the
# others, so the family can never hold two contradicting states.
set_family() {
  local prefix="$1" target="$2" label
  if [[ -n "$target" ]] && ! has_label "$target"; then
    edit --add-label "$target"
  fi
  while IFS= read -r label; do
    [[ -z "$label" || "$label" == "$target" ]] && continue
    edit --remove-label "$label"
  done < <(grep "^${prefix}" <<<"$labels" || true)
}

set_family "ci:" "$ci_label"
[[ "$ai_label" != "keep" ]] && set_family "ai-review:" "$ai_label"

# The label checks of the gate use a fresh read. A Claude review that started after
# the first read deleted Ready to merge and raised no event, so the old snapshot
# would add it back.
labels="$(gh pr view "$pr" -R "$REPO" --json labels --jq '.labels[].name')" || {
  echo "::error::Could not read the labels of PR #${pr}."
  exit 1
}
# Only claude-code-review.yml sets ai-review:running. No workflow can see a Codex
# review start, so Codex closes the gate only through its unresolved threads.
has_label "ai-review:running" && gate_failures+=("AI review running")
has_label "hold" && gate_failures+=("hold label")
has_label "not ready" && gate_failures+=("not ready label")

if ((${#gate_failures[@]} == 0)); then
  echo "Gate open."
  has_label "Ready to merge" || edit --add-label "Ready to merge"
else
  printf 'Gate closed: %s\n' "$(printf '%s; ' "${gate_failures[@]}")"
  has_label "Ready to merge" && edit --remove-label "Ready to merge"
fi

exit "$write_failed"

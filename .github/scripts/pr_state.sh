#!/usr/bin/env bash
# Sets a PR's ci:, ai-review: and "Ready to merge" labels from its live state.
#
#   .github/scripts/pr_state.sh <pr-number> [--dry-run]
#
# Env: REPO (owner/name), GH_TOKEN. TRIGGER_WORKFLOW and TRIGGER_CONCLUSION name the
# workflow_run that started this call; they matter only for "Claude Code Review".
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
trigger_workflow="${TRIGGER_WORKFLOW:-}"
trigger_conclusion="${TRIGGER_CONCLUSION:-}"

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

# CI: the newest pull_request run of ci.yml at the head commit. A cancelled run with
# no successor gives no verdict, so it clears the family rather than claim failure.
ci_run="$(gh api "repos/${REPO}/actions/workflows/ci.yml/runs?head_sha=${head_sha}&event=pull_request&per_page=1" \
  --jq '.workflow_runs[0] // {} | "\(.status // "")\t\(.conclusion // "")"')" || {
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
threads="$(gh api graphql -F owner="${REPO%/*}" -F repo="${REPO#*/}" -F number="$pr" -f query='
  query($owner: String!, $repo: String!, $number: Int!) {
    repository(owner: $owner, name: $repo) {
      pullRequest(number: $number) {
        reviewThreads(first: 100) {
          nodes { isResolved comments(first: 1) { nodes { author { login } } } }
        }
      }
    }
  }' --jq '[.data.repository.pullRequest.reviewThreads.nodes[]
            | {resolved: .isResolved, author: .comments.nodes[0].author.login}]')"

# Fail closed: an empty read would otherwise count as "no unresolved threads".
if [[ -z "$threads" ]]; then
  echo "::error::Could not read review threads for #${pr}."
  exit 1
fi
read -r ai_total ai_unresolved < <(jq -r --argjson bots "$ai_reviewers" '
  [.[] | select(.author as $a | $bots | index($a))]
  | "\(length) \([.[] | select(.resolved == false)] | length)"' <<<"$threads")

# ai-review:running is set by claude-code-review.yml when its job starts. Only that
# run's successful completion takes it off: a crashed review has reviewed nothing,
# and its inline comments land one at a time while it runs.
review_finished=false
[[ "$trigger_workflow" == "Claude Code Review" && "$trigger_conclusion" == "success" ]] && review_finished=true

ai_label="keep"
if has_label "ai-review:running" && [[ "$review_finished" == false ]]; then
  ai_label="keep"
elif ((ai_unresolved > 0)); then
  ai_label="ai-review:issues-found"
elif ((ai_total > 0)) || [[ "$review_finished" == true ]] || grep -q '^ai-review:' <<<"$labels"; then
  ai_label="ai-review:complete"
fi

gate_failures=()
[[ "$is_draft" == "true" ]] && gate_failures+=("draft")
[[ "$review_decision" == "APPROVED" ]] || gate_failures+=("review decision is ${review_decision:-none}")
[[ "$ci_label" == "ci:passed" ]] || gate_failures+=("CI is ${ci_label:-not reported}")
((ai_unresolved == 0)) || gate_failures+=("${ai_unresolved} unresolved AI thread(s)")
has_label "ai-review:running" && [[ "$review_finished" == false ]] && gate_failures+=("AI review running")
has_label "hold" && gate_failures+=("hold label")
has_label "not ready" && gate_failures+=("not ready label")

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

if ((${#gate_failures[@]} == 0)); then
  echo "Gate open."
  has_label "Ready to merge" || edit --add-label "Ready to merge"
else
  printf 'Gate closed: %s\n' "$(printf '%s; ' "${gate_failures[@]}")"
  has_label "Ready to merge" && edit --remove-label "Ready to merge"
fi

exit "$write_failed"

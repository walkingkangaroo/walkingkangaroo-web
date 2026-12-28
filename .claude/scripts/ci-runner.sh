#!/usr/bin/env bash
# Chooses where this repo's GitHub Actions jobs run: GitHub-hosted runners by default, and the
# project's own self-hosted runner only while the account's Actions budget is spent.
# Comes from process-template and is the same in every project. Don't edit it in a project.
#
#   bash .claude/scripts/ci-runner.sh status            where jobs run now
#   bash .claude/scripts/ci-runner.sh fallback <run-id> after a failed run: if GitHub refused to
#                                                       start it because the budget is spent,
#                                                       switch to the local runner and rerun it
#   bash .claude/scripts/ci-runner.sh monthly           back to GitHub once a new month starts
#                                                       (the SessionStart hook runs this)
#   bash .claude/scripts/ci-runner.sh local | github    switch by hand
#
# Every job in the project's workflows picks its runner with
#   runs-on: ${{ fromJSON(vars.CI_RUNS_ON || '"ubuntu-latest"') }}
# This script sets two repository variables, or deletes them to go back to GitHub:
#   CI_RUNS_ON      the local runner's labels as JSON, for example ["self-hosted","mnaghub"]
#   CI_LOCAL_SINCE  the month it switched, YYYY-MM
#
# Reads one fact from docs/process/project.env:
#   CI_LOCAL_RUNNER  the self-hosted runner's labels, comma-separated (self-hosted,mnaghub).
#                    Empty or missing: the project has no local runner and always uses GitHub.
#
# Exit codes for fallback: 0 switched (or already local) and reran; 2 not a budget failure, so
# treat it as an ordinary red run; 3 a budget failure but there is no local runner, so tell Grant.
set -u

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 1

fact() {
  [ -f docs/process/project.env ] || return 0
  sed -n "s/^$1=//p" docs/process/project.env | head -n 1 | tr -d '\r' |
    sed -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

labels=$(fact CI_LOCAL_RUNNER)
month=$(date -u +%Y-%m)

# The labels as a JSON array: self-hosted,mnaghub -> ["self-hosted","mnaghub"]
labels_json() {
  printf '%s' "$labels" | tr -d ' ' |
    awk -F, '{ printf "["; for (i = 1; i <= NF; i++) printf "%s\"%s\"", (i > 1 ? "," : ""), $i; printf "]" }'
}

current() { gh variable get CI_RUNS_ON 2>/dev/null || true; }

to_local() {
  if [ -z "$labels" ]; then
    echo "ci-runner.sh: this project has no local runner (CI_LOCAL_RUNNER in docs/process/project.env)." >&2
    return 3
  fi
  gh variable set CI_RUNS_ON --body "$(labels_json)" >/dev/null &&
    gh variable set CI_LOCAL_SINCE --body "$month" >/dev/null || return 1
  echo "CI now runs on the local runner $(labels_json) until next month. While Grant's PC is off, jobs wait."
}

to_github() {
  gh variable delete CI_RUNS_ON >/dev/null 2>&1 || true
  gh variable delete CI_LOCAL_SINCE >/dev/null 2>&1 || true
  echo "CI now runs on GitHub-hosted runners."
}

# True when GitHub refused to start the run's jobs because of billing: the account's included
# minutes are used up and the budget (spending limit) allows no more.
budget_failure() {
  gh run view "$1" 2>/dev/null |
    grep -qiE 'not started because|spending limit|account payments have failed|billing issue|billing & plans'
}

case "${1:-status}" in
  status)
    now=$(current)
    if [ -n "$now" ]; then
      echo "CI runs on the local runner $now, since $(gh variable get CI_LOCAL_SINCE 2>/dev/null || echo '?')."
    else
      echo "CI runs on GitHub-hosted runners.${labels:+ Local fallback: $labels.}"
    fi
    ;;
  local) to_local ;;
  github) to_github ;;
  fallback)
    run=${2:?usage: ci-runner.sh fallback <run-id>}
    budget_failure "$run" || {
      echo "Run $run did not fail for budget. Read it with: gh run view $run --log-failed"
      exit 2
    }
    if [ -z "$(current)" ]; then
      to_local || exit $?
    else
      echo "CI is already on the local runner."
    fi
    gh run rerun "$run" --failed >/dev/null && echo "Reran the failed jobs of run $run."
    ;;
  monthly)
    # Quiet unless it switched. No local runner means nothing was ever switched, so no network call.
    [ -n "$labels" ] || exit 0
    command -v gh >/dev/null 2>&1 || exit 0
    since=$(gh variable get CI_LOCAL_SINCE 2>/dev/null) || exit 0
    if [ -n "$since" ] && [ "$since" != "$month" ]; then
      echo "CI runner (.claude/scripts/ci-runner.sh): a new month started, so the Actions budget has reset."
      to_github
    fi
    ;;
  *)
    echo "usage: ci-runner.sh status | fallback <run-id> | monthly | local | github" >&2
    exit 1
    ;;
esac

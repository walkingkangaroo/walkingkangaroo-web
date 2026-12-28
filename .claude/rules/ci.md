---
paths:
  - ".github/workflows/**"
---

# CI workflows spend a shared budget

Comes from process-template and is the same in every project. Don't edit it in a project.

Every private repo on the `walkingkangaroo` account draws on one monthly allowance of GitHub
Actions minutes, and each job is billed rounded up to a whole minute. When the allowance is spent,
`.claude/scripts/ci-runner.sh` moves CI to the project's local runner until the next month, and
CI waits whenever Grant's PC is off. So a workflow runs as little as it can while still checking
every pull request:

- **Every job's runner** is `runs-on: ${{ fromJSON(vars.CI_RUNS_ON || '"ubuntu-latest"') }}`.
  Never Windows or macOS runners, which bill at 2x and 10x, unless a decision record says why.
- **Checks run on `pull_request` and `workflow_dispatch`, not again on `push` to the default
  branch.** The pull request's head was already checked, and Grant merges only green PRs. A deploy
  that runs on a push to the default branch builds what it deploys, without re-running the tests
  first.
- **Skip pull requests that change only docs**, with `paths-ignore` on `pull_request`: at least
  `**/*.md` and `docs/**`, plus any other folder that no check reads. Shape and retro PRs are only
  docs. Don't do this for a check that branch protection requires, since a skipped check never
  reports and the PR waits for it.
- **Cancel a superseded run.** Every workflow that runs on pull requests has
  ```yaml
  concurrency:
    group: ${{ github.workflow }}-${{ github.head_ref || github.ref }}
    cancel-in-progress: ${{ github.event_name == 'pull_request' }}
  ```
  A deploy's own concurrency group never cancels in progress.
- **Every job has `timeout-minutes`**, set a little over its usual time, so a hung job doesn't
  burn the allowance.
- **One job where one will do.** Each job checks out, installs and rounds up again. Split jobs
  only to run in parallel something slow, or to give a deploy its own permissions.
- **Cache dependencies on GitHub-hosted runners** (`cache:` in the `setup-*` action, or
  `actions/cache`), and skip that cache with `if: runner.environment == 'github-hosted'` where a
  self-hosted runner keeps its own between runs.
- **No scheduled workflows** (`on: schedule`) without a decision record. Dependabot checks
  monthly, as it does in every project today.

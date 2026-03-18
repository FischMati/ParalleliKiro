# ParalleliKiro

Parallel spec executor for [Kiro](https://kiro.dev). Give it a spec with tasks, and it builds a dependency graph, spins up isolated git worktrees, and runs tasks concurrently using AI agents — with smart merge conflict handling.

## What it does

ParalleliKiro (plik) reads your Kiro spec's `tasks.md`, analyzes which tasks depend on each other, groups independent tasks into parallel waves, and executes them simultaneously in isolated git worktrees. When tasks complete, they merge back to main automatically. A review gate audits the work after each batch.

The key differentiator is the **Clash integration** — a conflict detection layer that prevents the quadratic merge conflict problem that plagues parallel agent workflows. Instead of discovering conflicts at merge time (wasting compute), plik detects them early and auto-resolves mechanical conflicts like additive `package.json` changes, lockfile updates, and build artifacts without invoking an LLM resolver agent.

## Quick Start

```bash
# Clone into your workspace (lives alongside your projects)
git clone <repo-url> ParalleliKiro

# From your project directory
cd your-project
path/to/ParalleliKiro/setup.sh          # one-time setup
path/to/ParalleliKiro/plik.sh spec-name  # run it
```

plik operates on whatever repo you're in. It doesn't modify its own directory.

## How It Works

```
┌─────────────┐     ┌──────────────┐     ┌──────────────┐     ┌────────────┐
│   Planner    │────▶│  DAG Builder  │────▶│   Scheduler   │────▶│  Workers   │
│  (Opus 4.6)  │     │  (waves +    │     │  (dependency- │     │ (isolated  │
│              │     │   models)    │     │   ready)      │     │ worktrees) │
└─────────────┘     └──────────────┘     └──────────────┘     └─────┬──────┘
                                                                     │
                    ┌──────────────┐     ┌──────────────┐           │
                    │   Reviewer   │◀────│  Clash Merge  │◀──────────┘
                    │  (quality    │     │  (pre-check + │
                    │   gate)      │     │  auto-resolve)│
                    └──────────────┘     └──────────────┘
```

1. **Analysis** — The planner reads your spec files, builds a dependency DAG, and assigns a model to each task based on complexity
2. **Execution** — Tasks spawn as workers in isolated git worktrees. A task becomes ready the moment all its dependencies are synced to main
3. **Merge** — Completed tasks merge back immediately. The Clash layer runs a pre-merge check and auto-resolves mechanical conflicts (package.json additions, lockfiles, build artifacts). Only semantic conflicts invoke the resolver agent
4. **Review** — After a batch of tasks sync, the reviewer audits against the spec. Issues get a fix attempt before re-review
5. **Completion** — Parent tasks auto-complete when all subtasks finish

## Clash Integration

The merge conflict problem is the main bottleneck in parallel agent workflows. With N parallel branches, potential conflicts grow as N×(N-1)/2. Past a threshold, agents spend more time resolving conflicts than writing code.

ParalleliKiro addresses this with a layered approach:

- **Pre-merge detection** — Before attempting a git merge, `check_merge_conflicts()` simulates the merge using `git merge-tree` (read-only). If conflicts are detected, they're classified as auto-resolvable or agent-required
- **Mechanical auto-resolution** — `package.json` conflicts where both sides added different dependencies are merged additively (union of additions). Lockfiles take the incoming version. Build artifacts take the incoming version
- **Agent fallback** — Only truly semantic conflicts (two tasks modifying the same function differently) invoke the resolver agent, with full context about what both sides intended

Install [clash-sh](https://github.com/clash-sh/clash) for additional real-time conflict monitoring across active worktrees:

```bash
cargo install clash-sh
```

Clash is optional — plik works without it using its built-in `git merge-tree` simulation. With clash installed, you get live conflict detection during execution, not just at merge time.

## Spec Structure

Your spec directory needs at minimum a `tasks.md`. The planner also reads `design.md` and `requirements.md` if present.

```
.kiro/specs/my-feature/
├── tasks.md          # required — checkbox task list
├── design.md         # recommended — architecture, interfaces, data models
└── requirements.md   # recommended — user stories, acceptance criteria
```

Task format:

```markdown
- [ ] 1. Set up project infrastructure
  - [ ] 1.1 Initialize TypeScript config
  - [ ] 1.2 Set up database schema
- [ ] 2. Implement core features
  - [ ] 2.1 Build the API layer
  - [ ] 2.2 Add authentication
```

Subtasks (1.1, 1.2) are the units of work. Parent tasks auto-complete when all children finish.

## Usage

```sh
plik.sh spec-name                     # run a spec
plik.sh --spec-dir path/to/spec       # explicit spec path
plik.sh spec-name --dry-run           # analyze DAG only, don't execute
plik.sh spec-name --sequential        # one task at a time, no parallelism
plik.sh spec-name --no-review         # skip the quality review gate
plik.sh spec-name --resume            # reuse cached DAG from last run
plik.sh spec-name --no-tui            # plain log output (no dashboard)
plik.sh spec-name --max-parallel 6    # cap concurrent workers
plik.sh spec-name --low               # use cheaper models where possible
plik.sh --cleanup                     # remove worktrees, branches, locks
```

## Model Configuration

plik assigns models per task based on complexity. You control the available model pool:

| Mode        | Models Available                 | Default |
| ----------- | -------------------------------- | ------- |
| `--optimal` | sonnet 4.6, opus 4.6            | opus    |
| `--low`     | haiku 4.5, sonnet 4.6, opus 4.6 | sonnet  |

The planner always runs on Opus regardless of mode.

Override via environment variables:

```sh
DEFAULT_TASK_MODEL=claude-sonnet-4.6 ./plik.sh spec-name
REVIEWER_MODEL=claude-sonnet-4.6 ./plik.sh spec-name
```

## Prerequisites

| Dependency | Notes |
| ---------- | ----- |
| bash 3.2+  | macOS default works. Windows: use WSL or Git Bash |
| kiro-cli   | Installed and authenticated |
| git        | Any recent version |
| python3    | DAG analysis and conflict resolution |
| perl       | Optional — TUI keyboard input. Use `--no-tui` without it |
| clash      | Optional — enhanced conflict detection (`cargo install clash-sh`) |

Run `setup.sh` once per project to validate prerequisites and install agent configs.

## Configuration

All settings live in `config.sh`. Key ones:

| Setting | Default | What it does |
| ------- | ------- | ------------ |
| `MAX_PARALLEL` | `6` | Total concurrent agents (workers + reviewer) |
| `REVIEW_BATCH_SIZE` | `3` | Tasks synced before triggering review |
| `MAX_RETRIES` | `10` | Retry attempts per failed task |
| `STALE_THRESHOLD` | `600` | Seconds of inactivity before killing a worker |
| `CLASH_ENABLED` | `true` | Enable pre-merge conflict detection |
| `CLASH_AUTO_RESOLVE` | `true` | Auto-resolve package.json, lockfiles, build artifacts |
| `SHARED_BUILD_CACHE_DIR` | `../.ralph-build-cache` | Shared build cache across worktrees |

The stale threshold is activity-based — a worker running a long build or test suite won't be killed as long as its process tree is active.

## Steering Docs

On first run, plik auto-generates `.kiro/steering/` docs from your spec and codebase. These give all agents persistent project context (architecture, conventions, tech stack). If steering docs already exist, they're used as-is.

## Logs

All output goes to `.ralph-logs/` in your project:

- `debug_<timestamp>.log` — orchestrator debug log
- `task_<id>_<timestamp>.log` — per-task agent output
- `dag_<timestamp>.json` — the dependency DAG
- `steering_<timestamp>.log` — steering doc generation

## Environment Variables

Sensitive configuration (instance IDs, SSH keys, coordinator hosts) should go in a `.env` file at the project root. See `.env.example` for the template. The `.env` file is gitignored by default.

```bash
cp .env.example .env
# Edit .env with your values
source .env  # or: set -a && source .env && set +a
```

## Cleanup

```sh
./plik.sh --cleanup
```

Removes all worktrees, ralph branches, and lock files.

## License

[MIT](LICENSE)

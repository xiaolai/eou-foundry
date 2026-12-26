---
description: Scaffold a new EOU-governed application in the current workspace. Creates a sibling directory with foundry/, instance copies of plugin templates, a starter constitution, and an initial git repo.
argument-hint: "<app-name> [--description \"...\"] [--owner <name>] [--no-git]"
allowed-tools:
  - Bash
  - Read
  - Write
  - AskUserQuestion
---

# /eou-foundry:init

You are scaffolding a new EOU-governed application. The user invoked this
from a workspace directory and supplied an app name.

## 1. Parse arguments

Read `$ARGUMENTS`. Required: the first positional token is the app name
(slug: lowercase, alphanumeric + hyphen). Optional flags:
- `--description "..."` — one-line application purpose; defaults to the slug.
- `--owner "..."` — confirmed named human owner; ask if omitted.
- `--no-git` — skip `git init` in the new application directory.

If no app name is supplied, ask the user:

```
AskUserQuestion:
  question: "What is the application's slug name? (lowercase, alphanumeric + hyphen)"
  header: "App name"
  options:
    - label: "Other"
      description: "Enter a slug name"
```

Validate the slug. Reject names containing `/`, `\`, `..`, leading `.`, or any
character outside `[a-z0-9-]`. Refuse to overwrite an existing directory.

Obtain the responsible human owner's name from the user. If it was not supplied, ask before scaffolding. Do not infer an identity or use a role label. Store the confirmed name in OWNER.

## 2. Refuse if target exists

Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/init_app.sh" "$APP_NAME" "$DESCRIPTION" --owner "$OWNER" $([ "${NO_GIT:-0}" = "1" ] && echo "--no-git")` and let the script handle the existence check + scaffolding. Report what it produced.

## 3. What the script does (for reference)

`scripts/init_app.sh` is idempotent in the sense of "refuse to clobber":

- Refuses if `./<app-name>/` already exists.
- Creates `./<app-name>/` and inside it:
  - `foundry/constitution.yml` and `foundry/registry.yml` (empty), filled from
    `${CLAUDE_PLUGIN_ROOT}/templates/`. Nothing else is copied: governance,
    the failure taxonomy, the maturity model, refactoring patterns, the
    runtime contract and the meta-EOUs stay in `${CLAUDE_PLUGIN_ROOT}/engine/`
    and are inherited. An app shadows one by adding `foundry/overrides/<file>.yml`.
  - Empty `foundry/eous/`, `foundry/incidents/`, `foundry/audits/no-trace/`,
    `foundry/runs/`, `foundry/overrides/` and
    `foundry/self-evolution/{ecp/{proposed,approved,implemented,rejected},regression/{cases,fixtures},upstream/{proposed-to-plugin,landed}}/`.
  - `AGENTS.md`, plus `CLAUDE.md` and `GEMINI.md` that import it.
  - `.claude/settings.json` and a `.claude/hooks/foundry_guard.py` hook that runs the validator on edited foundry files.
  - `.gitignore` with the standard AI-tool ignores.
  - `README.md` one-paragraph application overview.
- Substitutes `{{APP_NAME}}` and `{{DESCRIPTION}}` placeholders in the
  two template files.
- Records the confirmed human owner in `application.owner`.
- Runs `validate_foundry.py` before initializing Git.
- Unless `--no-git`, creates a Git repository and initial commit after successful validation.

## 4. Report

After the script returns, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/init_app.sh" --status "$APP_NAME"` and surface a summary:

```
App initialized:
  ✓ <app-name>/                created with foundry/, .claude/, AGENTS.md, README.md
  ✓ foundry/constitution.yml   from template, customized for <app-name>
  ✓ foundry/registry.yml       empty (entries: [])
  ✓ git repo initialized       (or "skipped: --no-git")
  ✓ validate_foundry.py        OK

Next steps:
  cd <app-name>
  edit AGENTS.md                # the application's instructions
  edit foundry/constitution.yml # tailor invariants to this app's domain
  /eou-foundry:generate-eou-candidates  # produce candidate EOUs for the workflow
```

## 5. Errors

If `init_app.sh` fails:
- Exit code 2 (existing directory): report "Directory `<app-name>/` already exists; refusing to overwrite. Pick a different name or move it aside."
- Exit code 3 (invalid arguments): report the script diagnostic and request corrected input.
- Exit code 4 (validate_foundry failed): show the validator output, then say "Scaffold completed but validation found issues. Inspect `<app-name>/foundry/` and fix before continuing."
- Any other non-zero: show the script's stderr verbatim.

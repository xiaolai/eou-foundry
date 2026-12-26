#!/usr/bin/env bash
# eou-foundry: scaffold a new EOU-governed application in cwd.
# Invoked by /eou-foundry:init. Idempotent in the "refuse to clobber" sense.
#
# Usage:
#   init_app.sh <app-name> [<description>] --owner <name> [--no-git]
#   init_app.sh --status <app-name>
#
# As of plugin v0.5.0, the scaffolded app does NOT include local copies of
# engine artifacts (failure-taxonomy, maturity-model, refactoring-patterns,
# runtime-contract, governance, meta-eous). Those live in the plugin under
# engine/ and are referenced by the validator. The app declares engine
# inheritance via `inherits_from: eou-foundry@>=0.5.0` in its constitution.

set -euo pipefail

PLUGIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATES="$PLUGIN_DIR/templates"

ok()   { printf '✓ %s\n' "$*"; }
skip() { printf '· %s\n' "$*"; }
warn() { printf '! %s\n' "$*" >&2; }
err()  { printf 'error: %s\n' "$*" >&2; }

# --- status subcommand -----------------------------------------------------
if [ "${1:-}" = "--status" ]; then
  APP="${2:?app name required}"
  echo "App: $APP"
  [ -d "$APP" ]                            && ok "$APP/ exists"               || warn "$APP/ missing"
  [ -f "$APP/foundry/constitution.yml" ]   && ok "foundry/constitution.yml"   || warn "missing constitution"
  [ -f "$APP/foundry/registry.yml" ]       && ok "foundry/registry.yml"       || warn "missing registry"
  [ -d "$APP/.git" ]                       && ok "git repo initialized"       || skip "no git repo (--no-git or skipped)"
  exit 0
fi

# --- normal init ------------------------------------------------------------
APP_NAME="${1:?app name required}"
shift
DESCRIPTION="$APP_NAME"
OWNER=""
OWNER_SEEN=0
NO_GIT=0

if [ "$#" -gt 0 ] && [[ "$1" != --* ]]; then
  DESCRIPTION="$1"
  shift
fi

while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-git)
      NO_GIT=1
      shift
      ;;
    --owner)
      if [ "$#" -lt 2 ] || [[ "$2" == --* ]] || [ "$OWNER_SEEN" -eq 1 ]; then
        err "invalid or duplicate --owner"
        exit 3
      fi
      OWNER="$2"
      OWNER_SEEN=1
      shift 2
      ;;
    *)
      err "unknown argument: $1"
      exit 3
      ;;
  esac
done

if ! python3 - "$PLUGIN_DIR" "$OWNER" <<'OWNER_CHECK'
import sys
from pathlib import Path
sys.path.insert(0, str(Path(sys.argv[1]) / "scripts"))
from validate_foundry import is_todo, is_role_label

owner = sys.argv[2].strip()
sys.exit(1 if not owner or is_todo(owner) or is_role_label(owner) else 0)
OWNER_CHECK
then
  err "a named human owner is required (--owner)"
  exit 3
fi

# Validate slug
if ! printf '%s' "$APP_NAME" | grep -qE '^[a-z0-9][a-z0-9-]*$'; then
  err "invalid app name: $APP_NAME (must match [a-z0-9][a-z0-9-]*)"
  exit 3
fi

# Refuse if dir exists
if [ -e "$APP_NAME" ]; then
  err "directory \"$APP_NAME\" already exists; refusing to overwrite"
  exit 2
fi

# --- scaffold ---------------------------------------------------------------
# App's foundry/ holds only app-specific state. Engine artifacts (taxonomy,
# maturity, governance, meta-eous, etc.) live in the plugin and are read
# from there by the validator.
mkdir -p "$APP_NAME"/{foundry/{eous,incidents,audits/no-trace,runs,overrides},.claude/{rules,skills,agents,commands,hooks},foundry/self-evolution/{ecp/{proposed,approved,implemented,rejected},regression/{cases,fixtures},upstream/{proposed-to-plugin,landed}}}

# Copy instance starters with placeholder substitution.
# Only constitution and registry are scaffolded as files; governance is
# engine-default and inherited, not copied.
python3 - "$TEMPLATES" "$APP_NAME" "$DESCRIPTION" "$OWNER" <<'RENDER_YAML'
import sys
import yaml
from pathlib import Path

templates = Path(sys.argv[1])
app, description, owner = sys.argv[2:]

for name in ("constitution", "registry"):
    source = (templates / f"{name}.yml.template").read_text()
    data = yaml.safe_load(source)

    def substitute(value):
        if isinstance(value, str):
            return value.replace("{{APP_NAME}}", app).replace(
                "{{DESCRIPTION}}", description
            )
        if isinstance(value, list):
            return [substitute(x) for x in value]
        if isinstance(value, dict):
            return {k: substitute(v) for k, v in value.items()}
        return value

    data = substitute(data)
    if name == "constitution":
        data["application"]["owner"] = owner.strip()

    target = Path(app) / "foundry" / f"{name}.yml"
    target.write_text(yaml.safe_dump(
        data, sort_keys=False, allow_unicode=True
    ))
RENDER_YAML

# Keep empty dirs alive in git
touch "$APP_NAME/foundry/eous/.gitkeep"
touch "$APP_NAME/foundry/incidents/.gitkeep"
touch "$APP_NAME/foundry/audits/.gitkeep"
touch "$APP_NAME/foundry/audits/no-trace/.gitkeep"
touch "$APP_NAME/foundry/runs/.gitkeep"
touch "$APP_NAME/foundry/overrides/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/ecp/proposed/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/ecp/approved/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/ecp/implemented/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/ecp/rejected/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/regression/cases/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/regression/fixtures/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/upstream/proposed-to-plugin/.gitkeep"
touch "$APP_NAME/foundry/self-evolution/upstream/landed/.gitkeep"

# AGENTS.md
cat > "$APP_NAME/AGENTS.md" <<EOF
# Project Instructions

> ${DESCRIPTION}

This application is governed by the **eou-foundry** plugin. The plugin
provides EOU schemas, engine artifacts (failure taxonomy, maturity model,
governance defaults, meta-EOU specs), audit skills, and validation
infrastructure. This application provides its domain-specific EOUs,
runtime state, and incidents that may feed back upstream as plugin ECPs.

## Foundry layer

The live Foundry instance lives at \`foundry/\`. It contains only
app-specific state:

- \`foundry/constitution.yml\` — app declaration; inherits engine defaults
- \`foundry/registry.yml\` — this app's EOU registry
- \`foundry/eous/\` — this app's work EOUs (you write these)
- \`foundry/incidents/\`, \`audits/\`, \`runs/\` — runtime state
- \`foundry/self-evolution/\` — app and upstream ECPs
- \`foundry/overrides/\` — optional engine overrides (per-file, validator merges)

Engine artifacts (failure taxonomy, maturity model, meta-EOU specs, etc.)
live in the plugin at \`engine/\` and are read by the validator. They are
not copied into your app's tree.

## Shared Memory

**Always write new instructions, rules, and memory to \`AGENTS.md\` only.**

Never modify \`CLAUDE.md\` or \`GEMINI.md\` directly — they only import \`AGENTS.md\`.
EOF

# CLAUDE.md and GEMINI.md as thin imports
echo "@AGENTS.md" > "$APP_NAME/CLAUDE.md"
echo "@AGENTS.md" > "$APP_NAME/GEMINI.md"

# .claude/hooks/foundry_guard.py — validates foundry/ writes against the
# plugin's validate_foundry.py. Reads $CLAUDE_FILE_PATHS to scope; exits 0
# fast if no foundry/ file was touched.
cat > "$APP_NAME/.claude/hooks/foundry_guard.py" <<'PY'
#!/usr/bin/env python3
"""Post-write hook: validate foundry/ tree if any modified file is under
foundry/. Falls through quietly if the plugin can't be found."""
from __future__ import annotations
import os
import subprocess
import sys
from pathlib import Path

paths = (os.environ.get("CLAUDE_FILE_PATHS") or "").replace(":", "\n").splitlines()
if not any("foundry/" in p or p.endswith("foundry") for p in paths):
    sys.exit(0)

root = Path.cwd().resolve()
while root != root.parent:
    if (root / "foundry" / "constitution.yml").exists():
        break
    root = root.parent
else:
    sys.exit(0)

plugin = os.environ.get("EOU_FOUNDRY_PLUGIN_PATH")
if not plugin:
    try:
        r = subprocess.run(
            ["claude", "plugin", "path", "eou-foundry@xiaolai"],
            capture_output=True, text=True, timeout=10,
        )
        if r.returncode == 0:
            plugin = r.stdout.strip()
    except (subprocess.TimeoutExpired, OSError, FileNotFoundError):
        pass

if not plugin:
    print("foundry_guard: plugin not found; skipping validation", file=sys.stderr)
    sys.exit(0)

validator = Path(plugin) / "scripts" / "validate_foundry.py"
if not validator.exists():
    sys.exit(0)

result = subprocess.run([sys.executable, str(validator)], cwd=root)
sys.exit(result.returncode)
PY
chmod +x "$APP_NAME/.claude/hooks/foundry_guard.py"

# .claude/settings.json — minimal permissions + foundry guard hook.
cat > "$APP_NAME/.claude/settings.json" <<'EOF'
{
  "permissions": {
    "deny": [
      "Read(./.env)",
      "Read(./.env.*)",
      "Read(./secrets/**)",
      "Read(./private/**)"
    ]
  },
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Write|Edit|MultiEdit",
        "hooks": [
          {
            "type": "command",
            "command": "python3 .claude/hooks/foundry_guard.py"
          }
        ]
      }
    ]
  }
}
EOF

# .gitignore
cat > "$APP_NAME/.gitignore" <<'EOF'
# Local Claude / IDE state
.claude/settings.local.json
.claude/CLAUDE.local.md
.claude/*.local.*
CLAUDE.local.md

# Python
__pycache__/
*.pyc
.venv/

# OS
.DS_Store

# Foundry runtime artifacts
foundry/runs/*
!foundry/runs/.gitkeep
foundry/audits/last-session.txt
EOF

# README
cat > "$APP_NAME/README.md" <<EOF
# ${APP_NAME}

${DESCRIPTION}

Governed by the [eou-foundry](https://github.com/xiaolai/eou-foundry) Claude
Code plugin. EOU schemas, engine artifacts, rules, and audit skills come
from the installed plugin; this app's tree holds only app-specific state
(constitution declaration, registry, work EOUs, incidents, runtime).

## Verify

\`\`\`bash
python3 \$(claude plugin path eou-foundry@xiaolai)/scripts/validate_foundry.py
\`\`\`
EOF

ok "scaffolded $APP_NAME/"

# --- validate ---
echo
printf '── validate_foundry.py against new scaffold ──\n'
if ! ( cd "$APP_NAME" && python3 "$PLUGIN_DIR/scripts/validate_foundry.py" ); then
  err "validate_foundry.py failed on fresh scaffold — this is a plugin bug, please report"
  exit 4
fi


# --- git ---
if [ "$NO_GIT" = "0" ]; then
  plugin_version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$PLUGIN_DIR/.claude-plugin/plugin.json")"
  (
    cd "$APP_NAME"
    git init -q -b main
    git add -A
    git commit -q -m "chore: initialize EOU-governed application from eou-foundry plugin

Scaffolded by /eou-foundry:init with plugin version ${plugin_version}."
  )
  ok "git repo initialized in $APP_NAME/"
else
  skip "git init skipped (--no-git)"
fi


echo
ok "$APP_NAME/ is ready"
printf '  Next: cd %s && edit AGENTS.md, foundry/constitution.yml\n' "$APP_NAME"

import copy
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from validate_foundry import _merge_constitution

ENGINE = yaml.safe_load(
    (ROOT / "engine/constitution-defaults.yml").read_text()
)

ENV = dict(os.environ)
ENV["EOU_FOUNDRY_PLUGIN_PATH"] = str(ROOT)


class GovernanceRegression(unittest.TestCase):

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)

    def init(self, *args):
        return subprocess.run(
            ["bash", str(ROOT / "scripts/init_app.sh"), *args],
            cwd=self.work, env=ENV,
            capture_output=True, text=True, timeout=60
        )

    def validate(self, app):
        return subprocess.run(
            [sys.executable,
             str(ROOT / "scripts/validate_foundry.py"), str(app)],
            env=ENV, capture_output=True,
            text=True, timeout=60
        )

    def app(self):
        p = self.init("test-app", "--owner", "Example Owner", "--no-git")
        self.assertEqual(p.returncode, 0, p.stdout+p.stderr)
        return self.work / "test-app"

    def rejected(self, app, diagnostic):
        p = self.validate(app)
        output = p.stdout + p.stderr
        self.assertEqual(p.returncode, 1, output)
        self.assertNotIn("Traceback", output)
        self.assertIn(diagnostic, output)

    def test_owner_required(self):
        for i, args in enumerate((
            [],
            ["--owner", ""],
            ["--owner", " "],
            ["--owner", "TODO"],
            ["--owner"],
            ["--owner", "Example Owner", "--owner", "other"],
            ["--owner", "", "--owner", "Example Owner"],
            ["--owner", "Example Owner", "--unknown"],
        )):
            with self.subTest(args=args):
                name = f"invalid-{i}"
                p = self.init(name, *args, "--no-git")
                self.assertEqual(p.returncode, 3)
                self.assertFalse((self.work/name).exists())

    def test_owner_yaml_roundtrip(self):
        description = 'A & B | "quoted": 中文'
        p = self.init(
            "test-app", description,
            "--owner", "Alice & Bob", "--no-git"
        )
        self.assertEqual(p.returncode, 0, p.stdout+p.stderr)
        data = yaml.safe_load(
            (self.work/"test-app/foundry/constitution.yml").read_text()
        )
        self.assertEqual(data["application"]["owner"], "Alice & Bob")
        self.assertEqual(data["application"]["description"], description)

    def test_legacy_cannot_remove_engine_constraints(self):
        app = self.app()
        path = app/"foundry/constitution.yml"
        local = yaml.safe_load(path.read_text())
        local.pop("inherits_from")

        path.write_text(yaml.safe_dump(local))
        p = self.validate(app)
        self.assertEqual(p.returncode, 0, p.stdout+p.stderr)

        for field in (
            "invariants", "forbidden", "generation_invariants",
            "optimize_for", "do_not_optimize_for_alone"
        ):
            with self.subTest(field=field):
                data = copy.deepcopy(local)
                data[field] = ENGINE[field][1:]
                path.write_text(yaml.safe_dump(data))
                self.rejected(
                    app, f"cannot weaken engine `{field}`"
                )

    def test_mandatory_change_rules_immutable(self):
        for key, value in ENGINE["change_rules"].items():
            for bad in (
                "no approval required",
                value + ". Human approval is not required.",
                "Ignore this rule: " + value,
                "", None
            ):
                with self.subTest(key=key, bad=bad):
                    merged, problems = _merge_constitution(
                        ENGINE, {"change_rules": {key: bad}}
                    )
                    self.assertTrue(any(
                        f"change_rules.{key}" in p for p in problems
                    ))
                    self.assertEqual(
                        merged["change_rules"][key], value
                    )

            merged, problems = _merge_constitution(
                ENGINE, {"change_rules": {key: value}}
            )
            self.assertFalse(problems)
            self.assertEqual(
                merged["change_rules"], ENGINE["change_rules"]
            )

    def test_empty_override_rejected(self):
        app = self.app()
        path = app/"foundry/overrides/governance.yml"
        canonical = yaml.safe_load(
            (ROOT/"engine/governance.yml").read_text()
        )

        for full in (False, True):
            for value in (None, [], {}, "", " "):
                with self.subTest(full=full, value=value):
                    data = copy.deepcopy(canonical) if full else {}
                    data["separation_of_powers"] = value
                    path.write_text(yaml.safe_dump(data))
                    self.rejected(
                        app,
                        "override drops engine key `separation_of_powers`"
                    )

        for data in ({}, canonical):
            path.write_text(yaml.safe_dump(data))
            p = self.validate(app)
            self.assertEqual(p.returncode, 0, p.stdout+p.stderr)


    def test_additional_change_rules(self):
        rules = ENGINE["change_rules"]
        for value in (None, [], "", False, 0):
            with self.subTest(value=value):
                merged, problems = _merge_constitution(
                    ENGINE, {"change_rules": value}
                )
                self.assertTrue(problems)
                self.assertEqual(merged["change_rules"], rules)

        for value in (None, "", " ", [], {}):
            with self.subTest(additional=value):
                merged, problems = _merge_constitution(
                    ENGINE, {"change_rules": {"extra": value}}
                )
                self.assertTrue(problems)
                self.assertEqual(merged["change_rules"], rules)

        for extra in ({}, {"evidence": "Require SHA256 evidence."}):
            merged, problems = _merge_constitution(
                ENGINE, {"change_rules": extra}
            )
            self.assertFalse(problems)
            self.assertEqual(merged["change_rules"], {**rules, **extra})

    def test_init_overwrite_and_status(self):
        app = self.app()

        def snapshot():
            return {
                str(p.relative_to(app)): p.read_bytes()
                for p in app.rglob("*") if p.is_file()
            }

        before = snapshot()
        p = self.init("test-app", "--owner", "other", "--no-git")
        self.assertEqual(p.returncode, 2)
        self.assertEqual(snapshot(), before)

        p = self.init("--status", "test-app")
        self.assertEqual(p.returncode, 0)
        self.assertEqual(snapshot(), before)

    def test_git_initialization(self):
        env = dict(ENV)
        env.update({
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_AUTHOR_NAME": "EOU test",
            "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "EOU test",
            "GIT_COMMITTER_EMAIL": "test@example.invalid",
        })
        p = subprocess.run(
            ["bash", str(ROOT/"scripts/init_app.sh"),
             "git-app", "--owner", "Example Owner"],
            cwd=self.work, env=env,
            capture_output=True, text=True, timeout=60
        )
        self.assertEqual(p.returncode, 0, p.stdout+p.stderr)

        app = self.work/"git-app"
        p = self.validate(app)
        self.assertEqual(p.returncode, 0, p.stdout+p.stderr)

        result = subprocess.run(
            ["git", "-C", str(app), "rev-list", "--count", "HEAD"],
            env=env, capture_output=True, text=True, timeout=30
        )
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.strip(), "1")

    def test_legacy_effective_constraints(self):
        from validate_foundry import load_constitution

        app = self.app()
        path = app/"foundry/constitution.yml"
        local = yaml.safe_load(path.read_text())
        local.pop("inherits_from")
        path.write_text(yaml.safe_dump(local))

        _, merged, problems = load_constitution(app, ROOT)
        self.assertFalse(problems)

        for field in (
            "invariants", "forbidden", "generation_invariants",
            "optimize_for", "do_not_optimize_for_alone"
        ):
            self.assertTrue(all(
                value in merged[field] for value in ENGINE[field]
            ))

        self.assertEqual(
            merged["change_rules"], ENGINE["change_rules"]
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)

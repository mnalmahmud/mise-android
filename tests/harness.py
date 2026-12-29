"""Run a real mise binary against local Android package lists and ZIP archives."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

from data import packages as sample

PLUGIN = Path(__file__).resolve().parents[1]
WINDOWS = os.name == "nt"
MISE = os.environ.get("MISE_BIN") or shutil.which("mise")


class MiseTestCase(unittest.TestCase):
    def setUp(self):
        self.assertTrue(MISE, "Install mise or set MISE_BIN to run the plugin tests")
        self.temporary = tempfile.TemporaryDirectory(prefix="mise android's $test ")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.bin = self.root / "executables with spaces"
        self.bin.mkdir()
        self.config = self.root / "mise.toml"
        self.plugin = self.root / "plugin"
        for name in ("hooks", "lib", "tests"):
            shutil.copytree(
                PLUGIN / name, self.plugin / name, ignore=shutil.ignore_patterns("__pycache__")
            )
        shutil.copy(PLUGIN / "metadata.lua", self.plugin)
        self.archives = self.root / "package archives"
        sample.create_archives(self.archives)
        self.repository = self.root / "repository.xml"
        self.refresh_metadata()
        # Windows programs, including PowerShell, need many of the system's variables.
        system = {k: v for k, v in os.environ.items() if WINDOWS and not k.startswith("MISE_")}
        self.environment = {
            **system,
            "HOME": str(self.root / "home"),
            "USERPROFILE": str(self.root / "home"),
            "PATH": str(self.bin) + os.pathsep + system.get("PATH", os.defpath),
            "XDG_CONFIG_HOME": str(self.root / "config"),
            "XDG_CACHE_HOME": str(self.root / "xdg-cache"),
            "XDG_DATA_HOME": str(self.root / "xdg-data"),
            "XDG_STATE_HOME": str(self.root / "xdg-state"),
            "MISE_GLOBAL_CONFIG_FILE": str(self.config),
            "MISE_DATA_DIR": str(self.root / "data"),
            "MISE_CACHE_DIR": str(self.root / "cache"),
            "MISE_STATE_DIR": str(self.root / "state"),
            "MISE_TRUSTED_CONFIG_PATHS": str(self.root),
            "MISE_YES": "1",
            "ANDROID_SDK_ACCEPT_LICENSES": "1",
            "MISE_BIN": str(Path(MISE).resolve()),
        }
        Path(self.environment["HOME"]).mkdir()
        self.write_config()
        self.mise("plugins", "link", "android", str(self.plugin))

    def write_config(self, tools=None):
        def toml(value):
            if isinstance(value, dict):
                return "{" + ",".join(f"{k}={toml(v)}" for k, v in value.items()) + "}"
            if isinstance(value, list):
                return "[" + ",".join(map(toml, value)) + "]"
            return json.dumps(value)

        tools = tools if tools is not None else {"sdk": {"version": "36", "ndk": "30.0.1"}}
        lines = ["[settings]", "experimental=true", 'install_layout="identity"', "[tools]"]
        for tool, value in tools.items():
            values = value if isinstance(value, list) else [value]
            entries = []
            for entry in values:
                options = {"version": entry} if isinstance(entry, str) else dict(entry)
                options["repository_url"] = self.repository.as_uri()
                entries.append(toml(options))
            value = "[" + ",".join(entries) + "]" if isinstance(value, list) else entries[0]
            lines.append(f'"android:{tool}"={value}')
        self.config.write_text("\n".join(lines) + "\n")

    @property
    def sdk(self):
        return Path(self.environment_values()["ANDROID_HOME"])

    def stored(self):
        """Return the shared packages, without revisions and digests."""
        store = self.root / "data/android/store"
        return {p.parent.name.rsplit("-", 2)[0] for p in store.glob("*/source.properties")}

    def calls(self):
        return list((self.root / "cache").rglob("package.zip"))

    def refresh_metadata(self):
        self.repository.write_bytes(sample.repository_xml(self.archives))

    def archive(self, package, revision):
        return sample.archive_path(self.archives, package, revision)

    def replace_archive(self, package, revision, files):
        path = self.archive(package, revision)
        with zipfile.ZipFile(path, "w") as archive:
            for name, content in files.items():
                archive.writestr(name, content)
        self.refresh_metadata()

    def mise(self, *arguments, check=True, cwd=None):
        result = subprocess.run(
            [MISE, *arguments],
            cwd=cwd or self.root,
            env=self.environment,
            encoding="utf-8",
            capture_output=True,
            timeout=120,
            check=False,
        )
        if check and result.returncode:
            self.fail(f"mise {' '.join(arguments)} failed:\n{result.stdout}\n{result.stderr}")
        return result

    def environment_values(self, cwd=None):
        return json.loads(self.mise("env", "--json", cwd=cwd).stdout)

    def configure(self, **options):
        self.write_config({"sdk": {"version": "36", **options}})

    def command(self, path):
        """Return the sample command at a path, which has an extension on Windows."""
        return path.with_name(path.name + ".bat") if WINDOWS else path

    def projects(self, *options):
        """Create one project folder for each set of SDK options."""
        self.config.write_text("")
        self.environment["MISE_GLOBAL_CONFIG_FILE"] = str(self.root / "global.toml")
        projects = []
        for index, values in enumerate(options):
            project = self.root / f"project {index}"
            project.mkdir()
            self.config = project / "mise.toml"
            self.configure(**values)
            projects.append(project)
        return projects

"""Exercise a real mise binary with local Android package lists and ZIP archives."""

import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

PLUGIN = Path(__file__).resolve().parents[1]
MISE = os.environ.get("MISE_BIN") or shutil.which("mise")


@unittest.skipUnless(MISE, "Install mise or set MISE_BIN to run the plugin tests")
class MiseIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="mise android's $test ")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.bin = self.root / "executables with spaces"
        self.bin.mkdir()
        self.config = self.root / "mise.toml"
        self.plugin = self.root / "plugin"
        shutil.copytree(
            PLUGIN,
            self.plugin,
            ignore=shutil.ignore_patterns(
                ".git", ".venv", ".ruff_cache", "__pycache__", ".agents", ".aws", ".codex"
            ),
        )
        sample_path = self.plugin / "tests/data/packages.py"
        spec = importlib.util.spec_from_file_location("sample_packages", sample_path)
        self.sample = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.sample)
        self.archives = self.root / "package archives"
        self.sample.create_archives(self.archives)
        self.repository = self.root / "repository.xml"
        self.refresh_metadata()
        self.environment = {
            "HOME": str(self.root / "home"),
            "PATH": str(self.bin) + os.pathsep + os.defpath,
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

    def calls(self):
        return list((self.root / "cache").rglob("package.zip"))

    def refresh_metadata(self):
        self.repository.write_bytes(self.sample.repository_xml(self.archives))

    def archive(self, package, revision):
        return self.sample.archive_path(self.archives, package, revision)

    def replace_archive(self, package, revision, files):
        import zipfile

        path = self.archive(package, revision)
        with zipfile.ZipFile(path, "w") as archive:
            for name, content in files.items():
                archive.writestr(name, content)
        self.refresh_metadata()

    def mise(self, *arguments, check=True):
        result = subprocess.run(
            [MISE, *arguments],
            cwd=self.root,
            env=self.environment,
            text=True,
            capture_output=True,
            timeout=120,
            check=False,
        )
        if check and result.returncode:
            self.fail(f"mise {' '.join(arguments)} failed:\n{result.stdout}\n{result.stderr}")
        return result

    def environment_values(self):
        return json.loads(self.mise("env", "--json").stdout)

    def configure(self, **options):
        self.write_config({"sdk": {"version": "36", **options}})

    def test_defaults(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        self.assertEqual(len(self.calls()), 4)
        for name in ("platforms/android-36", "platform-tools", "build-tools/36.0.0"):
            self.assertTrue((root / name).is_symlink())
        cli = root / "cmdline-tools/24.0"
        self.assertFalse((cli / "bin").is_symlink())
        self.assertTrue((cli / "lib").is_symlink())
        self.assertIn("24.0", self.mise("exec", "--", "sdkmanager").stdout)
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        self.assertNotIn("ANDROID_NDK_HOME", self.environment_values())
        self.assertFalse((root / "platform-tools/adb").stat().st_mode & 0o222)

    def test_refresh_resolves_new_platform_tools_only_when_requested(self):
        import xml.etree.ElementTree as ET

        self.configure()
        xml = ET.fromstring(self.repository.read_bytes())
        for package in xml.findall("remotePackage"):
            if (
                package.get("path") == "platform-tools"
                and package.findtext("revision/major") == "37"
            ):
                xml.remove(package)
        self.repository.write_bytes(ET.tostring(xml))
        self.mise("install")
        old = (self.sdk / "platform-tools").resolve()
        self.refresh_metadata()
        self.mise("install")
        self.assertIn("36.0.0", self.mise("exec", "--", "adb").stdout)
        self.mise("install", "--force", "android:sdk")
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        self.assertFalse(old.exists())

    def test_standalone_ndk_install_does_not_change_sdk(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        self.write_config({"ndk": "29.0.1"})
        self.mise("install")
        self.assertFalse((root / "ndk").exists())
        self.assertIn("29.0.1", self.mise("exec", "--", "ndk-build").stdout)

    def test_switch_and_remove(self):
        self.configure(ndk="30.0.1", emulator="35.0.0")
        self.mise("install")
        a = self.sdk
        first = self.environment_values()
        self.assertTrue(Path(first["ANDROID_NDK_HOME"]).samefile(a / "ndk/30.0.1"))
        self.configure(ndk="29.0.1", emulator="37.0.0")
        self.mise("install")
        b = self.sdk
        self.assertNotEqual(a, b)
        self.assertTrue((a / "platform-tools").samefile(b / "platform-tools"))
        for tool in ("emulator", "sdkmanager"):
            path = Path(shutil.which(tool, path=first["PATH"]))
            self.assertTrue(
                path.samefile(
                    a
                    / (
                        "emulator/emulator"
                        if tool == "emulator"
                        else "cmdline-tools/24.0/bin/sdkmanager"
                    )
                )
            )
        self.assertIn("37.0.0", self.mise("exec", "--", "emulator").stdout)
        self.configure(ndk="30.0.1", emulator="35.0.0")
        self.mise("install")
        self.assertEqual(a, self.sdk)
        self.assertIn("35.0.0", self.mise("exec", "--", "emulator").stdout)
        self.mise("uninstall", "--all", "android:sdk")
        self.assertFalse(list((self.root / "data/android/packages").rglob("source.properties")))

    def test_standalone_removal(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        package = (root / "platform-tools").resolve()
        self.write_config({"platform-tools": "37.0.1"})
        self.mise("install")
        self.assertNotIn("ANDROID_HOME", self.environment_values())
        self.assertTrue(
            (package / "adb").samefile(shutil.which("adb", path=self.environment_values()["PATH"]))
        )
        self.mise("uninstall", "android:platform-tools")
        self.assertTrue(package.exists())
        self.configure()
        self.mise("uninstall", "android:sdk")
        self.assertFalse(package.exists())

    def test_sdk_removal_retains_independent_package(self):
        self.write_config({"ndk": "30.0.1", "sdk": {"version": "36", "ndk": "30.0.1"}})
        self.mise("install")
        root = self.sdk
        ndk = (root / "ndk/30.0.1").resolve()
        platform = (root / "platform-tools").resolve()
        self.mise("uninstall", "android:sdk")
        self.assertTrue(ndk.is_dir())
        self.assertFalse(platform.exists())
        self.mise("uninstall", "android:ndk")
        self.assertFalse(ndk.exists())

    def test_concurrent_projects(self):
        from concurrent.futures import ThreadPoolExecutor

        self.config.write_text("")
        self.environment["MISE_GLOBAL_CONFIG_FILE"] = str(self.root / "global.toml")
        projects = []
        for version in ["35.0.0", "37.0.0"]:
            project = self.root / version
            project.mkdir()
            self.config = project / "mise.toml"
            self.configure(emulator=version)
            projects.append(project)

        def run(project, *args):
            result = subprocess.run(
                [MISE, *args],
                cwd=project,
                env=self.environment,
                text=True,
                capture_output=True,
                timeout=90,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout

        def install(project):
            run(project, "install")
            return json.loads(run(project, "env", "--json"))

        with ThreadPoolExecutor(2) as pool:
            a, b = pool.map(install, projects)
        roots = [Path(env["ANDROID_HOME"]) for env in (a, b)]
        self.assertNotEqual(*roots)
        self.assertTrue(
            (roots[0] / "cmdline-tools/24.0/lib").samefile(roots[1] / "cmdline-tools/24.0/lib")
        )
        for project, env, root in zip(projects, [a, b], roots):
            self.assertIn(project.name, run(project, "exec", "--", "emulator"))
            self.assertTrue(
                Path(shutil.which("sdkmanager", path=env["PATH"])).samefile(
                    root / "cmdline-tools/24.0/bin/sdkmanager"
                )
            )
        run(projects[0], "unuse", "android:sdk")
        self.assertFalse(roots[0].exists())
        self.assertIn("24.0", run(projects[1], "exec", "--", "sdkmanager"))
        self.assertIn("37.0.0", run(projects[1], "exec", "--", "emulator"))

    def test_failed_install_preserves_reused_packages(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        self.replace_archive(
            "ndk/30.0.1", "30.0.1", {"content/source.properties": "Pkg.Revision=1\n"}
        )
        self.configure(ndk="30.0.1")
        self.assertIn("Expected ndk/30.0.1", self.mise("install", check=False).stderr)
        self.assertTrue((root / "cmdline-tools/24.0/lib/test.jar").is_file())
        self.assertTrue((root / "build-tools/36.0.0/source.properties").is_file())

    def test_standalone_tools(self):
        for tool in ("cmake", "system-image", "sdk/named", "platforms/android-36"):
            self.write_config({tool: "36"})
            self.assertNotEqual(self.mise("install", check=False).returncode, 0)
        self.write_config({"cmdline-tools": "24.0", "build-tools": "36.0.0"})
        self.mise("install")
        self.assertNotIn("ANDROID_HOME", self.environment_values())
        self.assertIn("24.0", self.mise("exec", "--", "sdkmanager").stdout)

    def test_images(self):
        self.configure(
            system_image=[{"api": "37"}, {"variant": "google_apis_playstore", "arch": "x86_64"}]
        )
        self.mise("install")
        root = self.sdk
        self.assertTrue((root / "system-images/android-36/google_apis_playstore/x86_64").is_dir())
        self.assertTrue((root / "system-images/android-37/google_apis").is_dir())
        self.assertIn("37.0.0", self.mise("exec", "--", "emulator").stdout)

    def test_incompatible_pin(self):
        self.configure(system_image="google_apis", emulator="35.0.0")
        self.assertIn("requires emulator >= 35.4.9", self.mise("install", check=False).stderr)
        self.assertEqual(self.calls(), [])

    def test_explicit_tools(self):
        self.configure(
            system_image={"arch": "x86_64"}, emulator="35.4.9", cmake="3.22.1", build_tools="37.0.0"
        )
        self.mise("install")
        self.assertTrue((self.sdk / "build-tools/37.0.0").exists())
        self.assertIn("35.4.9", self.mise("exec", "--", "emulator").stdout)
        self.assertIn("3.22.1", self.mise("exec", "--", "cmake").stdout)
        self.assertIn(
            "Revision=5",
            (
                self.sdk / "system-images/android-36/google_apis/x86_64/source.properties"
            ).read_text(),
        )

    def test_invalid_settings(self):
        for option in [
            {"platform_tools": "latest"},
            {"platforms": ["35"]},
            {"ndk": ["30", "29"]},
            {"system_image": {"revision": "4"}},
            {"system_image": {"variant": "unknown"}},
        ]:
            self.configure(**option)
            result = self.mise("install", check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("TOML parse error", result.stderr)
        self.assertFalse(self.calls())

    def test_requires_identity(self):
        self.config.write_text(self.config.read_text().replace('install_layout="identity"', ""))
        self.assertIn("install_layout", self.mise("install", check=False).stderr)
        self.assertFalse(self.calls())

    def test_preview_ndk(self):
        self.write_config({"ndk": {"version": "31.0.1-rc.2", "channel": "canary"}})
        self.mise("install")
        ndk = Path(self.environment_values()["ANDROID_NDK_HOME"])
        self.assertIn("31.0.1-beta2", (ndk / "source.properties").read_text())

    def test_activation_is_read_only_and_offline(self):
        self.configure(system_image="google_apis")
        self.mise("install")
        self.environment_values()
        before = {p: p.stat().st_mtime_ns for p in self.sdk.rglob("*")}
        self.repository.unlink()
        self.mise("cache", "clear")
        self.assertEqual(self.calls(), [])
        self.assertEqual(Path(self.environment_values()["ANDROID_HOME"]), self.sdk)
        self.assertEqual(before, {p: p.stat().st_mtime_ns for p in self.sdk.rglob("*")})

    def test_linux_arm64_ndk_fails_before_installer(self):
        for hook in ["backend_list_versions.lua", "backend_install.lua"]:
            path = self.plugin / "hooks" / hook
            path.write_text(
                path.read_text().replace(
                    '\treturn require("android")',
                    '\tlocal catalog=require("catalog")\n'
                    "\tcatalog.versions=function(tool,options)\n"
                    "\t\tlocal url=catalog.repository_url(tool,options)\n"
                    '\t\treturn catalog.parse(require("common").fetch(url),tool,options.channel,"linux","aarch64",url,options)\n'
                    "\tend\n"
                    '\treturn require("android")',
                )
            )
        self.write_config({"ndk": "30.0.1"})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)

        self.assertFalse(self.calls())

    def test_archive_cache_is_verified_reused_and_repaired(self):
        self.write_config({"sdk": "36"})
        self.mise("install")
        cached = self.calls()[0]
        correct = cached.read_bytes()
        self.mise("install", "--force", "android:sdk")
        self.assertEqual(cached.read_bytes(), correct)
        cached.write_bytes(b"corrupt")
        self.mise("install", "--force", "android:sdk")
        self.assertEqual(cached.read_bytes(), correct)

    def test_bad_checksum_is_rejected_before_sdk_changes(self):
        self.write_config({"sdk": "36"})
        import xml.etree.ElementTree as ET

        root = ET.fromstring(self.repository.read_bytes())
        for node in root.findall("remotePackage"):
            if node.attrib["path"] == "platforms;android-36":
                node.find("archives/archive/complete/checksum").text = "0" * 40
        self.repository.write_bytes(ET.tostring(root))
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("checksum or size mismatch", result.stderr)
        self.assertFalse(list((self.root / "data/android/packages").rglob("source.properties")))
        self.assertFalse(list((self.root / "data/installs").rglob(".mise-android.json")))

    def test_missing_source_properties_fails_before_publication(self):
        self.replace_archive("platforms/android-36", "3", {"content/README": "empty package"})
        self.write_config({"sdk": "36"})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Android source.properties", result.stderr)
        self.assertFalse(list((self.root / "data/android/packages").rglob("source.properties")))

    def test_embedded_package_identity_is_checked_before_writing_metadata(self):
        self.replace_archive(
            "platforms/android-36",
            "3",
            {
                "content/source.properties": "Pkg.Revision=3\n",
                "content/package.xml": '<repository><localPackage path="wrong-package"/></repository>',
            },
        )
        self.write_config({"sdk": "36"})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("wrong name", result.stderr)
        self.assertFalse(list((self.root / "data/android/packages").rglob("source.properties")))

    def test_package_metadata_and_license_records_are_written(self):
        import xml.etree.ElementTree as ET

        self.configure(system_image="google_apis")
        self.mise("install")
        path = next((self.sdk / "system-images").glob("*/*/*/package.xml"))
        root = ET.parse(path).getroot()
        self.assertEqual(
            root.tag, "{http://schemas.android.com/repository/android/common/02}repository"
        )
        package = root.find("localPackage")
        self.assertTrue(package.attrib["path"].startswith("system-images;android-36;google_apis;"))
        self.assertEqual(package.find("dependencies/dependency").attrib["path"], "emulator")
        expected = hashlib.sha1(self.sample.LICENSE.encode()).hexdigest()
        self.assertIn(expected, (self.sdk / "licenses/test-license").read_text().splitlines())

    def test_killed_install_recovers_without_removing_live_packages(self):
        import signal
        import time

        self.write_config({"build-tools": "36.0.0"})
        self.mise("install")
        self.configure(ndk="30.0.1")
        installer = self.plugin / "lib/installer.lua"
        original = installer.read_text()
        marker = self.root / "home/interrupted"
        installer.write_text(
            original.replace(
                "assert(os.rename(root, destination))",
                "assert(os.rename(root, destination))\n"
                'if package.package=="ndk/30.0.1" then\n'
                ' common.atomic(os.getenv("HOME").."/interrupted","ready")\n'
                ' common.exec({"sleep","60"},65)\nend',
            )
        )
        with subprocess.Popen(
            [MISE, "install"],
            env=self.environment,
            cwd=self.root,
            start_new_session=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        ) as proc:
            try:
                deadline = time.monotonic() + 30
                while not marker.exists() and proc.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.05)
            finally:
                if proc.poll() is None:
                    os.killpg(proc.pid, signal.SIGKILL)
                _, log = proc.communicate(timeout=10)
            self.assertTrue(marker.exists(), log)
        installer.write_text(original)
        data = self.root / "data/android"
        self.assertTrue((data / "staging").exists())
        self.write_config({"platform-tools": "37.0.1"})
        self.mise("install")
        self.assertFalse((data / "staging").exists())
        self.assertEqual(
            {
                p.relative_to(data / "packages").parts[0]
                for p in (data / "packages").rglob("source.properties")
            },
            {"build-tools", "platform-tools"},
        )
        self.configure(ndk="30.0.1")
        self.mise("install")
        self.assertIn("30.0.1", self.mise("exec", "--", "ndk-build").stdout)

    def test_stale_installation_lock_is_recovered(self):
        lock = self.root / "data/android/install.lock"
        lock.mkdir(parents=True)
        (lock / "999999999-old-process").write_text("old start time")
        self.write_config({"sdk": {"version": "36", "timeout": 5}})
        self.mise("install")
        self.assertFalse(lock.exists())
        self.assertTrue((self.sdk / "platforms/android-36").is_dir())

    def test_live_installation_lock_is_preserved_on_timeout(self):
        lock = self.root / "data/android/install.lock"
        lock.mkdir(parents=True)
        pid = str(os.getpid())
        started = subprocess.check_output(
            ["env", "LC_ALL=C", "ps", "-p", pid, "-o", "lstart="], text=True
        ).strip()
        owner = lock / (pid + "-active-test")
        owner.write_text(started)
        self.write_config({"sdk": {"version": "36", "timeout": 1}})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Timed out waiting", result.stderr)
        self.assertTrue(owner.exists())
        self.assertEqual(self.calls(), [])

    def test_flat_archive_layout_is_supported(self):
        self.replace_archive("platforms/android-36", "3", {"source.properties": "Pkg.Revision=3\n"})
        self.write_config({"sdk": "36"})
        self.mise("install")
        self.assertTrue((self.sdk / "platforms/android-36/package.xml").is_file())

    def test_android_java_python_and_bash_are_not_used(self):
        marker = self.root / "unexpected-command"
        for name in ["android", "java", "python", "python3", "bash", "tar"]:
            path = self.bin / name
            path.write_text(f'#!/bin/sh\ntouch "{marker}"\nexit 99\n')
            path.chmod(0o755)
        self.configure(system_image="google_apis", ndk="30.0.1")
        self.mise("install")
        self.environment_values()
        self.assertFalse(marker.exists())

    def test_ndk_symbolic_links_and_executable_permissions_are_preserved(self):
        import zipfile

        with zipfile.ZipFile(self.archive("ndk/30.0.1", "30.0.1"), "a") as archive:
            binary = zipfile.ZipInfo("content/bin/clang-real")
            binary.external_attr = 0o100755 << 16
            archive.writestr(binary, "binary")
            link = zipfile.ZipInfo("content/bin/clang")
            link.create_system = 3
            link.external_attr = 0o120777 << 16
            archive.writestr(link, "clang-real")
        self.refresh_metadata()
        self.write_config({"ndk": "30.0.1"})
        self.mise("install")
        link = Path(self.environment_values()["ANDROID_NDK_HOME"]) / "bin/clang"
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.readlink(), Path("clang-real"))
        self.assertTrue(link.stat().st_mode & 0o111)

    def test_lua_modules_in_mises_interpreter(self):
        self.environment["MISE_ANDROID_TEST_ROOT"] = str(self.plugin)
        (self.plugin / "hooks/backend_list_versions.lua").write_text(
            'function PLUGIN:BackendListVersions(ctx)\ndofile(os.getenv("MISE_ANDROID_TEST_ROOT").."/tests/unit.lua")\nreturn {versions={"1"}} end\n'
        )
        self.assertEqual(self.mise("ls-remote", "android:test").stdout.strip(), "1")

    def test_download_timeout_releases_lock_and_preserves_sdk(self):
        import xml.etree.ElementTree as ET

        self.write_config({"sdk": "36"})
        self.mise("install")
        installed = self.sdk
        root = ET.fromstring(self.repository.read_bytes())
        for node in root.findall("remotePackage"):
            if node.attrib["path"] == "emulator":
                for url in node.findall("archives/archive/complete/url"):
                    url.text = "https://example.invalid/slow.zip"
        self.repository.write_bytes(ET.tostring(root))
        curl = self.bin / "curl"
        curl.write_text("#!/bin/sh\nexec sleep 60\n")
        curl.chmod(0o755)
        self.write_config({"emulator": {"version": "37.0.0", "timeout": 1}})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("timed out", result.stderr.lower())
        self.assertFalse((self.root / "data/android/install.lock").exists())
        self.assertTrue((installed / "platforms/android-36").is_dir())


if __name__ == "__main__":
    unittest.main()

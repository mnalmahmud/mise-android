"""Install, activate and remove packages through a real mise binary."""

import hashlib
import json
import os
import shutil
import signal
import subprocess
import time
import unittest
import xml.etree.ElementTree as ET
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from data import packages as sample
from harness import MISE, WINDOWS, MiseTestCase


class IntegrationTests(MiseTestCase):
    def test_defaults(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        self.assertEqual(len(self.calls()), 4)
        self.assertFalse([p for p in root.rglob("*") if p.is_symlink()])
        self.assertEqual(
            self.stored(),
            {"platforms-android-36", "platform-tools", "build-tools-36.0.0", "cmdline-tools-24.0"},
        )
        self.assertEqual((root / "platform-tools/adb").stat().st_nlink, 2)
        self.assertIn("24.0", self.mise("exec", "--", "sdkmanager").stdout)
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        self.assertNotIn("ANDROID_NDK_HOME", self.environment_values())
        if not WINDOWS:
            self.assertFalse((root / "platform-tools/adb").stat().st_mode & 0o222)

    def test_refresh_resolves_new_platform_tools_only_when_requested(self):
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
        self.refresh_metadata()
        self.mise("install")
        self.assertIn("36.0.0", self.mise("exec", "--", "adb").stdout)
        self.mise("install", "--force", "android:sdk")
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        store = self.root / "data/android/store"
        self.assertEqual(len(list(store.glob("platform-tools-*"))), 1)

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
        self.assertTrue((a / "platform-tools/adb").samefile(b / "platform-tools/adb"))
        for tool in ("emulator/emulator", "cmdline-tools/24.0/bin/sdkmanager"):
            path = Path(shutil.which(Path(tool).name, path=first["PATH"]))
            self.assertTrue(path.samefile(self.command(a / tool)))
        self.assertIn("37.0.0", self.mise("exec", "--", "emulator").stdout)
        self.configure(ndk="30.0.1", emulator="35.0.0")
        self.mise("install")
        self.assertEqual(a, self.sdk)
        self.assertIn("35.0.0", self.mise("exec", "--", "emulator").stdout)
        self.mise("uninstall", "--all", "android:sdk")
        self.assertFalse(self.stored())

    def test_standalone_removal(self):
        self.configure()
        self.mise("install")
        root = self.sdk
        adb = self.command(root / "platform-tools/adb")
        self.write_config({"platform-tools": "37.0.1"})
        self.mise("install")
        self.assertNotIn("ANDROID_HOME", self.environment_values())
        self.assertTrue(adb.samefile(shutil.which("adb", path=self.environment_values()["PATH"])))
        self.mise("uninstall", "android:platform-tools")
        self.assertTrue(adb.exists())
        self.assertIn("platform-tools", self.stored())
        self.configure()
        self.mise("uninstall", "android:sdk")
        self.assertFalse(self.stored())

    def test_sdk_removal_retains_independent_package(self):
        self.write_config({"ndk": "30.0.1", "sdk": {"version": "36", "ndk": "30.0.1"}})
        self.mise("install")
        self.mise("uninstall", "android:sdk")
        self.assertEqual(self.stored(), {"ndk-30.0.1"})
        self.mise("uninstall", "android:ndk")
        self.assertFalse(self.stored())

    def test_concurrent_projects(self):
        versions = ["35.0.0", "37.0.0"]
        projects = self.projects(*({"emulator": version} for version in versions))

        def install(project):
            self.mise("install", cwd=project)
            return self.environment_values(project)

        with ThreadPoolExecutor(2) as pool:
            environments = list(pool.map(install, projects))
        roots = [Path(env["ANDROID_HOME"]) for env in environments]
        self.assertNotEqual(*roots)
        jars = [root / "cmdline-tools/24.0/lib/test.jar" for root in roots]
        self.assertTrue(jars[0].samefile(jars[1]))
        for project, version, env, root in zip(
            projects, versions, environments, roots, strict=True
        ):
            self.assertIn(version, self.mise("exec", "--", "emulator", cwd=project).stdout)
            sdkmanager = Path(shutil.which("sdkmanager", path=env["PATH"]))
            self.assertTrue(
                sdkmanager.samefile(self.command(root / "cmdline-tools/24.0/bin/sdkmanager"))
            )
        self.mise("unuse", "android:sdk", cwd=projects[0])
        self.assertFalse(roots[0].exists())
        self.assertIn("24.0", self.mise("exec", "--", "sdkmanager", cwd=projects[1]).stdout)
        self.assertIn("37.0.0", self.mise("exec", "--", "emulator", cwd=projects[1]).stdout)

    def test_store_survives_concurrent_installs_and_removals(self):
        projects = self.projects(
            {"emulator": "35.0.0"},
            {"emulator": "37.0.0"},
            {"ndk": "30.0.1"},
            {"ndk": "30.0.1", "emulator": "37.0.0"},
        )

        def cycle(project):
            for _ in range(5):
                self.mise("install", cwd=project)
                self.assertIn("37.0.1", self.mise("exec", "--", "adb", cwd=project).stdout)
                root = Path(self.environment_values(project)["ANDROID_HOME"])
                self.assertEqual((root / "cmdline-tools/24.0/lib/test.jar").read_text(), "sample")
                # Drop the links so another project's cleanup races the next install.
                shutil.rmtree(root)

        with ThreadPoolExecutor(4) as pool:
            list(pool.map(cycle, projects))
        self.write_config({"platform-tools": "37.0.1"})
        self.mise("install", cwd=projects[-1])
        self.assertEqual(self.stored(), {"platform-tools"})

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

    def test_several_versions(self):
        self.configure(
            platforms=["37"],
            sources=["36", "37"],
            ndk=["29.0.1", "30.0.1"],
            build_tools=["36.0.0", "37.0.0"],
            desktop_head_unit="latest",
        )
        self.mise("install")
        root, env = self.sdk, self.environment_values()
        for name in (
            "platforms/android-36",
            "platforms/android-37",
            "sources/android-36",
            "sources/android-37",
            "ndk/30.0.1",
        ):
            self.assertTrue((root / name / "source.properties").is_file(), name)
        # The first version listed is the one that runs.
        self.assertTrue(Path(env["ANDROID_NDK_HOME"]).samefile(root / "ndk/29.0.1"))
        for name in ("30.0.1", "37.0.0"):
            self.assertNotIn(name, env["PATH"])
        self.assertIn("36.0.0", env["PATH"])
        self.assertIn("2.0", self.mise("exec", "--", "desktop-head-unit").stdout)
        self.assertEqual(env["ANDROID_SDK_ROOT"], env["ANDROID_HOME"])
        self.configure(sources=True)
        self.mise("install")
        self.assertEqual([p.name for p in (self.sdk / "sources").iterdir()], ["android-36"])

    def test_extension_and_beta_api_levels(self):
        listed = self.mise("ls-remote", "android:sdk").stdout.split()
        self.assertEqual(listed, ["36", "37"])
        self.write_config({"sdk": {"version": "36-ext19", "sources": True}})
        self.mise("install")
        self.assertTrue((self.sdk / "platforms/android-36-ext19").is_dir())
        self.assertTrue((self.sdk / "sources/android-36").is_dir())
        self.configure(platforms="38.0-beta2")
        self.assertIn("does not offer", self.mise("install", check=False).stderr)
        self.configure(platforms="38.0-beta2", channel="beta")
        self.mise("install")
        self.assertTrue((self.sdk / "platforms/android-38.0-beta2").is_dir())

    def test_license_needs_consent(self):
        self.configure()
        for value in (None, "0"):
            self.environment.pop("ANDROID_SDK_ACCEPT_LICENSES", None)
            if value:
                self.environment["ANDROID_SDK_ACCEPT_LICENSES"] = value
            result = self.mise("install", check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("test-license", result.stderr)
            self.assertIn("ANDROID_SDK_ACCEPT_LICENSES", result.stderr)
        self.assertFalse(self.calls())
        self.assertFalse(self.stored())
        # The error message suggests this command.
        self.environment.pop("ANDROID_SDK_ACCEPT_LICENSES")
        self.mise("set", "-g", "ANDROID_SDK_ACCEPT_LICENSES=1")
        self.mise("install")
        # Using and removing an installed SDK needs no consent.
        self.mise("unset", "-g", "ANDROID_SDK_ACCEPT_LICENSES")
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        self.mise("uninstall", "android:sdk")

    def test_older_records_still_activate(self):
        self.configure(ndk="30.0.1")
        self.mise("install")
        record = self.sdk / ".mise-android.json"
        names = dict.fromkeys(json.loads(record.read_text()), "key")
        record.write_text(json.dumps(names))
        self.mise("cache", "clear")
        self.assertIn("ANDROID_NDK_HOME", self.environment_values())
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)

    def test_invalid_settings(self):
        for option in [
            {"platform_tools": "latest"},
            {"platforms": ["35"]},
            {"platforms": ["36"]},
            {"ndk": ["30.0.1", "30.0.1"]},
            {"ndk": [30]},
            {"emulator": ["35.0.0"]},
            {"system_image": {"revision": "4"}},
            {"sources": "../36"},
            {"system_image": {"variant": "unknown"}},
        ]:
            self.configure(**option)
            result = self.mise("install", check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("TOML parse error", result.stderr)
        self.assertFalse(self.calls())

    @unittest.skipIf(WINDOWS, "Windows always uses the identity layout")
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
                    '\t\treturn catalog.parse(catalog.fetch(url),tool,options.channel,"linux","aarch64",url,options)\n'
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

        root = ET.fromstring(self.repository.read_bytes())
        for node in root.findall("remotePackage"):
            if node.attrib["path"] == "platforms;android-36":
                node.find("archives/archive/complete/checksum").text = "0" * 40
        self.repository.write_bytes(ET.tostring(root))
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("checksum or size mismatch", result.stderr)
        self.assertFalse(self.stored())
        self.assertFalse(list((self.root / "data/installs").rglob(".mise-android.json")))

    def test_missing_source_properties_fails_before_publication(self):
        self.replace_archive("platforms/android-36", "3", {"content/README": "empty package"})
        self.write_config({"sdk": "36"})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Android source.properties", result.stderr)
        self.assertFalse(self.stored())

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
        self.assertFalse(self.stored())

    def test_package_metadata_and_license_records_are_written(self):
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
        expected = hashlib.sha1(sample.LICENSE_TEXT.encode()).hexdigest()
        self.assertIn(expected, (self.sdk / "licenses/test-license").read_text().splitlines())

    @unittest.skipIf(WINDOWS, "Uses Unix process groups")
    def test_killed_install_recovers_without_removing_live_packages(self):
        self.write_config({"build-tools": "36.0.0"})
        self.mise("install")
        self.configure(ndk="30.0.1")
        installer = self.plugin / "lib/installer.lua"
        original = installer.read_text()
        marker = self.root / "home/interrupted"
        installer.write_text(
            original.replace(
                "pcall(archiver.decompress, archive, target, { strip_components = 1 })",
                "pcall(archiver.decompress, archive, target, { strip_components = 1 })\n"
                'if package.package=="ndk/30.0.1" then\n'
                ' common.write(os.getenv("HOME").."/interrupted","ready")\n'
                ' require("cmd").exec("sleep 60")\nend',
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
        self.assertEqual(self.stored(), {"build-tools-36.0.0"})
        self.write_config({"platform-tools": "37.0.1"})
        self.mise("install")
        self.assertEqual(self.stored(), {"build-tools-36.0.0", "platform-tools"})
        self.configure(ndk="30.0.1")
        self.mise("install")
        self.assertIn("30.0.1", self.mise("exec", "--", "ndk-build").stdout)

    def test_installs_without_hard_links(self):
        host = self.plugin / "lib/host.lua"
        stub = "function unix.share() error('unsupported') end\nwindows.share = unix.share\n"
        host.write_text(host.read_text().replace("return RUNTIME", stub + "return RUNTIME"))
        self.configure()
        self.mise("install")
        self.assertFalse(self.stored())
        self.assertIn("37.0.1", self.mise("exec", "--", "adb").stdout)
        self.mise("uninstall", "android:sdk")

    def test_flat_archive_layout_is_supported(self):
        self.replace_archive("platforms/android-36", "3", {"source.properties": "Pkg.Revision=3\n"})
        self.write_config({"sdk": "36"})
        self.mise("install")
        self.assertTrue((self.sdk / "platforms/android-36/package.xml").is_file())

    @unittest.skipIf(WINDOWS, "Uses shell scripts")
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

    @unittest.skipIf(WINDOWS, "Windows packages have no symbolic links")
    def test_ndk_symbolic_links_and_executable_permissions_are_preserved(self):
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

    def test_failed_download_preserves_sdk(self):
        self.write_config({"sdk": "36"})
        self.mise("install")
        installed = self.sdk
        root = ET.fromstring(self.repository.read_bytes())
        for node in root.findall("remotePackage"):
            if node.attrib["path"] == "emulator":
                for url in node.findall("archives/archive/complete/url"):
                    url.text = "https://example.invalid/missing.zip"
        self.repository.write_bytes(ET.tostring(root))
        self.environment["MISE_HTTP_RETRIES"] = "0"
        self.write_config({"emulator": "37.0.0"})
        result = self.mise("install", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("example.invalid", result.stderr)
        self.assertNotIn("emulator", self.stored())
        self.assertTrue((installed / "platforms/android-36/source.properties").is_file())


if __name__ == "__main__":
    unittest.main()

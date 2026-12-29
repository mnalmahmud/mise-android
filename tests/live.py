"""Check the plugin against Google's servers. Run with `mise run test:live`."""

import platform

from harness import WINDOWS, MiseTestCase


class LiveTests(MiseTestCase):
    def setUp(self):
        super().setUp()
        self.config.write_text(
            '[settings]\nexperimental = true\ninstall_layout = "identity"\n'
            '[tools]\n"android:sdk" = { version = "36", sources = true, skiaparser = "3", desktop_head_unit = "latest" }\n'
        )

    def test_package_lists(self):
        tools = ["sdk", "ndk", "platform-tools", "build-tools", "cmdline-tools"]
        if not (WINDOWS and platform.machine() == "ARM64"):
            tools.append("emulator")
        for tool in tools:
            with self.subTest(tool):
                self.assertTrue(self.mise("ls-remote", f"android:{tool}").stdout.strip())

    def test_install(self):
        self.mise("install")
        self.assertIn("Android Debug Bridge", self.mise("exec", "--", "adb", "version").stdout)
        aapt2 = self.mise("exec", "--", "aapt2", "version")
        self.assertIn("Android Asset Packaging Tool", aapt2.stdout + aapt2.stderr)
        self.assertTrue((self.sdk / "platforms/android-36/android.jar").is_file())
        # Gradle looks for this value before it adds packages to the SDK.
        accepted = (self.sdk / "licenses/android-sdk-license").read_text().split()
        self.assertIn("24333f8a63b6825ea9c5514f83c2829b004d1fee", accepted)
        self.assertTrue((self.sdk / "sources/android-36/java/lang/Object.java").is_file())
        self.assertTrue((self.sdk / "skiaparser/3").is_dir())
        self.assertTrue((self.sdk / "extras/google/auto").is_dir())

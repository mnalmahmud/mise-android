"""Check the plugin against Google's servers. Run with `mise run test:live`."""

from harness import MiseTestCase


class LiveTests(MiseTestCase):
    def setUp(self):
        super().setUp()
        self.config.write_text(
            '[settings]\nexperimental = true\ninstall_layout = "identity"\n'
            '[tools]\n"android:sdk" = "36"\n'
        )

    def test_package_lists(self):
        for tool in ("sdk", "ndk", "platform-tools", "build-tools", "cmdline-tools", "emulator"):
            with self.subTest(tool):
                self.assertTrue(self.mise("ls-remote", f"android:{tool}").stdout.strip())

    def test_install(self):
        self.mise("install")
        self.assertIn("Android Debug Bridge", self.mise("exec", "--", "adb", "version").stdout)
        aapt2 = self.mise("exec", "--", "aapt2", "version")
        self.assertIn("Android Asset Packaging Tool", aapt2.stdout + aapt2.stderr)
        self.assertTrue((self.sdk / "platforms/android-36/android.jar").is_file())

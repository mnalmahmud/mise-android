# mise-android

[![CI](https://github.com/mnalmahmud/mise-android/actions/workflows/ci.yml/badge.svg)](https://github.com/mnalmahmud/mise-android/actions/workflows/ci.yml)

Give every project its own Android SDK, installed by [mise](https://mise.jdx.dev/)
from one line in `mise.toml`:

```toml
"android:sdk" = { version = "36", ndk = "30.0.16248370" }
```

- **Separate SDKs.** Changing one project's SDK never changes another's.
- **No wasted disk space.** Packages that SDKs have in common are stored once.
- **Nothing else to install.** You only need mise, on Linux, macOS or Windows.
- **Checked downloads.** Packages come straight from Google and must match the
  checksums in its package list.
- **Ready to use.** `ANDROID_HOME`, `ANDROID_NDK_HOME` and `PATH` are set for you.

## Requirements

- mise 2026.11.15 or later
- Linux x64, macOS, or Windows on x64 or ARM64

## Get started

**1. Add this to your project's `mise.toml`:**

```toml
min_version = "2026.11.15"

[settings]
experimental = true
install_layout = "identity"
minimum_release_age_excludes = ["android:*"]

[plugins]
"vfox-backend:android" = "https://github.com/mnalmahmud/mise-android"

[tools]
"android:sdk" = "36"
```

**2. Accept Google's licenses.** Read the
[Android SDK terms](https://developer.android.com/studio/terms). If you agree, run
this once on your computer:

```sh
mise set -g ANDROID_SDK_ACCEPT_LICENSES=1
```

**3. Install the SDK and try it:**

```sh
mise install
mise exec -- adb version
```

You now have the Android 36 platform, Build Tools, Platform Tools and Command-Line
Tools. Commit `mise.toml`, and everyone on the project gets the same setup with
steps 2 and 3.

<details>
<summary>What the settings in step 1 do</summary>

- `experimental` and `install_layout` turn on mise's
  [identity layout](https://mise.jdx.dev/dev-tools/install-layout), which keeps
  different SDKs for the same API level apart. The plugin needs it. It applies to
  every tool in the project.
- `minimum_release_age_excludes` is optional. It silences warnings caused by
  Google's lists having no release dates.
- To stay on one version of the plugin, end its URL with a release tag, such as
  `#v0.4.0`.

</details>

## Common setups

Native code, with the NDK and CMake:

```toml
"android:sdk" = { version = "36", ndk = "30.0.16248370", cmake = "3.22.1" }
```

An emulator image to test on:

```toml
"android:sdk" = { version = "36", system_image = "google_apis" }
```

Several API levels, and Android's source code:

```toml
"android:sdk" = { version = "36", platforms = ["35", "34"], sources = true }
```

Only `adb` and `fastboot`, without an SDK:

```toml
"android:platform-tools" = "latest"
```

## Documentation

- [Settings](docs/settings.md): everything you can install, and how versions work
- [Guides](docs/guides.md): Gradle, CI, emulators, updating, removing and disk space
- [Troubleshooting](docs/troubleshooting.md): error messages and what to do
- [Contributing](CONTRIBUTING.md): tests, how the plugin works, and releases

## License

[MIT](LICENSE). Android packages have their own licenses.

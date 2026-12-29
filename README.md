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

On Windows ARM64, the tools run through Windows' x64 emulation. The Android
Emulator needs an x64 processor, so it isn't available there.

## Get started

Install the plugin once:

```sh
mise plugins install vfox-backend:android https://github.com/mnalmahmud/mise-android
```

Add this to your project's `mise.toml`:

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

Read the [Android SDK terms](https://developer.android.com/studio/terms). If you
agree, accept Google's licenses once for this computer:

```sh
mise set -g ANDROID_SDK_ACCEPT_LICENSES=1
```

Then install the SDK and try it:

```sh
mise install
mise exec -- adb version
```

This installs the Android 36 platform, Build Tools, Platform Tools and
Command-Line Tools.

Nothing is downloaded until `ANDROID_SDK_ACCEPT_LICENSES` is `1`. In CI, set it as
an environment variable.

The plugin needs mise's experimental
[identity layout](https://mise.jdx.dev/dev-tools/install-layout), which keeps
different configurations of the same API level side by side. It applies to every
tool in the project. The release-age exclusion is optional. It silences warnings
caused by Google's lists having no release dates.

To stay on one version of the plugin, end both plugin URLs with a release tag,
such as `#v0.4.0`.

## Choose tools

Replace the SDK entry in `[tools]` to add more tools:

```toml
"android:sdk" = { version = "36", ndk = "30.0.16248370", cmake = "3.22.1" }
```

| Setting | Selects | Default |
| --- | --- | --- |
| `build_tools` | Build Tools | Newest for the API level |
| `cmdline_tools` | Command-Line Tools | Newest |
| `ndk` | NDK | Not installed |
| `cmake` | CMake | Not installed |
| `platforms` | More API levels to compile against | None |
| `sources` | Android source code: `true` for the SDK's API level, or a list of levels | Not installed |
| `emulator` | Emulator | Installed if a system image needs it |
| `system_image` | [System images](#test-on-an-emulator) | Not installed |
| `desktop_head_unit` | Android Auto test display | Not installed |
| `skiaparser` | Layout Inspector's image server | Not installed |
| `channel` | `"stable"`, `"beta"` or `"canary"` releases | `"stable"` |
| `repository_url` | A trusted `https://` or local `file://` package list, also used for images | Google's lists |

Tools take an exact version or `"latest"`. If no Build Tools release matches the
API's major version, the newest one is used. Set `build_tools` when Gradle requires
a particular version. Platform Tools are always the newest.

Settings other than `emulator` and `desktop_head_unit` also take a list. The first
version is the one on `PATH` and in `ANDROID_NDK_HOME`:

```toml
[tools."android:sdk"]
version = "36"
platforms = ["35", "34"]
sources = true
ndk = ["30.0.16248370", "29.0.14206865"]
```

API levels can name an SDK extension, such as `"36-ext19"`. With `channel = "beta"`,
they can also be a beta, such as `"38.0-beta2"`.

## Test on an emulator

```toml
"android:sdk" = { version = "36", system_image = "google_apis" }
```

This selects the latest matching image for API 36 and your CPU, along with the
emulator it needs. To compile against API 36 and test on several versions:

```toml
"android:sdk" = {
    version = "36",
    system_image = [
        { api = "34" },
        { api = "36", variant = "google_apis_playstore" },
    ],
}
```

Each image accepts:

| Setting | Values | Default |
| --- | --- | --- |
| `api` | An API level | The SDK's API level |
| `variant` | Such as `"google_apis"`, `"google_apis_playstore"` for Google Play, or `"google_apis_ps16k"` for 16 KB pages | `"google_apis"` |
| `arch` | `"x86_64"`, `"arm64-v8a"`, `"x86"` or `"armeabi-v7a"` | Your CPU |

## Install individual tools

If you only need `adb` and `fastboot`, install Platform Tools instead of an SDK:

```toml
[tools]
"android:platform-tools" = "latest"
```

`android:ndk`, `android:build-tools`, `android:cmdline-tools` and
`android:emulator` work the same way. They add their commands to `PATH` and
don't set `ANDROID_HOME`.

## Update and remove

| Command | Does |
| --- | --- |
| `mise ls-remote android:ndk` | Lists available versions |
| `mise install --force android:sdk` | Reinstalls the SDK with the newest automatic versions |
| `mise unuse android:sdk` | Removes the SDK from the project, and from disk if nothing else uses it |
| `mise uninstall android:ndk@30.0.16248370` | Removes a standalone tool |

- If a forced reinstall fails, that SDK is left uninstalled.
- Google sometimes removes older emulator and Platform Tools releases.
- `mise uninstall android:sdk@36` can match several configurations of API 36.
  Prefer `mise unuse`, one project at a time.

## How packages are shared

Projects with the same configuration use the same SDK folder. Different
configurations get separate folders, but packages they have in common are stored
once on disk through hard links in `$MISE_DATA_DIR/android/store`. Removing an
SDK keeps packages that another one uses. If the filesystem doesn't support hard
links, each SDK keeps its own copy.

Don't edit files inside an SDK folder, because every SDK using that package would
change. On Linux and macOS they are read-only. Change versions in `mise.toml`.

## Troubleshooting

**`Set experimental = true and install_layout = "identity"`**: add both settings
from [Get started](#get-started).

**`These Android packages need you to accept`**: accept the licenses as shown in
[Get started](#get-started).

**`module 'checksum' not found`**: update mise to 2026.11.15 or later.

**Gradle uses another SDK**: remove `sdk.dir` from the project's
`local.properties`. It can take priority over `ANDROID_HOME`.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for tests, implementation details and
releases.

## License

[MIT](LICENSE). Android packages have their own licenses.

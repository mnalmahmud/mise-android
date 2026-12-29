# mise-android

Install Android SDKs and individual Android tools with [mise](https://mise.jdx.dev/).

- Pin the SDK, NDK, Build Tools and emulator per project in `mise.toml`.
- Get `ANDROID_HOME`, `ANDROID_NDK_HOME` and `PATH` set for you.
- Store packages once, however many projects use them.

## Requirements

- mise 2026.11.15 or later
- Linux x64, or macOS on Intel or Apple Silicon
- A JDK for Gradle builds and some Android commands, such as `sdkmanager`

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

Then install the SDK and try it:

```sh
mise install
mise exec -- adb version
```

This installs the Android 36 platform, Build Tools, Platform Tools and
Command-Line Tools.

> [!IMPORTANT]
> Installing a package records acceptance of its license. Review the
> [Android SDK terms](https://developer.android.com/studio/terms) first.

The plugin needs mise's experimental
[identity layout](https://mise.jdx.dev/dev-tools/install-layout), which keeps
different configurations of the same API level side by side. It applies to every
tool in the project. The release-age exclusion is optional. It silences warnings
caused by Google's lists having no release dates.

To stay on one version of the plugin, end both plugin URLs with a release tag,
such as `#v0.2.0`.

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
| `emulator` | Emulator | Installed if a system image needs it |
| `system_image` | [System images](#test-on-an-emulator) | Not installed |
| `channel` | `"stable"`, `"beta"` or `"canary"` releases | `"stable"` |
| `repository_url` | A trusted `https://` or local `file://` package list, also used for images | Google's lists |

Tool settings take an exact version or `"latest"`. If no Build Tools release
matches the API's major version, the newest one is used. Set `build_tools` when
Gradle requires a particular version. Platform Tools are always the newest.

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
| `variant` | Such as `"google_apis"`, or `"google_apis_playstore"` for Google Play | `"google_apis"` |
| `arch` | `"x86_64"`, `"arm64-v8a"`, `"x86"` or `"armeabi-v7a"` | Your CPU |

Create virtual devices with Android Studio or `avdmanager`.

## Install individual tools

If you only need `adb` and `fastboot`, install Platform Tools instead of an SDK:

```toml
[tools]
"android:platform-tools" = "latest"
```

`android:ndk`, `android:build-tools`, `android:cmdline-tools` and
`android:emulator` work the same way. They add their commands to `PATH` and
don't set `ANDROID_HOME`. To manage another SDK with a standalone `sdkmanager`,
pass `--sdk_root=PATH`.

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

Package files are read-only because an edit would affect every SDK using them.
Change versions in `mise.toml` rather than with Android Studio or `sdkmanager`.

Every download is checked against the checksum in Google's package list.

## Troubleshooting

**`Set experimental = true and install_layout = "identity"`**: add both settings
from [Get started](#get-started).

**`module 'checksum' not found`**: update mise to 2026.11.15 or later.

**Gradle uses another SDK**: remove `sdk.dir` from the project's
`local.properties`. It can take priority over `ANDROID_HOME`.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for tests, implementation details and
releases.

## License

[MIT](LICENSE). Android packages have their own licenses.

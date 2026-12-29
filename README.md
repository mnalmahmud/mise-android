# mise-android

Install Android SDKs and individual Android tools with [mise](https://mise.jdx.dev/).

## Get started

Use mise 2026.10.19 or later on Linux x64 or macOS (Intel or Apple Silicon).
The plugin uses mise's Lua runtime and standard Unix commands.
Some Android commands and Gradle builds also require a JDK.

Install the plugin once:

```sh
mise plugins install vfox-backend:android https://github.com/mnalmahmud/mise-android
```

Add this to your project's `mise.toml`:

```toml
[settings]
experimental = true
install_layout = "identity"
minimum_release_age_excludes = ["android:*"]

[plugins]
"vfox-backend:android" = "https://github.com/mnalmahmud/mise-android"

[tools]
"android:sdk" = "36"
```

```sh
mise install
mise exec -- adb version
```

This installs the Android 36 platform, Build Tools, Platform Tools and
Command-Line Tools. mise sets `ANDROID_HOME` and adds the tools to `PATH`.

The [identity layout](https://mise.jdx.dev/dev-tools/install-layout) lets mise
keep different configurations of the same API level side by side. This setting
applies to every tool in the project. The release-age exclusion is optional.
It silences warnings for Android packages because Google's lists omit release dates.

Installing a package records acceptance of its included license. Review the
[Android SDK terms](https://developer.android.com/studio/terms) before installing.

## Choose tools

Replace the SDK entry in `[tools]` to add native build tools:

```toml
"android:sdk" = { version = "36", ndk = "30.0.16248370", cmake = "3.22.1" }
```

The selected NDK sets `ANDROID_NDK_HOME`. You can also set `build_tools`,
`cmdline_tools` and `emulator`. Use an exact package version or `"latest"`.

By default, Build Tools uses the newest stable release matching the API's
major version, falling back to the newest stable release available.
If Gradle requires a particular version, set `build_tools` explicitly.
Platform Tools and Command-Line Tools default to the newest stable release.

## Test on an emulator

```toml
"android:sdk" = { version = "36", system_image = "google_apis" }
```

This selects the latest matching image for API 36 and your CPU. The plugin
installs the emulator when the image requires it. An explicit emulator version
must meet every image's minimum requirement.

To compile against API 36 and test on several Android versions:

```toml
"android:sdk" = {
    version = "36",
    system_image = [
        { api = "34" },
        { api = "36", variant = "google_apis_playstore" },
    ],
}
```

Each image defaults to the SDK's API level, `google_apis` and the host
architecture. Set `arch` to select a specific image, such as `"x86_64"` or
`"arm64-v8a"`. The Play Store variant includes Google Play.
Use Android Studio or `avdmanager` to create a virtual device.

## Install individual tools

For device management with `adb` and `fastboot`, use this instead of the SDK:

```toml
[tools]
"android:platform-tools" = "latest"
```

Other standalone tools are `android:ndk`, `android:build-tools`,
`android:cmdline-tools` and `android:emulator`. They add their commands to
`PATH` and leave `ANDROID_HOME` to the SDK. Standalone Command-Line Tools
have their own directory. Use `sdkmanager --sdk_root=PATH` to target another SDK.

## Versions and updates

```sh
mise ls-remote android:sdk
mise ls-remote android:ndk
mise install --force android:sdk
```

The last command removes and reinstalls the selected SDK, refreshing automatic
versions. A failed refresh can leave that configuration uninstalled. Google
sometimes removes older emulator and Platform Tools releases from its lists.

For previews, set `channel` to `"beta"` or `"canary"` (default `"stable"`).
`repository_url` selects a trusted HTTPS or local
`file://` package list for all requested components, including images.

## Sharing and removal

Projects with the same mise configuration reuse an installation. Different
configurations get separate SDK folders. Packages they have in common are
stored once on disk through hard links in `$MISE_DATA_DIR/android/store`.
If the filesystem doesn't support that, each SDK keeps its own copy.
Package files are read-only because an edit would affect every SDK using them.
Switching projects only reads the installed configuration. An existing `sdk.dir` in `local.properties` can
direct Gradle to another SDK.

Manage versions through mise. Android Studio and SDK management commands can
write into the selected SDK. Google's Command-Line Tools 24 delegates
`sdkmanager` to Android CLI and may download it on first use. The plugin
downloads archives directly and verifies Google's checksums.

```sh
mise uninstall android:ndk@30.0.16248370
```

This removes the standalone installation. An SDK that uses the same NDK keeps
it. The plugin removes shared files when the last installation using them is
removed. Cached ZIP files can be reused for future installs.

When several SDKs share an API level, `mise uninstall android:sdk@36` can
match multiple installations. Use `mise unuse android:sdk` to remove the
project's configuration entry and let mise remove unused installations.
Run `mise unuse` one project at a time. Concurrent commands can select the
same installation for removal.

## Development

See [Contributing](CONTRIBUTING.md) for local tests and implementation details.

## License

[MIT](LICENSE). Android packages retain their own licenses.

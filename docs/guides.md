# Guides

- [Build with Gradle](#build-with-gradle)
- [Run in CI](#run-in-ci)
- [Test on an emulator](#test-on-an-emulator)
- [Update](#update)
- [Remove](#remove)
- [Disk space](#disk-space)

## Build with Gradle

Gradle finds the SDK through `ANDROID_HOME`, so a project needs no extra setup:

```sh
mise exec -- ./gradlew assembleDebug
```

If you've [activated mise](https://mise.jdx.dev/getting-started.html) in your shell,
leave out `mise exec --`.

Keep the versions in `mise.toml` the same as in the Gradle files:

| `mise.toml` | Gradle |
| --- | --- |
| `version`, `platforms` | `compileSdk` |
| `build_tools` | `buildToolsVersion` |
| `ndk` | `ndkVersion` |
| `cmake` | `externalNativeBuild { cmake { version } }` |

Each version of the Android Gradle plugin has its own default for Build Tools. If
you don't set `buildToolsVersion`, put that default in `build_tools`. For example,
Android Gradle plugin 8.13 uses `35.0.0`:

```toml
"android:sdk" = { version = "36", build_tools = "35.0.0" }
```

If a version is missing, Gradle downloads it into the project's SDK folder. That
works, but the package isn't shared with other projects and is lost when the SDK is
reinstalled.

Gradle also needs Java, which mise can install:

```toml
[tools]
java = "temurin-21"
"android:sdk" = { version = "36", build_tools = "35.0.0" }
```

## Run in CI

Commit `mise.toml`, set `ANDROID_SDK_ACCEPT_LICENSES` and run `mise install`. With
GitHub Actions:

```yaml
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      ANDROID_SDK_ACCEPT_LICENSES: "1"
    steps:
      - uses: actions/checkout@v7
      - uses: jdx/mise-action@v5
      - run: ./gradlew assembleDebug
```

`mise-action` installs everything in `mise.toml` and sets the environment for the
steps after it.

For builds that don't change by themselves, use exact versions instead of
`"latest"`, set `build_tools` and `cmdline_tools`, and pin the plugin to a release
tag. Platform Tools are always the newest.

## Test on an emulator

Add a [system image](settings.md#system-images). The emulator comes with it:

```toml
"android:sdk" = { version = "36", system_image = "google_apis" }
```

After `mise install`, create a virtual device with your IDE or with `avdmanager`,
which is on `PATH` and needs Java. Virtual devices belong to your user account, not
to the project. A device stops working if you remove the SDK with its image.

The emulator isn't available on Windows ARM64, because it needs an x64 processor.

## Update

| To | Do this |
| --- | --- |
| Change a version | Edit `mise.toml` and run `mise install` |
| Get the newest versions of tools without an exact version | `mise install --force android:sdk` |
| Update the plugin | `mise plugins update android` |

If the forced reinstall fails, for example without a connection, that SDK is left
uninstalled. Run it again.

## Remove

| Command | Removes |
| --- | --- |
| `mise unuse android:sdk` | The SDK from this project, and from disk if no other project uses it |
| `mise uninstall android:ndk@30.0.16248370` | An individual tool |

Avoid `mise uninstall android:sdk@36`. It can match the SDKs of several projects.

## Disk space

- Projects with the same settings use the same SDK folder.
- Projects with different settings get separate folders. Packages they have in
  common are stored once, using hard links in `$MISE_DATA_DIR/android/store`.
- Removing an SDK also removes the packages that nothing else uses.

Tools such as `du` can count a shared package once or several times, depending on
which folders you give them.

On a filesystem without hard links, everything works, but each SDK has its own
copies.

**Don't edit files inside an SDK folder.** Every SDK that uses the package would
change. On Linux and macOS, the files are read-only to prevent this.

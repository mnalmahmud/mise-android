# Settings

Settings go in `mise.toml`, next to the SDK's version. Write them on one line:

```toml
[tools]
"android:sdk" = { version = "36", ndk = "30.0.16248370" }
```

Or, when there are several, in their own section:

```toml
[tools."android:sdk"]
version = "36"
ndk = "30.0.16248370"
cmake = "3.22.1"
```

## Overview

| Setting | Installs | If you leave it out |
| --- | --- | --- |
| [`version`](#version) | The Android platform to compile against | Required |
| [`build_tools`](#build-tools-command-line-tools-ndk-and-cmake) | Build Tools | Newest for the API level |
| [`cmdline_tools`](#build-tools-command-line-tools-ndk-and-cmake) | Command-Line Tools | Newest |
| [`ndk`](#build-tools-command-line-tools-ndk-and-cmake) | NDK | Not installed |
| [`cmake`](#build-tools-command-line-tools-ndk-and-cmake) | CMake | Not installed |
| [`platforms`](#platforms) | More Android platforms | None |
| [`sources`](#sources) | Android's source code | Not installed |
| [`system_image`](#system-images) | Emulator images | Not installed |
| [`emulator`](#other-tools) | Emulator | Installed if an image needs it |
| [`desktop_head_unit`](#other-tools) | Android Auto test display | Not installed |
| [`skiaparser`](#other-tools) | Layout Inspector's image server | Not installed |
| [`channel`](#channel) | | `"stable"` |
| [`repository_url`](#repository-url) | | Google's lists |

Platform Tools, with `adb` and `fastboot`, are part of every SDK. They are always
the newest version.

## Version

The API level, as a string:

| Value | Selects |
| --- | --- |
| `"36"` | API 36 |
| `"36.1"` | A minor release of API 36 |
| `"36-ext19"` | API 36 with SDK extension 19 |
| `"38.0-beta2"` | A beta. Needs [`channel = "beta"`](#channel) |

`mise ls-remote android:sdk` lists the stable levels, without extensions.

Since API 37, Google numbers levels with a decimal, such as `37.0`. `version = "37"`
selects the newest of them. The other settings need the full number, such as
`platforms = "37.0"`.

## Build Tools, Command-Line Tools, NDK and CMake

Each takes an exact version or `"latest"`:

```toml
[tools."android:sdk"]
version = "36"
build_tools = "36.0.0"
ndk = "30.0.16248370"
cmake = "latest"
```

`"latest"` is looked up when the SDK is installed and stays the same until you
[update](guides.md#update). Use exact versions if everyone on a project must have
the same ones.

Without `build_tools`, you get the newest release whose major version matches the
API level, or the newest of all if none does.

To install several versions, use a list. **The first one is the default:** it goes
on `PATH`, and the first NDK sets `ANDROID_NDK_HOME`.

```toml
[tools."android:sdk"]
version = "36"
ndk = ["30.0.16248370", "29.0.14206865"]
```

## Platforms

More API levels to compile against, in addition to `version`:

```toml
"android:sdk" = { version = "36", platforms = ["35", "34"] }
```

## Sources

Android's Java and Kotlin source code, for reading and debugging in an IDE. Apps
build without it.

| Value | Installs sources for |
| --- | --- |
| `true` | The SDK's own API level |
| `"35"` | API 35 only |
| `["36", "35"]` | Both |

Adding a platform doesn't add its sources. SDK extensions have none of their own,
so `true` uses the ones for the API level they extend.

## System images

For one image, name its variant. You get the newest one for the SDK's API level and
your computer's CPU, along with the emulator it needs:

```toml
"android:sdk" = { version = "36", system_image = "google_apis" }
```

For more control, use a table, or a list of them:

```toml
[tools."android:sdk"]
version = "36"
system_image = [
    { api = "34" },
    { api = "36", variant = "google_apis_playstore" },
]
```

| Key | Values | If you leave it out |
| --- | --- | --- |
| `api` | An API level | The SDK's API level |
| `variant` | See below | `"google_apis"` |
| `arch` | `"x86_64"`, `"arm64-v8a"`, `"x86"` or `"armeabi-v7a"` | Your computer's CPU |

Common variants:

| Variant | Image |
| --- | --- |
| `google_apis` | Phone with Google APIs |
| `google_apis_playstore` | Phone with Google Play |
| `google_apis_ps16k`, `google_apis_playstore_ps16k` | The same, with 16 KB memory pages |
| `default` | Android without Google's apps |
| `google_atd`, `aosp_atd` | Smaller images for automated tests |
| `google_apis_tablet`, `google_apis_playstore_tablet` | Tablet |
| `android-tv`, `google-tv` | TV |
| `android-wear` | Watch |
| `android-automotive`, `android-automotive-playstore` | Car |
| `android-desktop` | Desktop |

Not every variant exists for every API level.

## Other tools

| Setting | Values |
| --- | --- |
| `emulator` | An exact version or `"latest"`. You only need it without a system image, or to choose the version |
| `desktop_head_unit` | An exact version or `"latest"`. Adds the `desktop-head-unit` command |
| `skiaparser` | A version, `"latest"` or a list |

Google only offers one or two emulator versions at a time and removes old ones, so
an exact version can stop working for new installations.

## Channel

Which releases you can choose from. It applies to the whole SDK, images included:

| Value | Offers |
| --- | --- |
| `"stable"` | Stable releases |
| `"beta"` | Beta releases as well |
| `"canary"` | Every release |

With `"beta"` or `"canary"`, `"latest"` can select an unfinished release.

## Repository URL

Where to read the package list, for a company mirror for example. It takes an
`https://` address or a local `file://` address:

```toml
"android:sdk" = { version = "36", repository_url = "https://mirror.example.com/android/repository2-3.xml" }
```

The list replaces all of Google's, so it must also contain any system images you
use. Only use a list you trust, because it also provides the checksums.

## Individual tools

To install a tool without an SDK, use it as its own entry:

```toml
[tools]
"android:platform-tools" = "latest"
"android:ndk" = "30.0.16248370"
```

You can use `android:platform-tools`, `android:build-tools`,
`android:cmdline-tools`, `android:ndk` and `android:emulator`. They accept `channel`
and `repository_url`. Their commands go on `PATH`, and `android:ndk` sets
`ANDROID_NDK_HOME`. They don't set `ANDROID_HOME`, so use `android:sdk` to build
apps.

`mise ls-remote android:ndk` lists the versions of a tool.

## Environment variables

The plugin sets:

| Variable | Value |
| --- | --- |
| `ANDROID_HOME`, `ANDROID_SDK_ROOT` | The project's SDK folder |
| `ANDROID_NDK_HOME` | The first NDK, if there is one |
| `PATH` | Adds the installed tools |

It reads `ANDROID_SDK_ACCEPT_LICENSES`. Nothing is downloaded until it is `1`, which
means you accept the licenses of the packages you install.

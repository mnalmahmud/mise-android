# Troubleshooting

## Error messages

| Message | What to do |
| --- | --- |
| `These Android packages need you to accept` | Read the [terms](https://developer.android.com/studio/terms). If you agree, run `mise set -g ANDROID_SDK_ACCEPT_LICENSES=1`. In CI, set it as an environment variable |
| `Set experimental = true and install_layout = "identity"` | Add both to `[settings]` in `mise.toml`, as shown in [Get started](../README.md#get-started) |
| `module 'checksum' not found` | Update mise to 2026.11.15 or later |
| `Package list does not offer ndk@...` | Google doesn't offer that version, or it isn't stable. Check `mise ls-remote android:ndk` and [`channel`](settings.md#channel). For `sdk@37`, write the full level, such as `37.0` |
| `No stable versions of ... are available for this machine` | Google has no build for your system. For a system image, check its `variant`, `api` and `arch` |
| `... requires emulator >= ...` | Your `emulator` version is too old for the system image. Use a newer one, or remove the setting |
| `Unknown Android setting` | Check the name in [Settings](settings.md). Names use underscores, such as `build_tools` |
| `Duplicate package` | Remove the version that is listed twice. `platforms` must not repeat `version` |
| `Archive checksum or size mismatch` | The download was damaged. Run `mise install` again |
| `Missing ...; reinstall android:sdk` | Part of the SDK was deleted. Run `mise install --force android:sdk` |

## Gradle uses another SDK

Remove `sdk.dir` from the project's `local.properties`. It can take priority over
`ANDROID_HOME`.

## Gradle downloads Build Tools or an NDK

The version it wants isn't in `mise.toml`. See [Build with Gradle](guides.md#build-with-gradle).

## Your IDE doesn't find the SDK

An app you start from the desktop doesn't get the environment from your shell. Run
`mise env` in the project, and choose the folder it shows for `ANDROID_HOME` in the
IDE's SDK settings.

The folder changes when you change the SDK's settings.

## `adb` or another command isn't found

Run it through `mise exec --`, or
[activate mise](https://mise.jdx.dev/getting-started.html) in your shell.

## Report a bug

See [Contributing](../CONTRIBUTING.md#report-a-bug).

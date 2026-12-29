# Contributing

## Report a bug

Include your OS, mise version, relevant configuration and the command's output.
Remove private paths and credentials first.

## Run the checks

Install [mise](https://mise.jdx.dev/) 2026.11.15 or later, then run:

```sh
mise run lint
mise run test
```

| Task | Does |
| --- | --- |
| `mise run lint` | Checks formatting and lints Lua, Python and the workflows |
| `mise run format` | Fixes formatting |
| `mise run test` | Runs the tests in parallel |
| `mise run test:live` | Installs a real SDK from Google and accepts its license |

mise installs the pinned tools from `mise.toml`, plus any missing tools from your
global configuration. Arguments after `--` go to pytest:

```sh
mise run test -- -k ndk
```

Set `MISE_BIN` to test a particular mise executable.

## Tests

Each test links a copy of the plugin into its own temporary mise installation
and uses small local packages, so nothing is downloaded from Google.

| File | Holds |
| --- | --- |
| `tests/test_integration.py` | Tests that run mise commands |
| `tests/unit.lua` | Checks of the Lua modules, run inside mise |
| `tests/live.py` | Tests against Google's servers |
| `tests/harness.py` | Shared setup and helpers |
| `tests/data/` | Sample packages and package lists |

- For package selection, cover host architecture, release channels, missing
  versions and minimum dependencies.
- For installation, cover two projects with different options for the same API.
  Remove one and check that the other still works.

## How it works

| Module | Does |
| --- | --- |
| `lib/android.lua` | Selects packages and checks dependencies |
| `lib/settings.lua` | Validates settings |
| `lib/catalog.lua`, `lib/xml.lua` | Read Google's package lists |
| `lib/installer.lua` | Downloads, verifies and unpacks archives |
| `lib/sdk.lua` | Installs, activates and removes SDK folders |
| `lib/store.lua` | Shares packages between installations |
| `lib/host.lua`, `lib/windows.ps1` | Hold everything specific to an operating system |
| `lib/common.lua` | Shared helpers |

**Installing.** All packages and dependencies are resolved before anything is
downloaded. Packages already in the store are linked into the SDK folder and the
rest are unpacked there. New packages join the store only after the whole
installation is valid.

**Sharing.** The store holds hard links to installed packages. A package whose
`source.properties` has one link is unused, and the next install or uninstall
removes it. Packages enter and leave the store with a single rename, so
concurrent processes need no lock. A process that loses a race unpacks the
package itself. Cleaning the store can't damage an installation, which has its
own links.

**Activating.** This only reads the installation's `.mise-android.json`. mise
rewrites `PATH` entries to a version link that another project can redirect, so
`PATH` uses the links in `android/paths` instead.

**Windows.** Installations use junctions instead of symbolic links, which need
extra rights. PowerShell creates and counts the hard links, because mise's Lua
modules can't. Each call starts a new process, so packages are linked in batches.
ARM64 uses Google's x64 packages, except the emulator, until it offers native ones.

**What mise provides.** mise runs identical installations one at a time and
clears interrupted ones before retrying. The plugin relies on both, and the
tests cover them. mise 2026.11.15 is the first version that keeps the NDK's
symbolic links when unpacking.

## Continuous integration

| Workflow | Runs |
| --- | --- |
| CI | On pull requests and `main`: linters once, tests on Linux, macOS and Windows with the minimum and latest mise |
| Live tests | Weekly, to catch changes on Google's side |
| Release | On version tags |

Renovate opens weekly pull requests that update the GitHub Actions, the Python
packages and the tools in `mise.toml`.

## Release

1. Set the new version in `metadata.lua` and merge it to `main`.
2. Start the Live tests workflow and wait for it to pass.
3. Push a matching annotated tag. Its message becomes the release notes:

   ```sh
   git tag -a v1.2.3 --cleanup=whitespace
   git push origin v1.2.3
   ```

The Release workflow runs CI again before publishing.

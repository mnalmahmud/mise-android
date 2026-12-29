# Called by host.lua for work that mise's Lua modules can't do on Windows.
$ErrorActionPreference = 'Stop'
$paths = $env:MISE_ANDROID_PATHS.Split('|')

switch ($env:MISE_ANDROID_ACTION) {
    'share' {
        Add-Type -Namespace MiseAndroid -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool CreateHardLink(string link, string file, IntPtr security);
'@
        for ($i = 0; $i -lt $paths.Count; $i += 2) {
            # The prefix allows paths longer than 260 characters, which the NDK has.
            $source = '\\?\' + $paths[$i]
            $target = '\\?\' + $paths[$i + 1]
            [IO.Directory]::CreateDirectory($target) | Out-Null
            foreach ($folder in [IO.Directory]::EnumerateDirectories($source, '*', 'AllDirectories')) {
                [IO.Directory]::CreateDirectory($target + $folder.Substring($source.Length)) | Out-Null
            }
            foreach ($file in [IO.Directory]::EnumerateFiles($source, '*', 'AllDirectories')) {
                if (-not [MiseAndroid.Native]::CreateHardLink($target + $file.Substring($source.Length), $file, [IntPtr]::Zero)) {
                    throw "Could not link $file"
                }
            }
        }
    }
    'unused' {
        foreach ($folder in Get-ChildItem -LiteralPath $paths[0] -Directory -Force) {
            $properties = Join-Path $folder.FullName 'source.properties'
            if ($folder.Name.StartsWith('.mise-android.')) {
                if ($folder.LastWriteTime -lt (Get-Date).AddDays(-1)) { $folder.Name }
            } elseif (Test-Path -LiteralPath $properties) {
                $links = @(fsutil hardlink list $properties)
                if ($LASTEXITCODE -eq 0 -and $links.Count -eq 1) { $folder.Name }
            }
        }
    }
}
exit 0

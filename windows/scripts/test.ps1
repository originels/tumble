# Builds nothing: checks a built Tumble on Windows.
#  1. tumble render  on every sample and test file (Tumble's own renderer)
#  2. regsvr32 the extension, then tumble explorer (asks Windows for the thumbnail, as Explorer does)
# Pictures go to windows\out. Extra folders of models can be passed: .\test.ps1 C:\Models
param([string[]] $Extra = @())
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot\..\.."
$bin = "$root\windows\target\release"
$out = "$root\windows\out"
New-Item -ItemType Directory -Force "$out\render", "$out\explorer" | Out-Null
$files = @(Get-ChildItem "$root\samples\*", "$root\tests\fixtures\*.blend")
foreach ($folder in $Extra) {
  $files += Get-ChildItem $folder -Recurse -File -Include *.blend, *.fbx, *.glb, *.gltf, *.obj, *.stl, *.ply
}
$failed = 0

foreach ($f in $files) {
  $expected = if ($f.Name -eq 'no-thumbnail.blend') { 2 } else { 0 }
  & "$bin\tumble.exe" render $f.FullName "$out\render\$($f.Name).png" 256
  if ($LASTEXITCODE -eq $expected) { "ok    render   $($f.Name)" } else { "FAIL  render   $($f.Name) (exit $LASTEXITCODE)"; $failed++ }
}

# regsvr32 is a windowed program: wait for it, or it is still running when the checks start.
$reg = Start-Process regsvr32.exe -ArgumentList '/s', "`"$bin\tumble_shell.dll`"" -Wait -PassThru
if ($reg.ExitCode -ne 0) { "FAIL  regsvr32 (exit $($reg.ExitCode))"; exit 1 }
& reg.exe query 'HKCU\Software\Classes\CLSID\{5F2D8A10-6B3C-4E7A-9C41-0D7E2B9A6F02}' /s
& reg.exe query 'HKCU\Software\Classes\.glb\ShellEx' /s
# The extension alone, loaded in this process.
foreach ($f in $files) {
  if ($f.Name -eq 'no-thumbnail.blend') { continue }
  & "$bin\tumble.exe" direct $f.FullName "$out\explorer\direct-$($f.Name).png" 256
  if ($LASTEXITCODE -eq 0) { "ok    direct   $($f.Name)" } else { "FAIL  direct   $($f.Name)"; $failed++ }
}
# CI runners are administrators, and elevated processes don't see per-user COM classes.
# So check the real case on a throwaway standard account: it installs Tumble for itself and asks
# Windows for thumbnails, exactly as a normal user's Explorer would.
if ($env:CI) {
  $list = "$out\files.txt"; $log = "$out\peruser.log"; $check = "$out\peruser.ps1"
  $files | Where-Object { $_.Name -ne 'no-thumbnail.blend' } | ForEach-Object { $_.FullName } | Set-Content $list
  Remove-Item $log -ErrorAction SilentlyContinue
  @"
`$ErrorActionPreference = 'Continue'
function Note(`$text) { Add-Content -Encoding utf8 -Path '$log' -Value `$text }
Note ("who " + (whoami) + " " + ((whoami /groups | Select-String 'Mandatory Label') -replace '\s+', ' '))
# Start-Process -Credential keeps the admin's environment: give the account its own folders back.
`$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
`$profileDir = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\`$sid").ProfileImagePath
`$env:USERPROFILE = `$profileDir; `$env:LOCALAPPDATA = "`$profileDir\AppData\Local"; `$env:APPDATA = "`$profileDir\AppData\Roaming"
Note "home `$profileDir"
# The same install.ps1 users run, from the same files as in the zip.
try { `$said = & '$out\pack\install.ps1' 2>&1 | Out-String; Note "install: `$(`$said.Trim())" }
catch { Note "FAIL  user     install.ps1 stopped: `$_" }
`$dll = "`$profileDir\AppData\Local\Programs\Tumble\tumble_shell.dll"
Note "installed `$(Test-Path `$dll)"
Note ("registered " + (Test-Path 'HKCU:\Software\Classes\CLSID\{5F2D8A10-6B3C-4E7A-9C41-0D7E2B9A6F02}\InprocServer32'))
foreach (`$f in Get-Content '$list') {
  `$name = Split-Path `$f -Leaf
  `$said = & '$bin\tumble.exe' explorer `$f "$out\explorer\user-`$name.png" 256 2>&1 | Out-String
  if (`$LASTEXITCODE -eq 0) { Note "ok    user     `$name" } else { Note "FAIL  user     `$name  `$(`$said.Trim())" }
}
Note 'DONE'
"@ | Set-Content -Encoding utf8 $check
  New-Item -ItemType Directory -Force "$out\pack" | Out-Null
  Copy-Item "$bin\tumble_shell.dll", "$bin\tumble.exe", "$PSScriptRoot\install.ps1", "$PSScriptRoot\uninstall.ps1" "$out\pack"
  $password = ConvertTo-SecureString ("Tb-" + [guid]::NewGuid().ToString('N') + "!a1") -AsPlainText -Force
  New-LocalUser -Name tumbletest -Password $password -AccountNeverExpires | Out-Null
  & icacls.exe "$root" /grant "tumbletest:(OI)(CI)RX" /T /Q | Out-Null
  & icacls.exe "$out" /grant "tumbletest:(OI)(CI)M" /T /Q | Out-Null
  $credential = New-Object System.Management.Automation.PSCredential('tumbletest', $password)
  try {
    Start-Process pwsh.exe -Credential $credential -LoadUserProfile -Wait -WorkingDirectory $out `
      -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $check
  } catch { "FAIL  user     could not start a process as the standard user: $_"; $failed++ }
  if (Test-Path $log) {
    Get-Content $log
    $failed += @(Select-String -Path $log -Pattern '^FAIL').Count
    if (-not (Select-String -Quiet -Path $log -Pattern '^DONE')) { "FAIL  user     check did not finish"; $failed++ }
  } else { "FAIL  user     no log from the standard user"; $failed++ }
}
# The same through the machine-wide registration, which the elevated runner can see.
if ($env:CI) {
  foreach ($i in 0..6) {
    $id = "{5F2D8A10-6B3C-4E7A-9C41-0D7E2B9A6F0$i}"
    & reg.exe copy "HKCU\Software\Classes\CLSID\$id" "HKLM\Software\Classes\CLSID\$id" /s /f | Out-Null
  }
  foreach ($ext in 'blend', 'fbx', 'glb', 'gltf', 'obj', 'stl', 'ply') {
    $sub = "SystemFileAssociations\.$ext\ShellEx"
    & reg.exe copy "HKCU\Software\Classes\$sub" "HKLM\Software\Classes\$sub" /s /f | Out-Null
    $sub = ".$ext\ShellEx"
    & reg.exe copy "HKCU\Software\Classes\$sub" "HKLM\Software\Classes\$sub" /s /f | Out-Null
  }
}
# Through Windows, as Explorer asks for it.
foreach ($f in $files) {
  if ($f.Name -eq 'no-thumbnail.blend') { continue }
  & "$bin\tumble.exe" explorer $f.FullName "$out\explorer\$($f.Name).png" 256
  if ($LASTEXITCODE -eq 0) { "ok    explorer $($f.Name)" } else { "FAIL  explorer $($f.Name)"; $failed++ }
}
"pictures in $out"
exit $failed

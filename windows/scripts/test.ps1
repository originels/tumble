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
# Elevated processes (like CI runners) don't see per-user COM classes: copy them to the machine there.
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

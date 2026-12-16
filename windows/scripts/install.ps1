# Installs Tumble for the current user: no administrator rights needed.
#   powershell -ExecutionPolicy Bypass -File install.ps1
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$local = [Environment]::GetFolderPath('LocalApplicationData')
$dest = Join-Path $local 'Programs\Tumble'
New-Item -ItemType Directory -Force $dest | Out-Null

# A previous version may be loaded by Explorer's thumbnail process: unregister it and let it go.
if (Test-Path "$dest\tumble_shell.dll") {
  Start-Process regsvr32.exe -ArgumentList '/s', '/u', "`"$dest\tumble_shell.dll`"" -Wait
  Get-Process dllhost -ErrorAction SilentlyContinue | Where-Object {
    $_.Modules.FileName -contains "$dest\tumble_shell.dll" } | Stop-Process -Force -ErrorAction SilentlyContinue
}
foreach ($file in 'tumble_shell.dll', 'tumble.exe', 'uninstall.ps1', 'LICENSE.txt') {
  if (Test-Path "$here\$file") { Copy-Item -Force "$here\$file" $dest }
}
$reg = Start-Process regsvr32.exe -ArgumentList '/s', "`"$dest\tumble_shell.dll`"" -Wait -PassThru
if ($reg.ExitCode -ne 0) { throw "Could not register the Explorer extension (regsvr32 exit $($reg.ExitCode))" }

# Explorer keeps old thumbnails: clear them so 3D files are drawn again.
Get-ChildItem "$local\Microsoft\Windows\Explorer\thumbcache_*.db" -ErrorAction SilentlyContinue |
  Remove-Item -Force -ErrorAction SilentlyContinue
Write-Host "Tumble is installed. Open a folder of .blend, .fbx, .glb or .gltf files and pick Large icons."

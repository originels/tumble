# Removes Tumble for the current user.
$local = [Environment]::GetFolderPath('LocalApplicationData')
$dest = Join-Path $local 'Programs\Tumble'
if (Test-Path "$dest\tumble_shell.dll") { Start-Process regsvr32.exe -ArgumentList '/s', '/u', "`"$dest\tumble_shell.dll`"" -Wait }
Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
Write-Host "Tumble is removed. Thumbnails already shown go away as Explorer refreshes them."

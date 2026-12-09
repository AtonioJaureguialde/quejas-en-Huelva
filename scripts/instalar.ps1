# DenunciaTuCalle - instalación local en Windows
# Instala Git y Node si faltan, descarga el proyecto en Documentos\DenunciaTuCalle,
# crea un acceso directo en el escritorio y abre la web en http://localhost:3000
$ErrorActionPreference = 'Stop'
$repo = 'https://github.com/AtonioJaureguialde/quejas-en-Huelva.git'
$dest = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'DenunciaTuCalle'

function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
}
function Ensure-Tool($cmd, $wingetId, $nombre) {
  if (Get-Command $cmd -ErrorAction SilentlyContinue) { Write-Host "OK  $nombre ya instalado" -ForegroundColor Green; return }
  Write-Host "..  Instalando $nombre (puede pedir permiso de administrador)" -ForegroundColor Yellow
  winget install --id $wingetId -e --silent --accept-package-agreements --accept-source-agreements
  Refresh-Path
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "No se pudo instalar $nombre. Instálalo a mano y vuelve a ejecutar este script." }
}

Ensure-Tool git  'Git.Git'            'Git'
Ensure-Tool node 'OpenJS.NodeJS.LTS'  'Node.js'

if (Test-Path (Join-Path $dest '.git')) {
  Write-Host "..  El proyecto ya existe, actualizando" -ForegroundColor Yellow
  git -C $dest checkout main
  git -C $dest pull --ff-only
} else {
  Write-Host "..  Descargando el proyecto en $dest" -ForegroundColor Yellow
  git clone $repo $dest
}

# Acceso directo en el escritorio
$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'DenunciaTuCalle (local).lnk'
$sh = New-Object -ComObject WScript.Shell
$s = $sh.CreateShortcut($lnk)
$s.TargetPath = Join-Path $dest 'iniciar.bat'
$s.WorkingDirectory = $dest
$s.Save()
Write-Host "OK  Acceso directo creado en el escritorio" -ForegroundColor Green

Write-Host ""
Write-Host "Listo. Carpeta del proyecto: $dest" -ForegroundColor Green
Write-Host "Siguiente: en Claude, dentro de tu proyecto, usa + > Add folder y elige esa carpeta." -ForegroundColor Cyan
Start-Process -FilePath (Join-Path $dest 'iniciar.bat') -WorkingDirectory $dest

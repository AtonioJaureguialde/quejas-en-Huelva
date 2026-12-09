@echo off
REM DenunciaTuCalle - servidor local. Cierra esta ventana para pararlo.
cd /d "%~dp0"
where node >nul 2>nul || (echo Falta Node.js. Ejecuta scripts\instalar.ps1 primero. & pause & exit /b 1)
where git >nul 2>nul && (
  echo Trayendo los ultimos cambios de GitHub...
  git pull --ff-only || echo AVISO: no se pudo actualizar. Sigo con la version que tienes.
)
echo Abriendo http://localhost:3000 ...
start "" http://localhost:3000
npx --yes serve -l 3000 .

@echo off
rem Prepare un PC Windows pour mettre l'application MFD sur un iPhone :
rem installe iTunes et iCloud (apple.com), Sideloadly (sideloadly.io), puis ouvre Sideloadly.
rem Rien d'autre n'est modifie. Le mot de passe Apple n'est jamais demande ici, seulement par Sideloadly.
chcp 65001 >nul
title Installation de MFD
set "MFD_BAT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create(([IO.File]::ReadAllText($env:MFD_BAT,[Text.Encoding]::UTF8) -split '(?m)^#PS#\r?$',2)[1]))"
exit /b %errorlevel%
#PS#
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$essai=[bool]$env:MFD_ESSAI                       # essai automatique : aucune question
function Dire($t,$c='Gray'){ Write-Host $t -ForegroundColor $c }
function Fin($code){ if(-not $essai){ Dire ''; Read-Host 'Appuyez sur Entrée pour fermer cette fenêtre' | Out-Null }; exit $code }

# Droits d'administrateur, demandés une seule fois par Windows : iTunes et iCloud en ont besoin pour s'installer.
$moi=[Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if(-not $moi.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  Dire 'Windows va demander votre accord : répondez Oui.' Cyan
  try{ Start-Process cmd.exe -Verb RunAs -ArgumentList '/c',('""'+$env:MFD_BAT+'""') }catch{ Dire 'Accord refusé : rien n''a été installé.' Yellow; Fin 1 }
  exit 0
}

Dire "`n  INSTALLATION DE MFD SUR L'IPHONE`n" Green
Dire "  Trois logiciels à installer : comptez 5 à 10 minutes. Laissez cette fenêtre ouverte.`n"
$tmp=Join-Path $env:TEMP 'MFD-installation'; New-Item -ItemType Directory -Force $tmp | Out-Null

function Installe($nom){
  Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like $nom } | Select-Object -First 1
}
# Télécharge, vérifie la signature de l'éditeur, puis installe sans poser de question.
function Installer($nom,$url,$fichier,$options,$editeur){
  $exe=Join-Path $tmp $fichier
  Dire "  $nom : téléchargement..."
  if(Get-Command curl.exe -ErrorAction SilentlyContinue){ & curl.exe -L --fail --silent --show-error --retry 3 -o $exe $url; if($LASTEXITCODE){ throw "$nom : téléchargement impossible. Vérifiez la connexion internet." } }
  else { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $exe }
  $s=Get-AuthenticodeSignature $exe
  if($editeur -and ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch $editeur)){ throw "$nom : le fichier reçu n'est pas signé par $editeur, je ne l'installe pas." }
  Dire "  $nom : installation..."
  $p=Start-Process $exe -ArgumentList $options -Wait -PassThru
  if($p.ExitCode -notin 0,1641,3010){ throw "$nom : l'installation a échoué (code $($p.ExitCode))." }
  Dire "  $nom : installé." Green
}

try{
  # Les versions du Microsoft Store ne conviennent pas à Sideloadly : elles sont enlevées, avec votre accord.
  foreach($x in @('AppleInc.iTunes','iTunes'),@('AppleInc.iCloud','iCloud')){
    $a=Get-AppxPackage -Name $x[0] -ErrorAction SilentlyContinue
    if($a){
      Dire "  Vous avez $($x[1]) du Microsoft Store : Sideloadly a besoin de la version du site d'Apple." Yellow
      if(-not $essai -and (Read-Host "  Remplacer $($x[1]) ? Tapez O puis Entrée") -notmatch '^[oOyY]'){ throw "Il faut remplacer $($x[1]) pour continuer." }
      $a | Remove-AppxPackage
    }
  }
  if(Installe 'iTunes'){ Dire '  iTunes : déjà installé.' Green } else { Installer 'iTunes' 'https://www.apple.com/itunes/download/win64' 'iTunes64Setup.exe' '/qn','/norestart' 'Apple Inc' }
  if(Installe 'iCloud*'){ Dire '  iCloud : déjà installé.' Green } else { Installer 'iCloud' 'https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe' 'iCloudSetup.exe' '/qn','/norestart' 'Apple Inc' }
  $side={ @("$env:LOCALAPPDATA\Sideloadly\sideloadly.exe","$env:ProgramFiles\Sideloadly\sideloadly.exe","${env:ProgramFiles(x86)}\Sideloadly\sideloadly.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1 }
  if(& $side){ Dire '  Sideloadly : déjà installé.' Green } else { Installer 'Sideloadly' 'https://sideloadly.io/SideloadlySetup64.exe' 'SideloadlySetup64.exe' '/S','/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' '' }
  $exe=& $side; if(-not $exe){ throw 'Sideloadly est installé, mais je ne le trouve pas. Ouvrez-le depuis le menu Démarrer.' }

  $sv=Get-Service 'Apple Mobile Device Service' -ErrorAction SilentlyContinue
  if($sv -and $sv.Status -ne 'Running'){ Start-Service $sv -ErrorAction SilentlyContinue }
  $tel=Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_05AC*' } | Select-Object -First 1
  if($tel){ Dire '  iPhone : branché.' Green } else { Dire '  iPhone : pas vu. Branchez-le au PC et déverrouillez-le.' Yellow }

  # Le fichier de l'application, téléchargé depuis la conversation.
  $lieux=@((Split-Path $env:MFD_BAT),"$env:USERPROFILE\Downloads",[Environment]::GetFolderPath('Desktop')) | Where-Object { $_ -and (Test-Path $_) }
  $ipa=Get-ChildItem $lieux -Filter 'MFD*.ipa' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  # Ouverts par l'Explorateur, donc sans droits d'administrateur : sinon Windows interdit de glisser le fichier dans Sideloadly.
  if($ipa){ Start-Process explorer.exe "/select,`"$($ipa.FullName)`"" } else { Dire '  Fichier MFD : pas trouvé. Téléchargez aussi « MFD-2.4.ipa » depuis la conversation.' Yellow }
  Start-Process explorer.exe "`"$exe`""

  Dire "`n  LE PC EST PRÊT. IL RESTE :`n" Green
  Dire '  1. Sur l''iPhone déverrouillé, touchez « Se fier » si la question apparaît.'
  Dire '  2. Glissez le fichier MFD dans la fenêtre de Sideloadly.'
  Dire '  3. Tapez votre adresse Apple, cliquez sur Start, puis donnez votre mot de passe à Sideloadly.'
  Dire "`n  Sideloadly ne voit pas l'iPhone ? Redémarrez le PC, puis relancez ce fichier." Yellow
  Fin 0
}catch{ Dire "`n  $($_.Exception.Message)" Red; Dire '  Envoyez une photo de cette fenêtre dans la conversation.' Yellow; Fin 1 }

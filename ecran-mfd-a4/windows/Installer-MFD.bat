@echo off
rem Prepare un PC Windows pour mettre l'application MFD sur un iPhone :
rem installe iTunes et iCloud (apple.com), Sideloadly (sideloadly.io), puis ouvre Sideloadly.
rem Rien d'autre n'est modifie. Le mot de passe Apple n'est jamais demande ici, seulement par Sideloadly.
chcp 65001 >nul
title Installation de MFD
set "MFD_BAT=%~f0"
set "MFD_ETAPE=%~1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create(([IO.File]::ReadAllText($env:MFD_BAT,[Text.Encoding]::UTF8) -split '(?m)^#PS#\r?$',2)[1]))"
exit /b %errorlevel%
#PS#
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$essai=[bool]$env:MFD_ESSAI                       # essai automatique : aucune question
$tmp=Join-Path $env:TEMP 'MFD-installation'; New-Item -ItemType Directory -Force $tmp | Out-Null
function Dire($t,$c='Gray'){ Write-Host $t -ForegroundColor $c }
function Fin($code){ if(-not $essai){ Dire ''; Read-Host 'Appuyez sur Entrée pour fermer cette fenêtre' | Out-Null }; exit $code }
function Admin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
function Installe($nom){
  [bool](Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $nom })
}
# Télécharge un installateur et vérifie qu'il est bien signé par son éditeur.
function Telecharge($nom,$url,$fichier,$editeur){
  $exe=Join-Path $tmp $fichier
  Dire "  $nom : téléchargement..."
  if(Get-Command curl.exe -ErrorAction SilentlyContinue){ & curl.exe -L --fail --silent --show-error --retry 3 -o $exe $url; if($LASTEXITCODE){ throw "$nom : téléchargement impossible. Vérifiez la connexion internet." } }
  else { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $exe }
  $s=Get-AuthenticodeSignature $exe
  if($editeur -and ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch $editeur)){ throw "$nom : le fichier reçu n'est pas signé par $editeur, je ne l'installe pas." }
  $exe
}
# Installe sans poser de question ; en cas de refus, ouvre l'installateur normal, qui explique pourquoi.
function Lance($nom,$exe,$options){
  Dire "  $nom : installation..."
  $p=Start-Process $exe -ArgumentList $options -Wait -PassThru
  if($p.ExitCode -in 0,1641,3010){ return }
  if($essai){ Dire "  $nom : refusé (code $($p.ExitCode))."; return }
  Dire "  $nom : suivez la fenêtre qui s'ouvre (Suivant, Installer, Terminer)." Yellow
  if($exe -like '*msiexec*'){ Start-Process $exe -ArgumentList ($options -notlike '/q*') -Wait } else { Start-Process $exe -Wait }
}
# iTunes (avec le pilote qui permet au PC de voir l'iPhone) et iCloud : partie qui demande les droits d'administrateur.
function Apple {
  if(-not (Installe 'Apple Mobile Device Support') -or -not (Installe 'iTunes')){
    $exe=Telecharge 'iTunes' 'https://www.apple.com/itunes/download/win64' 'iTunes64Setup.exe' 'Apple Inc'
    if(-not (Installe 'iTunes')){ Lance 'iTunes' $exe '/qn','/norestart' }
    if(-not (Installe 'Apple Mobile Device Support')){        # oublié par l'installation automatique d'iTunes
      $d=Join-Path $tmp 'iTunes'; Start-Process $exe -ArgumentList '/extract',"`"$d`"" -Wait
      $m=Get-ChildItem $d -Recurse -Filter 'AppleMobileDeviceSupport64.msi' -ErrorAction SilentlyContinue | Select-Object -First 1
      if($m){ Lance 'Pilote de l''iPhone' "$env:SystemRoot\System32\msiexec.exe" '/i',"`"$($m.FullName)`"",'/qn','/norestart' }
    }
  }
  if(-not (Installe 'iCloud')){
    $exe=Telecharge 'iCloud' 'https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe' 'iCloudSetup.exe' 'Apple Inc'
    Lance 'iCloud' $exe '/qn','/norestart'
  }
  Get-Service 'Apple Mobile Device Service' -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'Running' } | Start-Service -ErrorAction SilentlyContinue
}

if($env:MFD_ETAPE -eq 'admin'){                   # deuxième fenêtre, ouverte par la première avec les droits d'administrateur
  Dire "`n  ITUNES ET ICLOUD : laissez cette fenêtre travailler, elle se fermera toute seule.`n" Green
  try{ Apple; exit 0 }catch{ Dire "`n  $($_.Exception.Message)" Red; Fin 1 }
}

Dire "`n  INSTALLATION DE MFD SUR L'IPHONE`n" Green
Dire "  Comptez 5 à 10 minutes. Laissez cette fenêtre ouverte.`n"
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
  $il=@('iTunes','Apple Mobile Device Support','iCloud')
  if($il | Where-Object { -not (Installe $_) }){
    if(Admin){ Apple } else {
      Dire '  iTunes et iCloud : Windows va demander votre accord, répondez Oui.' Cyan
      try{ Start-Process cmd.exe -Verb RunAs -Wait -ArgumentList '/c',('""'+$env:MFD_BAT+'" admin"') }catch{ throw 'Accord refusé : rien n''a été installé. Relancez ce fichier et répondez Oui.' }
    }
  }
  foreach($n in $il){ if(Installe $n){ Dire "  $n : installé." Green } elseif(-not $essai){ throw "$n n'est pas installé." } }

  $ou=@("$env:LOCALAPPDATA\Sideloadly\sideloadly.exe","$env:ProgramFiles\Sideloadly\sideloadly.exe")
  if(-not ($ou | Where-Object { Test-Path $_ })){ Lance 'Sideloadly' (Telecharge 'Sideloadly' 'https://sideloadly.io/SideloadlySetup64.exe' 'SideloadlySetup64.exe' '') '/S' }
  $side=$ou | Where-Object { Test-Path $_ } | Select-Object -First 1
  if(-not $side){ throw 'Sideloadly est introuvable après son installation.' }
  Dire '  Sideloadly : installé.' Green

  $tel=Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_05AC*' } | Select-Object -First 1
  if($tel){ Dire '  iPhone : branché.' Green } else { Dire '  iPhone : pas vu. Branchez-le au PC et déverrouillez-le.' Yellow }

  # Le fichier de l'application, téléchargé depuis la conversation.
  $lieux=@((Split-Path $env:MFD_BAT),"$env:USERPROFILE\Downloads",[Environment]::GetFolderPath('Desktop')) | Where-Object { $_ -and (Test-Path $_) }
  $ipa=Get-ChildItem $lieux -Filter 'MFD*.ipa' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  # Ouvert par l'Explorateur, donc sans droits d'administrateur : sinon Windows interdit de glisser un fichier dans Sideloadly.
  Start-Process explorer.exe "`"$side`""
  if($ipa){ Start-Process explorer.exe "/select,`"$($ipa.FullName)`"" } else { Dire '  Fichier MFD : pas trouvé. Téléchargez aussi « MFD-2.4.ipa » depuis la conversation.' Yellow }

  Dire "`n  LE PC EST PRÊT. IL RESTE :`n" Green
  Dire '  1. Sur l''iPhone déverrouillé, touchez « Se fier » si la question apparaît.'
  Dire '  2. Glissez le fichier MFD dans la fenêtre de Sideloadly.'
  Dire '  3. Tapez votre adresse Apple, cliquez sur Start, puis donnez votre mot de passe à Sideloadly.'
  Dire "`n  Sideloadly ne voit pas l'iPhone ? Débranchez-le et rebranchez-le ; sinon, redémarrez le PC." Yellow
  Fin 0
}catch{ Dire "`n  $($_.Exception.Message)" Red; Dire '  Envoyez une photo de cette fenêtre dans la conversation.' Yellow; Fin 1 }

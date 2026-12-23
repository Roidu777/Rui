# Vérifie ce que Installer-MFD.bat a laissé sur le PC, et photographie l'écran (dossier captures).
New-Item -ItemType Directory -Force captures | Out-Null
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
  Where-Object { $_.Publisher -match 'Apple' -or $_.DisplayName -match 'Sideloadly|Bonjour' } | ForEach-Object { "$($_.DisplayName) · $($_.DisplayVersion) · $($_.Publisher)" }
Get-Service 'Apple Mobile Device Service','Bonjour Service' -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) : $($_.Status)" }
Get-ChildItem "$env:LOCALAPPDATA\Sideloadly","$env:ProgramFiles\Sideloadly" -ErrorAction SilentlyContinue | Select-Object -First 15 | ForEach-Object { $_.FullName }
Get-ChildItem "$env:TEMP\MFD-installation" -Recurse -File | ForEach-Object { $s=Get-AuthenticodeSignature $_.FullName; "$($_.Name) : $($s.Status) · $($s.SignerCertificate.Subject)" }
Start-Sleep 25
Get-Process | Where-Object { $_.MainWindowTitle } | ForEach-Object { "fenêtre : $($_.ProcessName) « $($_.MainWindowTitle) »" }
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
function Photo($nom){
  $e=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $b=New-Object System.Drawing.Bitmap $e.Width,$e.Height
  [System.Drawing.Graphics]::FromImage($b).CopyFromScreen(0,0,0,0,$b.Size); $b.Save("$PWD\captures\$nom.png")
}
Photo 'ecran'
# Sideloadly rouvert avec le fichier de l'application : le prend-il directement ?
$side=Get-ChildItem "$env:LOCALAPPDATA\Sideloadly","$env:ProgramFiles\Sideloadly" -Filter sideloadly.exe -ErrorAction SilentlyContinue | Select-Object -First 1
$ipa=Join-Path (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path 'MFD.ipa'; "$ipa : $((Get-Item $ipa -ErrorAction SilentlyContinue).Length) octets"
if($side){
  'fichiers .ipa ouverts par : ' + (Get-ItemProperty 'Registry::HKEY_CLASSES_ROOT\.ipa' -ErrorAction SilentlyContinue).'(default)'
  Get-Process sideloadly -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 2; (New-Object -ComObject Shell.Application).MinimizeAll()
  Start-Process $side.FullName -ArgumentList "`"$ipa`""; Start-Sleep 20; Photo 'avec-le-fichier'
}
if(-not (Get-Service 'Apple Mobile Device Service' -ErrorAction SilentlyContinue)){ 'Le pilote de l''iPhone manque'; exit 1 }
if(-not (Get-Process sideloadly -ErrorAction SilentlyContinue)){ 'Sideloadly n''est pas ouvert'; exit 1 }

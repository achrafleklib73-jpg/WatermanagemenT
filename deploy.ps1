<#
.SYNOPSIS
    Déploiement complet de SIGIE-Q — Partie 5 : surveillance prédictive de la qualité de l'eau,
    traçabilité des pollutions (5.1) et optimisation adaptative de la production d'eau potable (5.2).

.DESCRIPTION
    1. Crée la base QualiteEau (fichiers database\00 à 10) : schémas, tables, fonctions, vues,
       triggers, procédures, sécurité, puis 2 ans de données simulées avec vérité terrain.
    2. Exécute les tests unitaires T-SQL (fichier 11).
    3. Entraîne les 8 réseaux de neurones, écrit prévisions / scores / traçages / recommandations
       dans la base, puis rejoue la chaîne de décision T-SQL sur la période de test.
    4. Exécute les tests unitaires Python.
    5. Génère la documentation technique (dictionnaire de données, modèle relationnel).
    Toutes les sorties sont conservées dans logs\.

.EXAMPLE
    .\deploy.ps1
    .\deploy.ps1 -Serveur "localhost\SQLEXPRESS" -SansIA
    .\deploy.ps1 -AvecScenarios        # joue aussi les 9 scénarios de démonstration (fichier 12)
#>
param(
    [string]$Serveur = "localhost\SQLEXPRESS",
    [switch]$SansIA,
    [switch]$SansTests,
    [switch]$AvecScenarios,
    [string]$Python = "py",
    [string]$VersionPython = "-3.11"
)

$ErrorActionPreference = "Continue"
$racine = $PSScriptRoot
$dossierLogs = Join-Path $racine "logs"
New-Item -ItemType Directory -Force $dossierLogs | Out-Null
$horodatage = Get-Date -Format "yyyyMMdd_HHmmss"
$journal = Join-Path $dossierLogs "deploiement_$horodatage.log"
$debutGlobal = Get-Date
$env:PYTHONIOENCODING = "utf-8"

function Write-Etape([string]$texte) {
    $ligne = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $texte
    Write-Host $ligne -ForegroundColor Cyan
    Add-Content -Path $journal -Value $ligne -Encoding UTF8
}

function Stop-Deploiement([string]$texte) {
    Write-Host "ÉCHEC : $texte" -ForegroundColor Red
    Write-Host "Voir le journal : $journal" -ForegroundColor Red
    Add-Content -Path $journal -Value "ÉCHEC : $texte" -Encoding UTF8
    exit 1
}

function Invoke-FichierSql([System.IO.FileInfo]$fichier) {
    $sortie = Join-Path $dossierLogs ("{0}_{1}.txt" -f $horodatage, $fichier.BaseName)
    $debut = Get-Date
    & sqlcmd -S $Serveur -E -I -b -f 65001 -W -i $fichier.FullName -o $sortie
    $code = $LASTEXITCODE
    $duree = [int]((Get-Date) - $debut).TotalSeconds
    Add-Content -Path $journal -Value (Get-Content $sortie -Encoding UTF8) -Encoding UTF8
    if ($code -ne 0) {
        Get-Content $sortie -Encoding UTF8 | Select-String "Msg|Message|niveau 1[1-9]|ECHEC" | Select-Object -First 10 | ForEach-Object { Write-Host "   $_" -ForegroundColor Red }
        Stop-Deploiement "$($fichier.Name) (code $code)"
    }
    Write-Host ("   OK  {0,-40} {1,4} s" -f $fichier.Name, $duree)
    return $sortie
}

# ---------------------------------------------------------------- 0. Prérequis
Write-Etape "SIGIE-Q (partie 5) — déploiement sur $Serveur"
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) { Stop-Deploiement "sqlcmd introuvable (installer les outils SQL Server)." }
& sqlcmd -S $Serveur -E -l 10 -b -Q "SET NOCOUNT ON; SELECT 1" | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Deploiement "connexion impossible à $Serveur." }

# ---------------------------------------------------------------- 1. Base de données
Write-Etape "1/5  Base QualiteEau (création + 2 ans de données simulées, 3 à 4 minutes)"
$fichiers = Get-ChildItem (Join-Path $racine "database") -Filter "*.sql" | Sort-Object Name |
            Where-Object { $_.Name -match "^(0\d|10)_" }
foreach ($f in $fichiers) { Invoke-FichierSql $f | Out-Null }

# ---------------------------------------------------------------- 2. Tests unitaires T-SQL
if (-not $SansTests) {
    Write-Etape "2/5  Tests unitaires T-SQL"
    $sortie = Invoke-FichierSql (Get-Item (Join-Path $racine "database\11_tests_unitaires.sql"))
    $bilan = Get-Content $sortie -Encoding UTF8 | Select-String "^\s*\d+\s+\d+\s+\d+\s*$" | Select-Object -Last 1
    $echecs = Get-Content $sortie -Encoding UTF8 | Select-String "\bECHEC\b" | Where-Object { "$_" -notmatch "^\s*\d+\s+\d+\s+\d+\s*$" }
    if ($echecs) { $echecs | ForEach-Object { Write-Host "   $_" -ForegroundColor Red }; Stop-Deploiement "tests unitaires en échec" }
    Write-Host "   tests / réussis / échoués : $($bilan.ToString().Trim())" -ForegroundColor Green
}

# ---------------------------------------------------------------- 3-4. Intelligence artificielle
if (-not $SansIA) {
    Write-Etape "3/5  IA : entraînement des 8 modèles, écriture dans la base, rejeu de la chaîne de décision (8 à 12 minutes)"
    Push-Location $racine
    & $Python $VersionPython -m ia.main --source sql --serveur $Serveur --exporter-csv 2>&1 |
        Where-Object { "$_" -notmatch "absl|oneDNN|GPU support|tensorflow|^\s*$" } |
        ForEach-Object { "$_" } | Tee-Object -FilePath (Join-Path $dossierLogs "${horodatage}_ia.txt")
    $codeIA = $LASTEXITCODE
    Pop-Location
    if ($codeIA -ne 0) { Stop-Deploiement "intelligence artificielle (code $codeIA). Voir logs\${horodatage}_ia.txt ; dépendances : $Python $VersionPython -m pip install -r ia\requirements.txt" }

    Write-Etape "4/5  Tests unitaires Python"
    Push-Location $racine
    & $Python $VersionPython -m unittest discover -s ia\tests -t . 2>&1 | ForEach-Object { "$_" } |
        Tee-Object -FilePath (Join-Path $dossierLogs "${horodatage}_tests_python.txt") | Select-Object -Last 3
    $codeTests = $LASTEXITCODE
    Pop-Location
    if ($codeTests -ne 0) { Stop-Deploiement "tests Python en échec" }
}

# ---------------------------------------------------------------- 5. Documentation + scénarios
Write-Etape "5/5  Documentation générée depuis le catalogue de la base"
Push-Location $racine
& $Python $VersionPython outils\generer_docs.py --serveur $Serveur 2>&1 | ForEach-Object { "   $_" }
Pop-Location

if ($AvecScenarios) {
    Write-Etape "Scénarios de démonstration (12_scenarios_demo.sql)"
    Invoke-FichierSql (Get-Item (Join-Path $racine "database\12_scenarios_demo.sql")) | Out-Null
}

$duree = [int]((Get-Date) - $debutGlobal).TotalSeconds
Write-Etape "Terminé en $duree s. Plateforme web : $Python $VersionPython dashboard\app.py  ->  http://127.0.0.1:5000"

<#
.SYNOPSIS
Меняет организацию, имя пакета, Summary и отображаемые названия приложения
в локальных файлах проекта (Windows PowerShell 5.1+ и PowerShell 7).

.DESCRIPTION
Что меняется:
  rpm\<пакет>.spec     - Name, Summary (файл переименовывается)
  rpm\<пакет>.desktop  - Icon, Exec, Name, Name[ru], Comment, OrganizationName,
                         ApplicationName (файл переименовывается)
  ci\build_rpm.sh      - строка SPEC_FILE
  README.md            - упоминания rpm/<пакет>.spec

Перед записью создаётся резервная копия в .rename-backup\<дата>\.
Ничего не запускается и не скачивается, затрагиваются только перечисленные файлы.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts\rename-package.ps1

.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts\rename-package.ps1 -Organization ru.mycompany -AppName mygame -Summary "My game" -DisplayName "My Game" -DisplayNameRu "Моя игра" -Yes
#>
[CmdletBinding()]
param(
    [string]$Organization = '',
    [string]$AppName = '',
    [string]$Summary = '',
    [string]$DisplayName = '',
    [string]$DisplayNameRu = '',
    [switch]$DryRun,
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'

function Stop-WithError([string]$Message) {
    Write-Host "ОШИБКА: $Message" -ForegroundColor Red
    exit 1
}

$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $projectRoot

$utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
$organizationPattern = '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'
$appNamePattern = '^[A-Za-z][A-Za-z0-9_]*$'

function Read-TextFile([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    if ($hasBom) {
        $text = $text.Substring(1)
    }
    return [pscustomobject]@{ Text = $text; HasBom = $hasBom }
}

function Write-TextFile([string]$Path, [string]$Text, [bool]$HasBom) {
    $encoding = New-Object System.Text.UTF8Encoding($HasBom)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Split-Lines([string]$Text) {
    $parts = [regex]::Split($Text, '(?<=\n)')
    $lines = @()
    foreach ($part in $parts) {
        if ($part.Length -eq 0) {
            continue
        }
        $match = [regex]::Match($part, '^(?<body>[^\r\n]*)(?<eol>\r?\n)?$')
        $lines += [pscustomobject]@{ Body = $match.Groups['body'].Value; Eol = $match.Groups['eol'].Value }
    }
    return , $lines
}

function Join-Lines($Lines) {
    $builder = New-Object System.Text.StringBuilder
    foreach ($line in $Lines) {
        [void]$builder.Append($line.Body)
        $eol = $line.Eol
        if ($eol -eq '') {
            $eol = "`n"
        }
        [void]$builder.Append($eol)
    }
    return $builder.ToString()
}

function Get-FirstValue([string]$Text, [string]$Prefix) {
    foreach ($line in (Split-Lines $Text)) {
        if ($line.Body.StartsWith($Prefix, [System.StringComparison]::Ordinal)) {
            return $line.Body.Substring($Prefix.Length).Trim()
        }
    }
    return ''
}

function Test-Text([string]$Label, [string]$Value, [bool]$AllowEmpty) {
    if ([string]::IsNullOrEmpty($Value)) {
        if ($AllowEmpty) {
            return
        }
        Stop-WithError "значение '$Label' не может быть пустым"
    }
    if ($Value.Contains('%')) {
        Stop-WithError "в '$Label' нельзя использовать символ % (в spec он означает макрос)"
    }
    if ($Value -match '[\x00-\x1F\x7F]') {
        Stop-WithError "в '$Label' есть управляющие символы"
    }
}

function Read-WithDefault([string]$Prompt, [string]$Default) {
    $answer = Read-Host "$Prompt [$Default]"
    if ([string]::IsNullOrWhiteSpace($answer)) {
        return $Default
    }
    return $answer.Trim()
}

# Определение текущего состояния
$specFiles = @(Get-ChildItem -LiteralPath 'rpm' -Filter '*.spec' -File -ErrorAction SilentlyContinue)
if ($specFiles.Count -ne 1) {
    Stop-WithError 'в rpm\ должен быть ровно один .spec-файл'
}
$oldSpecPath = "rpm/$($specFiles[0].Name)"
$specFile = Read-TextFile $oldSpecPath
$oldPackage = Get-FirstValue $specFile.Text 'Name:'
if ($oldPackage -notmatch $organizationPattern) {
    Stop-WithError "текущее имя пакета '$oldPackage' в $oldSpecPath не похоже на организация.приложение"
}

$oldDesktopPath = "rpm/$oldPackage.desktop"
if (-not (Test-Path -LiteralPath $oldDesktopPath)) {
    Stop-WithError "не найден $oldDesktopPath (имя .desktop должно совпадать с Name в spec)"
}
$desktopFile = Read-TextFile $oldDesktopPath

$oldOrganization = Get-FirstValue $desktopFile.Text 'OrganizationName='
$oldAppName = Get-FirstValue $desktopFile.Text 'ApplicationName='
$oldSummary = Get-FirstValue $specFile.Text 'Summary:'
$oldName = Get-FirstValue $desktopFile.Text 'Name='
$oldNameRu = Get-FirstValue $desktopFile.Text 'Name[ru]='

if ("$oldOrganization.$oldAppName" -ne $oldPackage) {
    Stop-WithError "в $oldDesktopPath OrganizationName.ApplicationName ($oldOrganization.$oldAppName) не совпадает с Name в spec ($oldPackage). Исправьте вручную и запустите скрипт снова."
}

# Новые значения
if (-not $Organization) { $Organization = Read-WithDefault 'Организация' $oldOrganization }
if (-not $AppName) { $AppName = Read-WithDefault 'Имя приложения' $oldAppName }
if (-not $Summary) { $Summary = Read-WithDefault 'Summary RPM-пакета' $oldSummary }
if (-not $DisplayName) { $DisplayName = Read-WithDefault 'Отображаемое название (по умолчанию)' $oldName }
if (-not $DisplayNameRu) {
    $defaultRu = $oldNameRu
    if (-not $defaultRu) { $defaultRu = $DisplayName }
    $DisplayNameRu = Read-WithDefault 'Отображаемое название (русский)' $defaultRu
}

$Organization = $Organization.Trim()
$AppName = $AppName.Trim()
$Summary = $Summary.Trim()
$DisplayName = $DisplayName.Trim()
$DisplayNameRu = $DisplayNameRu.Trim()

if ($Organization -notmatch $organizationPattern) {
    Stop-WithError "организация '$Organization' некорректна: нужен вид ru.mycompany (минимум два сегмента из латиницы, цифр и _, сегмент начинается с буквы)"
}
if ($AppName -notmatch $appNamePattern) {
    Stop-WithError "имя приложения '$AppName' некорректно: латиница, цифры и _, начинается с буквы"
}
Test-Text 'Summary' $Summary $false
Test-Text 'Название по умолчанию' $DisplayName $false
Test-Text 'Название (русский)' $DisplayNameRu $true

$newPackage = "$Organization.$AppName"
$newSpecPath = "rpm/$newPackage.spec"
$newDesktopPath = "rpm/$newPackage.desktop"

if ($newSpecPath -ne $oldSpecPath -and (Test-Path -LiteralPath $newSpecPath)) {
    Stop-WithError "$newSpecPath уже существует"
}
if ($newDesktopPath -ne $oldDesktopPath -and (Test-Path -LiteralPath $newDesktopPath)) {
    Stop-WithError "$newDesktopPath уже существует"
}

# Преобразование содержимого (в памяти)
function Convert-Spec($Lines) {
    $inPreamble = $true
    $nameDone = $false
    $summaryDone = $false
    foreach ($line in $Lines) {
        if ($line.Body.StartsWith('%description', [System.StringComparison]::Ordinal)) {
            $inPreamble = $false
        }
        if (-not $inPreamble) {
            continue
        }
        if (-not $nameDone -and $line.Body.StartsWith('Name:', [System.StringComparison]::Ordinal)) {
            $line.Body = "Name: $newPackage"
            $nameDone = $true
        }
        elseif (-not $summaryDone -and $line.Body.StartsWith('Summary:', [System.StringComparison]::Ordinal)) {
            $line.Body = "Summary: $Summary"
            $summaryDone = $true
        }
    }
    return $Lines
}

function Convert-Desktop($Lines) {
    $section = ''
    $russianPresent = $false
    foreach ($line in $Lines) {
        if ($line.Body.StartsWith('Name[ru]=', [System.StringComparison]::Ordinal)) {
            $russianPresent = $true
        }
    }
    $result = @()
    foreach ($line in $Lines) {
        $body = $line.Body
        $appendRussian = $false
        if ($body -match '^\[.*\]$') {
            $section = $body
        }
        if ($section -eq '[Desktop Entry]') {
            if ($body.StartsWith('Icon=', [System.StringComparison]::Ordinal)) {
                $body = "Icon=$newPackage"
            }
            elseif ($body.StartsWith('Exec=', [System.StringComparison]::Ordinal)) {
                $body = $body.Replace($oldPackage, $newPackage)
            }
            elseif ($body.StartsWith('Name[ru]=', [System.StringComparison]::Ordinal)) {
                if ($DisplayNameRu) {
                    $body = "Name[ru]=$DisplayNameRu"
                }
            }
            elseif ($body.StartsWith('Name=', [System.StringComparison]::Ordinal)) {
                $body = "Name=$DisplayName"
                if (-not $russianPresent -and $DisplayNameRu) {
                    $appendRussian = $true
                }
            }
            elseif ($body.StartsWith('Comment=', [System.StringComparison]::Ordinal)) {
                if ($body.Substring('Comment='.Length).Trim() -eq $oldSummary) {
                    $body = "Comment=$Summary"
                }
            }
        }
        elseif ($section -eq '[X-Application]') {
            if ($body.StartsWith('OrganizationName=', [System.StringComparison]::Ordinal)) {
                $body = "OrganizationName=$Organization"
            }
            elseif ($body.StartsWith('ApplicationName=', [System.StringComparison]::Ordinal)) {
                $body = "ApplicationName=$AppName"
            }
        }
        $eol = $line.Eol
        $result += [pscustomobject]@{ Body = $body; Eol = $eol }
        if ($appendRussian) {
            $russianEol = $eol
            if ($russianEol -eq '') { $russianEol = "`n" }
            $result += [pscustomobject]@{ Body = "Name[ru]=$DisplayNameRu"; Eol = $russianEol }
        }
    }
    return , $result
}

$newSpecLines = Convert-Spec (Split-Lines $specFile.Text)
$newSpecText = Join-Lines $newSpecLines
$newDesktopText = Join-Lines (Convert-Desktop (Split-Lines $desktopFile.Text))

$buildScriptPath = 'ci/build_rpm.sh'
$readmePath = 'README.md'
$hasBuildScript = Test-Path -LiteralPath $buildScriptPath
$hasReadme = Test-Path -LiteralPath $readmePath

if ($hasBuildScript) {
    $buildScript = Read-TextFile $buildScriptPath
    $buildLines = Split-Lines $buildScript.Text
    foreach ($line in $buildLines) {
        if ($line.Body.StartsWith('SPEC_FILE="rpm/', [System.StringComparison]::Ordinal)) {
            $line.Body = "SPEC_FILE=`"$newSpecPath`""
        }
    }
    $newBuildScriptText = Join-Lines $buildLines
}
if ($hasReadme) {
    $readme = Read-TextFile $readmePath
    $newReadmeText = $readme.Text.Replace("rpm/$oldPackage.spec", $newSpecPath)
}

# Самопроверка до записи
function Assert-Equal([string]$Label, [string]$Actual, [string]$Expected) {
    if ($Actual -ne $Expected) {
        Stop-WithError "самопроверка не пройдена для ${Label}: получено '$Actual', ожидалось '$Expected'"
    }
}
Assert-Equal 'Name в spec' (Get-FirstValue $newSpecText 'Name:') $newPackage
Assert-Equal 'Summary в spec' (Get-FirstValue $newSpecText 'Summary:') $Summary
Assert-Equal 'Icon' (Get-FirstValue $newDesktopText 'Icon=') $newPackage
Assert-Equal 'Name' (Get-FirstValue $newDesktopText 'Name=') $DisplayName
Assert-Equal 'OrganizationName' (Get-FirstValue $newDesktopText 'OrganizationName=') $Organization
Assert-Equal 'ApplicationName' (Get-FirstValue $newDesktopText 'ApplicationName=') $AppName
if ($DisplayNameRu) {
    Assert-Equal 'Name[ru]' (Get-FirstValue $newDesktopText 'Name[ru]=') $DisplayNameRu
}
if (-not $newDesktopText.Contains("/usr/bin/$newPackage --main-pack /usr/share/$newPackage/resources.pck")) {
    Write-Host "ПРЕДУПРЕЖДЕНИЕ: строка Exec= в .desktop не содержит стандартный путь /usr/bin/$newPackage; проверьте её вручную." -ForegroundColor Yellow
}

$noRussianChange = '<без изменений>'
if (-not $DisplayNameRu) { $DisplayNameRu = '' }
$oldNameRuText = $oldNameRu
if (-not $oldNameRuText) { $oldNameRuText = '<нет>' }
$newNameRuText = $DisplayNameRu
if (-not $newNameRuText) { $newNameRuText = $noRussianChange }

Write-Host ''
Write-Host 'План изменений:'
Write-Host "  Пакет:              $oldPackage -> $newPackage"
Write-Host "  Организация:        $oldOrganization -> $Organization"
Write-Host "  Имя приложения:     $oldAppName -> $AppName"
Write-Host "  Summary:            $oldSummary -> $Summary"
Write-Host "  Название:           $oldName -> $DisplayName"
Write-Host "  Название (ru):      $oldNameRuText -> $newNameRuText"
Write-Host "  Файлы:              $oldSpecPath -> $newSpecPath"
Write-Host "                      $oldDesktopPath -> $newDesktopPath"
if ($hasBuildScript) { Write-Host "                      $buildScriptPath (SPEC_FILE)" }
if ($hasReadme) { Write-Host "                      $readmePath (ссылки на spec)" }
Write-Host ''

if ($DryRun) {
    Write-Host 'Режим -DryRun: файлы не изменены.'
    exit 0
}

if (-not $Yes) {
    $confirmation = Read-Host 'Применить изменения? [y/N]'
    if ($confirmation -notmatch '^(y|yes|д|да)$') {
        Write-Host 'Отменено, файлы не изменены.'
        exit 0
    }
}

# Резервная копия и запись
$backupDir = ".rename-backup/$(Get-Date -Format 'yyyyMMdd-HHmmss')"
New-Item -ItemType Directory -Force -Path "$backupDir/rpm", "$backupDir/ci" | Out-Null
try {
    Copy-Item -LiteralPath $oldSpecPath, $oldDesktopPath -Destination "$backupDir/rpm"
    if ($hasBuildScript) { Copy-Item -LiteralPath $buildScriptPath -Destination "$backupDir/ci" }
    if ($hasReadme) { Copy-Item -LiteralPath $readmePath -Destination $backupDir }

    if ($newSpecPath -ne $oldSpecPath) {
        Move-Item -LiteralPath $oldSpecPath -Destination $newSpecPath
    }
    Write-TextFile $newSpecPath $newSpecText $specFile.HasBom

    if ($newDesktopPath -ne $oldDesktopPath) {
        Move-Item -LiteralPath $oldDesktopPath -Destination $newDesktopPath
    }
    Write-TextFile $newDesktopPath $newDesktopText $desktopFile.HasBom

    if ($hasBuildScript) { Write-TextFile $buildScriptPath $newBuildScriptText $buildScript.HasBom }
    if ($hasReadme) { Write-TextFile $readmePath $newReadmeText $readme.HasBom }
}
catch {
    Write-Host "ОШИБКА при записи: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Исходные файлы сохранены в $backupDir" -ForegroundColor Yellow
    exit 1
}

Write-Host "Готово. Резервная копия: $backupDir"
Write-Host 'Проверьте результат командой: git status; git diff'
Write-Host 'Не затронуты: project.godot (config/name), иконки, LICENSE/AUTHORS.'

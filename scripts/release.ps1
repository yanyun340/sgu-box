<#
.SYNOPSIS
    韶院盒子 (sgu_box) 本地发布辅助脚本。
.DESCRIPTION
    校验 Git 工作区状态，更新 pubspec.yaml 中的版本号，运行静态分析与单元测试，
    创建发布提交 `chore: release v<Version>` 与附注标签 `v<Version>`，并输出推送命令。
    脚本不会自动执行 git push。
.EXAMPLE
    .\scripts\release.ps1 -Version 1.1.0 -BuildNumber 2
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [Parameter(Mandatory = $true)]
    [int]$BuildNumber
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 兼容传入带 v 前缀的版本号（如 v1.1.0 -> 1.1.0）
$cleanVersion = $Version.Trim() -replace '^v', ''
if ($cleanVersion -notmatch '^\d+\.\d+\.\d+([-.][0-9A-Za-z.]+)?$') {
    throw "无效的版本号 '$Version'，请使用语义化版本格式（例如 1.1.0）。"
}
if ($BuildNumber -lt 1) {
    throw "BuildNumber 必须是大于等于 1 的整数，当前值：$BuildNumber。"
}

$tagName = "v$cleanVersion"
$fullVersion = "$cleanVersion+$BuildNumber"
$repoRoot = Split-Path -Parent $PSScriptRoot

Push-Location $repoRoot
try {
    Write-Host "[1/6] 检查 Git 工作区状态..." -ForegroundColor Cyan
    $gitStatus = git status --porcelain
    if ($LASTEXITCODE -ne 0) {
        throw "git status 执行失败，请确认当前目录为有效的 Git 仓库。"
    }
    if (-not [string]::IsNullOrWhiteSpace(($gitStatus -join "`n"))) {
        throw "Git 工作区存在未提交改动，请先清理或提交后再执行发布。"
    }

    git rev-parse -q --verify "refs/tags/$tagName" *> $null
    if ($LASTEXITCODE -eq 0) {
        throw "标签 '$tagName' 已存在，请更换版本号或先处理已有标签。"
    }

    Write-Host "[2/6] 更新 pubspec.yaml 版本号为 $fullVersion..." -ForegroundColor Cyan
    $pubspecPath = Join-Path $repoRoot 'pubspec.yaml'
    if (-not (Test-Path -LiteralPath $pubspecPath)) {
        throw "未找到 pubspec.yaml：$pubspecPath"
    }

    $pubspecContent = [System.IO.File]::ReadAllText($pubspecPath, [System.Text.UTF8Encoding]::new($false))
    if ($pubspecContent -notmatch '(?m)^version:\s*.+$') {
        throw "未在 pubspec.yaml 中找到 version: 字段。"
    }
    $updatedContent = [System.Text.RegularExpressions.Regex]::Replace(
        $pubspecContent,
        '(?m)^version:\s*[^\r\n]+',
        "version: $fullVersion",
        1
    )
    [System.IO.File]::WriteAllText($pubspecPath, $updatedContent, [System.Text.UTF8Encoding]::new($false))

    Write-Host "[3/6] 运行 flutter analyze --no-fatal-infos..." -ForegroundColor Cyan
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) {
        throw "flutter analyze 未通过，请修复问题后重试（可使用 git checkout -- pubspec.yaml 恢复版本号）。"
    }

    Write-Host "[4/6] 运行 flutter test..." -ForegroundColor Cyan
    flutter test
    if ($LASTEXITCODE -ne 0) {
        throw "flutter test 未通过，请修复测试后重试（可使用 git checkout -- pubspec.yaml 恢复版本号）。"
    }

    Write-Host "[5/6] 创建发布提交与附注标签 $tagName..." -ForegroundColor Cyan
    git add pubspec.yaml
    if ($LASTEXITCODE -ne 0) { throw "git add pubspec.yaml 失败。" }

    git commit -m "chore: release $tagName"
    if ($LASTEXITCODE -ne 0) { throw "git commit 失败。" }

    git tag -a $tagName -m "Release $tagName"
    if ($LASTEXITCODE -ne 0) { throw "git tag 创建失败。" }

    Write-Host "[6/6] 完成！" -ForegroundColor Green
    $branch = (git rev-parse --abbrev-ref HEAD).Trim()
    Write-Host ""
    Write-Host "已生成提交 'chore: release $tagName' 及附注标签 '$tagName'（未自动推送）。" -ForegroundColor Green
    Write-Host "确认无误后，请手动执行以下命令推送到远程并触发 GitHub Actions 发布流水线：" -ForegroundColor Cyan
    Write-Host "  git push origin $branch" -ForegroundColor Yellow
    Write-Host "  git push origin $tagName" -ForegroundColor Yellow
}
finally {
    Pop-Location
}

#Requires -Version 7.2
<#
.SYNOPSIS
从 release/ 发布安装包和校验清单，更新 GitHub Pages 上的应用更新清单。
.EXAMPLE
pwsh -File .\publish-release.ps1 -DryRun
.EXAMPLE
pwsh -File .\publish-release.ps1 -Version 0.1.0
.NOTES
同目录只有一个版本时自动选择。每个版本可包含 Windows 安装版、绿色版和两种 Mac 芯片版。
新标签指向 origin/main 当前提交。可用 Git 已保存的 GitHub 凭据，或设置 GH_TOKEN。
同标签草稿可续传。已公开的同标签附件如有差异，请使用新版本号。
确认公开附件后，脚本仅提交 main:/docs/updates.json，GitHub Pages 随后自动部署。
在 GitHub Actions 中运行时，请将有 Contents 写权限的个人或应用令牌设为 GH_TOKEN。
工作流自带的 GITHUB_TOKEN 不会触发 Pages 部署。
#>
[CmdletBinding()]
param(
    [string]$Version,
    [switch]$Prerelease,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$repository = 'VisualLex/HuanHua-Canvas'
$manifestPath = 'docs/updates.json'
$pagesUrl = 'https://visuallex.github.io/HuanHua-Canvas/updates.json'
$versionPattern = '[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?'
$packagePatterns = [ordered]@{
    'Windows x64 安装版' = "^HuanhuaCanvas-Setup-(?<version>$versionPattern)\.exe$"
    'Windows x64 绿色版' = "^HuanhuaCanvas-Portable-(?<version>$versionPattern)\.zip$"
    'macOS Apple 芯片版' = "^HuanhuaCanvas-(?<version>$versionPattern)-macos-arm64(?:-local)?\.dmg$"
    'macOS Intel 芯片版' = "^HuanhuaCanvas-(?<version>$versionPattern)-macos-x86_64(?:-local)?\.dmg$"
}
$assetKeys = @{
    'Windows x64 安装版' = 'windowsInstaller'
    'Windows x64 绿色版' = 'windowsPortable'
    'macOS Apple 芯片版' = 'macosArm64'
    'macOS Intel 芯片版' = 'macosIntel'
}

function Get-PackageIdentity([string]$Name) {
    foreach ($platform in $packagePatterns.Keys) {
        if ($Name -cmatch $packagePatterns[$platform]) {
            return [pscustomobject]@{ Platform = $platform; Version = $Matches.version }
        }
    }
}

function Invoke-Git {
    & git -C $PSScriptRoot @args
    if ($LASTEXITCODE -ne 0) { throw "Git 命令失败：$($args -join ' ')" }
}

function Get-GitHubToken([string]$Repository) {
    if ($env:GH_TOKEN) { return $env:GH_TOKEN }
    if ($env:GITHUB_TOKEN) { return $env:GITHUB_TOKEN }
    $oldPrompt = $env:GIT_TERMINAL_PROMPT
    $oldInteractive = $env:GCM_INTERACTIVE
    try {
        $env:GIT_TERMINAL_PROMPT = '0'
        $env:GCM_INTERACTIVE = 'Never'
        $request = @("protocol=https", "host=github.com", "path=$Repository.git", "", "") -join [Environment]::NewLine
        $record = $request | git -C $PSScriptRoot credential fill
        if ($LASTEXITCODE -eq 0) {
            foreach ($line in $record) {
                if ($line.StartsWith('password=')) { return $line.Substring(9) }
            }
        }
    } finally {
        $env:GIT_TERMINAL_PROMPT = $oldPrompt
        $env:GCM_INTERACTIVE = $oldInteractive
    }
    throw '未找到 GitHub 凭据。请先通过 Git 登录 GitHub，或在当前终端设置拥有仓库 Contents 写权限的 GH_TOKEN。'
}

function Invoke-GitHub([string]$Path, [string]$Method = 'Get', [hashtable]$Body) {
    $request = @{ Uri = $api + $Path; Headers = $headers; Method = $Method; TimeoutSec = 30 }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $request.ContentType = 'application/json; charset=utf-8'
        $request.Body = $Body | ConvertTo-Json -Depth 5 -Compress
    }
    Invoke-RestMethod @request
}

function Find-Release([string]$Tag) {
    for ($page = 1; ; $page++) {
        $response = Invoke-GitHub "/releases?per_page=100&page=$page"
        $batch = @($response | ForEach-Object { $_ })
        $match = $batch | Where-Object tag_name -CEQ $Tag | Select-Object -First 1
        if ($match) { return $match }
        if ($batch.Count -lt 100) { return }
    }
}

function Read-Ref([string]$Ref) {
    $peeled = $null
    $direct = $null
    foreach ($line in @(Invoke-Git ls-remote origin $Ref "$Ref^{}")) {
        $commit, $name = $line -split '\s+', 2
        if ($name -ceq "$Ref^{}") { $peeled = $commit }
        if ($name -ceq $Ref) { $direct = $commit }
    }
    return $peeled ?? $direct
}

function Test-Asset($Remote, $Local) {
    $Remote -and $Remote.state -eq 'uploaded' -and
        $Remote.size -eq $Local.Bytes -and $Remote.digest -eq "sha256:$($Local.Sha256)"
}

function Assert-ReleaseAssets($Release, [array]$Expected) {
    foreach ($file in $Expected) {
        $remote = $Release.assets | Where-Object name -CEQ $file.Name | Select-Object -First 1
        if (-not (Test-Asset $remote $file)) {
            throw "远端附件与本地文件不一致：$($file.Name)。已公开版本请换新版本号。"
        }
    }
}

function Read-UpdateManifest([string]$Commit) {
    try {
        $file = Invoke-GitHub "/contents/${manifestPath}?ref=$Commit"
    } catch {
        if ([int]$_.Exception.Response.StatusCode -eq 404) {
            return @{ schemaVersion = 1; channels = @{} }
        }
        throw
    }
    if ($file.type -ne 'file' -or $file.encoding -ne 'base64') {
        throw '远端更新清单不是可读取的 JSON 文件。'
    }
    $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($file.content))
    $manifest = ConvertFrom-Json -InputObject $json -AsHashtable
    if ($manifest.schemaVersion -ne 1 -or $manifest.channels -isnot [System.Collections.IDictionary]) {
        throw '无法识别远端更新清单结构，请先核对 docs/updates.json。'
    }
    return $manifest
}

function Publish-UpdateManifest([string]$Channel, [hashtable]$Entry) {
    $branch = 'main'
    $branchRef = "refs/heads/$branch"
    $newVersion = [System.Management.Automation.SemanticVersion]::new($Entry.version)
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $head = Read-Ref $branchRef
        if (-not $head) { throw '远端 main 分支不存在，无法部署更新清单。' }
        $manifest = Read-UpdateManifest $head
        $previous = $manifest.channels[$Channel]
        if ($null -ne $previous) {
            $previousVersion = [System.Management.Automation.SemanticVersion]::new($previous.version)
            $comparison = $newVersion.CompareTo($previousVersion)
            if ($comparison -lt 0) {
                Write-Host "更新清单的 $Channel 渠道已有较新版本 $previousVersion。"
                return
            }
            if ($comparison -eq 0 -and $previous.releaseUrl -ceq $Entry.releaseUrl -and
                $previous.assets.Count -eq $Entry.assets.Count) {
                $differences = @($Entry.assets.Keys | Where-Object {
                    $old = $previous.assets[$_]
                    $new = $Entry.assets[$_]
                    $old.url -cne $new.url -or $old.sha256 -cne $new.sha256 -or $old.size -ne $new.size
                })
                if (-not $differences.Count) {
                    Write-Host "更新清单的 $Channel 渠道已同步 $newVersion。"
                    return
                }
            }
        }
        $manifest.channels[$Channel] = $Entry
        $json = (ConvertTo-Json -InputObject $manifest -Depth 12) + "`n"
        $body = @{
            query = 'mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }'
            variables = @{ input = @{
                branch = @{ repositoryNameWithOwner = $repository; branchName = $branch }
                expectedHeadOid = $head
                message = @{ headline = "release: 更新 $Channel 渠道 $newVersion" }
                fileChanges = @{ additions = @(@{
                    path = $manifestPath
                    contents = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
                }) }
            } }
        } | ConvertTo-Json -Depth 12 -Compress
        $result = Invoke-RestMethod 'https://api.github.com/graphql' -Method Post -Headers $headers -Body $body -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 -MaximumRedirection 0
        if ($result.data.createCommitOnBranch.commit.oid) {
            Write-Host "已提交 Pages 更新清单，部署完成后可访问 $pagesUrl"
            return
        }
        if ((Read-Ref $branchRef) -eq $head) {
            throw "GitHub 拒绝更新清单：$($result.errors.message -join '；')"
        }
    }
    throw '远端 main 在更新清单时持续变化，请重新运行发布脚本。'
}

$packageDir = Join-Path $PSScriptRoot 'release'
$candidates = @(foreach ($file in (Get-ChildItem -LiteralPath $packageDir -File)) {
    $identity = Get-PackageIdentity $file.Name
    if ($identity) {
        [pscustomobject]@{
            Name = $file.Name; Path = $file.FullName; Bytes = $file.Length
            Platform = $identity.Platform; Version = $identity.Version
        }
    }
})
if (-not $candidates.Count) { throw 'release/ 中没有可识别的幻画安装包。' }

$versions = @($candidates.Version | Sort-Object -Unique -CaseSensitive)
if ($Version) {
    $Version = $Version.Trim() -creplace '^v', ''
    if ($Version -cnotmatch "^$versionPattern$") { throw "无法识别版本号：$Version" }
} elseif ($versions.Count -eq 1) {
    $Version = $versions[0]
} else {
    throw "release/ 有多个版本（$($versions -join '、')），请用 -Version 指定本次发布版本。"
}

$selected = @($candidates | Where-Object Version -CEQ $Version)
if (-not $selected.Count) { throw "release/ 中没有版本 $Version 的安装包。" }
$null = [System.Management.Automation.SemanticVersion]::new($Version)
$packages = @(foreach ($platform in $packagePatterns.Keys) {
    $matching = @($selected | Where-Object Platform -EQ $platform)
    if ($matching.Count -gt 1) {
        throw "$platform 的 $Version 存在多个安装包：$($matching.Name -join '、')。请只保留本次用的文件。"
    }
    if ($matching.Count -eq 1) {
        $file = $matching[0]
        if ($file.Bytes -eq 0) { throw "安装包是空文件：$($file.Name)" }
        $sha256 = (Get-FileHash -LiteralPath $file.Path -Algorithm SHA256).Hash.ToLowerInvariant()
        $file | Add-Member -NotePropertyName Sha256 -NotePropertyValue $sha256 -PassThru
    }
})

$origin = Invoke-Git remote get-url origin
if ($origin -notmatch '^(?:https://github\.com/|git@github\.com:)(?<repository>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$' -or
    $Matches.repository -ine $repository) {
    throw "origin 必须指向 GitHub 仓库 $repository。"
}
$tag = "v$Version"
$isPrerelease = [bool]$Prerelease -or $Version.Contains('-')
Write-Host "$repository  $tag"
$packages | Format-Table Platform, Name, Bytes, Sha256 -AutoSize -Wrap | Out-Host
if ($DryRun) {
    Write-Host '预演结束。正式发布时会添加 SHA256SUMS.txt，并在验证公开附件后更新 Pages 清单。'
    return
}

$headers = @{
    Authorization = 'Bearer ' + (Get-GitHubToken $repository)
    Accept = 'application/vnd.github+json'
    'X-GitHub-Api-Version' = '2026-03-10'
}
$api = "https://api.github.com/repos/$repository"
$repo = Invoke-GitHub ''
if ($repo.full_name -ine $repository -or $repo.private -ne $false) {
    throw "GitHub 发版仓库 $repository 必须公开。"
}
$tagRef = "refs/tags/$tag"
$target = Read-Ref $tagRef
if (-not $target) { $target = Read-Ref 'refs/heads/main' }
if (-not $target) { throw '远端 main 分支不存在。请先推送要发版的提交。' }
git -C $PSScriptRoot show-ref --verify --quiet $tagRef
if ($LASTEXITCODE -eq 0 -and (Invoke-Git rev-list -n 1 $tagRef) -ne $target) {
    throw "本地标签 $tag 指向其他提交，请先核对该标签。"
}

$checksum = New-TemporaryFile
try {
    $lines = @($packages | ForEach-Object { "$($_.Sha256)  $($_.Name)" })
    [IO.File]::WriteAllLines($checksum.FullName, $lines, [Text.UTF8Encoding]::new($false))
    $files = $packages + [pscustomobject]@{
        Name = 'SHA256SUMS.txt'; Path = $checksum.FullName
        Bytes = (Get-Item -LiteralPath $checksum.FullName).Length
        Sha256 = (Get-FileHash -LiteralPath $checksum.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }

    $release = Find-Release $tag
    if (-not $release) {
        $notes = @(
            "幻画画布 $tag"
            ''
            $packages | ForEach-Object { "- $($_.Platform)" }
            ''
            '使用 SHA256SUMS.txt 校验下载文件。'
        ) -join [Environment]::NewLine
        $release = Invoke-GitHub '/releases' Post @{
            tag_name = $tag; target_commitish = $target; name = "幻画画布 $tag"
            body = $notes; draft = $true; prerelease = $isPrerelease
        }
    }
    if ($release.draft) {
        $releasePath = "/releases/$($release.id)"
        $upload = $release.upload_url.Split('{')[0]
        if ($upload -ne "https://uploads.github.com/repos/$repository$releasePath/assets") {
            throw 'GitHub 返回了意外的附件上传地址。'
        }
        foreach ($file in $files) {
            $old = $release.assets | Where-Object name -CEQ $file.Name | Select-Object -First 1
            if (Test-Asset $old $file) {
                Write-Host "已核对远端附件：$($file.Name)"
                continue
            }
            if ($old) { $null = Invoke-GitHub "/releases/assets/$($old.id)" Delete }
            Write-Host "上传 $($file.Name)"
            $url = $upload + '?name=' + [uri]::EscapeDataString($file.Name)
            $asset = Invoke-RestMethod $url -Method Post -Headers $headers -ContentType 'application/octet-stream' -InFile $file.Path -TimeoutSec 600 -MaximumRedirection 0
            if (-not (Test-Asset $asset $file)) { throw "上传后校验未通过：$($file.Name)。附件留在草稿中，可重新执行。" }
        }
        $release = Invoke-GitHub $releasePath
        if (-not $release.draft) { throw '草稿已被其他操作公开，请重新核对远端状态。' }
        Assert-ReleaseAssets $release $files
        foreach ($remoteAsset in $release.assets) {
            if ($remoteAsset.name -cnotin $files.Name -and (Get-PackageIdentity $remoteAsset.name)) {
                $null = Invoke-GitHub "/releases/assets/$($remoteAsset.id)" Delete
            }
        }
        $currentTag = Read-Ref $tagRef
        if ($currentTag -and $currentTag -ne $target) { throw "远端标签 $tag 在上传期间指向了其他提交。" }
        $release = Invoke-GitHub $releasePath Patch @{
            tag_name = $tag; target_commitish = $target; draft = $false; prerelease = $isPrerelease
        }
    }
    $release = Invoke-GitHub "/releases/tags/$tag"
    $releaseUrl = "https://github.com/$repository/releases/tag/$tag"
    if ($release.draft -or -not $release.published_at -or $release.tag_name -cne $tag -or
        $release.html_url -cne $releaseUrl -or (Read-Ref $tagRef) -ne $target) {
        throw "发布结果或远端标签未通过验证：$($release.html_url)"
    }
    Assert-ReleaseAssets $release $files
    $assets = [ordered]@{}
    foreach ($remote in $release.assets) {
        $identity = Get-PackageIdentity $remote.name
        $local = $files | Where-Object Name -CEQ $remote.name | Select-Object -First 1
        if ($identity -and -not $local) {
            throw "远端版本还包含未校验的安装包：$($remote.name)。请核对同版本的本地文件后重试。"
        }
        if ($local) {
            $downloadUrl = "https://github.com/$repository/releases/download/$tag/$([uri]::EscapeDataString($local.Name))"
            if ($remote.browser_download_url -cne $downloadUrl) {
                throw "公开附件下载地址未通过验证：$($local.Name)"
            }
            if ($identity) {
                $assets[$assetKeys[$identity.Platform]] = @{
                    url = $downloadUrl; sha256 = $local.Sha256; size = $local.Bytes
                }
            }
        }
    }
    $channel = if ($release.prerelease) { 'preview' } else { 'stable' }
    try {
        Publish-UpdateManifest $channel @{ version = $Version; releaseUrl = $releaseUrl; assets = $assets }
    } catch {
        throw "Release 已公开，更新清单部署失败。可用同一版本重新运行发布脚本。$($_.Exception.Message)"
    }
    Invoke-Git fetch origin tag $tag
    Write-Host "发布完成：$($release.html_url)"
} finally {
    Remove-Item -LiteralPath $checksum.FullName
}

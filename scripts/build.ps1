<#
.SYNOPSIS
  ApiPenny Automated Data Fetcher & Programmatic Static Site Generator
  Zero-dependency PowerShell script compatible with Windows PowerShell 5.1 and PowerShell 7 (pwsh on Linux/GitHub Actions).

.EXAMPLE
  .\scripts\build.ps1                  # Build offline from data/models.json
  .\scripts\build.ps1 -FetchLive       # Sync live pricing from OpenRouter API, update changelog, and rebuild site
#>

param(
    [switch]$FetchLive
)

$ErrorActionPreference = "Stop"
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
[System.Threading.Thread]::CurrentThread.CurrentUICulture = [System.Globalization.CultureInfo]::InvariantCulture

$RootDir = Split-Path -Parent $PSScriptRoot
$ConfigPath = Join-Path $RootDir "site.config.json"
$DataDir = Join-Path $RootDir "data"
$ModelsPath = Join-Path $DataDir "models.json"
$ChangelogPath = Join-Path $DataDir "changelog.json"
$AssetsSrcDir = Join-Path (Join-Path $RootDir "src") "assets"
$OutDir = Join-Path $RootDir "docs"

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8([string]$Path, [string]$Content) {
    $parent = Split-Path -Parent $Path
    if (-not [string]::IsNullOrEmpty($parent)) {
        [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, $Utf8NoBom)
}

function Html-Escape([string]$Text) {
    if ($null -eq $Text) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Xml-Escape([string]$Text) {
    if ($null -eq $Text) { return "" }
    return [System.Security.SecurityElement]::Escape($Text)
}

function Make-Slug([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return "item" }
    $s = $Text.ToLowerInvariant()
    $s = [regex]::Replace($s, "[^a-z0-9]+", "-")
    $s = $s.Trim("-")
    if ($s.Length -gt 80) { $s = $s.Substring(0, 80).Trim("-") }
    if ([string]::IsNullOrEmpty($s)) { return "item" }
    return $s
}

function Format-PerM([double]$Value) {
    if ($Value -le 0.0000001) { return "FREE" }
    if ($Value -lt 0.1) { return ("$" + $Value.ToString("0.000")) }
    return ("$" + $Value.ToString("0.00"))
}

function Format-Usd([double]$Value) {
    if ($Value -le 0.0000001) { return "$0.00" }
    if ($Value -lt 0.01) { return ("$" + $Value.ToString("0.0000")) }
    if ($Value -lt 10) { return ("$" + $Value.ToString("0.00")) }
    return ("$" + $Value.ToString("#,##0.00"))
}

function Format-Context([int64]$Ctx) {
    if ($Ctx -le 0) { return "-" }
    if ($Ctx -ge 1000000) {
        $m = [math]::Round($Ctx / 1000000.0, 1)
        return (($m.ToString("0.#")) + "M")
    }
    return (([math]::Round($Ctx / 1000.0)).ToString("0") + "K")
}

function Normalize-Models($RawList) {
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[object]

    foreach ($item in $RawList) {
        if ($null -eq $item.id -or [string]::IsNullOrWhiteSpace($item.id)) { continue }
        $id = [string]$item.id
        if ($seen.ContainsKey($id)) { continue }
        $seen[$id] = $true

        $pPrompt = 0.0
        $pCompletion = 0.0
        if ($null -ne $item.pricing) {
            [double]::TryParse([string]$item.pricing.prompt, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pPrompt) | Out-Null
            [double]::TryParse([string]$item.pricing.completion, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pCompletion) | Out-Null
        }

        if ($pPrompt -lt 0 -or $pCompletion -lt 0) { continue }

        $promptPerM = [math]::Round($pPrompt * 1000000.0, 4)
        $completionPerM = [math]::Round($pCompletion * 1000000.0, 4)
        $blendedPerM = [math]::Round((($promptPerM * 3.0) + $completionPerM) / 4.0, 4)
        $isFree = ($promptPerM -eq 0 -and $completionPerM -eq 0)

        $provider = "other"
        if ($id.Contains("/")) {
            $provider = $id.Split("/")[0].ToLowerInvariant()
        }

        $displayName = if ([string]::IsNullOrWhiteSpace($item.name)) { $id } else { [string]$item.name }
        $desc = if ([string]::IsNullOrWhiteSpace($item.description)) {
            "Compare live API token pricing, context window, and monthly cost estimates for $displayName."
        } else {
            ([string]$item.description).Trim()
        }
        if ($desc.Length -gt 280) {
            $desc = $desc.Substring(0, 277).Trim() + "..."
        }

        $modality = "text->text"
        if ($null -ne $item.architecture -and -not [string]::IsNullOrWhiteSpace($item.architecture.modality)) {
            $modality = [string]$item.architecture.modality
        }
        $hasVision = ($modality.ToLowerInvariant().Contains("image") -or $modality.ToLowerInvariant().Contains("vision"))

        $ctx = 0
        if ($null -ne $item.context_length) {
            [int64]::TryParse([string]$item.context_length, [ref]$ctx) | Out-Null
        }

        $created = 0
        if ($null -ne $item.created) {
            [int64]::TryParse([string]$item.created, [ref]$created) | Out-Null
        }

        $obj = [PSCustomObject]@{
            id               = $id
            slug             = Make-Slug $id
            name             = $displayName
            provider         = $provider
            provider_slug    = Make-Slug $provider
            description      = $desc
            context_length   = $ctx
            created          = $created
            modality         = $modality
            has_vision       = $hasVision
            is_free          = $isFree
            prompt_per_m     = $promptPerM
            completion_per_m = $completionPerM
            blended_per_m    = $blendedPerM
        }
        $list.Add($obj)
    }

    return $list
}

# 1. Load Config
$Config = Read-Utf8 $ConfigPath | ConvertFrom-Json
$BaseUrl = ([string]$Config.baseUrl).TrimEnd("/")
if (-not [string]::IsNullOrWhiteSpace($env:SITE_BASE_URL) -and $BaseUrl.Contains("YOUR_GITHUB_USERNAME")) {
    $BaseUrl = ([string]$env:SITE_BASE_URL).TrimEnd("/")
}
$NowUtc = [DateTime]::UtcNow
$TodayStr = $NowUtc.ToString("yyyy-MM-dd")
$UpdatedIso = $NowUtc.ToString("yyyy-MM-ddTHH:mm:ssZ")
$UpdatedHuman = $NowUtc.ToString("MMM dd, yyyy HH:mm") + " UTC"

# Load existing models & changelog
$ExistingRaw = Read-Utf8 $ModelsPath | ConvertFrom-Json
$OldModels = Normalize-Models $ExistingRaw.data
$OldMap = @{}
foreach ($m in $OldModels) { $OldMap[$m.id] = $m }

$Changelog = New-Object System.Collections.Generic.List[object]
if (Test-Path $ChangelogPath) {
    $clParsed = Read-Utf8 $ChangelogPath | ConvertFrom-Json
    if ($null -ne $clParsed) {
        foreach ($entry in @($clParsed)) {
            $Changelog.Add($entry)
        }
    }
}

# 2. Optional Live Sync from Free Public API
$ActiveRawData = $ExistingRaw.data
$DataSourceLabel = if ($null -ne $ExistingRaw.source) { [string]$ExistingRaw.source } else { "local snapshot" }

if ($FetchLive) {
    Write-Host "Fetching live pricing from $($Config.apiEndpoint)..."
    try {
        $resp = Invoke-RestMethod -Uri $Config.apiEndpoint -Method Get -TimeoutSec 40 -Headers @{ "User-Agent" = "ApiPenny-Bot/1.0" }
        if ($null -ne $resp -and $null -ne $resp.data -and $resp.data.Count -gt 10) {
            $ActiveRawData = $resp.data
            $DataSourceLabel = "OpenRouter Public API (Live)"

            # Detect new models and notable price drops
            $freshNormalized = Normalize-Models $ActiveRawData
            $newEvents = New-Object System.Collections.Generic.List[object]
            foreach ($nm in $freshNormalized) {
                if (-not $OldMap.ContainsKey($nm.id)) {
                    $newEvents.Add([PSCustomObject]@{
                        date       = $TodayStr
                        type       = "new"
                        model_id   = $nm.id
                        model_name = $nm.name
                        summary    = "Added to index ($(Format-PerM $nm.prompt_per_m) / $(Format-PerM $nm.completion_per_m) per 1M tokens, $(Format-Context $nm.context_length) context)"
                    })
                } else {
                    $om = $OldMap[$nm.id]
                    if ($om.blended_per_m -gt 0 -and $nm.blended_per_m -lt ($om.blended_per_m * 0.90)) {
                        $dropPct = [math]::Round((($om.blended_per_m - $nm.blended_per_m) / $om.blended_per_m) * 100)
                        $newEvents.Add([PSCustomObject]@{
                            date       = $TodayStr
                            type       = "price_drop"
                            model_id   = $nm.id
                            model_name = $nm.name
                            summary    = "Price dropped $dropPct% (blended $(Format-PerM $om.blended_per_m) -> $(Format-PerM $nm.blended_per_m) / 1M)"
                        })
                    }
                }
            }

            if ($newEvents.Count -gt 0) {
                $combined = New-Object System.Collections.Generic.List[object]
                foreach ($ev in ($newEvents | Select-Object -First 15)) { $combined.Add($ev) }
                foreach ($ev in $Changelog) {
                    if ($combined.Count -ge 40) { break }
                    $combined.Add($ev)
                }
                $Changelog = $combined
                Write-Utf8 $ChangelogPath ($Changelog | ConvertTo-Json -Depth 4)
            }

            $savePayload = [PSCustomObject]@{
                updated_at = $UpdatedIso
                source     = $DataSourceLabel
                data       = $ActiveRawData
            }
            Write-Utf8 $ModelsPath ($savePayload | ConvertTo-Json -Depth 8)
            Write-Host "Synced $($ActiveRawData.Count) raw models successfully."
        }
    } catch {
        Write-Warning "Live fetch failed ($($_.Exception.Message)). Falling back to cached data/models.json."
    }
}

$Models = Normalize-Models $ActiveRawData
$ModelsByBlended = @($Models | Sort-Object blended_per_m, name)
$PaidModels = @($ModelsByBlended | Where-Object { -not $_.is_free })
$FreeModels = @($Models | Where-Object { $_.is_free } | Sort-Object -Property @{Expression="context_length";Descending=$true}, name)
$NewestModels = @($Models | Sort-Object -Property @{Expression="created";Descending=$true}, name)

$ProvidersMap = @{}
foreach ($m in $Models) {
    if (-not $ProvidersMap.ContainsKey($m.provider)) {
        $ProvidersMap[$m.provider] = New-Object System.Collections.Generic.List[object]
    }
    $ProvidersMap[$m.provider].Add($m)
}
$ProviderNames = @($ProvidersMap.Keys | Sort-Object)

$CheapestPaid = if ($PaidModels.Count -gt 0) { $PaidModels[0] } else { $ModelsByBlended[0] }
$MaxContextModel = ($Models | Sort-Object -Property @{Expression="context_length";Descending=$true} | Select-Object -First 1)

# 3. Clean & Prepare Output Directory
if (Test-Path $OutDir) {
    Remove-Item -Path $OutDir -Recurse -Force
}
[System.IO.Directory]::CreateDirectory($OutDir) | Out-Null
[System.IO.Directory]::CreateDirectory((Join-Path $OutDir "assets")) | Out-Null
[System.IO.Directory]::CreateDirectory((Join-Path $OutDir "data")) | Out-Null

Copy-Item -Path (Join-Path $AssetsSrcDir "styles.css") -Destination (Join-Path (Join-Path $OutDir "assets") "styles.css") -Force
Copy-Item -Path (Join-Path $AssetsSrcDir "app.js") -Destination (Join-Path (Join-Path $OutDir "assets") "app.js") -Force
Write-Utf8 (Join-Path $OutDir ".nojekyll") ""

# Export clean public JSON API
$PublicJson = ([PSCustomObject]@{
    site       = $Config.siteName
    updated_at = $UpdatedIso
    count      = $Models.Count
    models     = $ModelsByBlended
}) | ConvertTo-Json -Depth 5
Write-Utf8 (Join-Path (Join-Path $OutDir "data") "models.json") $PublicJson

# Prepare compact JS array for inline client search/calculator
$ModelsJsJson = ($ModelsByBlended | ConvertTo-Json -Depth 4 -Compress).Replace("</script>", "<\/script>")
if ($ModelsByBlended.Count -eq 1) { $ModelsJsJson = "[" + $ModelsJsJson + "]" }

# Helper: Monetization HTML Blocks
function Get-HeadAdsHtml {
    $pub = [string]$Config.monetization.adsensePublisherId
    if (-not [string]::IsNullOrWhiteSpace($pub)) {
        return '<script async src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js?client=' + (Html-Escape $pub) + '" crossorigin="anonymous"></script>'
    }
    $eth = [string]$Config.monetization.ethicalAdsPublisher
    if (-not [string]::IsNullOrWhiteSpace($eth)) {
        return '<script async src="https://media.ethicalads.io/media/client/ethicalads.min.js"></script>'
    }
    return ""
}

function Get-AdSlotHtml([string]$SlotId) {
    $pub = [string]$Config.monetization.adsensePublisherId
    if (-not [string]::IsNullOrWhiteSpace($pub) -and -not [string]::IsNullOrWhiteSpace($SlotId)) {
        return @"
<div class="ad-slot">
  <ins class="adsbygoogle" style="display:block" data-ad-client="$(Html-Escape $pub)" data-ad-slot="$(Html-Escape $SlotId)" data-ad-format="auto" data-full-width-responsive="true"></ins>
  <script>(adsbygoogle = window.adsbygoogle || []).push({});</script>
</div>
"@
    }
    $eth = [string]$Config.monetization.ethicalAdsPublisher
    if (-not [string]::IsNullOrWhiteSpace($eth)) {
        return '<div class="ad-slot"><div data-ea-publisher="' + (Html-Escape $eth) + '" data-ea-type="text"></div></div>'
    }
    return ""
}

function Get-SponsorBannerHtml {
    $b = $Config.monetization.sponsorBanner
    if ($null -eq $b -or -not $b.enabled) { return "" }
    return @"
<section class="sponsor-banner">
  <div>
    <span class="badge">$(Html-Escape $b.badge)</span>
    <h3>$(Html-Escape $b.headline)</h3>
    <p>$(Html-Escape $b.description)</p>
  </div>
  <a class="btn btn-primary" href="$(Html-Escape $b.ctaUrl)" target="_blank" rel="noopener sponsored">$(Html-Escape $b.ctaText) &rarr;</a>
</section>
"@
}

function Get-AffiliateCardsHtml {
    $links = $Config.monetization.affiliateLinks
    if ($null -eq $links -or $links.Count -eq 0) { return "" }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<section class="panel"><div class="panel-header"><h2>Recommended AI Infrastructure</h2><span class="muted">Tools to run or self-host models</span></div><div class="card-grid">')
    foreach ($l in $links) {
        [void]$sb.Append('<a class="link-card" href="' + (Html-Escape $l.url) + '" target="_blank" rel="noopener sponsored"><h3>' + (Html-Escape $l.name) + ' &rarr;</h3><p>' + (Html-Escape $l.tagline) + '</p></a>')
    }
    [void]$sb.Append('</div></section>')
    return $sb.ToString()
}

# Page Layout Shell
$SitemapUrls = New-Object System.Collections.Generic.List[string]

function Render-Page {
    param(
        [string]$Title,
        [string]$Description,
        [string]$RelPath,
        [string]$RootPrefix,
        [string]$ActiveNav,
        [string]$BodyHtml,
        [string]$JsonLd = "",
        [bool]$IncludeModelsData = $false
    )

    $canonical = $BaseUrl + "/" + $RelPath.TrimStart("/")
    if ($RelPath -eq "") { $canonical = $BaseUrl + "/" }
    $SitemapUrls.Add($canonical)

    $navHome = if ($ActiveNav -eq "home") { ' class="active"' } else { "" }
    $navCalc = if ($ActiveNav -eq "calc") { ' class="active"' } else { "" }
    $navFree = if ($ActiveNav -eq "free") { ' class="active"' } else { "" }

    $jsonLdBlock = ""
    if (-not [string]::IsNullOrWhiteSpace($JsonLd)) {
        $jsonLdBlock = '<script type="application/ld+json">' + $JsonLd + '</script>'
    }

    $dataScript = ""
    if ($IncludeModelsData) {
        $dataScript = '<script>window.APIPENNY_MODELS=' + $ModelsJsJson + ';</script>'
    }

    $adsHead = Get-HeadAdsHtml
    $gsvMeta = ""
    if (-not [string]::IsNullOrWhiteSpace([string]$Config.googleSiteVerification)) {
        $gsvMeta = '<meta name="google-site-verification" content="' + (Html-Escape ([string]$Config.googleSiteVerification)) + '">'
    }
    $bingMeta = ""
    if (-not [string]::IsNullOrWhiteSpace([string]$Config.bingSiteVerification)) {
        $bingMeta = '<meta name="msvalidate.01" content="' + (Html-Escape ([string]$Config.bingSiteVerification)) + '">'
    }

    return @"
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>$(Html-Escape $Title)</title>
  <meta name="description" content="$(Html-Escape $Description)">
  $gsvMeta
  $bingMeta
  <link rel="canonical" href="$(Html-Escape $canonical)">
  <meta property="og:title" content="$(Html-Escape $Title)">
  <meta property="og:description" content="$(Html-Escape $Description)">
  <meta property="og:type" content="website">
  <meta property="og:url" content="$(Html-Escape $canonical)">
  <meta name="twitter:card" content="summary">
  <link rel="alternate" type="application/rss+xml" title="$(Html-Escape $Config.siteName) Price Updates" href="$($RootPrefix)feed.xml">
  <link rel="stylesheet" href="$($RootPrefix)assets/styles.css">
  $adsHead
  $jsonLdBlock
</head>
<body data-root="$RootPrefix">
  <header class="site-header">
    <div class="container header-inner">
      <a class="brand" href="$($RootPrefix)index.html"><span class="brand-dot"></span>$(Html-Escape $Config.siteName)</a>
      <nav class="nav">
        <a href="$($RootPrefix)index.html"$navHome>Pricing Index</a>
        <a href="$($RootPrefix)calculator/index.html"$navCalc>Cost Calculator</a>
        <a href="$($RootPrefix)free-models/index.html"$navFree>Free LLM APIs</a>
        <a href="$($RootPrefix)feed.xml">RSS Feed</a>
      </nav>
    </div>
  </header>

  <main class="container">
    $BodyHtml
  </main>

  <footer class="site-footer">
    <div class="container footer-inner">
      <div>
        <strong>$(Html-Escape $Config.siteName)</strong> &mdash; Auto-updated LLM API pricing directory.<br>
        Last synced: $UpdatedHuman &middot; Source: $(Html-Escape $DataSourceLabel)
      </div>
      <div class="footer-links">
        <a href="$($RootPrefix)index.html">All Models</a>
        <a href="$($RootPrefix)calculator/index.html">Calculator</a>
        <a href="$($RootPrefix)free-models/index.html">Free APIs</a>
        <a href="$($RootPrefix)data/models.json">JSON API</a>
        <a href="$($RootPrefix)sitemap.xml">Sitemap</a>
      </div>
    </div>
  </footer>
  $dataScript
  <script src="$($RootPrefix)assets/app.js"></script>
</body>
</html>
"@
}

# Helper: Calculator Widget HTML
function Get-CalculatorWidgetHtml([bool]$ShowExport = $false) {
    $exportBtn = if ($ShowExport) { '<button id="calc-export-csv" class="btn btn-ghost" type="button">Download CSV Comparison</button>' } else { '<a class="btn btn-ghost" href="calculator/index.html">Full Calculator &rarr;</a>' }
    return @"
<section class="panel" id="token-calculator">
  <div class="panel-header">
    <div>
      <h2>Monthly LLM API Cost Calculator</h2>
      <p class="muted">Estimate daily, monthly, and annual spend and see how much you save by switching models.</p>
    </div>
    $exportBtn
  </div>
  <div class="presets">
    <button class="preset-btn" type="button" data-preset="200,800,300">Indie Chatbot (200 req/day)</button>
    <button class="preset-btn" type="button" data-preset="2000,3500,500">RAG Knowledge Base (2K req/day)</button>
    <button class="preset-btn" type="button" data-preset="500,12000,2500">AI Coding Agent (500 req/day)</button>
    <button class="preset-btn" type="button" data-preset="25000,600,120">High-Volume Classifier (25K/day)</button>
  </div>
  <div class="calc-grid">
    <div class="field">
      <label for="calc-model-a">Primary Model</label>
      <select id="calc-model-a" class="select"></select>
    </div>
    <div class="field">
      <label for="calc-model-b">Compare Against</label>
      <select id="calc-model-b" class="select"></select>
    </div>
    <div class="field">
      <label for="calc-req">Requests / Day</label>
      <input id="calc-req" class="input mono" type="number" min="1" value="1000">
    </div>
    <div class="field">
      <label for="calc-in">Avg Input Tokens / Req</label>
      <input id="calc-in" class="input mono" type="number" min="0" value="1500">
    </div>
    <div class="field">
      <label for="calc-out">Avg Output Tokens / Req</label>
      <input id="calc-out" class="input mono" type="number" min="0" value="500">
    </div>
  </div>
  <div class="calc-results">
    <div class="result-box">
      <div class="result-title">Estimated Daily Cost</div>
      <div class="result-num" id="res-daily">`$0.00</div>
    </div>
    <div class="result-box">
      <div class="result-title">Estimated Monthly Cost</div>
      <div class="result-num" id="res-monthly">`$0.00</div>
    </div>
    <div class="result-box">
      <div class="result-title">Estimated Annual Cost</div>
      <div class="result-num" id="res-annual">`$0.00</div>
    </div>
    <div class="result-box highlight">
      <div class="result-title">Switch Savings</div>
      <div class="result-num" id="res-savings">`$0.00</div>
      <div class="stat-sub" id="res-savings-sub">Compare two models above</div>
    </div>
  </div>
</section>
"@
}

# Build Comparison Pairs (Curated Flagships + Auto-Selected Popular Pairs)
$ModelById = @{}
foreach ($m in $Models) { $ModelById[$m.id] = $m }

$DesiredPairs = @(
    @("openai/gpt-4o", "anthropic/claude-sonnet-4"),
    @("openai/gpt-4o-mini", "google/gemini-2.5-flash"),
    @("openai/gpt-4.1", "anthropic/claude-sonnet-4"),
    @("openai/gpt-4.1-mini", "deepseek/deepseek-chat-v3-0324"),
    @("openai/o3-mini", "deepseek/deepseek-r1"),
    @("anthropic/claude-3.7-sonnet", "google/gemini-2.5-pro"),
    @("anthropic/claude-3.5-haiku", "openai/gpt-4o-mini"),
    @("google/gemini-2.5-pro", "openai/gpt-4.1"),
    @("deepseek/deepseek-r1", "anthropic/claude-3.7-sonnet"),
    @("meta-llama/llama-4-maverick", "openai/gpt-4o-mini"),
    @("qwen/qwen3-235b-a22b", "deepseek/deepseek-chat-v3-0324"),
    @("x-ai/grok-3-beta", "anthropic/claude-sonnet-4")
)

$ComparePairs = New-Object System.Collections.Generic.List[object]
$SeenPairs = @{}
foreach ($pair in $DesiredPairs) {
    if ($ModelById.ContainsKey($pair[0]) -and $ModelById.ContainsKey($pair[1])) {
        $a = $ModelById[$pair[0]]
        $b = $ModelById[$pair[1]]
        $key = "$($a.slug)--$($b.slug)"
        if (-not $SeenPairs.ContainsKey($key)) {
            $SeenPairs[$key] = $true
            $ComparePairs.Add([PSCustomObject]@{ a = $a; b = $b; slug = "$($a.slug)-vs-$($b.slug)" })
        }
    }
}

# Auto-fill additional cross-provider pairs up to maxComparePairs
$TopPaid = @($PaidModels | Sort-Object -Property @{Expression="created";Descending=$true} | Select-Object -First 12)
for ($i = 0; $i -lt $TopPaid.Count; $i++) {
    for ($j = $i + 1; $j -lt $TopPaid.Count; $j++) {
        if ($ComparePairs.Count -ge [int]$Config.maxComparePairs) { break }
        $a = $TopPaid[$i]
        $b = $TopPaid[$j]
        if ($a.provider -eq $b.provider) { continue }
        $key = "$($a.slug)--$($b.slug)"
        $rev = "$($b.slug)--$($a.slug)"
        if (-not $SeenPairs.ContainsKey($key) -and -not $SeenPairs.ContainsKey($rev)) {
            $SeenPairs[$key] = $true
            $ComparePairs.Add([PSCustomObject]@{ a = $a; b = $b; slug = "$($a.slug)-vs-$($b.slug)" })
        }
    }
    if ($ComparePairs.Count -ge [int]$Config.maxComparePairs) { break }
}

# 4. Generate HOMEPAGE (docs/index.html)
$ProviderOptions = New-Object System.Text.StringBuilder
[void]$ProviderOptions.Append('<option value="all">All Providers (' + $ProviderNames.Count + ')</option>')
foreach ($p in $ProviderNames) {
    [void]$ProviderOptions.Append('<option value="' + (Html-Escape $p) + '">' + (Html-Escape $p) + ' (' + $ProvidersMap[$p].Count + ')</option>')
}

$ProviderCards = New-Object System.Text.StringBuilder
foreach ($p in $ProviderNames) {
    $pModels = @($ProvidersMap[$p] | Sort-Object blended_per_m)
    $pSlug = Make-Slug $p
    $pCheapest = Format-PerM $pModels[0].blended_per_m
    [void]$ProviderCards.Append('<a class="link-card" href="providers/' + $pSlug + '/index.html"><h3>' + (Html-Escape $p) + '</h3><p>' + $pModels.Count + ' models &middot; Starts at ' + $pCheapest + '/1M</p></a>')
}

$CompareCards = New-Object System.Text.StringBuilder
foreach ($cp in ($ComparePairs | Select-Object -First 12)) {
    [void]$CompareCards.Append('<a class="link-card" href="compare/' + $cp.slug + '/index.html"><h3>' + (Html-Escape $cp.a.name) + ' vs ' + (Html-Escape $cp.b.name) + '</h3><p>' + (Format-PerM $cp.a.blended_per_m) + ' vs ' + (Format-PerM $cp.b.blended_per_m) + ' blended / 1M</p></a>')
}

$ChangelogHtml = New-Object System.Text.StringBuilder
foreach ($ev in ($Changelog | Select-Object -First 8)) {
    $badgeClass = if ($ev.type -eq "price_drop") { "pill pill-free" } else { "pill pill-vision" }
    $badgeText = if ($ev.type -eq "price_drop") { "PRICE DROP" } else { "NEW" }
    [void]$ChangelogHtml.Append('<li class="changelog-item"><div><span class="' + $badgeClass + '">' + $badgeText + '</span> <strong>' + (Html-Escape $ev.model_name) + '</strong> &mdash; ' + (Html-Escape $ev.summary) + '</div><span class="mono muted">' + (Html-Escape $ev.date) + '</span></li>')
}

$HomeBody = @"
<section class="hero">
  <div class="hero-badge">&#9679; Auto-Synced Every 12 Hours &middot; $UpdatedHuman</div>
  <h1>Live AI &amp; LLM API Pricing Index</h1>
  <p>Compare exact input and output costs per 1M tokens across $($Models.Count) models from $($ProviderNames.Count) providers. Instantly calculate monthly bills and discover free API tiers.</p>
</section>

<section class="stats-grid">
  <div class="stat-card">
    <div class="stat-label">Models Tracked</div>
    <div class="stat-value">$($Models.Count)</div>
    <div class="stat-sub">Across $($ProviderNames.Count) AI providers</div>
  </div>
  <div class="stat-card">
    <div class="stat-label">Free API Models</div>
    <div class="stat-value" style="color:var(--green);">$($FreeModels.Count)</div>
    <div class="stat-sub"><a href="free-models/index.html">Browse free endpoints &rarr;</a></div>
  </div>
  <div class="stat-card">
    <div class="stat-label">Lowest Paid Model</div>
    <div class="stat-value">$(Format-PerM $CheapestPaid.blended_per_m)</div>
    <div class="stat-sub">$(Html-Escape $CheapestPaid.name)</div>
  </div>
  <div class="stat-card">
    <div class="stat-label">Largest Context</div>
    <div class="stat-value">$(Format-Context $MaxContextModel.context_length)</div>
    <div class="stat-sub">$(Html-Escape $MaxContextModel.name)</div>
  </div>
</section>

$(Get-SponsorBannerHtml)
$(Get-AdSlotHtml $Config.monetization.adsenseSlotTop)

<section class="panel">
  <div class="panel-header">
    <div>
      <h2>Live Model Pricing Table</h2>
      <p class="muted">Prices shown in USD per 1,000,000 tokens. Blended = 75% input / 25% output.</p>
    </div>
    <span class="mono muted" id="visible-count">$($Models.Count) models</span>
  </div>

  <div class="controls-bar">
    <input id="search-input" class="input" type="search" placeholder="Search GPT-4o, Claude, DeepSeek, Gemini, Llama...">
    <select id="provider-filter" class="select">$($ProviderOptions.ToString())</select>
    <select id="sort-select" class="select">
      <option value="blended_asc">Cheapest First (Blended)</option>
      <option value="input_asc">Cheapest Input Cost</option>
      <option value="output_asc">Cheapest Output Cost</option>
      <option value="context_desc">Largest Context Window</option>
      <option value="newest">Newest Released</option>
      <option value="blended_desc">Most Expensive First</option>
    </select>
    <button id="filter-free" class="toggle-chip" type="button">Free Only</button>
    <button id="filter-vision" class="toggle-chip" type="button">Vision</button>
  </div>

  <div class="table-wrap">
    <table>
      <thead>
        <tr>
          <th>Model</th>
          <th>Provider</th>
          <th>Input / 1M</th>
          <th>Output / 1M</th>
          <th>Blended / 1M</th>
          <th>Context</th>
        </tr>
      </thead>
      <tbody id="models-tbody"></tbody>
    </table>
  </div>
  <div id="table-footer" class="table-footer"></div>
</section>

$(Get-AffiliateCardsHtml)
$(Get-CalculatorWidgetHtml $false)
$(Get-AdSlotHtml $Config.monetization.adsenseSlotMid)

<section class="panel">
  <div class="panel-header">
    <h2>Curated API Rankings &amp; Guides</h2>
    <span class="muted">Auto-updated high-intent pricing leaderboards</span>
  </div>
  <div class="card-grid">
    <a class="link-card" href="free-models/index.html"><h3>Best Free LLM APIs</h3><p>$($FreeModels.Count) zero-cost hosted models ranked by context</p></a>
    <a class="link-card" href="cheapest-vision-models/index.html"><h3>Cheapest Vision APIs</h3><p>Lowest-cost multimodal image + text models</p></a>
    <a class="link-card" href="cheapest-coding-models/index.html"><h3>Cheapest Coding LLMs</h3><p>Best value APIs for code generation &amp; agents</p></a>
    <a class="link-card" href="cheapest-reasoning-models/index.html"><h3>Cheapest Reasoning APIs</h3><p>Thinking &amp; chain-of-thought models ranked by price</p></a>
    <a class="link-card" href="longest-context-models/index.html"><h3>Largest Context Models</h3><p>200K to 2M+ token context windows for RAG &amp; docs</p></a>
    <a class="link-card" href="calculator/index.html"><h3>Monthly Cost Calculator</h3><p>Estimate API bills &amp; export full CSV comparisons</p></a>
  </div>
</section>

<section class="panel">
  <div class="panel-header">
    <h2>Popular Head-to-Head Price Comparisons</h2>
    <span class="muted">Exact token cost &amp; savings breakdowns</span>
  </div>
  <div class="card-grid">$($CompareCards.ToString())</div>
</section>

<section class="panel">
  <div class="panel-header">
    <h2>Browse by AI Provider</h2>
    <span class="muted">$($ProviderNames.Count) providers tracked</span>
  </div>
  <div class="card-grid scroll-grid">$($ProviderCards.ToString())</div>
</section>

<section class="panel">
  <div class="panel-header">
    <h2>Latest Model Launches &amp; Price Drops</h2>
    <a class="muted" href="feed.xml">Subscribe via RSS &rarr;</a>
  </div>
  <ul class="changelog-list">$($ChangelogHtml.ToString())</ul>
</section>
"@

$HomeJsonLd = (@{
    "@context" = "https://schema.org"
    "@type" = "WebSite"
    name = $Config.siteName
    url = $BaseUrl + "/"
    description = $Config.description
} | ConvertTo-Json -Compress)

Write-Utf8 (Join-Path $OutDir "index.html") (Render-Page -Title "$($Config.siteName) - $($Config.tagline)" -Description $Config.description -RelPath "" -RootPrefix "./" -ActiveNav "home" -BodyHtml $HomeBody -JsonLd $HomeJsonLd -IncludeModelsData $true)

# 5. Generate DEDICATED CALCULATOR PAGE (docs/calculator/index.html)
$CalcMatrixRows = New-Object System.Text.StringBuilder
foreach ($m in ($ModelsByBlended | Select-Object -First 25)) {
    # 1,000 req/day * 30 days = 30,000 req/mo * (1500 in + 500 out) = 45M in + 15M out
    $moCost = (45.0 * $m.prompt_per_m) + (15.0 * $m.completion_per_m)
    [void]$CalcMatrixRows.Append('<tr><td class="model-cell"><a class="model-name" href="../models/' + $m.slug + '/index.html">' + (Html-Escape $m.name) + '</a></td><td class="mono">' + (Format-PerM $m.prompt_per_m) + '</td><td class="mono">' + (Format-PerM $m.completion_per_m) + '</td><td class="mono">' + (Format-Usd $moCost) + '</td><td class="mono">' + (Format-Usd ($moCost * 12)) + '</td></tr>')
}

$CalcBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../index.html">Home</a> / Cost Calculator</div>
  <h1>LLM API Token Cost Calculator</h1>
  <p>Model your exact monthly and annual AI bill across $($Models.Count) live models, compare switching savings, and export a full CSV report.</p>
</section>

$(Get-CalculatorWidgetHtml $true)
$(Get-SponsorBannerHtml)

<section class="panel">
  <div class="panel-header">
    <div>
      <h2>Sample Workload Benchmark (1,000 req/day)</h2>
      <p class="muted">Assumes 1,500 input tokens and 500 output tokens per request (45M input + 15M output tokens/month).</p>
    </div>
  </div>
  <div class="table-wrap">
    <table>
      <thead>
        <tr>
          <th>Model</th>
          <th>Input / 1M</th>
          <th>Output / 1M</th>
          <th>Est. Monthly</th>
          <th>Est. Annual</th>
        </tr>
      </thead>
      <tbody>$($CalcMatrixRows.ToString())</tbody>
    </table>
  </div>
</section>

$(Get-AffiliateCardsHtml)
"@

Write-Utf8 (Join-Path (Join-Path $OutDir "calculator") "index.html") (Render-Page -Title "LLM API Cost Calculator ($TodayStr) - $($Config.siteName)" -Description "Free interactive AI API token cost calculator. Compare monthly and annual spend across OpenAI, Anthropic, Gemini, DeepSeek, and Llama." -RelPath "calculator/" -RootPrefix "../" -ActiveNav "calc" -BodyHtml $CalcBody -IncludeModelsData $true)

# 6. Generate FREE MODELS DIRECTORY (docs/free-models/index.html)
$FreeRows = New-Object System.Text.StringBuilder
foreach ($m in $FreeModels) {
    $vPill = if ($m.has_vision) { '<span class="pill pill-vision">Vision</span>' } else { '<span class="muted">Text</span>' }
    [void]$FreeRows.Append('<tr><td class="model-cell"><a class="model-name" href="../models/' + $m.slug + '/index.html">' + (Html-Escape $m.name) + '</a><span class="model-id">' + (Html-Escape $m.id) + '</span></td><td><a class="pill pill-provider" href="../providers/' + $m.provider_slug + '/index.html">' + (Html-Escape $m.provider) + '</a></td><td class="mono" style="color:var(--green);">FREE ($0.00)</td><td class="mono">' + (Format-Context $m.context_length) + '</td><td>' + $vPill + '</td></tr>')
}

$FreeBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../index.html">Home</a> / Free LLM APIs</div>
  <div class="hero-badge">&#9679; $($FreeModels.Count) Free Endpoints Tracked</div>
  <h1>Best Free LLM APIs ($($NowUtc.Year))</h1>
  <p>Auto-updated directory of zero-cost hosted LLM API endpoints ranked by context window. Ideal for side projects, prototyping, and free automation pipelines.</p>
</section>

$(Get-SponsorBannerHtml)

<section class="panel">
  <div class="panel-header">
    <h2>All Free-Tier Models</h2>
    <span class="muted">Sorted by largest context window</span>
  </div>
  <div class="table-wrap">
    <table>
      <thead>
        <tr>
          <th>Model</th>
          <th>Provider</th>
          <th>API Cost</th>
          <th>Context Window</th>
          <th>Capabilities</th>
        </tr>
      </thead>
      <tbody>$($FreeRows.ToString())</tbody>
    </table>
  </div>
</section>

$(Get-AffiliateCardsHtml)
"@

Write-Utf8 (Join-Path (Join-Path $OutDir "free-models") "index.html") (Render-Page -Title "Best Free LLM APIs ($($NowUtc.Year)) - $($FreeModels.Count) Zero-Cost Models | $($Config.siteName)" -Description "Compare $($FreeModels.Count) free LLM API models including Gemini, DeepSeek R1, Llama, Mistral, and Qwen. Auto-updated every 12 hours." -RelPath "free-models/" -RootPrefix "../" -ActiveNav "free" -BodyHtml $FreeBody)

# 6b. Generate HIGH-INTENT CATEGORY LEADERBOARD PAGES
function Build-CategoryPage {
    param(
        [string]$Slug,
        [string]$Breadcrumb,
        [string]$Title,
        [string]$H1,
        [string]$Intro,
        [string]$SortNote,
        $Items
    )
    $catRows = New-Object System.Text.StringBuilder
    foreach ($cm in ($Items | Select-Object -First 80)) {
        $badges = ""
        if ($cm.is_free) { $badges += ' <span class="pill pill-free">FREE</span>' }
        if ($cm.has_vision) { $badges += ' <span class="pill pill-vision">Vision</span>' }
        [void]$catRows.Append('<tr><td class="model-cell"><a class="model-name" href="../models/' + $cm.slug + '/index.html">' + (Html-Escape $cm.name) + $badges + '</a><span class="model-id">' + (Html-Escape $cm.id) + '</span></td><td><a class="pill pill-provider" href="../providers/' + $cm.provider_slug + '/index.html">' + (Html-Escape $cm.provider) + '</a></td><td class="mono">' + (Format-PerM $cm.prompt_per_m) + '</td><td class="mono">' + (Format-PerM $cm.completion_per_m) + '</td><td class="mono">' + (Format-PerM $cm.blended_per_m) + '</td><td class="mono">' + (Format-Context $cm.context_length) + '</td></tr>')
    }
    $catBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../index.html">Home</a> / $(Html-Escape $Breadcrumb)</div>
  <div class="hero-badge">&#9679; $($Items.Count) Matching Models &middot; Updated $UpdatedHuman</div>
  <h1>$(Html-Escape $H1)</h1>
  <p>$(Html-Escape $Intro)</p>
</section>

$(Get-SponsorBannerHtml)

<section class="panel">
  <div class="panel-header">
    <h2>Live Ranked Table</h2>
    <span class="muted">$(Html-Escape $SortNote)</span>
  </div>
  <div class="table-wrap">
    <table>
      <thead>
        <tr>
          <th>Model</th>
          <th>Provider</th>
          <th>Input / 1M</th>
          <th>Output / 1M</th>
          <th>Blended / 1M</th>
          <th>Context</th>
        </tr>
      </thead>
      <tbody>$($catRows.ToString())</tbody>
    </table>
  </div>
</section>

$(Get-AffiliateCardsHtml)
"@
    Write-Utf8 (Join-Path (Join-Path $OutDir $Slug) "index.html") (Render-Page -Title "$Title | $($Config.siteName)" -Description $Intro -RelPath "$Slug/" -RootPrefix "../" -ActiveNav "" -BodyHtml $catBody)
}

$VisionModels = @($Models | Where-Object { $_.has_vision } | Sort-Object blended_per_m, name)
$CodingModels = @($Models | Where-Object { ($_.id + " " + $_.name + " " + $_.description) -match "(?i)(coder|codestral|code|claude|deepseek|gpt-4\.1|gpt-5|qwen3|devstral|o3|o4)" } | Sort-Object blended_per_m, name)
$ReasoningModels = @($Models | Where-Object { ($_.id + " " + $_.name + " " + $_.description) -match "(?i)(reason|thinking|deepseek-r1|qwq|\bo1\b|\bo3\b|\bo4\b|grok|gemini-2\.5|claude-3\.7|claude-sonnet-4|claude-opus)" } | Sort-Object blended_per_m, name)
$LongContextModels = @($Models | Where-Object { $_.context_length -ge 200000 } | Sort-Object -Property @{Expression="context_length";Descending=$true}, blended_per_m)

Build-CategoryPage -Slug "cheapest-vision-models" -Breadcrumb "Cheapest Vision APIs" -Title "Cheapest Vision & Multimodal LLM APIs ($($NowUtc.Year))" -H1 "Cheapest Vision & Multimodal LLM APIs ($($NowUtc.Year))" -Intro "Live ranking of the lowest-cost AI APIs that accept image and multimodal inputs, sorted by blended USD per 1M tokens." -SortNote "Sorted cheapest first (blended / 1M)" -Items $VisionModels
Build-CategoryPage -Slug "cheapest-coding-models" -Breadcrumb "Cheapest Coding LLMs" -Title "Cheapest Coding LLM APIs ($($NowUtc.Year))" -H1 "Cheapest Coding LLM APIs ($($NowUtc.Year))" -Intro "Compare API pricing across top coding, agentic engineering, and code-completion models — auto-updated every 12 hours." -SortNote "Sorted cheapest first (blended / 1M)" -Items $CodingModels
Build-CategoryPage -Slug "cheapest-reasoning-models" -Breadcrumb "Cheapest Reasoning APIs" -Title "Cheapest Reasoning & Thinking LLM APIs ($($NowUtc.Year))" -H1 "Cheapest Reasoning & Thinking LLM APIs ($($NowUtc.Year))" -Intro "Live token pricing for chain-of-thought reasoning models including DeepSeek R1, OpenAI o3/o4, Gemini 2.5, Claude, and QwQ." -SortNote "Sorted cheapest first (blended / 1M)" -Items $ReasoningModels
Build-CategoryPage -Slug "longest-context-models" -Breadcrumb "Largest Context Models" -Title "Largest Context Window LLM APIs ($($NowUtc.Year))" -H1 "Largest Context Window LLM APIs (200K - 2M+)" -Intro "Compare long-context AI models supporting 200K to 2M+ tokens for codebase indexing, PDF analysis, and RAG pipelines." -SortNote "Sorted by largest context window" -Items $LongContextModels

# 7. Generate PROVIDER HUB PAGES (docs/providers/<provider>/index.html)
foreach ($p in $ProviderNames) {
    $pSlug = Make-Slug $p
    $pModels = @($ProvidersMap[$p] | Sort-Object blended_per_m, name)
    $pRows = New-Object System.Text.StringBuilder
    foreach ($m in $pModels) {
        $freeBadge = if ($m.is_free) { ' <span class="pill pill-free">FREE</span>' } else { "" }
        [void]$pRows.Append('<tr><td class="model-cell"><a class="model-name" href="../../models/' + $m.slug + '/index.html">' + (Html-Escape $m.name) + $freeBadge + '</a><span class="model-id">' + (Html-Escape $m.id) + '</span></td><td class="mono">' + (Format-PerM $m.prompt_per_m) + '</td><td class="mono">' + (Format-PerM $m.completion_per_m) + '</td><td class="mono">' + (Format-PerM $m.blended_per_m) + '</td><td class="mono">' + (Format-Context $m.context_length) + '</td></tr>')
    }

    $pBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../../index.html">Home</a> / Providers / $(Html-Escape $p)</div>
  <h1>$(Html-Escape $p) API Pricing &amp; Models</h1>
  <p>Live token pricing for all $($pModels.Count) tracked $(Html-Escape $p) models. Updated $UpdatedHuman.</p>
</section>

<section class="panel">
  <div class="table-wrap">
    <table>
      <thead>
        <tr>
          <th>Model</th>
          <th>Input / 1M</th>
          <th>Output / 1M</th>
          <th>Blended / 1M</th>
          <th>Context</th>
        </tr>
      </thead>
      <tbody>$($pRows.ToString())</tbody>
    </table>
  </div>
</section>

$(Get-SponsorBannerHtml)
"@

    $pOut = Join-Path (Join-Path (Join-Path $OutDir "providers") $pSlug) "index.html"
    Write-Utf8 $pOut (Render-Page -Title "$p API Pricing & Token Costs ($($NowUtc.Year)) - $($Config.siteName)" -Description "Compare API pricing per 1M tokens across $($pModels.Count) $p models, context windows, and monthly cost estimates." -RelPath "providers/$pSlug/" -RootPrefix "../../" -ActiveNav "" -BodyHtml $pBody)
}

# 8. Generate INDIVIDUAL MODEL PAGES (docs/models/<slug>/index.html)
$ModelsForPages = @($ModelsByBlended | Select-Object -First ([int]$Config.maxModelPages))
foreach ($m in $ModelsForPages) {
    $cost100kIn = Format-Usd ($m.prompt_per_m * 0.1)
    $cost100kOut = Format-Usd ($m.completion_per_m * 0.1)
    $cost10mIn = Format-Usd ($m.prompt_per_m * 10.0)
    $cost10mOut = Format-Usd ($m.completion_per_m * 10.0)

    # Cheaper alternatives
    $alts = @($ModelsByBlended | Where-Object { $_.id -ne $m.id -and $_.blended_per_m -le $m.blended_per_m } | Select-Object -First 6)
    if ($alts.Count -lt 3) {
        $alts = @($ModelsByBlended | Where-Object { $_.id -ne $m.id } | Select-Object -First 6)
    }
    $altCards = New-Object System.Text.StringBuilder
    foreach ($alt in $alts) {
        [void]$altCards.Append('<a class="link-card" href="../' + $alt.slug + '/index.html"><h3>' + (Html-Escape $alt.name) + '</h3><p>' + (Format-PerM $alt.prompt_per_m) + ' in / ' + (Format-PerM $alt.completion_per_m) + ' out &middot; ' + (Format-Context $alt.context_length) + ' ctx</p></a>')
    }

    $mBadges = ""
    if ($m.is_free) { $mBadges += '<span class="pill pill-free">FREE TIER</span> ' }
    if ($m.has_vision) { $mBadges += '<span class="pill pill-vision">MULTIMODAL VISION</span> ' }

    $faq1Q = "How much does $($m.name) cost per 1M tokens?"
    $faq1A = if ($m.is_free) { "$($m.name) is currently available on a free API tier (`$0.00 per 1M input and output tokens)." } else { "$($m.name) costs $(Format-PerM $m.prompt_per_m) per 1M input tokens and $(Format-PerM $m.completion_per_m) per 1M output tokens (blended rate: $(Format-PerM $m.blended_per_m) per 1M)." }
    $faq2Q = "What is the context window of $($m.name)?"
    $faq2A = "$($m.name) supports a maximum context window of $(Format-Context $m.context_length) tokens ($($m.context_length) tokens) with modality $($m.modality)."
    $faq3Q = "How much does $($m.name) cost for 1,000 requests per day?"
    $sampleMo = Format-Usd ((45.0 * $m.prompt_per_m) + (15.0 * $m.completion_per_m))
    $faq3A = "At 1,000 requests/day averaging 1,500 input tokens and 500 output tokens each, $($m.name) costs approximately $sampleMo per month."

    $mBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../../index.html">Home</a> / <a href="../../providers/$($m.provider_slug)/index.html">$(Html-Escape $m.provider)</a> / $(Html-Escape $m.name)</div>
  <div style="margin-bottom:10px;">$mBadges</div>
  <h1>$(Html-Escape $m.name) API Pricing</h1>
  <p>$(Html-Escape $m.description)</p>
</section>

<section class="stats-grid">
  <div class="stat-card">
    <div class="stat-label">Input Price / 1M</div>
    <div class="stat-value">$(Format-PerM $m.prompt_per_m)</div>
    <div class="stat-sub">Model ID: $(Html-Escape $m.id)</div>
  </div>
  <div class="stat-card">
    <div class="stat-label">Output Price / 1M</div>
    <div class="stat-value">$(Format-PerM $m.completion_per_m)</div>
    <div class="stat-sub">Blended: $(Format-PerM $m.blended_per_m) / 1M</div>
  </div>
  <div class="stat-card">
    <div class="stat-label">Context Window</div>
    <div class="stat-value">$(Format-Context $m.context_length)</div>
    <div class="stat-sub">Modality: $(Html-Escape $m.modality)</div>
  </div>
</section>

<section class="panel" id="single-model-calc" data-in="$($m.prompt_per_m)" data-out="$($m.completion_per_m)">
  <div class="panel-header">
    <div>
      <h2>Estimate Monthly Cost for $(Html-Escape $m.name)</h2>
      <p class="muted">Adjust your expected daily volume below.</p>
    </div>
    <a class="btn btn-ghost" href="../../calculator/index.html">Compare With Other Models &rarr;</a>
  </div>
  <div class="calc-grid">
    <div class="field">
      <label for="sm-req">Requests / Day</label>
      <input id="sm-req" class="input mono" type="number" min="1" value="1000">
    </div>
    <div class="field">
      <label for="sm-in">Avg Input Tokens</label>
      <input id="sm-in" class="input mono" type="number" min="0" value="1500">
    </div>
    <div class="field">
      <label for="sm-out">Avg Output Tokens</label>
      <input id="sm-out" class="input mono" type="number" min="0" value="500">
    </div>
  </div>
  <div class="calc-results">
    <div class="result-box highlight">
      <div class="result-title">Estimated Monthly Bill</div>
      <div class="result-num" id="sm-monthly">`$0.00</div>
    </div>
    <div class="result-box">
      <div class="result-title">Estimated Annual Bill</div>
      <div class="result-num" id="sm-annual">`$0.00</div>
    </div>
  </div>
</section>

<section class="panel">
  <div class="panel-header"><h2>Quick Token Cost Reference</h2></div>
  <div class="table-wrap">
    <table>
      <thead><tr><th>Volume</th><th>Input Cost</th><th>Output Cost</th></tr></thead>
      <tbody>
        <tr><td>100,000 tokens (~75K words)</td><td class="mono">$cost100kIn</td><td class="mono">$cost100kOut</td></tr>
        <tr><td>1,000,000 tokens</td><td class="mono">$(Format-PerM $m.prompt_per_m)</td><td class="mono">$(Format-PerM $m.completion_per_m)</td></tr>
        <tr><td>10,000,000 tokens</td><td class="mono">$cost10mIn</td><td class="mono">$cost10mOut</td></tr>
      </tbody>
    </table>
  </div>
</section>

$(Get-SponsorBannerHtml)

<section class="panel">
  <div class="panel-header"><h2>Frequently Asked Questions</h2></div>
  <div class="faq-list">
    <details class="faq-item" open><summary>$(Html-Escape $faq1Q)</summary><p>$(Html-Escape $faq1A)</p></details>
    <details class="faq-item"><summary>$(Html-Escape $faq2Q)</summary><p>$(Html-Escape $faq2A)</p></details>
    <details class="faq-item"><summary>$(Html-Escape $faq3Q)</summary><p>$(Html-Escape $faq3A)</p></details>
  </div>
</section>

<section class="panel">
  <div class="panel-header"><h2>Cheaper &amp; Alternative Models</h2></div>
  <div class="card-grid">$($altCards.ToString())</div>
</section>
"@

    $mJsonLd = (@{
        "@context" = "https://schema.org"
        "@graph" = @(
            @{
                "@type" = "SoftwareApplication"
                name = $m.name
                applicationCategory = "DeveloperApplication"
                description = $m.description
                offers = @{
                    "@type" = "Offer"
                    price = $m.prompt_per_m
                    priceCurrency = "USD"
                }
            },
            @{
                "@type" = "FAQPage"
                mainEntity = @(
                    @{ "@type" = "Question"; name = $faq1Q; acceptedAnswer = @{ "@type" = "Answer"; text = $faq1A } },
                    @{ "@type" = "Question"; name = $faq2Q; acceptedAnswer = @{ "@type" = "Answer"; text = $faq2A } },
                    @{ "@type" = "Question"; name = $faq3Q; acceptedAnswer = @{ "@type" = "Answer"; text = $faq3A } }
                )
            }
        )
    } | ConvertTo-Json -Depth 6 -Compress)

    $mOut = Join-Path (Join-Path (Join-Path $OutDir "models") $m.slug) "index.html"
    Write-Utf8 $mOut (Render-Page -Title "$($m.name) API Pricing & Cost Calculator - $($Config.siteName)" -Description "$($m.name) costs $(Format-PerM $m.prompt_per_m) per 1M input tokens and $(Format-PerM $m.completion_per_m) per 1M output tokens with a $(Format-Context $m.context_length) context window." -RelPath "models/$($m.slug)/" -RootPrefix "../../" -ActiveNav "" -BodyHtml $mBody -JsonLd $mJsonLd)
}

# 9. Generate HEAD-TO-HEAD COMPARISON PAGES (docs/compare/<a-vs-b>/index.html)
foreach ($cp in $ComparePairs) {
    $a = $cp.a
    $b = $cp.b
    $moA = (45.0 * $a.prompt_per_m) + (15.0 * $a.completion_per_m)
    $moB = (45.0 * $b.prompt_per_m) + (15.0 * $b.completion_per_m)

    $winnerMsg = "Both models have identical blended token pricing."
    if ($a.blended_per_m -lt $b.blended_per_m -and $b.blended_per_m -gt 0) {
        $pct = [math]::Round((($b.blended_per_m - $a.blended_per_m) / $b.blended_per_m) * 100)
        $winnerMsg = "$($a.name) is $pct% cheaper on blended token cost than $($b.name) (saving $(Format-Usd ($moB - $moA))/month at 1,000 req/day)."
    } elseif ($b.blended_per_m -lt $a.blended_per_m -and $a.blended_per_m -gt 0) {
        $pct = [math]::Round((($a.blended_per_m - $b.blended_per_m) / $a.blended_per_m) * 100)
        $winnerMsg = "$($b.name) is $pct% cheaper on blended token cost than $($a.name) (saving $(Format-Usd ($moA - $moB))/month at 1,000 req/day)."
    }

    $cBody = @"
<section class="hero">
  <div class="breadcrumbs"><a href="../../index.html">Home</a> / Compare / $(Html-Escape $a.name) vs $(Html-Escape $b.name)</div>
  <h1>$(Html-Escape $a.name) vs $(Html-Escape $b.name)</h1>
  <p>Side-by-side API pricing, context window, and monthly cost comparison updated $UpdatedHuman.</p>
</section>

<div class="winner-banner">$(Html-Escape $winnerMsg)</div>

<section class="vs-grid">
  <div class="panel" style="margin-bottom:0;">
    <h2><a href="../../models/$($a.slug)/index.html">$(Html-Escape $a.name)</a></h2>
    <p class="muted" style="margin:6px 0 14px;">$(Html-Escape $a.description)</p>
    <div class="stat-label">Input / Output per 1M</div>
    <div class="stat-value">$(Format-PerM $a.prompt_per_m) / $(Format-PerM $a.completion_per_m)</div>
    <div class="stat-sub">Context: $(Format-Context $a.context_length) &middot; Est. 1K req/day: $(Format-Usd $moA)/mo</div>
  </div>
  <div class="panel" style="margin-bottom:0;">
    <h2><a href="../../models/$($b.slug)/index.html">$(Html-Escape $b.name)</a></h2>
    <p class="muted" style="margin:6px 0 14px;">$(Html-Escape $b.description)</p>
    <div class="stat-label">Input / Output per 1M</div>
    <div class="stat-value">$(Format-PerM $b.prompt_per_m) / $(Format-PerM $b.completion_per_m)</div>
    <div class="stat-sub">Context: $(Format-Context $b.context_length) &middot; Est. 1K req/day: $(Format-Usd $moB)/mo</div>
  </div>
</section>

<section class="panel">
  <div class="panel-header"><h2>Detailed Pricing Breakdown</h2></div>
  <div class="table-wrap">
    <table>
      <thead><tr><th>Metric</th><th>$(Html-Escape $a.name)</th><th>$(Html-Escape $b.name)</th></tr></thead>
      <tbody>
        <tr><td>Input Cost (per 1M tokens)</td><td class="mono">$(Format-PerM $a.prompt_per_m)</td><td class="mono">$(Format-PerM $b.prompt_per_m)</td></tr>
        <tr><td>Output Cost (per 1M tokens)</td><td class="mono">$(Format-PerM $a.completion_per_m)</td><td class="mono">$(Format-PerM $b.completion_per_m)</td></tr>
        <tr><td>Blended Cost (75/25 split)</td><td class="mono">$(Format-PerM $a.blended_per_m)</td><td class="mono">$(Format-PerM $b.blended_per_m)</td></tr>
        <tr><td>Context Window</td><td class="mono">$(Format-Context $a.context_length)</td><td class="mono">$(Format-Context $b.context_length)</td></tr>
        <tr><td>Modality</td><td>$(Html-Escape $a.modality)</td><td>$(Html-Escape $b.modality)</td></tr>
        <tr><td>Est. Monthly Bill (1K req/day)</td><td class="mono">$(Format-Usd $moA)</td><td class="mono">$(Format-Usd $moB)</td></tr>
      </tbody>
    </table>
  </div>
</section>

$(Get-SponsorBannerHtml)
$(Get-AffiliateCardsHtml)
"@

    $cOut = Join-Path (Join-Path (Join-Path $OutDir "compare") $cp.slug) "index.html"
    Write-Utf8 $cOut (Render-Page -Title "$($a.name) vs $($b.name) API Pricing ($($NowUtc.Year)) - $($Config.siteName)" -Description $winnerMsg -RelPath "compare/$($cp.slug)/" -RootPrefix "../../" -ActiveNav "" -BodyHtml $cBody)
}

# 10. Generate 404.html, robots.txt, sitemap.xml, and RSS feed.xml
$Body404 = @"
<section class="hero">
  <h1>Page Not Found (404)</h1>
  <p>That model or comparison page moved or does not exist. Jump back to the live pricing index.</p>
  <p style="margin-top:18px;"><a class="btn btn-primary" href="./index.html">Back to Pricing Index</a></p>
</section>
"@
Write-Utf8 (Join-Path $OutDir "404.html") (Render-Page -Title "404 Not Found - $($Config.siteName)" -Description "Page not found" -RelPath "404.html" -RootPrefix "./" -ActiveNav "" -BodyHtml $Body404)

# Remove 404 from sitemap
$FilteredUrls = @($SitemapUrls | Where-Object { -not $_.EndsWith("/404.html") } | Select-Object -Unique)

$SmSb = New-Object System.Text.StringBuilder
[void]$SmSb.AppendLine('<?xml version="1.0" encoding="UTF-8"?>')
[void]$SmSb.AppendLine('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">')
foreach ($u in $FilteredUrls) {
    [void]$SmSb.AppendLine("  <url><loc>$(Xml-Escape $u)</loc><lastmod>$TodayStr</lastmod><changefreq>daily</changefreq></url>")
}
[void]$SmSb.AppendLine('</urlset>')
Write-Utf8 (Join-Path $OutDir "sitemap.xml") $SmSb.ToString()

$RobotsTxt = @"
User-agent: *
Allow: /

Sitemap: $BaseUrl/sitemap.xml
"@
Write-Utf8 (Join-Path $OutDir "robots.txt") $RobotsTxt

$RssSb = New-Object System.Text.StringBuilder
[void]$RssSb.AppendLine('<?xml version="1.0" encoding="UTF-8"?>')
[void]$RssSb.AppendLine('<rss version="2.0"><channel>')
[void]$RssSb.AppendLine("  <title>$(Xml-Escape $Config.siteName) - AI Model Price Drops &amp; Launches</title>")
[void]$RssSb.AppendLine("  <link>$(Xml-Escape $BaseUrl)/</link>")
[void]$RssSb.AppendLine("  <description>$(Xml-Escape $Config.description)</description>")
[void]$RssSb.AppendLine("  <lastBuildDate>$($NowUtc.ToString('r'))</lastBuildDate>")

# Guaranteed 1-per-day rotating live snapshot (same daily GUID prevents duplicate posts across 12h runs)
$dow = [int]$NowUtc.DayOfWeek
$dailyThemes = @(
    @{ title = "Free LLM APIs Today ($TodayStr): $($FreeModels.Count) Zero-Cost Models Live"; link = "$BaseUrl/free-models/"; desc = "Explore $($FreeModels.Count) free hosted AI API endpoints ranked by context window — updated live on ApiPenny. #AI #LLM #FreeAPI" },
    @{ title = "Daily AI API Pricing Index ($TodayStr): $($Models.Count) Models Tracked"; link = "$BaseUrl/"; desc = "Cheapest paid model today: $($CheapestPaid.name) at $(Format-PerM $CheapestPaid.blended_per_m)/1M blended across $($ProviderNames.Count) providers. #AI #LLM" },
    @{ title = "Cheapest Coding LLM APIs ($TodayStr) — Live Price Ranking"; link = "$BaseUrl/cheapest-coding-models/"; desc = "Compare $($CodingModels.Count) coding and agentic LLM APIs ranked cheapest per 1M tokens. #Coding #AI #LLM" },
    @{ title = "How Much Is Your Monthly AI API Bill? ($TodayStr Calculator)"; link = "$BaseUrl/calculator/"; desc = "Compare monthly and annual token costs across $($Models.Count) live models and see exact switching savings. #AI #DevTools" },
    @{ title = "Cheapest Vision & Multimodal LLM APIs ($TodayStr)"; link = "$BaseUrl/cheapest-vision-models/"; desc = "Live ranking of $($VisionModels.Count) image + text multimodal APIs sorted by lowest cost per 1M tokens. #AI #VisionAI" },
    @{ title = "Largest Context Window LLMs ($TodayStr): Up to $(Format-Context $MaxContextModel.context_length) Tokens"; link = "$BaseUrl/longest-context-models/"; desc = "$($LongContextModels.Count) models with 200K to $(Format-Context $MaxContextModel.context_length) context windows for RAG and codebases. #AI #LLM" },
    @{ title = "Cheapest Reasoning & Thinking LLM APIs ($TodayStr)"; link = "$BaseUrl/cheapest-reasoning-models/"; desc = "Compare live token prices across $($ReasoningModels.Count) reasoning and chain-of-thought models. #AI #Reasoning" }
)
$todayPick = $dailyThemes[$dow]
[void]$RssSb.AppendLine("  <item>")
[void]$RssSb.AppendLine("    <title>$(Xml-Escape $todayPick.title)</title>")
[void]$RssSb.AppendLine("    <link>$(Xml-Escape $todayPick.link)</link>")
[void]$RssSb.AppendLine("    <guid isPermaLink=`"false`">daily-snapshot-$TodayStr</guid>")
[void]$RssSb.AppendLine("    <pubDate>$($NowUtc.ToString('r'))</pubDate>")
[void]$RssSb.AppendLine("    <description>$(Xml-Escape $todayPick.desc)</description>")
[void]$RssSb.AppendLine("  </item>")

foreach ($ev in ($Changelog | Select-Object -First 20)) {
    $itemSlug = Make-Slug ([string]$ev.model_id)
    $itemLink = "$BaseUrl/models/$itemSlug/"
    $itemTitle = if ($ev.type -eq "price_drop") { "Price Drop: $($ev.model_name)" } else { "New Model: $($ev.model_name)" }
    [void]$RssSb.AppendLine("  <item>")
    [void]$RssSb.AppendLine("    <title>$(Xml-Escape $itemTitle)</title>")
    [void]$RssSb.AppendLine("    <link>$(Xml-Escape $itemLink)</link>")
    [void]$RssSb.AppendLine("    <guid isPermaLink=`"false`">$(Xml-Escape ($ev.date + '-' + $ev.model_id + '-' + $ev.type))</guid>")
    [void]$RssSb.AppendLine("    <description>$(Xml-Escape $ev.summary)</description>")
    [void]$RssSb.AppendLine("  </item>")
}
[void]$RssSb.AppendLine('</channel></rss>')
Write-Utf8 (Join-Path $OutDir "feed.xml") $RssSb.ToString()

Write-Host "Build complete! Generated $($FilteredUrls.Count) pages into $OutDir"

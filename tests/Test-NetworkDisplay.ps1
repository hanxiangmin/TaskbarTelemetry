[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Executable,
    [Parameter(Mandatory = $true)][string]$OutputDirectory
)

# Focused, offline checks of the production assembly. Does not run the desktop
# entry point, diagnostic Probe, collectors, account calls, or notifications.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $Executable).Path)
$staticFlags = [Reflection.BindingFlags]'Static,NonPublic,Public'
$instanceFlags = [Reflection.BindingFlags]'Instance,NonPublic,Public'
$renderer = $assembly.GetType('TaskbarTelemetry.TaskbarRenderer', $true)
$rate = $renderer.GetMethod('Rate', $staticFlags)
$buildSlots = $renderer.GetMethod('BuildSlots', $staticFlags)
$draw = $renderer.GetMethod('Draw', $staticFlags)
$resetCountdown = $renderer.GetMethod('ResetCountdown', $staticFlags)
$script:assertions = 0

function Assert-Display([bool]$Passed, [string]$Message) {
    $script:assertions++
    if (-not $Passed) { throw $Message }
}
function New-Metric([string]$Name) {
    return [Activator]::CreateInstance($assembly.GetType('TaskbarTelemetry.' + $Name, $true), $true)
}
function Slot-Field($Slot, [string]$Name) {
    return $Slot.GetType().GetField($Name, $instanceFlags).GetValue($Slot)
}

$providerType = $assembly.GetType('TaskbarTelemetry.ProviderQuotaMetric', $true)
$providerConstructor = $providerType.GetConstructor([type[]]@([string], [string]))
$codexSource = $providerConstructor.Invoke([object[]]@('codex', 'Codex'))
$codexSource.HasConnected = $true
$geminiSource = $providerConstructor.Invoke([object[]]@('gemini', 'Gemini'))
$geminiSource.ShowWhenUnavailable = $true
$sourceListType = [Collections.Generic.List[object]].GetGenericTypeDefinition().MakeGenericType([type[]]@($providerType))
$sources = [Activator]::CreateInstance($sourceListType)
$sources.Add($codexSource)
$sources.Add($geminiSource)
$rotation = New-Metric 'QuotaRotation'
$selectQuota = $rotation.GetType().GetMethod('Select', $instanceFlags)
foreach ($step in @(
    @{ Seconds = 0; Provider = 'codex' }, @{ Seconds = 4.999; Provider = 'codex' },
    @{ Seconds = 5; Provider = 'gemini' }, @{ Seconds = 9.999; Provider = 'gemini' },
    @{ Seconds = 10; Provider = 'codex' }
)) {
    $selected = $selectQuota.Invoke($rotation, [object[]]@($sources, [TimeSpan]::FromSeconds($step.Seconds)))
    Assert-Display ($selected.ProviderId -eq $step.Provider) "Quota rotation mismatch at $($step.Seconds) seconds"
}
Assert-Display (-not $geminiSource.HasConnected -and $null -eq $geminiSource.RemainingPercent) 'Unavailable Gemini must keep its quota unknown'
$geminiSource.ShowWhenUnavailable = $false
$selected = $selectQuota.Invoke($rotation, [object[]]@($sources, [TimeSpan]::FromSeconds(15)))
Assert-Display ($selected.ProviderId -eq 'codex') 'Unavailable sources without explicit display should stay hidden'
$geminiCollector = New-Metric 'GeminiQuotaCollector'
$geminiSample = $geminiCollector.GetType().GetMethod('Collect', $instanceFlags).Invoke($geminiCollector, [object[]]@())
Assert-Display ($geminiSample.ProviderId -eq 'gemini' -and $null -eq $geminiSample.RemainingPercent) 'Gemini discovery must not manufacture quota readings'
$geminiCollector.Dispose()

$locator = $assembly.GetType('TaskbarTelemetry.CodexExecutableLocator', $true)
$isAlias = $locator.GetMethod('IsAppExecutionAliasDirectory', $staticFlags)
[string]$aliasDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\WindowsApps'
Assert-Display ($isAlias.Invoke($null, [object[]]@($aliasDirectory))) 'Windows execution aliases must stay excluded'
Assert-Display (-not $isAlias.Invoke($null, [object[]]@('C:\Program Files\WindowsApps\OpenAI.Codex_1.2.3.0_x64__example\app\resources'))) 'The packaged native CLI must not be excluded with GUI aliases'

if ($PSEdition -eq 'Desktop') {
    $antigravity = $assembly.GetType('TaskbarTelemetry.AntigravityQuotaSource', $true)
    $parseGeminiStatus = $antigravity.GetMethod('ParseSummary', $staticFlags)
    $quotaNow = [DateTime]::Now
    $resetAt = $quotaNow.AddDays(4).ToUniversalTime().ToString('o')
    [string]$geminiFixture = @{
        response = @{ groups = @(
            @{ displayName = 'Claude and GPT models'; buckets = @(
                @{ window = 'weekly'; remainingFraction = 0.0; resetTime = $resetAt }
            ) },
            @{ displayName = 'Gemini Models'; buckets = @(
                @{ window = '5h'; remainingFraction = 0.1; resetTime = $quotaNow.AddHours(3).ToUniversalTime().ToString('o') },
                @{ window = 'weekly'; remainingFraction = 0.75; resetTime = $resetAt }
            ) }
        ) }
    } | ConvertTo-Json -Depth 8 -Compress
    $parsedGemini = $parseGeminiStatus.Invoke($null, [object[]]@($geminiFixture, $quotaNow))
    Assert-Display ([Math]::Abs($parsedGemini.RemainingPercent - 75) -lt 0.00001 -and
        $parsedGemini.Primary.WindowDurationMinutes -eq 10080 -and
        $parsedGemini.Primary.Name -eq 'Gemini Models 周额度') 'Gemini must use only its weekly bucket and exclude five-hour and third-party quotas'
    Assert-Display ($parsedGemini.Primary.ResetsAtLocal.ToUniversalTime() -eq $quotaNow.AddDays(4).ToUniversalTime()) 'Gemini weekly reset time conversion failed'
    foreach ($invalidWindow in @('5h', 'daily', '')) {
        [string]$fixture = @{ response = @{ groups = @(
            @{ displayName = 'Gemini Models'; buckets = @(
                @{ window = $invalidWindow; remainingFraction = 0.75; resetTime = $resetAt }
            ) }
        ) } } | ConvertTo-Json -Depth 8 -Compress
        $parsed = $parseGeminiStatus.Invoke($null, [object[]]@($fixture, $quotaNow))
        Assert-Display ($null -eq $parsed.RemainingPercent) 'A nonweekly window must never substitute for Gemini weekly quota'
    }
    [string]$unusedFixture = @{ response = @{ groups = @(
        @{ displayName = 'Gemini Models'; buckets = @(@{ window = 'weekly'; remainingFraction = 1.0 }) }
    ) } } | ConvertTo-Json -Depth 8 -Compress
    $unused = $parseGeminiStatus.Invoke($null, [object[]]@($unusedFixture, $quotaNow))
    Assert-Display ($unused.RemainingPercent -eq 100 -and $null -eq $unused.Primary.ResetsAtLocal) 'An omitted reset time must stay unknown instead of being invented'
    foreach ($fractionCase in @(
        @{ Fraction = 0.0; Expected = 0 }, @{ Fraction = 1.0; Expected = 100 },
        @{ Fraction = -0.1; Expected = $null }, @{ Fraction = 1.1; Expected = $null },
        @{ Fraction = 'NaN'; Expected = $null }, @{ Fraction = $null; Expected = $null }
    )) {
        [string]$fixture = @{ response = @{ groups = @(
            @{ displayName = 'Gemini Models'; buckets = @(
                @{ window = 'weekly'; remainingFraction = $fractionCase.Fraction; resetTime = $resetAt }
            ) }
        ) } } | ConvertTo-Json -Depth 8 -Compress
        $parsed = $parseGeminiStatus.Invoke($null, [object[]]@($fixture, $quotaNow))
        Assert-Display ($parsed.RemainingPercent -eq $fractionCase.Expected) 'Gemini quota boundary or invalid value failed'
    }
    $expiredFixture = $geminiFixture.Replace($resetAt, $quotaNow.AddSeconds(-1).ToUniversalTime().ToString('o'))
    $expiredGemini = $parseGeminiStatus.Invoke($null, [object[]]@($expiredFixture, $quotaNow))
    Assert-Display ($null -eq $expiredGemini.RemainingPercent) 'Past Gemini reset times must not remain current'
    $geminiHistory = New-Metric 'QuotaHistory'
    $observeGemini = $geminiHistory.GetType().GetMethod('Observe', $instanceFlags)
    $freshGemini = $observeGemini.Invoke($geminiHistory, [object[]]@($parsedGemini, $quotaNow))
    Assert-Display ($freshGemini.HasConnected -and $freshGemini.State -eq 'Connected') 'Fresh Gemini quota did not connect'
    $staleGemini = $observeGemini.Invoke($geminiHistory, [object[]]@($geminiSource, $quotaNow.AddSeconds(76)))
    Assert-Display ($staleGemini.State -eq 'Stale' -and $staleGemini.RemainingPercent -eq 75) 'Gemini read failure must retain the last known reading as stale'
    $expiredGemini = $observeGemini.Invoke($geminiHistory, [object[]]@($geminiSource, $quotaNow.AddMinutes(5)))
    Assert-Display ($expiredGemini.State -eq 'Expired' -and $null -eq $expiredGemini.RemainingPercent) 'Gemini stale quota must expire after five minutes'
} else {
    Write-Host 'Gemini JSON parser checks require Windows PowerShell / .NET Framework and were skipped in PowerShell Core.'
}

$cases = @(
    @{ Bytes = 0.0; Text = '0.00 Mb' },
    @{ Bytes = 20000.0; Text = '0.16 Mb' },
    @{ Bytes = 145000.0; Text = '1.16 Mb' },
    @{ Bytes = 1000000.0; Text = '8.00 Mb' },
    @{ Bytes = 9.99 * 125000; Text = '9.99 Mb' },
    @{ Bytes = 10.0 * 125000; Text = '10.00 Mb' },
    @{ Bytes = 1520000.0; Text = '12.16 Mb' },
    @{ Bytes = 99.99 * 125000; Text = '99.99 Mb' },
    @{ Bytes = 99.995 * 125000; Text = '100.0 Mb' },
    @{ Bytes = 11696250.0; Text = '93.57 Mb' },
    @{ Bytes = 11610000.0; Text = '92.88 Mb' },
    @{ Bytes = 11.74 * 1048576; Text = '98.48 Mb' },
    @{ Bytes = 12500000.0; Text = '100.0 Mb' },
    @{ Bytes = 999.94 * 125000; Text = '999.9 Mb' },
    @{ Bytes = 999.95 * 125000; Text = '1.00 Gb' },
    @{ Bytes = 125000000.0; Text = '1.00 Gb' },
    @{ Bytes = 125000000000.0; Text = '1.00 Tb' },
    @{ Bytes = [double]::MaxValue; Text = '>999 Tb' },
    @{ Bytes = $null; Text = '--.-- Mb' },
    @{ Bytes = -1.0; Text = '--.-- Mb' },
    @{ Bytes = [double]::NaN; Text = '--.-- Mb' },
    @{ Bytes = [double]::PositiveInfinity; Text = '--.-- Mb' },
    @{ Bytes = [double]::NegativeInfinity; Text = '--.-- Mb' },
    @{ Bytes = 0.0; Text = '0.00 MB'; InBytes = $true },
    @{ Bytes = 12326250.0; Text = '12.33 MB'; InBytes = $true },
    @{ Bytes = 999940000.0; Text = '999.9 MB'; InBytes = $true },
    @{ Bytes = 999950000.0; Text = '1.00 GB'; InBytes = $true },
    @{ Bytes = 1000000000000.0; Text = '1.00 TB'; InBytes = $true },
    @{ Bytes = [double]::MaxValue; Text = '>999 TB'; InBytes = $true },
    @{ Bytes = $null; Text = '--.-- MB'; InBytes = $true }
)
foreach ($case in $cases) {
    $actual = $rate.Invoke($null, [object[]]@($case.Bytes, [bool]$case.InBytes))
    Assert-Display ($actual -ceq $case.Text) "Rate mismatch: expected $($case.Text), got $actual"
}
$countdownNow = [DateTime]::new(2026, 11, 30, 12, 0, 0, [DateTimeKind]::Local)
$dayLabel = [string][char]0x5929
$hourLabel = [string][char]0x65F6
$minuteLabel = [string][char]0x5206
foreach ($countdownCase in @(
    @{ Offset = [TimeSpan]::FromHours(51); Text = "2${dayLabel}3${hourLabel}" },
    @{ Offset = [TimeSpan]::FromHours(24); Text = "24${hourLabel}0${minuteLabel}" },
    @{ Offset = [TimeSpan]::FromMinutes(1439); Text = "23${hourLabel}59${minuteLabel}" },
    @{ Offset = [TimeSpan]::FromMinutes(1); Text = "0${hourLabel}1${minuteLabel}" },
    @{ Offset = [TimeSpan]::FromSeconds(30); Text = "0${hourLabel}0${minuteLabel}" }
)) {
    $actual = $resetCountdown.Invoke($null, [object[]]@($countdownNow.Add($countdownCase.Offset), $countdownNow))
    Assert-Display ($actual -ceq $countdownCase.Text) "Countdown mismatch: expected $($countdownCase.Text), got $actual"
}
Assert-Display ($resetCountdown.Invoke($null, [object[]]@($null, $countdownNow)) -ceq '--') 'Missing reset time should be unknown'
$resetPending = [string][char]0x5F85 + [char]0x5237 + [char]0x65B0
Assert-Display ($resetCountdown.Invoke($null, [object[]]@($countdownNow.AddSeconds(-1), $countdownNow)) -ceq $resetPending) 'Elapsed reset should await refresh'

$settings = New-Metric 'AppSettings'
$settings.GetType().GetProperty('CpuAlias').SetValue($settings, 'i9-10980XE', $null)
$rateInBytes = $settings.GetType().GetProperty('NetworkRateInBytes')
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$profiles = @(
    @{ Dpi = 96; Scale = 1.0 }, @{ Dpi = 120; Scale = 1.25 },
    @{ Dpi = 144; Scale = 1.5 }, @{ Dpi = 192; Scale = 2.0 },
    @{ Dpi = 144; Scale = 1.0 }
)
foreach ($gpuCount in @(0, 1, 2)) {
    $snapshot = New-Metric 'TelemetrySnapshot'
    $snapshot.System.CpuUsagePercent = 100
    $snapshot.System.MemoryUsagePercent = 100
    $snapshot.CpuTemperature.Celsius = 100
    $snapshot.CpuFrequency.Megahertz = 3900
    $snapshot.Codex.Primary = New-Metric 'QuotaWindowMetric'
    $snapshot.Codex.Primary.UsedPercent = 0
    $snapshot.Codex.Primary.ResetsAtLocal = [DateTime]::Now.AddHours(23).AddMinutes(59)
    $quotaType = $assembly.GetType('TaskbarTelemetry.ProviderQuotaMetric', $true)
    $quota = $quotaType.GetMethod('FromCodex').Invoke($null, [object[]]@($snapshot.Codex.PSObject.BaseObject))
    $quota.State = 'Stale'
    for ($i = 0; $i -lt $gpuCount; $i++) {
        $gpu = New-Metric 'GpuMetric'
        $gpu.IsNvidiaDevice = $true
        $gpu.StableId = 'network-display-fixture-' + $i
        $gpu.DisplayIndex = $i
        # Use the full CLR name: the ulong alias is unavailable in Windows PowerShell 5.1.
        $gpu.MemoryUsedBytes = [System.UInt64](999 * 1073741824L)
        $gpu.UsagePercent = 100
        $gpu.TemperatureCelsius = 100
        $snapshot.Gpus.Add($gpu)
    }
    foreach ($profile in $profiles) {
        $referenceWidth = if ($gpuCount -ge 2) { 520 } else { 476 }
        $bitmap = New-Object Drawing.Bitmap ([int]($referenceWidth * $profile.Scale)),([int](40 * $profile.Dpi / 96))
        $bitmap.SetResolution($profile.Dpi, $profile.Dpi)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $font = New-Object Drawing.Font $settings.FontFamily,$settings.FontSizePoints
        $cpuFont = New-Object Drawing.Font 'Consolas',$settings.FontSizePoints
        $format = [Drawing.StringFormat]::GenericTypographic
        $format.FormatFlags = $format.FormatFlags -bor [Drawing.StringFormatFlags]::MeasureTrailingSpaces
        try {
            $originalBounds = @{}
            foreach ($case in $cases) {
                $rateInBytes.SetValue($settings, [bool]$case.InBytes, $null)
                $snapshot.System.UploadBytesPerSecond = if ($null -eq $case.Bytes) { [double]::NaN } else { $case.Bytes }
                $snapshot.System.DownloadBytesPerSecond = $snapshot.System.UploadBytesPerSecond
                $slots = $buildSlots.Invoke($null, [object[]]@($graphics.PSObject.BaseObject, $bitmap.Size,
                    $font.PSObject.BaseObject, $cpuFont.PSObject.BaseObject,
                    $settings.PSObject.BaseObject, $snapshot.PSObject.BaseObject, $quota))
                foreach ($slot in $slots) {
                    $id = Slot-Field $slot 'Id'
                    $boundsKey = "$([bool]$case.InBytes)/$id"
                    $bounds = Slot-Field $slot 'Bounds'
                    $text = Slot-Field $slot 'Text'
                    $slotFont = if (Slot-Field $slot 'CpuFont') { $cpuFont } else { $font }
                    $fontScale = Slot-Field $slot 'FontScale'
                    $scaledSlotFont = New-Object Drawing.Font $slotFont.FontFamily,([float]($slotFont.SizeInPoints * $fontScale))
                    try { $measured = $graphics.MeasureString($text, $scaledSlotFont, 1000, $format) }
                    finally { $scaledSlotFont.Dispose() }
                    $context = "$gpuCount GPU / $($profile.Dpi) DPI / scale $($profile.Scale) / $id / $text"
                    Assert-Display ($measured.Width -le $bounds.Width + 0.2 -and $measured.Height -le $bounds.Height + 0.2) "Clipped: $context"
                    Assert-Display ($bounds.Left -ge 0 -and $bounds.Right -le $bitmap.Width + 0.2) "Outside window: $context"
                    if ($gpuCount -lt 2 -or $id -notlike 'quota.*') {
                        if ($originalBounds.ContainsKey($boundsKey)) {
                            Assert-Display ($bounds -eq $originalBounds[$boundsKey]) "Moving slot: $context"
                        } else { $originalBounds[$boundsKey] = $bounds }
                    }
                    if ($id -like 'network.*.unit') {
                        Assert-Display ($text -ceq $case.Text.Split(' ')[1]) "Wrong unit: $context"
                        if ($gpuCount -ge 2) {
                            $halfRight = if ($id -like 'network.upload*') { 100 * $profile.Scale } else { 200 * $profile.Scale }
                            Assert-Display ($bounds.Right -le $halfRight - 1 * $profile.Scale) "Network gutter too small: $context"
                        }
                    }
                }
                for ($a = 0; $a -lt $slots.Count; $a++) {
                    if ([string]::IsNullOrWhiteSpace((Slot-Field $slots[$a] 'Text'))) { continue }
                    for ($b = $a + 1; $b -lt $slots.Count; $b++) {
                        if ([string]::IsNullOrWhiteSpace((Slot-Field $slots[$b] 'Text'))) { continue }
                        $overlap = [Drawing.RectangleF]::Intersect((Slot-Field $slots[$a] 'Bounds'), (Slot-Field $slots[$b] 'Bounds'))
                        Assert-Display ($overlap.Width -le 0.2 -or $overlap.Height -le 0.2) "Overlapping slots: $(Slot-Field $slots[$a] 'Id') / $(Slot-Field $slots[$b] 'Id')"
                    }
                }
            }
            if ($profile.Dpi -eq 144 -and $profile.Scale -eq 1 -and $gpuCount -gt 0) {
                $rateInBytes.SetValue($settings, $false, $null)
                $snapshot.System.UploadBytesPerSecond = 20000
                $snapshot.System.DownloadBytesPerSecond = 1520000
                foreach ($theme in @('dark', 'light')) {
                    $background = if ($theme -eq 'dark') { [Drawing.Color]::FromArgb(31,34,39) } else { [Drawing.Color]::FromArgb(243,243,243) }
                    $foreground = if ($theme -eq 'dark') { [Drawing.Color]::White } else { [Drawing.Color]::FromArgb(26,26,26) }
                    $graphics.Clear($background)
                    $draw.Invoke($null, [object[]]@($graphics.PSObject.BaseObject, $bitmap.Size,
                        $font.PSObject.BaseObject, $foreground,
                        $settings.PSObject.BaseObject, $snapshot.PSObject.BaseObject, $null))
                    $bitmap.Save((Join-Path $OutputDirectory "gpu$gpuCount-$theme-144dpi.png"), [Drawing.Imaging.ImageFormat]::Png)
                }
            }
            if ($gpuCount -eq 2) {
                $snapshot.Gpus[0].MemoryUsedBytes = [System.UInt64](24 * 1073741824L)
                $snapshot.Gpus[1].MemoryUsedBytes = [System.UInt64]1073741824L
                foreach ($gpu in $snapshot.Gpus) {
                    $gpu.MemoryTotalBytes = [System.UInt64](24 * 1073741824L)
                }
                $snapshot.Gpus[1].TemperatureCelsius = 47
                try {
                    $compactSlots = $buildSlots.Invoke($null, [object[]]@($graphics.PSObject.BaseObject, $bitmap.Size,
                        $font.PSObject.BaseObject, $cpuFont.PSObject.BaseObject,
                        $settings.PSObject.BaseObject, $snapshot.PSObject.BaseObject, $quota))
                    $byId = @{}
                    foreach ($slot in $compactSlots) { $byId[(Slot-Field $slot 'Id')] = $slot }
                    $unit0 = $byId['gpu0.memory.unit']
                    $unit1 = $byId['gpu1.memory.unit']
                    $temp0 = $byId['gpu0.temperature']
                    $temp1 = $byId['gpu1.temperature']
                    $cpuPercent = $byId['cpu.percent']
                    $cpuTemperature = $byId['cpu.temperature']
                    Assert-Display ((Slot-Field $cpuPercent 'Bounds').Left -eq (Slot-Field $byId['ram.label'] 'Bounds').Left -and
                        (Slot-Field $cpuTemperature 'Bounds').Right -eq (Slot-Field $byId['ram.percent'] 'Bounds').Right) 'CPU and RAM should align at their outer edges'
                    Assert-Display ((Slot-Field $cpuPercent 'Alignment') -eq 'Near' -and
                        (Slot-Field $cpuTemperature 'Alignment') -eq 'Far' -and
                        (Slot-Field $cpuTemperature 'Bounds').Left - (Slot-Field $cpuPercent 'Bounds').Right -ge
                            4 * $profile.Scale - 0.1) 'Right column should keep space between fields'
                    Assert-Display (-not $byId.ContainsKey('cpu.label')) 'Dual GPU layout should hide the CPU model'
                    $quotaLabel = $byId['quota.label']
                    $quotaPercent = $byId['quota.percent']
                    $countdown = $byId['quota.countdown']
                    $upload = $byId['network.upload.value']
                    $uploadWidth = $graphics.MeasureString((Slot-Field $upload 'Text'), $font, 1000, $format).Width
                    $uploadLeft = (Slot-Field $upload 'Bounds').Right - $uploadWidth
                    Assert-Display ((Slot-Field $quotaLabel 'Text') -ceq 'Codex' -and
                        [Math]::Abs((Slot-Field $quotaLabel 'Bounds').Left - $uploadLeft) -le 1) 'Quota name should align with the upload text'
                    Assert-Display ([Math]::Abs((Slot-Field $countdown 'Bounds').Right - (Slot-Field $byId['network.download.unit'] 'Bounds').Right) -lt 0.1 -and
                        (Slot-Field $countdown 'Alignment') -eq 'Far') 'Countdown should align with the download right edge'
                    $beforePercent = (Slot-Field $quotaPercent 'Bounds').Left - (Slot-Field $quotaLabel 'Bounds').Right
                    $afterPercent = (Slot-Field $countdown 'Bounds').Left - (Slot-Field $quotaPercent 'Bounds').Right
                    Assert-Display ((Slot-Field $quotaPercent 'Text').StartsWith('100%') -and
                        $beforePercent -ge 4 * $profile.Scale - 0.1 -and
                        [Math]::Abs($beforePercent - $afterPercent) -lt 0.1) 'The gaps on both sides of the quota percentage should match'
                    Assert-Display ((Slot-Field $unit0 'Text') -ceq 'GB' -and (Slot-Field $unit1 'Text') -ceq 'GB' -and
                        (Slot-Field $unit0 'Bounds').X -eq (Slot-Field $unit1 'Bounds').X) 'Dual GPU memory units are misaligned'
                    $celsius = [string][char]0x00B0 + 'C'
                    Assert-Display ((Slot-Field $temp0 'Text') -ceq ('100' + $celsius) -and (Slot-Field $temp1 'Text') -ceq ('47' + $celsius) -and
                        (Slot-Field $temp0 'Alignment') -eq 'Far' -and (Slot-Field $temp1 'Alignment') -eq 'Far' -and
                        (Slot-Field $temp0 'Bounds').Right -eq (Slot-Field $temp1 'Bounds').Right) 'Dual GPU Celsius units are misaligned'
                    Assert-Display ((Slot-Field $byId['gpu0.percent'] 'Text') -ceq '99%' -and
                        $snapshot.Gpus[0].UsagePercent -eq 100) 'GPU display cap did not preserve the actual reading'
                    $geminiSlots = $buildSlots.Invoke($null, [object[]]@($graphics.PSObject.BaseObject, $bitmap.Size,
                        $font.PSObject.BaseObject, $cpuFont.PSObject.BaseObject,
                        $settings.PSObject.BaseObject, $snapshot.PSObject.BaseObject, $geminiSource))
                    $geminiFields = @{}
                    foreach ($slot in $geminiSlots) {
                        $id = Slot-Field $slot 'Id'
                        if ($id -notlike 'quota.*') { continue }
                        $geminiFields[$id] = $slot
                        $fieldFont = New-Object Drawing.Font $font.FontFamily,([float]($font.SizeInPoints * (Slot-Field $slot 'FontScale')))
                        try { $fieldSize = $graphics.MeasureString((Slot-Field $slot 'Text'), $fieldFont, 1000, $format) }
                        finally { $fieldFont.Dispose() }
                        Assert-Display ($fieldSize.Width -le (Slot-Field $slot 'Bounds').Width + 0.2) "Gemini text clipped: $id"
                    }
                    Assert-Display ((Slot-Field $geminiFields['quota.label'] 'Text') -ceq 'Gemini' -and
                        (Slot-Field $geminiFields['quota.percent'] 'Text') -ceq '--%' -and
                        (Slot-Field $geminiFields['quota.countdown'] 'Text') -ceq '--') 'Gemini must display its own name with unknown quota'
                } finally {
                    foreach ($gpu in $snapshot.Gpus) {
                        $gpu.MemoryUsedBytes = [System.UInt64](999 * 1073741824L)
                        $gpu.MemoryTotalBytes = $null
                        $gpu.TemperatureCelsius = 100
                    }
                }
            }
        } finally {
            $format.Dispose(); $cpuFont.Dispose(); $font.Dispose(); $graphics.Dispose(); $bitmap.Dispose()
        }
    }
}
Write-Host "Network display PASS: $script:assertions assertions. Production renderer only; not a desktop/hardware test."

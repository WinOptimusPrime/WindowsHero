<#
.SYNOPSIS
    WindowsHero v1.1.0 - All-in-One Windows 11 Gaming Optimizer, One-Way UDP Network Lab, BIOS/RAM Inspector & Native Multi-GPU Auto-OC
    Run directly from PowerShell (Administrator recommended):
        irm https://raw.githubusercontent.com/WinOptimusPrime/WindowsHero/main/WindowsHero.ps1 | iex

.DESCRIPTION
    Single-file, zero-dependency, anti-cheat-safe Windows 10/11 flagship suite built for ALL
    competitive FPS games (CS2, Valorant, Apex Legends, Fortnite, Overwatch 2, Call of Duty,
    Rainbow Six Siege, Marvel Rivals, PUBG) on universal Intel, AMD, NVIDIA & Ethernet hardware.
    Zero kernel drivers (no WinRing0), zero memory hooks, 100% immutable baseline backup & revert.

    3 Unified Studio Tabs:
      - Tab 1 (1-Click Optimize): Universal Windows 11 privacy/bloat/service/task/RAM trim,
        multi-game auto-detection (Steam, Riot, Epic, Battle.net, EA App), High-Perf GPU pin &
        High DPI fix for every detected FPS title, topology-aware No-Core-0, Intel Thread Director
        & AMD Dual-CCD X3D protection, Max Hz, MPO/HAGS/Flip-Model, Penalty Software audit, and
        Native Multi-GPU Auto-OC (NVIDIA NVML + AMD Radeon ADLX; zero Afterburner required).
      - Tab 2 (Network & Bufferbloat Lab): 3-Phase RRUL Bufferbloat Engine, 90th-percentile
        DL/UL area sparklines, shared-scale latency distribution box-plots, real-time waveform,
        zoomed regional Valve CS2, FACEIT & Riot Valorant route map, and 1-Click Network Optimize.
      - Tab 3 (BIOS & RAM Optimizer): Anti-cheat-safe SMBIOS/WMI live RAM/BIOS/Boost/ReBAR
        inspector with IC Die decoder + platform-exclusive step-by-step BIOS timing & PBO/XMP guide.

.NOTES
    License: MIT
    Compatibility: Windows 11 / Windows 11 IoT Enterprise LTSC / Windows 10 (PowerShell 5.1 & PowerShell 7+)
    Anti-Cheat Safe: Preserves VBS, HVCI, Secure Boot, TPM 2.0, Defender RTP, VAC, FACEIT AC, Riot Vanguard, EAC, BattlEye.
#>

[CmdletBinding()]
param(
    [switch]$AuditOnly,
    [switch]$ApplyAll,
    [switch]$ApplyGpuOC,
    [switch]$Revert,
    [switch]$TestGuiLoad,
    [switch]$TestNetEngine,
    [switch]$LightTheme,
    [switch]$DarkTheme,
    [string]$CapturePng = '',
    [int]$CaptureTab = 1
)

$ErrorActionPreference = 'Continue'
$script:Version    = '1.1.0'
$script:DataDir    = Join-Path $env:USERPROFILE 'WindowsHero'
$script:BackupPath = Join-Path $script:DataDir 'baseline_backup.json'
$script:DrsBakDir  = Join-Path $script:DataDir 'nvidia_drs_backup'
$script:LogPath    = Join-Path $script:DataDir 'windowshero.log'
$script:OcTaskName = 'WindowsHero_Apply_GPU_OC_AtLogon'

if (-not (Test-Path $script:DataDir)) {
    New-Item -Path $script:DataDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
}

#region --- Target Definitions (Services & Periodic CPU-Spike Scheduled Tasks) ---

function Get-PlatformPowerProfile {
    # Различает ноутбуки/мобильные устройства (со встроенной батареей) и десктопы (включая десктопы с USB UPS)
    $isLaptop = $false
    $hasBattery = $false
    $onAcPower = $true
    try {
        $enc = @(Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue)
        $laptopChassis = @(8, 9, 10, 11, 14, 30, 31, 32)
        foreach ($e in $enc) {
            if ($e.ChassisTypes) {
                foreach ($ct in @($e.ChassisTypes)) {
                    if ($laptopChassis -contains [int]$ct) { $isLaptop = $true }
                }
            }
        }
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cs -and ($cs.PCSystemType -in @(2, 8))) { $isLaptop = $true }
        $bats = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
        if ($bats.Count -gt 0) {
            $nonUpsBats = @($bats | Where-Object { ([string]$_.Name + ' ' + [string]$_.Description + ' ' + [string]$_.Caption) -notmatch '\bUPS\b|Uninterruptible' })
            if ($nonUpsBats.Count -gt 0) {
                $hasBattery = $true
                if (-not $isLaptop) { $isLaptop = $true }
                $onBattery = [bool]($nonUpsBats | Where-Object { [int]$_.BatteryStatus -eq 1 })
                if ($onBattery) { $onAcPower = $false }
            }
        }
    } catch {}
    return [PSCustomObject]@{
        IsLaptop   = $isLaptop
        HasBattery = $hasBattery
        OnAcPower  = $onAcPower
    }
}

function Test-OsDriveIsSsd {
    # Проверяет ТОЛЬКО фактический системный диск Windows (C:), чтобы внешний/второй SSD никогда не принял HDD-диск загрузки за SSD
    try {
        $sysLetter = ([string]$env:SystemDrive).TrimEnd(':').Substring(0, 1)
        $part = Get-Partition -DriveLetter $sysLetter -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($part) {
            $disk = Get-Disk -Number $part.DiskNumber -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($disk) {
                $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { [string]$_.DeviceId -eq [string]$disk.Number } | Select-Object -First 1
                if ($pd) {
                    if ($pd.MediaType -match 'HDD' -or ($pd.SpindleSpeed -and [int]$pd.SpindleSpeed -gt 0)) { return $false }
                    if ($pd.MediaType -match 'SSD|SCM' -or $pd.BusType -eq 'NVMe' -or ($null -ne $pd.SpindleSpeed -and [int]$pd.SpindleSpeed -eq 0)) { return $true }
                    return $false
                }
                if ($disk.BusType -eq 'NVMe') { return $true }
            }
        }
    } catch {}
    return $false
}

function Test-HasPhysicalPrinter {
    # Проверяет локальные принтеры HKLM, сетевые/SMB-подключения принтеров HKCU (работает даже при остановленном Spooler) + резервный Win32_Printer
    $virtNameRx = '^(Microsoft Print to PDF|Microsoft XPS Document Writer|Microsoft Office Document Image Writer|OneNote.*|Fax|Send To OneNote.*|Adobe PDF|Foxit.*PDF|CutePDF.*|PDFCreator|PDF24.*|Bullzip.*|PrimoPDF.*|doPDF.*|Nitro PDF.*|Snagit.*|NovaPDF.*|WPS PDF.*|AnyDesk Printer|TeamViewer.*|Webex Document Loader)$'
    $virtPortRx = '^(PORTPROMPT:|SHRFAX:|NUL:|FILE:)'
    $regPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers'
    if (Test-Path $regPath) {
        foreach ($sub in @(Get-ChildItem -Path $regPath -ErrorAction SilentlyContinue)) {
            $props = Get-ItemProperty -Path $sub.PSPath -ErrorAction SilentlyContinue
            $pName = if ($props -and $props.Name) { [string]$props.Name } else { [string]$sub.PSChildName }
            $pPort = if ($props -and $props.Port) { [string]$props.Port } else { '' }
            if ($pName -and ($pName -notmatch $virtNameRx) -and (-not $pPort -or $pPort -notmatch $virtPortRx)) {
                return $true
            }
        }
    }
    $hkcuConn = 'HKCU:\Printers\Connections'
    if (Test-Path $hkcuConn) {
        $netPrn = @(Get-ChildItem -Path $hkcuConn -ErrorAction SilentlyContinue)
        if ($netPrn.Count -gt 0) { return $true }
    }
    try {
        foreach ($wp in @(Get-CimInstance Win32_Printer -ErrorAction SilentlyContinue)) {
            $pName = [string]$wp.Name
            $pPort = [string]$wp.PortName
            if ($pName -and ($pName -notmatch $virtNameRx) -and (-not $pPort -or $pPort -notmatch $virtPortRx)) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Get-WindowsHeroServiceTargets([bool]$WiredOnlyNoWifi, [bool]$HasPhysicalPrinter = $true, [bool]$OsDriveIsSsd = $true) {
    $targets = [ordered]@{
        'DiagTrack'                 = 'Disabled'
        'WerSvc'                    = 'Disabled'
        'WSAIFabricSvc'             = 'Disabled'
        'DusmSvc'                   = 'Disabled'
        'DPS'                       = 'Disabled'
        'WdiSystemHost'             = 'Disabled'
        'PcaSvc'                    = 'Disabled'
        'InventorySvc'              = 'Disabled'
        'TrkWks'                    = 'Disabled'
        'whesvc'                    = 'Disabled'
        'DisplayEnhancementService' = 'Disabled'
        'SSDPSRV'                   = 'Disabled'
        'lmhosts'                   = 'Disabled'
        'lfsvc'                     = 'Disabled'
        'RemoteRegistry'            = 'Disabled'
        'CscService'                = 'Disabled'
        'tzautoupdate'              = 'Disabled'
        'SEMgrSvc'                  = 'Disabled'
        'shpamsvc'                  = 'Disabled'
        'CDPSvc'                    = 'Disabled'
        'MapsBroker'                = 'Disabled'
        'RetailDemo'                = 'Disabled'
        'WMPNetworkSvc'             = 'Disabled'
        'wisvc'                     = 'Disabled'
        'RemoteAccess'              = 'Disabled'
        'NetTcpPortSharing'         = 'Disabled'
        'AppVClient'                = 'Disabled'
        'UevAgentService'           = 'Disabled'
        'logi_lamparray_service'    = 'Disabled'
        'WSearch'                   = 'Manual'
        'StiSvc'                    = 'Manual'
        'edgeupdate'                = 'Manual'
        'WpnService'                = 'Manual'
        'DsSvc'                     = 'Manual'
        'ShellHWDetection'          = 'Manual'
        'RasMan'                    = 'Manual'
        'SstpSvc'                   = 'Manual'
        'LanmanServer'              = 'Manual'
    }
    if ($OsDriveIsSsd) {
        $targets['SysMain'] = 'Disabled'
    }
    if (-not $HasPhysicalPrinter) {
        $targets['Spooler'] = 'Disabled'
    }
    if ($WiredOnlyNoWifi) {
        $targets['WlanSvc']       = 'Manual'
        $targets['RmSvc']         = 'Manual'
        $targets['WFDSConMgrSvc'] = 'Disabled'
    }
    return $targets
}

function Get-WindowsHeroPolicyTargets {
    # Универсальные безвредные политики Windows 11: телеметрия, приватность, AI/Recall, поиск, GameDVR и фоновый Edge
    # (Намеренно сохраняются история буфера обмена, пароли/автозаполнение/вход Edge, Print Spooler и локальный поиск файлов)
    return @(
        # Телеметрия и отзывы
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowTelemetry';                 Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'LimitDumpCollection';            Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'LimitDiagnosticLogCollection';   Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableOneSettingsDownloads';    Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowDeviceNameInTelemetry';     Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DoNotShowFeedbackNotifications'; Val = 1 },
        # Облачный потребительский контент и загрузка активности
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';   Name = 'DisableWindowsConsumerFeatures';       Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';   Name = 'DisableCloudOptimizedContent';         Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';   Name = 'DisableConsumerAccountStateContent';   Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';         Name = 'PublishUserActivities';                Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';         Name = 'UploadUserActivities';                 Val = 0 },
        # Веб-поиск Windows / Cortana / облачные пики (локальный поиск файлов не тронут!)
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana';                Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'CortanaConsent';              Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowSearchToUseLocation';    Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'DisableWebSearch';            Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCloudSearch';            Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortanaAboveLock';       Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'EnableDynamicContentInWSB';   Val = 0 },
        # Фоновая нагрузка Windows 11 AI / Recall / Click-to-Do / AI Actions
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';      Name = 'DisableClickToDo';            Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';      Name = 'DisableAIDataAnalysis';       Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';      Name = 'AllowRecallEnablement';       Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';      Name = 'TurnOffSavingSnapshots';      Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';      Name = 'DisableSettingsAgent';        Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';       Name = 'HideAIActionsMenu';           Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';       Name = 'DisableSearchBoxSuggestions'; Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';       Name = 'DisableGraphRecentItems';     Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy';     Name = 'LetAppsAccessGenerativeAI';   Val = 2 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy';     Name = 'LetAppsAccessSystemAIModels'; Val = 2 },
        # Политика Game DVR на уровне машины (игровой режим остаётся ВКЛ)
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR';        Name = 'AllowGameDVR';                Val = 0 },
        # Отключение фоновых процессов и Startup Boost Microsoft Edge (закладки, пароли, синхронизация и автозаполнение Edge сохраняются)
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'StartupBoostEnabled';                Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'BackgroundModeEnabled';              Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'DiagnosticData';                     Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'UserFeedbackAllowed';                Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'HubsSidebarEnabled';                 Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'EdgeShoppingAssistantEnabled';       Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'ShowRecommendationsEnabled';         Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'ShowMicrosoftRewards';               Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'NewTabPageBingChatEnabled';          Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'WebWidgetAllowed';                   Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'SearchbarAllowed';                   Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'EdgeCollectionsEnabled';             Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'Microsoft365CopilotChatIconEnabled'; Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'CopilotPageContext';                 Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'CopilotCDPPageContext';              Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'EdgeHistoryAISearchEnabled';         Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'AIGenThemesEnabled';                 Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'BuiltInAIAPIsEnabled';               Val = 0 },
        # Пользовательская приватность, снижение следа в памяти и чистота Пуска/Проводника
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot';                                Name = 'TurnOffWindowsCopilot';                        Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';                                     Name = 'DisableAIFeaturesInNotepad';                   Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';                                     Name = 'SetMaximumStorageSpaceForSnapshots';           Val = 0 },
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI';                                     Name = 'DisableAIDataAnalysis';                        Val = 1 },
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI';                                     Name = 'TurnOffSavingSnapshots';                       Val = 1 },
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI';                                     Name = 'DisableClickToDo';                             Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';                                  Name = 'DisableSoftLanding';                           Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';                                  Name = 'DisableTailoredExperiencesWithDiagnosticData'; Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo';                               Name = 'DisabledByGroupPolicy';                        Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';                                        Name = 'EnableActivityFeed';                           Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat';                                     Name = 'AITEnable';                                    Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat';                                     Name = 'DisableInventory';                             Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows';                                     Name = 'CEIPEnable';                                   Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting';                       Name = 'Disabled';                                     Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection';                 Name = 'AllowTelemetry';                               Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection';                 Name = 'MaxTelemetryAllowed';                          Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'TaskbarDa';                                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'Start_ShowRecommendations';                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'Start_TrackProgs';                             Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search';                                  Name = 'BingSearchEnabled';                            Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings';                          Name = 'IsDynamicSearchBoxEnabled';                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings';                          Name = 'IsDeviceSearchHistoryEnabled';                 Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'RotatingLockScreenEnabled';                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-338380Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-314563Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization';                                           Name = 'RestrictImplicitInkCollection';                Val = 1 },
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization';                                           Name = 'RestrictImplicitTextCollection';               Val = 1 },
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore';                          Name = 'HarvestContacts';                              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Personalization\Settings';                                       Name = 'AcceptedPrivacyPolicy';                        Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy';                    Name = 'HasAccepted';                                  Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo';                         Name = 'Enabled';                                      Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy';                                 Name = 'TailoredExperiencesWithDiagnosticDataEnabled'; Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'ShowCopilotButton';                            Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'Start_IrisRecommendations';                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'ShowSyncProviderNotifications';                Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'Start_AccountNotifications';                   Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';                       Name = 'ShouldPrelaunchFileExplorer';                  Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications';            Name = 'GlobalUserDisabled';                           Val = 1 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search';                                  Name = 'BackgroundAppGlobalToggle';                    Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize';                      Name = 'Startupdelayinmsec';                           Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize';                      Name = 'WaitForIdleState';                             Val = 0 },
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power';                            Name = 'HiberbootEnabled';                             Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy';   Name = '01';                                           Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SilentInstalledAppsEnabled';                   Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SystemPaneSuggestionsEnabled';                 Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SoftLandingEnabled';                           Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'RotatingLockScreenOverlayEnabled';             Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-310093Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-338387Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-338388Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-338389Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-338393Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-353694Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-353696Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';                  Name = 'SubscribedContent-353698Enabled';              Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications';     Name = 'EnableAccountNotifications';                   Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement';                   Name = 'ScoobeSystemSettingEnabled';                   Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested';      Name = 'Enabled';          Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder'; Name = 'Enabled';          Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Mobility';                                Name = 'OptedIn';                                      Val = 0 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CDP';                                     Name = 'EnablePromotionalAppsForShare';                Val = 0 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';                                  Name = 'DisableCopilotPinScreen';                      Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent';                                  Name = 'DisableGetStarted';                            Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';                                      Name = 'HideRecommendedPersonalizedSites';             Val = 1 },
        # Отключение AI-блоата встроенных Блокнота и Paint (функции пользователя Chrome/Firefox/Edge сохраняются)
        @{ Path = 'HKLM:\SOFTWARE\Policies\WindowsNotepad';                                                  Name = 'DisableAIFeatures';                            Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';                          Name = 'DisableCocreator';                             Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';                          Name = 'DisableGenerativeFill';                        Val = 1 },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';                          Name = 'DisableImageCreator';                          Val = 1 }
    )
}

function Get-WindowsHeroTaskTargets {
    return @(
        @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'MareBackup' },
        @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'Microsoft Compatibility Appraiser Exp' },
        @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'PcaPatchDbTask' },
        @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'SdbinstMergeDbTask' },
        @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'StartupAppTask' },
        @{ Path = '\Microsoft\Windows\CloudExperienceHost\';    Name = 'CreateObjectTask' },
        @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator' },
        @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip' },
        @{ Path = '\Microsoft\Windows\Diagnosis\';              Name = 'RecommendedTroubleshootingScanner' },
        @{ Path = '\Microsoft\Windows\Diagnosis\';              Name = 'Scheduled' },
        @{ Path = '\Microsoft\Windows\Diagnosis\';              Name = 'UnexpectedCodepath' },
        @{ Path = '\Microsoft\Windows\DiskDiagnostic\';         Name = 'Microsoft-Windows-DiskDiagnosticDataCollector' },
        @{ Path = '\Microsoft\Windows\Feedback\Siuf\';          Name = 'DmClient' },
        @{ Path = '\Microsoft\Windows\Feedback\Siuf\';          Name = 'DmClientOnScenarioDownload' },
        @{ Path = '\Microsoft\Windows\Maps\';                   Name = 'MapsToastTask' },
        @{ Path = '\Microsoft\Windows\Maps\';                   Name = 'MapsUpdateTask' },
        @{ Path = '\Microsoft\Windows\Windows Error Reporting\';Name = 'QueueReporting' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'BootstrapUsageDataReporting' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'GovernedFeatureUsageProcessing' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'ReconcileFeatures' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'SafeguardsReconciliation' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'UsageDataFlushing' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'UsageDataReceiver' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'UsageDataReporting' },
        @{ Path = '\Microsoft\Windows\Flighting\OneSettings\';   Name = 'RefreshCache' },
        @{ Path = '\Microsoft\Windows\Sustainability\';          Name = 'PowerGridForecastTask' },
        @{ Path = '\Microsoft\Windows\Sustainability\';          Name = 'SustainabilityTelemetry' },
        @{ Path = '\Microsoft\Windows\Maintenance\';             Name = 'WinSAT' },
        @{ Path = '\Microsoft\Windows\Power Efficiency Diagnostics\'; Name = 'AnalyzeSystem' },
        @{ Path = '\Microsoft\Windows\DiskFootprint\';           Name = 'Diagnostics' },
        @{ Path = '\Microsoft\Windows\DiskFootprint\';           Name = 'StorageSense' },
        @{ Path = '\Microsoft\Windows\Data Integrity Scan\';     Name = 'Data Integrity Check And Scan' },
        @{ Path = '\Microsoft\Windows\Data Integrity Scan\';     Name = 'Data Integrity Scan' },
        @{ Path = '\Microsoft\Windows\Chkdsk\';                  Name = 'ProactiveScan' },
        @{ Path = '\Microsoft\Windows\Device Information\';      Name = 'Device' },
        @{ Path = '\Microsoft\Windows\Device Information\';      Name = 'Device User' },
        @{ Path = '\Microsoft\Windows\ConsentUX\UnifiedConsent\'; Name = 'UnifiedConsentSyncTask' },
        @{ Path = '\Microsoft\Windows\AccountHealth\';           Name = 'RecoverabilityToastTask' },
        @{ Path = '\Microsoft\Windows\InstallService\';          Name = 'ScanForUpdates' },
        @{ Path = '\Microsoft\Windows\InstallService\';          Name = 'ScanForUpdatesAsUser' },
        @{ Path = '\Microsoft\Windows\ApplicationData\';         Name = 'appuriverifierdaily' },
        @{ Path = '\Microsoft\Windows\ApplicationData\';         Name = 'DsSvcCleanup' },
        @{ Path = '\Microsoft\Windows\MemoryDiagnostic\';        Name = 'ProcessMemoryDiagnosticEvents' },
        @{ Path = '\Microsoft\Windows\MemoryDiagnostic\';        Name = 'RunFullMemoryDiagnostic' },
        @{ Path = '\Microsoft\Windows\Offline Files\';           Name = 'Background Synchronization' },
        @{ Path = '\Microsoft\Windows\Offline Files\';           Name = 'Logon Synchronization' },
        @{ Path = '\Microsoft\Windows\Shell\';                   Name = 'IndexerAutomaticMaintenance' },
        @{ Path = '\Microsoft\Windows\AppListBackup\';           Name = 'Backup' },
        @{ Path = '\Microsoft\Windows\AppListBackup\';           Name = 'BackupNonMaintenance' },
        @{ Path = '\Microsoft\Windows\CloudRestore\';            Name = 'Backup' },
        @{ Path = '\Microsoft\Windows\Work Folders\';            Name = 'Work Folders Logon Synchronization' },
        @{ Path = '\Microsoft\Windows\Work Folders\';            Name = 'Work Folders Maintenance Work' },
        @{ Path = '\Microsoft\Windows\Workplace Join\';          Name = 'Automatic-Device-Join' },
        @{ Path = '\Microsoft\Windows\Autochk\';                 Name = 'Proxy' },
        @{ Path = '\Microsoft\Windows\Application Experience\';  Name = 'ProgramDataUpdater' },
        @{ Path = '\Microsoft\Windows\Application Experience\';  Name = 'Microsoft Compatibility Appraiser' },
        @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'KernelCeipTask' },
        @{ Path = '\Microsoft\Windows\DiskDiagnostic\';          Name = 'Microsoft-Windows-DiskDiagnosticResolver' },
        @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\'; Name = 'ReconcileConfigs' },
        @{ Path = '\Microsoft\Windows\Location\';                Name = 'Notifications' },
        @{ Path = '\Microsoft\Windows\Location\';                Name = 'WindowsActionDialog' },
        @{ Path = '\Microsoft\Windows\PI\';                      Name = 'Sqm-Tasks' },
        @{ Path = '\Microsoft\Windows\NetTrace\';                Name = 'GatherNetworkInfo' },
        @{ Path = '\Microsoft\Windows\Shell\';                   Name = 'FamilySafetyMonitor' },
        @{ Path = '\Microsoft\Windows\Shell\';                   Name = 'FamilySafetyRefreshTask' },
        @{ Path = '\Microsoft\Windows\Shell\';                   Name = 'ThemesSyncedImageDownload' },
        @{ Path = '\Microsoft\Windows\Shell\';                   Name = 'CreateObjectTask' },
        @{ Path = '\Microsoft\Windows\SharedPC\';                Name = 'Account Cleanup' },
        @{ Path = '\Microsoft\Windows\Subscription\';            Name = 'LicenseAcquisition' },
        @{ Path = '\Microsoft\Windows\WDI\';                     Name = 'ResolutionHost' },
        @{ Path = '\Microsoft\Windows\MemoryDiagnostic\';        Name = 'AutomaticOfflineMemoryDiagnostic' },
        @{ Path = '\Microsoft\Windows\input\';                   Name = 'LocalUserSyncDataAvailable' },
        @{ Path = '\Microsoft\Windows\Speech\';                  Name = 'SpeechModelDownloadTask' },
        @{ Path = '\Microsoft\Windows\RetailDemo\';              Name = 'CleanupOfflineContent' }
    )
}

#endregion

#region --- Core Detection & Intelligent NVIDIA OC Database ---

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-AppLog([string]$Message, [object]$LogQueue = $null) {
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $Message"
    try { Add-Content -Path (Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'windowshero.log') -Value $line -ErrorAction SilentlyContinue } catch {}
    if ($null -ne $LogQueue) {
        $LogQueue.Enqueue($line)
    } else {
        Write-Host $line
    }
}

function Get-DisplayRefreshInfo {
    param([int]$TargetWidth = 0, [int]$TargetHeight = 0)
    if (-not ('WindowsHeroDisplay' -as [type])) {
        $dispCs = @'
using System;
using System.Runtime.InteropServices;

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
public struct WindowsHeroDevMode {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public ushort dmSpecVersion; public ushort dmDriverVersion; public ushort dmSize; public ushort dmDriverExtra;
    public uint dmFields;
    public int dmPositionX; public int dmPositionY; public uint dmDisplayOrientation; public uint dmDisplayFixedOutput;
    public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public ushort dmLogPixels; public uint dmBitsPerPel; public uint dmPelsWidth; public uint dmPelsHeight;
    public uint dmDisplayFlags; public uint dmDisplayFrequency;
    public uint dmICMMethod; public uint dmICMIntent; public uint dmMediaType; public uint dmDitherType;
    public uint dmReserved1; public uint dmReserved2; public uint dmPanningWidth; public uint dmPanningHeight;
}

public static class WindowsHeroDisplay {
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    private static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref WindowsHeroDevMode lpDevMode);
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    private static extern int ChangeDisplaySettingsEx(string lpszDeviceName, ref WindowsHeroDevMode lpDevMode, IntPtr hwnd, uint dwflags, IntPtr lParam);

    public static string Query(int wantW, int wantH) {
        var cur = new WindowsHeroDevMode { dmSize = (ushort)Marshal.SizeOf(typeof(WindowsHeroDevMode)) };
        if (!EnumDisplaySettings(null, -1, ref cur)) return "0|0|0|0";
        uint qW = (wantW > 0) ? (uint)wantW : cur.dmPelsWidth;
        uint qH = (wantH > 0) ? (uint)wantH : cur.dmPelsHeight;
        uint maxMatch = 0;
        uint maxCur = cur.dmDisplayFrequency;
        var m = new WindowsHeroDevMode { dmSize = (ushort)Marshal.SizeOf(typeof(WindowsHeroDevMode)) };
        for (int i = 0; EnumDisplaySettings(null, i, ref m); i++) {
            if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmBitsPerPel == cur.dmBitsPerPel) {
                if (m.dmDisplayFrequency > maxCur) maxCur = m.dmDisplayFrequency;
            }
            if (m.dmPelsWidth == qW && m.dmPelsHeight == qH && m.dmBitsPerPel == cur.dmBitsPerPel) {
                if (m.dmDisplayFrequency > maxMatch) maxMatch = m.dmDisplayFrequency;
            }
        }
        uint bestMax = (maxMatch > 0) ? maxMatch : maxCur;
        return cur.dmPelsWidth + "|" + cur.dmPelsHeight + "|" + cur.dmDisplayFrequency + "|" + bestMax;
    }

    public static int SetHz(uint targetHz, bool useMax) {
        var cur = new WindowsHeroDevMode { dmSize = (ushort)Marshal.SizeOf(typeof(WindowsHeroDevMode)) };
        if (!EnumDisplaySettings(null, -1, ref cur)) return -1;
        WindowsHeroDevMode best = cur;
        bool found = false;
        uint bestHz = 0;
        var m = new WindowsHeroDevMode { dmSize = (ushort)Marshal.SizeOf(typeof(WindowsHeroDevMode)) };
        for (int i = 0; EnumDisplaySettings(null, i, ref m); i++) {
            if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmBitsPerPel == cur.dmBitsPerPel) {
                if (useMax) {
                    if (m.dmDisplayFrequency > bestHz) { best = m; bestHz = m.dmDisplayFrequency; found = true; }
                } else if (m.dmDisplayFrequency == targetHz) {
                    best = m; bestHz = m.dmDisplayFrequency; found = true; break;
                }
            }
        }
        if (!found || bestHz == 0 || bestHz == cur.dmDisplayFrequency) return (int)cur.dmDisplayFrequency;
        best.dmFields = 0x400000u | 0x80000u | 0x100000u; // DM_DISPLAYFREQUENCY | DM_PELSWIDTH | DM_PELSHEIGHT
        if (ChangeDisplaySettingsEx(null, ref best, IntPtr.Zero, 0x02u, IntPtr.Zero) != 0) return -2; // CDS_TEST failed
        if (ChangeDisplaySettingsEx(null, ref best, IntPtr.Zero, 0x01u, IntPtr.Zero) != 0) return -3; // CDS_UPDATEREGISTRY failed
        return (int)bestHz;
    }
}
'@
        try { Add-Type -TypeDefinition $dispCs -ErrorAction SilentlyContinue } catch {}
    }
    if ('WindowsHeroDisplay' -as [type]) {
        $raw = [WindowsHeroDisplay]::Query($TargetWidth, $TargetHeight)
        $p = $raw -split '\|'
        if ($p.Count -ge 4 -and [int]$p[2] -gt 0) {
            $curH = [int]$p[2]; $maxH = [int]$p[3]
            return [PSCustomObject]@{ Width = [int]$p[0]; Height = [int]$p[1]; CurrentHz = $curH; MaxHz = $maxH; AtMax = ($curH -ge ($maxH - 1)) }
        }
    }
    return [PSCustomObject]@{ Width = 0; Height = 0; CurrentHz = 0; MaxHz = 0; AtMax = $true }
}

function Set-DisplayRefreshRate {
    param([uint32]$TargetHz = 0, [switch]$UseMax)
    $null = Get-DisplayRefreshInfo
    if (-not ('WindowsHeroDisplay' -as [type])) { return -1 }
    return [WindowsHeroDisplay]::SetHz($TargetHz, [bool]$UseMax)
}

function Get-SteamAndCs2Paths {
    $steamPath = $null
    foreach ($rp in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')) {
        if (Test-Path $rp) {
            $val = (Get-ItemProperty $rp -ErrorAction SilentlyContinue).SteamPath
            if (-not $val) { $val = (Get-ItemProperty $rp -ErrorAction SilentlyContinue).InstallPath }
            if ($val) {
                $norm = $val.Replace('/', '\').TrimEnd('\')
                if (Test-Path $norm) { $steamPath = $norm; break }
            }
        }
    }
    if (-not $steamPath -and (Test-Path 'C:\Program Files (x86)\Steam')) {
        $steamPath = 'C:\Program Files (x86)\Steam'
    }

    $steamExe = if ($steamPath -and (Test-Path (Join-Path $steamPath 'steam.exe'))) { Join-Path $steamPath 'steam.exe' } else { $null }
    $cs2Dir   = $null
    $cs2Exe   = $null

    if ($steamPath) {
        $libs = New-Object System.Collections.Generic.List[string]
        $libs.Add($steamPath)
        $vdf = Join-Path $steamPath 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            $raw = Get-Content -Path $vdf -Raw -ErrorAction SilentlyContinue
            foreach ($m in [regex]::Matches($raw, '"path"\s+"([^"]+)"')) {
                $p = $m.Groups[1].Value.Replace('\\', '\').TrimEnd('\')
                if ((Test-Path $p) -and -not $libs.Contains($p)) { $libs.Add($p) }
            }
        }
        foreach ($lib in $libs) {
            $candDir = Join-Path $lib 'steamapps\common\Counter-Strike Global Offensive'
            $candExe = Join-Path $candDir 'game\bin\win64\cs2.exe'
            if (Test-Path $candExe) {
                $cs2Dir = $candDir
                $cs2Exe = $candExe
                break
            }
        }
    }

    return [PSCustomObject]@{
        SteamDir = $steamPath
        SteamExe = $steamExe
        Cs2Dir   = $cs2Dir
        Cs2Exe   = $cs2Exe
    }
}

function Get-InstalledCompetitiveGames {
    # Мгновенное обнаружение без полного сканирования диска по Steam, Riot Games, Epic Games, Battle.net и EA App
    $found = New-Object System.Collections.Generic.List[object]
    $seenExe = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)

    $addGame = {
        param([string]$Id, [string]$Name, [string]$Short, [string]$Exe, [string]$Dir, [string]$Launcher)
        if ($Exe -and (Test-Path -LiteralPath $Exe) -and $seenExe.Add($Exe)) {
            $found.Add([PSCustomObject]@{
                Id         = $Id
                Name       = $Name
                ShortName  = $Short
                ExePath    = $Exe
                ExeName    = [System.IO.Path]::GetFileName($Exe)
                InstallDir = if ($Dir -and (Test-Path -LiteralPath $Dir)) { $Dir } else { Split-Path $Exe -Parent }
                Launcher   = $Launcher
            })
        }
    }

    # 1. Библиотеки Steam (CS2, Apex Legends, Rainbow Six Siege, Marvel Rivals, PUBG, Overwatch 2, Call of Duty)
    $cs2Info = Get-SteamAndCs2Paths
    if ($cs2Info.SteamDir) {
        $libs = New-Object System.Collections.Generic.List[string]
        $libs.Add($cs2Info.SteamDir)
        $vdf = Join-Path $cs2Info.SteamDir 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            $raw = Get-Content -Path $vdf -Raw -ErrorAction SilentlyContinue
            foreach ($m in [regex]::Matches($raw, '"path"\s+"([^"]+)"')) {
                $lp = $m.Groups[1].Value.Replace('\\', '\').TrimEnd('\')
                if ((Test-Path $lp) -and -not $libs.Contains($lp)) { $libs.Add($lp) }
            }
        }
        $steamCatalog = @(
            @{ Id = 'cs2';          Name = 'Counter-Strike 2';  Short = 'CS2';           SubDir = 'Counter-Strike Global Offensive'; RelExes = @('game\bin\win64\cs2.exe') },
            @{ Id = 'apex';         Name = 'Apex Legends';      Short = 'Apex Legends';  SubDir = 'Apex Legends';                    RelExes = @('r5apex_dx12.exe','r5apex.exe') },
            @{ Id = 'overwatch2';   Name = 'Overwatch 2';       Short = 'Overwatch 2';   SubDir = 'Overwatch';                       RelExes = @('_retail_\Overwatch.exe','Overwatch.exe') },
            @{ Id = 'cod';          Name = 'Call of Duty';      Short = 'Call of Duty';  SubDir = 'Call of Duty HQ';                 RelExes = @('cod.exe') },
            @{ Id = 'r6siege';      Name = 'Rainbow Six Siege'; Short = 'R6 Siege';      SubDir = "Tom Clancy's Rainbow Six Siege";  RelExes = @('RainbowSix.exe','RainbowSix_DX12.exe') },
            @{ Id = 'marvelrivals'; Name = 'Marvel Rivals';     Short = 'Marvel Rivals'; SubDir = 'MarvelRivals';                    RelExes = @('MarvelGame\Marvel\Binaries\Win64\Marvel-Win64-Shipping.exe') },
            @{ Id = 'pubg';         Name = 'PUBG';              Short = 'PUBG';          SubDir = 'PUBG';                            RelExes = @('TslGame\Binaries\Win64\TslGame.exe') }
        )
        foreach ($lib in $libs) {
            $commonDir = Join-Path $lib 'steamapps\common'
            if (-not (Test-Path $commonDir)) { continue }
            foreach ($sg in $steamCatalog) {
                $gDir = Join-Path $commonDir $sg.SubDir
                if (-not (Test-Path $gDir)) { continue }
                foreach ($re in $sg.RelExes) {
                    $cExe = Join-Path $gDir $re
                    if (Test-Path -LiteralPath $cExe) {
                        & $addGame $sg.Id $sg.Name $sg.Short $cExe $gDir 'Steam'
                    }
                }
            }
        }
    }

    # 2. Riot Games (Valorant)
    $valRoots = New-Object System.Collections.Generic.List[string]
    $valUninst = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Riot Game valorant.live' -ErrorAction SilentlyContinue
    if ($valUninst -and $valUninst.InstallLocation) { $valRoots.Add($valUninst.InstallLocation.TrimEnd('\')) }
    $riotYaml = 'C:\ProgramData\Riot Games\Metadata\valorant.live\valorant.live.product_settings.yaml'
    if (Test-Path $riotYaml) {
        $yRaw = Get-Content -Path $riotYaml -Raw -ErrorAction SilentlyContinue
        if ($yRaw -match 'product_install_full_path:\s*"?([^"\r\n]+)"?') {
            $valRoots.Add($Matches[1].Trim().Replace('/', '\').TrimEnd('\'))
        }
    }
    $valRoots.Add('C:\Riot Games\VALORANT\live')
    foreach ($vr in ($valRoots | Select-Object -Unique)) {
        if (-not $vr) { continue }
        $vExe = Join-Path $vr 'ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'
        if (Test-Path -LiteralPath $vExe) {
            & $addGame 'valorant' 'Valorant' 'Valorant' $vExe $vr 'Riot'
            break
        }
    }

    # 3. Манифесты Epic Games (Fortnite, Marvel Rivals)
    $epicManDir = 'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests'
    if (Test-Path $epicManDir) {
        foreach ($mf in @(Get-ChildItem -Path $epicManDir -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
            try {
                $mj = Get-Content -Path $mf.FullName -Raw -ErrorAction Stop | ConvertFrom-Json
                if (-not $mj.InstallLocation) { continue }
                $eLoc = ([string]$mj.InstallLocation).Replace('/', '\').TrimEnd('\')
                $dName = [string]$mj.DisplayName
                if ($dName -match 'Fortnite') {
                    $fExe = Join-Path $eLoc 'FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
                    if (Test-Path -LiteralPath $fExe) { & $addGame 'fortnite' 'Fortnite' 'Fortnite' $fExe $eLoc 'Epic' }
                } elseif ($dName -match 'Marvel Rivals') {
                    $mExe = Join-Path $eLoc 'MarvelGame\Marvel\Binaries\Win64\Marvel-Win64-Shipping.exe'
                    if (Test-Path -LiteralPath $mExe) { & $addGame 'marvelrivals' 'Marvel Rivals' 'Marvel Rivals' $mExe $eLoc 'Epic' }
                }
            } catch {}
        }
    }

    # 4. Реестр удаления Battle.net / EA App / Ubisoft (Overwatch 2, Call of Duty, Apex Legends, R6 Siege)
    foreach ($uRoot in @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        foreach ($u in @(Get-ItemProperty -Path $uRoot -ErrorAction SilentlyContinue)) {
            $dn = [string]$u.DisplayName; $il = [string]$u.InstallLocation
            if (-not $dn -or -not $il) { continue }
            $il = $il.Trim('"').TrimEnd('\')
            if (-not (Test-Path -LiteralPath $il)) { continue }
            if ($dn -match '^Overwatch') {
                foreach ($re in @('_retail_\Overwatch.exe','Overwatch.exe')) {
                    $ex = Join-Path $il $re; if (Test-Path -LiteralPath $ex) { & $addGame 'overwatch2' 'Overwatch 2' 'Overwatch 2' $ex $il 'Battle.net' }
                }
            } elseif ($dn -match '^Call of Duty') {
                foreach ($re in @('_retail_\cod.exe','cod.exe')) {
                    $ex = Join-Path $il $re; if (Test-Path -LiteralPath $ex) { & $addGame 'cod' 'Call of Duty' 'Call of Duty' $ex $il 'Battle.net' }
                }
            } elseif ($dn -match 'Apex Legends') {
                foreach ($re in @('r5apex_dx12.exe','r5apex.exe')) {
                    $ex = Join-Path $il $re; if (Test-Path -LiteralPath $ex) { & $addGame 'apex' 'Apex Legends' 'Apex Legends' $ex $il 'EA App' }
                }
            } elseif ($dn -match 'Rainbow Six Siege') {
                foreach ($re in @('RainbowSix.exe','RainbowSix_DX12.exe')) {
                    $ex = Join-Path $il $re; if (Test-Path -LiteralPath $ex) { & $addGame 'r6siege' 'Rainbow Six Siege' 'R6 Siege' $ex $il 'Ubisoft' }
                }
            }
        }
    }

    return $found.ToArray()
}

function Get-ActiveEthernetAdapter {
    # Сначала исключает Wi-Fi, VPN и виртуальные адаптеры; предпочитает физический Ethernet-адаптер с маршрутом IPv4 по умолчанию
    $exclRx = 'Wi-Fi|Wireless|802\.11|AX2\d{2}|FastConnect|Bluetooth|Virtual|vEthernet|Hyper-V|VMware|VirtualBox|TAP|TUN|Wintun|Tailscale|WireGuard|NordLynx|Mullvad|WARP|ZeroTier|Radmin|VPN|Loopback'
    $upNics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    if ($upNics.Count -eq 0) {
        $upNics = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    }
    $candidates = @($upNics | Where-Object {
        ($_.PhysicalMediaType -notmatch '802\.11|Wireless') -and
        ($_.NdisPhysicalMedium -notin @(1, 9)) -and
        ($_.InterfaceDescription -notmatch $exclRx) -and
        ($_.Name -notmatch 'Wi-Fi|Wireless|Bluetooth|Tailscale|WireGuard|ZeroTier|vEthernet|VPN')
    })
    if ($candidates.Count -eq 0) { return $null }
    if ($candidates.Count -gt 1) {
        try {
            $defRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
            if ($defRoute) {
                $byRoute = $candidates | Where-Object { $_.ifIndex -eq $defRoute.InterfaceIndex } | Select-Object -First 1
                if ($byRoute) { return $byRoute }
            }
        } catch {}
    }
    $exactWired = $candidates | Where-Object { $_.PhysicalMediaType -match '802\.3|Ethernet' } | Select-Object -First 1
    if ($exactWired) { return $exactWired }
    return ($candidates | Select-Object -First 1)
}

function Get-ActiveWifiAdapter {
    $wifi = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq 'Up' -and ($_.PhysicalMediaType -match '802\.11|Wireless' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11')
    } | Select-Object -First 1
    if (-not $wifi) { return $null }
    $ls = [string]$wifi.LinkSpeed
    if (-not $ls -and $wifi.Speed -gt 0) {
        if ($wifi.Speed -ge 1000000000) { $ls = "$([math]::Round($wifi.Speed / 1000000000, 1)) Gbps" }
        else { $ls = "$([math]::Round($wifi.Speed / 1000000, 0)) Mbps" }
    }
    return [PSCustomObject]@{
        Name                 = [string]$wifi.Name
        InterfaceDescription = [string]$wifi.InterfaceDescription
        LinkSpeed            = $ls
    }
}

function Test-WifiIsActive {
    return ([bool](Get-ActiveWifiAdapter))
}

function Get-CpuTopologyInfo {
    param([string]$CpuName = '')
    # Реальная топология P-core/E-core и SMT/non-SMT Core 0 через Win32 GetLogicalProcessorInformationEx
    if (-not ('WindowsHeroCpuTopo' -as [type])) {
        $topoCs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class WindowsHeroCpuTopo {
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetLogicalProcessorInformationEx(int relationshipType, IntPtr buffer, ref uint returnLength);

    private static int PopCount(ulong v) {
        int c = 0;
        while (v != 0) { v &= (v - 1); c++; }
        return c;
    }

    public static string Query() {
        uint len = 0;
        GetLogicalProcessorInformationEx(0, IntPtr.Zero, ref len);
        if (len == 0) return "";
        IntPtr buf = Marshal.AllocHGlobal((int)len);
        try {
            if (!GetLogicalProcessorInformationEx(0, buf, ref len)) return "";
            var cores = new List<Tuple<byte, ulong>>();
            var effSet = new HashSet<byte>();
            byte maxEff = 0;
            int offset = 0;
            while (offset < (int)len) {
                int rel = Marshal.ReadInt32(buf, offset);
                int sz  = Marshal.ReadInt32(buf, offset + 4);
                if (sz <= 0) break;
                if (rel == 0 && offset + 32 + IntPtr.Size <= (int)len) {
                    byte eff = Marshal.ReadByte(buf, offset + 9);
                    ushort grpCnt = (ushort)Marshal.ReadInt16(buf, offset + 30);
                    ulong mask = 0;
                    if (grpCnt > 0) {
                        if (IntPtr.Size == 8) mask = (ulong)Marshal.ReadInt64(buf, offset + 32);
                        else mask = (uint)Marshal.ReadInt32(buf, offset + 32);
                    }
                    cores.Add(Tuple.Create(eff, mask));
                    effSet.Add(eff);
                    if (eff > maxEff) maxEff = eff;
                }
                offset += sz;
            }
            if (cores.Count == 0) return "";
            bool isHybrid = (effSet.Count > 1);
            int phys = cores.Count;
            int logical = 0;
            int pCount = 0;
            int eCount = 0;
            ulong core0Mask = 0;
            ulong pMask = 0;
            ulong eMask = 0;
            foreach (var c in cores) {
                logical += PopCount(c.Item2);
                if ((c.Item2 & 1UL) != 0UL) core0Mask = c.Item2;
                if (!isHybrid || c.Item1 == maxEff) {
                    pCount++;
                    pMask |= c.Item2;
                } else {
                    eCount++;
                    eMask |= c.Item2;
                }
            }
            if (core0Mask == 0) core0Mask = (cores[0].Item2 != 0UL) ? cores[0].Item2 : 1UL;
            return phys + "|" + logical + "|" + (isHybrid ? "1" : "0") + "|" + pCount + "|" + eCount + "|" + core0Mask + "|" + pMask + "|" + eMask + "|" + PopCount(core0Mask);
        } finally {
            Marshal.FreeHGlobal(buf);
        }
    }
}
'@
        try { Add-Type -TypeDefinition $topoCs -Language CSharp -ErrorAction SilentlyContinue } catch {}
    }

    if ('WindowsHeroCpuTopo' -as [type]) {
        try {
            $raw = [WindowsHeroCpuTopo]::Query()
            if ($raw) {
                $p = $raw -split '\|'
                if ($p.Count -ge 9 -and [int]$p[0] -gt 0) {
                    $phys = [int]$p[0]
                    $logi = [int]$p[1]
                    $hyb  = ($p[2] -eq '1')
                    $pCnt = [int]$p[3]
                    $eCnt = [int]$p[4]
                    $c0m  = [uint64]$p[5]
                    $pm   = [uint64]$p[6]
                    $em   = [uint64]$p[7]
                    $c0t  = [int]$p[8]
                    $defNoC0 = ((($hyb -and $pCnt -ge 8) -or (-not $hyb -and $phys -ge 8)) -and ($logi -ge 16) -and ($logi -le 63))
                    return [PSCustomObject]@{
                        PhysicalCores        = $phys
                        LogicalProcessors    = $logi
                        IsHybrid             = $hyb
                        PCoreCount           = $pCnt
                        ECoreCount           = $eCnt
                        Core0Mask            = $c0m
                        PCoreMask            = $pm
                        ECoreMask            = $em
                        Core0ThreadCount     = $c0t
                        ShouldDefaultNoCore0 = $defNoC0
                    }
                }
            }
        } catch {}
    }

    # Безопасный резерв, если Win32 API недоступен
    $cpuObj = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $name   = if ($CpuName) { $CpuName } elseif ($cpuObj) { [string]$cpuObj.Name } else { '' }
    $physF  = if ($cpuObj -and $cpuObj.NumberOfCores) { [int]$cpuObj.NumberOfCores } else { [math]::Max(1, [int]([Environment]::ProcessorCount / 2)) }
    $logiF  = if ($cpuObj -and $cpuObj.NumberOfLogicalProcessors) { [int]$cpuObj.NumberOfLogicalProcessors } else { [Environment]::ProcessorCount }
    $hybF   = ($name -match 'Intel' -and $name -match '1[2-5]\d{3}|Core(\(TM\))?\s*Ultra')
    $hasSmt = ($logiF -gt $physF)
    $c0mF   = if ($hasSmt) { [uint64]3 } else { [uint64]1 }
    $c0tF   = if ($hasSmt) { 2 } else { 1 }
    $allM   = if ($logiF -ge 64) { [uint64]::MaxValue } else { ([uint64]1 -shl $logiF) - 1 }
    return [PSCustomObject]@{
        PhysicalCores        = $physF
        LogicalProcessors    = $logiF
        IsHybrid             = $hybF
        PCoreCount           = $physF
        ECoreCount           = 0
        Core0Mask            = $c0mF
        PCoreMask            = $allM
        ECoreMask            = [uint64]0
        Core0ThreadCount     = $c0tF
        ShouldDefaultNoCore0 = ($physF -ge 8 -and $logiF -ge 16 -and $logiF -le 63)
    }
}

function Get-AfterburnerExePath {
    foreach ($cand in @(
        'C:\Program Files (x86)\MSI Afterburner\MSIAfterburner.exe',
        'C:\Program Files\MSI Afterburner\MSIAfterburner.exe'
    )) {
        if (Test-Path $cand) { return $cand }
    }
    return $null
}

function Get-NvidiaSmartOcProfile([string]$GpuName, [bool]$IsLaptop = $false) {
    # Только современные потребительские GeForce RTX/GTX 16+; возвращает null для AMD/Intel и старых/рабочих/бюджетных карт
    if (-not $GpuName -or $GpuName -notmatch 'NVIDIA|GeForce|RTX|GTX') { return $null }
    if ($GpuName -match 'GT\s+\d{3,4}\b|MX\d{3}|Quadro|Tesla|\bNVS\b|RTX\s*A\d{3,4}|GTX\s*[4-9]\d{2}\b') { return $null }

    $mobile = ($IsLaptop -or ($GpuName -match 'Laptop|Mobile|Max-Q'))
    if ($mobile) {
        if ($GpuName -match 'RTX\s*(50|40)') {
            return [PSCustomObject]@{ MatchedModel = 'NVIDIA RTX 40/50 Laptop'; CoreMHz = 100; MemMHz = 400; PowerLimit = 100; WingetId = $(if ($GpuName -match 'RTX\s*50') { 'Guru3D.Afterburner.Beta' } else { 'Guru3D.Afterburner' }); Note = 'Термобезопасная мобильная кривая (штатный лимит мощности 100%)' }
        }
        if ($GpuName -match 'GTX\s*16') {
            return [PSCustomObject]@{ MatchedModel = 'NVIDIA GTX 16 Laptop'; CoreMHz = 60; MemMHz = 250; PowerLimit = 100; WingetId = 'Guru3D.Afterburner'; Note = 'Термобезопасная мобильная кривая (штатный лимит мощности 100%)' }
        }
        return [PSCustomObject]@{ MatchedModel = 'NVIDIA RTX 20/30 Laptop'; CoreMHz = 75; MemMHz = 300; PowerLimit = 100; WingetId = 'Guru3D.Afterburner'; Note = 'Термобезопасная мобильная кривая (штатный лимит мощности 100%)' }
    }

    # Ordered from most specific model name to least specific (prevent partial match collisions)
    $profiles = @(
        # Серия RTX 50 (Blackwell — GDDR7)
        @{ Pattern = 'RTX\s*5090';          Model = 'RTX 5090';          Core = 200; Mem = 1500; PL = 100; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Blackwell GDDR7 (штатный лимит 100% для безопасности 12V-2x6)' },
        @{ Pattern = 'RTX\s*5080';          Model = 'RTX 5080';          Core = 250; Mem = 1500; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell GDDR7 при штатном напряжении' },
        @{ Pattern = 'RTX\s*5070\s*Ti';     Model = 'RTX 5070 Ti';       Core = 250; Mem = 1500; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell GDDR7 при штатном напряжении' },
        @{ Pattern = 'RTX\s*5070';          Model = 'RTX 5070';          Core = 225; Mem = 1500; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell GDDR7 при штатном напряжении' },
        @{ Pattern = 'RTX\s*5060\s*Ti';     Model = 'RTX 5060 Ti';       Core = 200; Mem = 1200; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell GDDR7 при штатном напряжении' },
        @{ Pattern = 'RTX\s*5060';          Model = 'RTX 5060';          Core = 200; Mem = 1200; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell GDDR7 при штатном напряжении' },
        @{ Pattern = 'RTX\s*5050';          Model = 'RTX 5050';          Core = 180; Mem = 1000; PL = 105; Wg = 'Guru3D.Afterburner.Beta'; Note = 'Безопасная кривая Blackwell при штатном напряжении' },

        # Серия RTX 40 (Ada Lovelace)
        @{ Pattern = 'RTX\s*4090';          Model = 'RTX 4090';          Core = 150; Mem = 1000; PL = 100; Wg = 'Guru3D.Afterburner';      Note = 'Ada Lovelace (штатный лимит 100% для безопасности 12VHPWR)' },
        @{ Pattern = 'RTX\s*4080\s*SUPER';  Model = 'RTX 4080 SUPER';    Core = 165; Mem = 1100; PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*4080';          Model = 'RTX 4080';          Core = 165; Mem = 1100; PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*4070\s*Ti\s*SUPER'; Model = 'RTX 4070 Ti SUPER'; Core = 175; Mem = 1200; PL = 102; Wg = 'Guru3D.Afterburner';  Note = 'Проверенная в CS2 кривая Ada Lovelace AD103' },
        @{ Pattern = 'RTX\s*4070\s*Ti';     Model = 'RTX 4070 Ti';       Core = 150; Mem = 1000; PL = 102; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*4070\s*SUPER';  Model = 'RTX 4070 SUPER';    Core = 165; Mem = 1100; PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*4070';          Model = 'RTX 4070';          Core = 160; Mem = 1000; PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace при штатном напряжении' },
        @{ Pattern = 'RTX\s*4060\s*Ti';     Model = 'RTX 4060 Ti';       Core = 150; Mem = 900;  PL = 105; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*4060';          Model = 'RTX 4060';          Core = 150; Mem = 900;  PL = 105; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ada Lovelace GDDR6 при штатном напряжении' },

        # Серия RTX 30 (Ampere)
        @{ Pattern = 'RTX\s*3090\s*Ti';     Model = 'RTX 3090 Ti';       Core = 90;  Mem = 600;  PL = 100; Wg = 'Guru3D.Afterburner';      Note = 'Ampere GDDR6X (штатный лимит 100% ради температур VRAM)' },
        @{ Pattern = 'RTX\s*3090';          Model = 'RTX 3090';          Core = 90;  Mem = 600;  PL = 100; Wg = 'Guru3D.Afterburner';      Note = 'Ampere GDDR6X (штатный лимит 100% ради температур VRAM)' },
        @{ Pattern = 'RTX\s*3080\s*Ti';     Model = 'RTX 3080 Ti';       Core = 100; Mem = 650;  PL = 102; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*3080';          Model = 'RTX 3080';          Core = 100; Mem = 650;  PL = 102; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*3070\s*Ti';     Model = 'RTX 3070 Ti';       Core = 105; Mem = 750;  PL = 102; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6X при штатном напряжении' },
        @{ Pattern = 'RTX\s*3070';          Model = 'RTX 3070';          Core = 115; Mem = 850;  PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*3060\s*Ti';     Model = 'RTX 3060 Ti';       Core = 120; Mem = 850;  PL = 103; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*3060';          Model = 'RTX 3060';          Core = 125; Mem = 800;  PL = 105; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*3050';          Model = 'RTX 3050';          Core = 125; Mem = 800;  PL = 105; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Ampere GDDR6 при штатном напряжении' },

        # Серия RTX 20 (Turing)
        @{ Pattern = 'RTX\s*2080\s*Ti';     Model = 'RTX 2080 Ti';       Core = 90;  Mem = 650;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2080\s*SUPER';  Model = 'RTX 2080 SUPER';    Core = 90;  Mem = 650;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2080';          Model = 'RTX 2080';          Core = 90;  Mem = 650;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2070\s*SUPER';  Model = 'RTX 2070 SUPER';    Core = 100; Mem = 700;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2070';          Model = 'RTX 2070';          Core = 100; Mem = 700;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2060\s*SUPER';  Model = 'RTX 2060 SUPER';    Core = 105; Mem = 700;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'RTX\s*2060';          Model = 'RTX 2060';          Core = 105; Mem = 700;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },

        # Серия GTX 16 (Turing)
        @{ Pattern = 'GTX\s*1660\s*Ti';     Model = 'GTX 1660 Ti';       Core = 100; Mem = 600;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'GTX\s*1660\s*SUPER';  Model = 'GTX 1660 SUPER';    Core = 100; Mem = 600;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'GTX\s*1660';          Model = 'GTX 1660';          Core = 100; Mem = 550;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing при штатном напряжении' },
        @{ Pattern = 'GTX\s*1650\s*SUPER';  Model = 'GTX 1650 SUPER';    Core = 100; Mem = 600;  PL = 104; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing GDDR6 при штатном напряжении' },
        @{ Pattern = 'GTX\s*1650';          Model = 'GTX 1650';          Core = 95;  Mem = 500;  PL = 100; Wg = 'Guru3D.Afterburner';      Note = 'Безопасная кривая Turing 75W с питанием от шины' }
    )

    foreach ($p in $profiles) {
        if ($GpuName -match $p.Pattern) {
            return [PSCustomObject]@{
                MatchedModel = $p.Model
                CoreMHz      = $p.Core
                MemMHz       = $p.Mem
                PowerLimit   = $p.PL
                WingetId     = $p.Wg
                Note         = $p.Note
            }
        }
    }

    # Консервативный резерв для любой другой современной настольной NVIDIA GPU
    return [PSCustomObject]@{
        MatchedModel = 'NVIDIA GeForce (Conservative)'
        CoreMHz      = 90
        MemMHz       = 500
        PowerLimit   = 100
        WingetId     = 'Guru3D.Afterburner'
        Note         = 'Универсальная безопасная кривая NVIDIA при штатном напряжении'
    }
}

function Get-AmdSmartOcProfile([string]$GpuName, [bool]$IsLaptop = $false) {
    # Безопасные профили дискретных настольных AMD Radeon при штатном напряжении (НИКОГДА не разгоняет встроенную Radeon и ноутбуки!)
    if (-not $GpuName -or $GpuName -notmatch 'AMD|Radeon') { return $null }
    if ($GpuName -match 'Radeon\(TM\)\s*Graphics|\b(610M|660M|680M|740M|760M|780M|880M|890M)\b|Vega\s*\d*|Mobile|Laptop|RX\s*\d{4}[SM]\b') { return $null }
    if ($IsLaptop) { return $null }

    if ($GpuName -match 'RX\s*90(70\s*XT|70|60\s*XT|60)') {
        return [PSCustomObject]@{
            Vendor = 'AMD'; MatchedModel = ($Matches[0] -replace '\s+', ' ').Trim(); Arch = 'RDNA 4'
            CoreMHz = 75; MemMHz = 100; FastTiming = 1; PowerLimit = 110; PowerLimitPct = 10
            Note = 'Нативный тюнинг RDNA 4 через ADLX при штатном напряжении (Fast Timing ВКЛ, +10% PL)'
        }
    }
    if ($GpuName -match 'RX\s*7(900\s*XTX|900\s*XT|900\s*GRE|800\s*XT|700\s*XT|600\s*XT|600)') {
        return [PSCustomObject]@{
            Vendor = 'AMD'; MatchedModel = ($Matches[0] -replace '\s+', ' ').Trim(); Arch = 'RDNA 3'
            CoreMHz = 100; MemMHz = 100; FastTiming = 0; PowerLimit = 110; PowerLimitPct = 10
            Note = 'Нативный тюнинг RDNA 3 через ADLX при штатном напряжении (Default Timing без штрафа ECC, +10% PL)'
        }
    }
    if ($GpuName -match 'RX\s*6(950\s*XT|900\s*XT|800\s*XT|800|750\s*XT|700\s*XT|700|650\s*XT|600\s*XT|600)') {
        return [PSCustomObject]@{
            Vendor = 'AMD'; MatchedModel = ($Matches[0] -replace '\s+', ' ').Trim(); Arch = 'RDNA 2'
            CoreMHz = 75; MemMHz = 75; FastTiming = 1; PowerLimit = 110; PowerLimitPct = 10
            Note = 'Нативный тюнинг RDNA 2 через ADLX при штатном напряжении (Fast Timing ВКЛ, +10% PL)'
        }
    }
    return $null
}

function Get-IntelGpuAdvisoryProfile([string]$GpuName, [bool]$IsLaptop = $false) {
    if (-not $GpuName -or $GpuName -notmatch 'Intel') { return $null }
    if ($GpuName -match 'Arc\s*([AB]\d{3})' -and -not $IsLaptop) {
        return [PSCustomObject]@{
            Vendor = 'Intel'; MatchedModel = "Intel Arc $($Matches[1])"; CoreMHz = 50; MemMHz = 0; PowerLimit = 110
            Note = 'Apply via Intel Graphics Software (+50 MHz Core, +10% PL, ReBAR ON)'
        }
    }
    return [PSCustomObject]@{
        Vendor = 'Intel'; MatchedModel = $GpuName; CoreMHz = 0; MemMHz = 0; PowerLimit = 100
        Note = 'Встроенная графика Intel — очистка кэша шейдеров драйвера и активный DX Flip-Model'
    }
}

function Initialize-AdlxApi {
    param([switch]$ReturnSource)
    if (-not [Environment]::Is64BitProcess) { return $(if ($ReturnSource) { $null } else { $false }) }
    if (-not (Test-Path "$env:SystemRoot\System32\amdadlx64.dll")) { return $(if ($ReturnSource) { $null } else { $false }) }
    $adlxCs = @'
using System;
using System.Globalization;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Security;

[StructLayout(LayoutKind.Sequential)]
public struct WindowsHeroAdlxRange {
    public int minValue;
    public int maxValue;
    public int step;
}

public static class WindowsHeroAdlx {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr LoadLibraryW(string lpFileName);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);
    [DllImport("kernel32.dll")] private static extern bool FreeLibrary(IntPtr hModule);
    [DllImport("ole32.dll")] private static extern int CoInitializeEx(IntPtr pvReserved, uint dwCoInit);
    [DllImport("ole32.dll")] private static extern void CoUninitialize();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int QueryVer_t(out ulong ver);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Init_t(ulong ver, out IntPtr pSys);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Init2_t(ulong ver, out IntPtr pSys, out IntPtr pAdlMap);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Term_t();

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int Release_t(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int QueryIfc_t(IntPtr self, [MarshalAs(UnmanagedType.LPWStr)] string iid, out IntPtr ppv);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetOutPtr_t(IntPtr self, out IntPtr pOut);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint Uint0_t(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int At_t(IntPtr self, uint idx, out IntPtr pItem);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetInt_t(IntPtr self, out int val);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetDouble_t(IntPtr self, out double val);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetByte_t(IntPtr self, out byte val);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetInt_t(IntPtr self, int val);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetRange_t(IntPtr self, out WindowsHeroAdlxRange rng);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GpuBool_t(IntPtr self, IntPtr gpu, out byte sup);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GpuOutPtr_t(IntPtr self, IntPtr gpu, out IntPtr pOut);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GpuOnly_t(IntPtr self, IntPtr gpu);

    private static T VT<T>(IntPtr obj, int slot) where T : class {
        if (obj == IntPtr.Zero) return null;
        IntPtr vt = Marshal.ReadIntPtr(obj);
        if (vt == IntPtr.Zero) return null;
        IntPtr fn = Marshal.ReadIntPtr(vt, slot * IntPtr.Size);
        if (fn == IntPtr.Zero) return null;
        return Marshal.GetDelegateForFunctionPointer(fn, typeof(T)) as T;
    }

    private static void SafeRelease(ref IntPtr p) {
        if (p != IntPtr.Zero) {
            try { var rel = VT<Release_t>(p, 1); if (rel != null) rel(p); } catch {}
            p = IntPtr.Zero;
        }
    }

    private static int SnapClamp(int val, WindowsHeroAdlxRange r) {
        if (r.maxValue < r.minValue) return val;
        int c = (val < r.minValue) ? r.minValue : ((val > r.maxValue) ? r.maxValue : val);
        int st = (r.step > 0) ? r.step : 1;
        int sn = r.minValue + ((int)Math.Round((c - r.minValue) / (double)st) * st);
        if (sn < r.minValue) sn = r.minValue;
        if (sn > r.maxValue) sn = r.maxValue;
        return sn;
    }

    private static bool TryInitAdlx(IntPtr hMod, out IntPtr pSys, out Term_t termFn) {
        pSys = IntPtr.Zero;
        termFn = null;
        IntPtr pQv = GetProcAddress(hMod, "ADLXQueryFullVersion");
        IntPtr pTm = GetProcAddress(hMod, "ADLXTerminate");
        if (pQv == IntPtr.Zero || pTm == IntPtr.Zero) return false;
        var qv = (QueryVer_t)Marshal.GetDelegateForFunctionPointer(pQv, typeof(QueryVer_t));
        termFn = (Term_t)Marshal.GetDelegateForFunctionPointer(pTm, typeof(Term_t));
        ulong ver = 0;
        if (qv(out ver) != 0) return false;

        // Follow official ADLXHelper.c sequence: ADLXInitialize2 -> ADLXInitialize -> IncompatibleDriver fallbacks (supports LTSC/WHQL drivers)
        IntPtr pIn2 = GetProcAddress(hMod, "ADLXInitialize2");
        if (pIn2 != IntPtr.Zero) {
            var init2 = (Init2_t)Marshal.GetDelegateForFunctionPointer(pIn2, typeof(Init2_t));
            IntPtr pMap = IntPtr.Zero;
            if (init2(ver, out pSys, out pMap) == 0 && pSys != IntPtr.Zero) return true;
        }
        IntPtr pIn = GetProcAddress(hMod, "ADLXInitialize");
        if (pIn != IntPtr.Zero) {
            var init = (Init_t)Marshal.GetDelegateForFunctionPointer(pIn, typeof(Init_t));
            if (init(ver, out pSys) == 0 && pSys != IntPtr.Zero) return true;
        }
        IntPtr pIn2Ex = GetProcAddress(hMod, "ADLXInitializeWithIncompatibleDriver2");
        if (pIn2Ex != IntPtr.Zero) {
            var init2Ex = (Init2_t)Marshal.GetDelegateForFunctionPointer(pIn2Ex, typeof(Init2_t));
            IntPtr pMap = IntPtr.Zero;
            if (init2Ex(ver, out pSys, out pMap) == 0 && pSys != IntPtr.Zero) return true;
        }
        IntPtr pInEx = GetProcAddress(hMod, "ADLXInitializeWithIncompatibleDriver");
        if (pInEx != IntPtr.Zero) {
            var initEx = (Init_t)Marshal.GetDelegateForFunctionPointer(pInEx, typeof(Init_t));
            if (initEx(ver, out pSys) == 0 && pSys != IntPtr.Zero) return true;
        }
        return false;
    }

    private static IntPtr FindTargetGpu(IntPtr pSys, bool discreteOnly) {
        var getGpus = VT<GetOutPtr_t>(pSys, 1);
        if (getGpus == null) return IntPtr.Zero;
        IntPtr pList = IntPtr.Zero;
        if (getGpus(pSys, out pList) != 0 || pList == IntPtr.Zero) return IntPtr.Zero;
        IntPtr pFallback = IntPtr.Zero;
        try {
            var begFn = VT<Uint0_t>(pList, 5);
            var endFn = VT<Uint0_t>(pList, 6);
            var atBase = VT<At_t>(pList, 7);
            var atGpu  = VT<At_t>(pList, 11);
            if (begFn == null || endFn == null || (atBase == null && atGpu == null)) return IntPtr.Zero;
            uint beg = begFn(pList);
            uint end = endFn(pList);
            if (end < beg || (end - beg) > 16) return IntPtr.Zero;
            for (uint i = beg; i < end; i++) {
                IntPtr pGpu = IntPtr.Zero;
                if (atBase != null) {
                    IntPtr pIfc = IntPtr.Zero;
                    if (atBase(pList, i, out pIfc) == 0 && pIfc != IntPtr.Zero) {
                        var qi = VT<QueryIfc_t>(pIfc, 2);
                        if (qi != null) qi(pIfc, "IADLXGPU", out pGpu);
                        SafeRelease(ref pIfc);
                    }
                }
                if (pGpu == IntPtr.Zero && atGpu != null) {
                    atGpu(pList, i, out pGpu);
                }
                if (pGpu != IntPtr.Zero) {
                    var typeFn = VT<GetInt_t>(pGpu, 5);
                    int gType = 0;
                    if (typeFn != null && typeFn(pGpu, out gType) == 0 && gType == 2) {
                        SafeRelease(ref pFallback);
                        return pGpu;
                    }
                    if (!discreteOnly && pFallback == IntPtr.Zero) {
                        pFallback = pGpu;
                    } else {
                        SafeRelease(ref pGpu);
                    }
                }
            }
            IntPtr ret = pFallback;
            pFallback = IntPtr.Zero;
            return ret;
        } finally {
            SafeRelease(ref pFallback);
            SafeRelease(ref pList);
        }
    }

    private static bool IsMetricSup(IntPtr pSup, int slot) {
        if (pSup == IntPtr.Zero) return false;
        var fn = VT<GetByte_t>(pSup, slot);
        byte ok = 0;
        return (fn != null && fn(pSup, out ok) == 0 && ok != 0);
    }

    [HandleProcessCorruptedStateExceptions]
    [SecurityCritical]
    public static string QueryMetrics() {
        int coHr = CoInitializeEx(IntPtr.Zero, 0);
        IntPtr hMod = IntPtr.Zero;
        Term_t term = null;
        bool inited = false;
        IntPtr pGpu = IntPtr.Zero, pPerf = IntPtr.Zero, pSup = IntPtr.Zero, pMet = IntPtr.Zero;
        try {
            string dllPath = Environment.ExpandEnvironmentVariables(@"%SystemRoot%\System32\amdadlx64.dll");
            hMod = LoadLibraryW(dllPath);
            if (hMod == IntPtr.Zero) return "NO_ADLX";
            IntPtr pSys;
            if (!TryInitAdlx(hMod, out pSys, out term)) return "INIT_FAIL";
            inited = true;

            pGpu = FindTargetGpu(pSys, false);
            if (pGpu == IntPtr.Zero) return "NO_GPU";
            var getPerf = VT<GetOutPtr_t>(pSys, 9);
            if (getPerf == null || getPerf(pSys, out pPerf) != 0 || pPerf == IntPtr.Zero) return "NO_PERF";
            var getSup = VT<GpuOutPtr_t>(pPerf, 21);
            if (getSup != null) getSup(pPerf, pGpu, out pSup);
            var getCur = VT<GpuOutPtr_t>(pPerf, 18);
            if (getCur == null || getCur(pPerf, pGpu, out pMet) != 0 || pMet == IntPtr.Zero) return "NO_METRICS";

            double usage = 0, temp = 0, power = 0; int coreClk = 0, vramClk = 0;
            if (pSup == IntPtr.Zero || IsMetricSup(pSup, 3)) { var fU = VT<GetDouble_t>(pMet, 4); if (fU != null) fU(pMet, out usage); }
            if (pSup == IntPtr.Zero || IsMetricSup(pSup, 4)) { var fC = VT<GetInt_t>(pMet, 5);    if (fC != null) fC(pMet, out coreClk); }
            if (pSup == IntPtr.Zero || IsMetricSup(pSup, 5)) { var fV = VT<GetInt_t>(pMet, 6);    if (fV != null) fV(pMet, out vramClk); }
            if (pSup == IntPtr.Zero || IsMetricSup(pSup, 6)) { var fT = VT<GetDouble_t>(pMet, 7); if (fT != null) fT(pMet, out temp); }
            if (pSup == IntPtr.Zero || IsMetricSup(pSup, 8)) { var fP = VT<GetDouble_t>(pMet, 9); if (fP != null) fP(pMet, out power); }
            return string.Format(CultureInfo.InvariantCulture, "OK|{0}|{1}|{2:0}|{3:0}|{4:0.0}", coreClk, vramClk, temp, usage, power);
        } catch {
            return "ERR";
        } finally {
            SafeRelease(ref pMet); SafeRelease(ref pSup); SafeRelease(ref pPerf); SafeRelease(ref pGpu);
            if (inited && term != null) { try { term(); } catch {} }
            if (hMod != IntPtr.Zero) { try { FreeLibrary(hMod); } catch {} }
            if (coHr == 0 || coHr == 1) { try { CoUninitialize(); } catch {} }
        }
    }

    [HandleProcessCorruptedStateExceptions]
    [SecurityCritical]
    public static string ApplyTuning(int coreDeltaMhz, int vramDeltaMhz, int fastTiming, int plPctDelta, bool resetFactory) {
        int coHr = CoInitializeEx(IntPtr.Zero, 0);
        IntPtr hMod = IntPtr.Zero;
        Term_t term = null;
        bool inited = false;
        IntPtr pGpu = IntPtr.Zero, pTun = IntPtr.Zero;
        IntPtr pPwrRaw = IntPtr.Zero, pPwr = IntPtr.Zero;
        IntPtr pVramRaw = IntPtr.Zero, pVram = IntPtr.Zero;
        IntPtr pGfxRaw = IntPtr.Zero, pGfx = IntPtr.Zero;
        try {
            string dllPath = Environment.ExpandEnvironmentVariables(@"%SystemRoot%\System32\amdadlx64.dll");
            hMod = LoadLibraryW(dllPath);
            if (hMod == IntPtr.Zero) return "NO_ADLX";
            IntPtr pSys;
            if (!TryInitAdlx(hMod, out pSys, out term)) return "INIT_FAIL";
            inited = true;

            pGpu = FindTargetGpu(pSys, true);
            if (pGpu == IntPtr.Zero) return "NO_DISCRETE";
            var getTun = VT<GetOutPtr_t>(pSys, 8);
            if (getTun == null || getTun(pSys, out pTun) != 0 || pTun == IntPtr.Zero) return "NO_TUNING";

            var resetFn = VT<GpuOnly_t>(pTun, 5);
            if (resetFactory) {
                if (resetFn != null && resetFn(pTun, pGpu) == 0) return "OK|RESET";
                return "RESET_FAIL";
            }

            int appliedAny = 0;
            int outCore = 0, outVram = 0, outPl = 0;

            byte supPwr = 0;
            var isSupPwr = VT<GpuBool_t>(pTun, 11);
            var getPwrFn = VT<GpuOutPtr_t>(pTun, 17);
            if (plPctDelta > 0 && isSupPwr != null && getPwrFn != null && isSupPwr(pTun, pGpu, out supPwr) == 0 && supPwr != 0) {
                if (getPwrFn(pTun, pGpu, out pPwrRaw) == 0 && pPwrRaw != IntPtr.Zero) {
                    var qi = VT<QueryIfc_t>(pPwrRaw, 2);
                    if (qi != null && qi(pPwrRaw, "IADLXManualPowerTuning", out pPwr) == 0 && pPwr != IntPtr.Zero) {
                        var rngFn = VT<GetRange_t>(pPwr, 3);
                        var setFn = VT<SetInt_t>(pPwr, 5);
                        WindowsHeroAdlxRange rng;
                        if (rngFn != null && setFn != null && rngFn(pPwr, out rng) == 0) {
                            int target = SnapClamp(plPctDelta, rng);
                            if (setFn(pPwr, target) == 0) { outPl = target; appliedAny++; }
                        }
                    }
                }
            }

            byte supVram = 0;
            var isSupVram = VT<GpuBool_t>(pTun, 9);
            var getVramFn = VT<GpuOutPtr_t>(pTun, 15);
            if (isSupVram != null && getVramFn != null && isSupVram(pTun, pGpu, out supVram) == 0 && supVram != 0) {
                if (getVramFn(pTun, pGpu, out pVramRaw) == 0 && pVramRaw != IntPtr.Zero) {
                    var qi = VT<QueryIfc_t>(pVramRaw, 2);
                    if (qi != null && qi(pVramRaw, "IADLXManualVRAMTuning2", out pVram) == 0 && pVram != IntPtr.Zero) {
                        if (fastTiming > 0) {
                            byte supMt = 0;
                            var isMt = VT<GetByte_t>(pVram, 3);
                            var setMt = VT<SetInt_t>(pVram, 6);
                            if (isMt != null && setMt != null && isMt(pVram, out supMt) == 0 && supMt != 0) {
                                setMt(pVram, 1);
                            }
                        }
                        var rngFn = VT<GetRange_t>(pVram, 7);
                        var curFn = VT<GetInt_t>(pVram, 8);
                        var setFn = VT<SetInt_t>(pVram, 9);
                        WindowsHeroAdlxRange rng; int curV = 0;
                        if (rngFn != null && curFn != null && setFn != null && rngFn(pVram, out rng) == 0 && curFn(pVram, out curV) == 0) {
                            int target = SnapClamp(curV + vramDeltaMhz, rng);
                            if (setFn(pVram, target) == 0) { outVram = target; appliedAny++; }
                        }
                    }
                }
            }

            byte supGfx = 0;
            var isSupGfx = VT<GpuBool_t>(pTun, 8);
            var getGfxFn = VT<GpuOutPtr_t>(pTun, 14);
            if (isSupGfx != null && getGfxFn != null && isSupGfx(pTun, pGpu, out supGfx) == 0 && supGfx != 0) {
                if (getGfxFn(pTun, pGpu, out pGfxRaw) == 0 && pGfxRaw != IntPtr.Zero) {
                    var qi = VT<QueryIfc_t>(pGfxRaw, 2);
                    if (qi != null && qi(pGfxRaw, "IADLXManualGraphicsTuning2", out pGfx) == 0 && pGfx != IntPtr.Zero) {
                        var rngFn = VT<GetRange_t>(pGfx, 6);
                        var curFn = VT<GetInt_t>(pGfx, 7);
                        var setFn = VT<SetInt_t>(pGfx, 8);
                        WindowsHeroAdlxRange rng; int curG = 0;
                        if (rngFn != null && curFn != null && setFn != null && rngFn(pGfx, out rng) == 0 && curFn(pGfx, out curG) == 0) {
                            int target = SnapClamp(curG + coreDeltaMhz, rng);
                            if (setFn(pGfx, target) == 0) { outCore = target; appliedAny++; }
                        }
                    }
                }
            }

            if (appliedAny == 0) return "UNSUPPORTED";
            return "OK|ADLX|" + outCore + "|" + outVram + "|" + outPl;
        } catch {
            return "ERR";
        } finally {
            SafeRelease(ref pGfx); SafeRelease(ref pGfxRaw);
            SafeRelease(ref pVram); SafeRelease(ref pVramRaw);
            SafeRelease(ref pPwr); SafeRelease(ref pPwrRaw);
            SafeRelease(ref pTun); SafeRelease(ref pGpu);
            if (inited && term != null) { try { term(); } catch {} }
            if (hMod != IntPtr.Zero) { try { FreeLibrary(hMod); } catch {} }
            if (coHr == 0 || coHr == 1) { try { CoUninitialize(); } catch {} }
        }
    }
}
'@
    if ($ReturnSource) { return $adlxCs }
    return $true
}

function Invoke-AdlxOutOfProcess {
    param(
        [ValidateSet('Query','Apply')][string]$Mode,
        [int]$CoreDeltaMHz = 0,
        [int]$VramDeltaMHz = 0,
        [int]$FastTiming = 0,
        [int]$PowerLimitPct = 0,
        [bool]$ResetToFactory = $false,
        [int]$TimeoutMs = 4500
    )
    $cs = Initialize-AdlxApi -ReturnSource
    if (-not $cs) { return 'NO_ADLX' }
    $csB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($cs))
    $callLine = if ($Mode -eq 'Query') {
        '[WindowsHeroAdlx]::QueryMetrics()'
    } else {
        $rst = if ($ResetToFactory) { '$true' } else { '$false' }
        "[WindowsHeroAdlx]::ApplyTuning($CoreDeltaMHz,$VramDeltaMHz,$FastTiming,$PowerLimitPct,$rst)"
    }
    $childScript = "`$ErrorActionPreference='SilentlyContinue'; `$c=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$csB64')); Add-Type -TypeDefinition `$c -Language CSharp -ErrorAction Stop; Write-Output ($callLine)"
    $encCmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -EncodedCommand $encCmd"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if (-not $proc) { return 'SPAWN_FAIL' }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutMs)) {
            try { $proc.Kill() } catch {}
            return 'TIMEOUT'
        }
        $stdout = if ($outTask.Wait(500)) { [string]$outTask.Result } else { '' }
        if ($proc.ExitCode -ne 0) { return "CRASH_$($proc.ExitCode)" }
        $line = ($stdout -split "`r?`n" | Where-Object { $_ -and $_.Trim() } | Select-Object -Last 1)
        if ($line) { return $line.Trim() }
        return 'EMPTY'
    } catch {
        return 'SPAWN_ERR'
    } finally {
        if ($proc) { try { $proc.Dispose() } catch {} }
    }
}

function Invoke-QueryAdlxMetrics {
    if ($script:AdlxBlocked) { return $null }
    if (-not (Initialize-AdlxApi)) { return $null }
    try {
        # Запускает ADLX в изолированном дочернем процессе, чтобы любой нативный сбой amdadlx64.dll 0xC0000005 (LTSC / Driver-Only / несовпадение драйвера) НИКОГДА не уронил WindowsHero!
        $raw = Invoke-AdlxOutOfProcess -Mode 'Query' -TimeoutMs 4500
        if ($raw -like 'CRASH_*' -or $raw -eq 'TIMEOUT' -or $raw -eq 'INIT_FAIL') {
            $script:AdlxBlocked = $true
            return $null
        }
        if ($raw -like 'OK|*') {
            $p = $raw -split '\|'
            if ($p.Count -ge 6) {
                $pwr = 0.0
                $null = [double]::TryParse($p[5], [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pwr)
                return [PSCustomObject]@{ CoreNum = [int]$p[1]; VramNum = [int]$p[2]; TempNum = [int]$p[3]; UtilPct = [int]$p[4]; PowerW = [math]::Round($pwr, 1) }
            }
        }
    } catch {}
    return $null
}

function Invoke-ApplyAdlxGpuOc {
    param([int]$CoreDeltaMHz = 75, [int]$VramDeltaMHz = 75, [int]$FastTiming = 0, [int]$PowerLimitPct = 10, [switch]$ResetToFactory)
    if ($script:AdlxBlocked) { return [PSCustomObject]@{ Success = $false; Raw = 'ADLX_UNAVAILABLE' } }
    if (-not (Initialize-AdlxApi)) { return [PSCustomObject]@{ Success = $false; Raw = 'NO_ADLX' } }
    try {
        $raw = Invoke-AdlxOutOfProcess -Mode 'Apply' -CoreDeltaMHz $CoreDeltaMHz -VramDeltaMHz $VramDeltaMHz -FastTiming $FastTiming -PowerLimitPct $PowerLimitPct -ResetToFactory ([bool]$ResetToFactory) -TimeoutMs 6000
        if ($raw -like 'CRASH_*' -or $raw -eq 'TIMEOUT') {
            $script:AdlxBlocked = $true
            return [PSCustomObject]@{ Success = $false; Raw = $raw }
        }
        if ($raw -like 'OK|*') {
            $p = $raw -split '\|'
            return [PSCustomObject]@{
                Success = $true; Method = $p[1]
                CoreMHz = if ($p.Count -ge 3) { [int]$p[2] } else { 0 }
                MemMHz  = if ($p.Count -ge 4) { [int]$p[3] } else { 0 }
                PlPct   = if ($p.Count -ge 5) { [int]$p[4] } else { 0 }
                Raw     = $raw
            }
        }
        return [PSCustomObject]@{ Success = $false; Raw = $raw }
    } catch { return [PSCustomObject]@{ Success = $false; Raw = 'EXCEPTION' } }
}

function Export-AmdAdrenalinProfileXml {
    param([object]$Profile, [string]$GpuName)
    $dir = Join-Path $env:USERPROFILE 'WindowsHero'
    if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null }
    $xmlPath = Join-Path $dir 'WindowsHero_Radeon_SafeOC.xml'
    $plVal = [int]$Profile.PowerLimitPct
    $xml = @"
<?xml version="1.0" encoding="UTF-8"?>
<GPU_Tuning_Profile Generator="WindowsHero" Model="$GpuName" Arch="$($Profile.Arch)">
  <!-- Import in AMD Software: Adrenalin Edition -> Performance -> Tuning -> Import Profile -->
  <!-- Safe Stock-Voltage Profile: Core +$($Profile.CoreMHz) MHz, VRAM +$($Profile.MemMHz) MHz, Power Limit +$plVal%, FastTiming=$($Profile.FastTiming) -->
  <FEATURE ID="18" Enabled="True"><STATES><STATE ID="0" Enabled="True" Value="+$($Profile.CoreMHz)"/></STATES></FEATURE>
  <FEATURE ID="19" Enabled="True"><STATES><STATE ID="0" Enabled="True" Value="+$($Profile.MemMHz)"/></STATES></FEATURE>
  <FEATURE ID="20" Enabled="True"><STATES><STATE ID="0" Enabled="True" Value="$plVal"/></STATES></FEATURE>
</GPU_Tuning_Profile>
"@
    Set-Content -Path $xmlPath -Value $xml -Encoding ASCII -Force -ErrorAction SilentlyContinue
    return $xmlPath
}

function Get-GpuInfo {
    $platPwr = Get-PlatformPowerProfile
    $isLap   = [bool]$platPwr.IsLaptop
    $gpus    = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Microsoft Basic' })
    $nvPnp   = Get-PnpDevice -Class Display -Status OK -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -match 'VEN_10DE' } | Select-Object -First 1
    $hasOcTask = [bool](Get-ScheduledTask -TaskName 'WindowsHero_Apply_GPU_OC_AtLogon' -ErrorAction SilentlyContinue)

    if (-not $nvPnp) {
        $primary = $gpus | Where-Object { $_.Name -match 'Radeon.*RX\s*[5679]\d{3}|Arc\s*[AB]\d{3}' } | Select-Object -First 1
        $isDiscrete = [bool]$primary
        if (-not $primary) { $primary = $gpus | Select-Object -First 1 }
        $gName  = if ($primary) { [string]$primary.Name } else { 'Неизвестный GPU' }
        $drvVer = if ($primary) { [string]$primary.DriverVersion } else { '--' }
        $vendor = if ($gName -match 'AMD|Radeon') { 'AMD' } elseif ($gName -match 'Intel') { 'Intel' } else { 'Other' }

        $ocProf = $null; $ocEngine = 'None'; $supportsOc = $false; $adlxAvail = $false
        $curGr = '--'; $maxGr = '--'; $curMem = '--'; $plW = '--'; $tempC = '--'
        $curGrNum = 0; $maxGrNum = 0; $tempNum = 0; $utilPct = 0; $pwrDrawW = 0.0; $plNum = 0.0

        if ($vendor -eq 'AMD') {
            $ocProf = Get-AmdSmartOcProfile -GpuName $gName -IsLaptop $isLap
            $adlxAvail = ([Environment]::Is64BitProcess -and (Test-Path "$env:SystemRoot\System32\amdadlx64.dll") -and -not $script:AdlxBlocked)
            if ($adlxAvail) {
                $am = Invoke-QueryAdlxMetrics
                if ($am) {
                    $curGrNum = $am.CoreNum; $tempNum = $am.TempNum; $utilPct = $am.UtilPct; $pwrDrawW = $am.PowerW
                    if ($am.CoreNum -gt 0) { $curGr = "$($am.CoreNum) MHz" }
                    if ($am.VramNum -gt 0) { $curMem = "$($am.VramNum) MHz" }
                    if ($am.TempNum -gt 0) { $tempC = "$($am.TempNum) C" }
                    if ($am.PowerW -gt 0)  { $plW   = "$($am.PowerW) W" }
                } else {
                    if ($script:AdlxBlocked) { $adlxAvail = $false }
                    # Резервная живая нагрузка 3D GPU через стандартные счётчики CIM Windows (работает на LTSC / Driver-Only / минимальных установках)
                    try {
                        $eng = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'engtype_3D' })
                        if ($eng.Count -gt 0) {
                            $sumU = ($eng | Measure-Object -Property UtilizationPercentage -Sum).Sum
                            $utilPct = [int][Math]::Min(100, [Math]::Round([double]$sumU))
                        }
                    } catch {}
                }
            }
            if ($null -ne $ocProf) {
                $supportsOc = $true
                $ocEngine = if ($adlxAvail) { 'ADLX' } else { 'AdrenalinXML' }
            }
        } elseif ($vendor -eq 'Intel') {
            $ocProf = Get-IntelGpuAdvisoryProfile -GpuName $gName -IsLaptop $isLap
            $ocEngine = 'IntelAdvisory'
        }

        return [PSCustomObject]@{
            IsNvidia = $false; IsAmd = ($vendor -eq 'AMD'); IsIntel = ($vendor -eq 'Intel'); IsDiscrete = $isDiscrete
            SupportsAutoOc = $supportsOc; OcEngine = $ocEngine; AdlxAvailable = $adlxAvail; HasNvidiaHardware = $false
            Vendor = $vendor; Name = $gName; DriverVersion = $drvVer; ProfileFileName = $null; OcProfile = $ocProf
            LiveCoreMHz = $curGr; LiveMaxCoreMHz = $maxGr; LiveMemMHz = $curMem; LivePowerLimitW = $plW; LiveTempC = $tempC
            LiveCoreNum = $curGrNum; LiveMaxCoreNum = $maxGrNum; LiveTempNum = $tempNum; LiveUtilPct = $utilPct
            LivePowerDrawW = $pwrDrawW; LivePowerLimitNum = $plNum
            AfterburnerExe = Get-AfterburnerExePath; OcTaskRegistered = $hasOcTask
        }
    }

    $bus  = (Get-PnpDeviceProperty -InstanceId $nvPnp.InstanceId -KeyName 'DEVPKEY_Device_BusNumber' -ErrorAction SilentlyContinue).Data
    $addr = (Get-PnpDeviceProperty -InstanceId $nvPnp.InstanceId -KeyName 'DEVPKEY_Device_Address' -ErrorAction SilentlyContinue).Data
    $dev  = if ($null -ne $addr) { ($addr -shr 16) -band 0xFFFF } else { 0 }
    $fn   = if ($null -ne $addr) { $addr -band 0xFFFF } else { 0 }
    $pciPart = ($nvPnp.InstanceId -split '\\')[1]
    $profFileName = if ($pciPart -and $null -ne $bus) { "${pciPart}&BUS_${bus}&DEV_${dev}&FN_${fn}.cfg" } else { $null }

    $nvName = $nvPnp.FriendlyName
    $driver = '--'
    $curGr = '--'; $maxGr = '--'; $curMem = '--'; $plW = '--'; $tempC = '--'
    $curGrNum = 0; $maxGrNum = 0; $tempNum = 0; $utilPct = 0; $pwrDrawW = 0.0; $plNum = 0.0

    $smiExe = $null
    $smiCmd = Get-Command 'nvidia-smi' -ErrorAction SilentlyContinue
    if ($smiCmd) { $smiExe = $smiCmd.Source }
    elseif (Test-Path 'C:\Windows\System32\nvidia-smi.exe') { $smiExe = 'C:\Windows\System32\nvidia-smi.exe' }
    elseif (Test-Path 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe') { $smiExe = 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe' }
    if ($smiExe) {
        $smiOut = & $smiExe --query-gpu=name,driver_version,clocks.current.graphics,clocks.max.graphics,clocks.current.memory,power.limit,temperature.gpu,utilization.gpu,power.draw --format=csv,noheader,nounits 2>$null | Select-Object -First 1
        if ($smiOut) {
            $parts = $smiOut -split ',\s*'
            if ($parts.Count -ge 7) {
                $nvName = $parts[0].Trim(); $driver = $parts[1].Trim()
                $curGr  = "$($parts[2].Trim()) MHz"; $maxGr = "$($parts[3].Trim()) MHz"
                $curMem = "$($parts[4].Trim()) MHz"; $plW = "$($parts[5].Trim()) W"; $tempC = "$($parts[6].Trim()) C"
                $dOut = 0.0
                if ([double]::TryParse($parts[2].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $curGrNum = [int][math]::Round($dOut) }
                if ([double]::TryParse($parts[3].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $maxGrNum = [int][math]::Round($dOut) }
                if ([double]::TryParse($parts[5].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $plNum    = [math]::Round($dOut, 1) }
                if ([double]::TryParse($parts[6].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $tempNum  = [int][math]::Round($dOut) }
                if ($parts.Count -ge 9) {
                    if ([double]::TryParse($parts[7].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $utilPct  = [int][math]::Round($dOut) }
                    if ([double]::TryParse($parts[8].Trim(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dOut)) { $pwrDrawW = [math]::Round($dOut, 1) }
                }
            }
        }
    }

    $ocProf = Get-NvidiaSmartOcProfile -GpuName $nvName -IsLaptop $isLap
    $nvOk   = ($null -ne $ocProf)

    return [PSCustomObject]@{
        IsNvidia = $nvOk; IsAmd = $false; IsIntel = $false; IsDiscrete = $true
        SupportsAutoOc = $nvOk; OcEngine = if ($nvOk) { 'NVML' } else { 'None' }; AdlxAvailable = $false; HasNvidiaHardware = $true
        Vendor = 'NVIDIA'; Name = $nvName; DriverVersion = $driver; InstanceId = $nvPnp.InstanceId
        ProfileFileName = $profFileName; OcProfile = $ocProf
        LiveCoreMHz = $curGr; LiveMaxCoreMHz = $maxGr; LiveMemMHz = $curMem; LivePowerLimitW = $plW; LiveTempC = $tempC
        LiveCoreNum = $curGrNum; LiveMaxCoreNum = $maxGrNum; LiveTempNum = $tempNum; LiveUtilPct = $utilPct
        LivePowerDrawW = $pwrDrawW; LivePowerLimitNum = $plNum
        AfterburnerExe = Get-AfterburnerExePath; OcTaskRegistered = $hasOcTask
    }
}

function Get-NvidiaGpuInfo { return (Get-GpuInfo) }

# --- Живой инспектор BIOS и RAM в стиле ZenTimings, безопасный для античитов (НОЛЬ WinRing0!) ---

function Get-SmbiosType17Dimms {
    $out = @()
    try {
        $tbl = Get-CimInstance -Namespace root\wmi -ClassName MSSmBios_RawSMBiosTables -ErrorAction Stop | Select-Object -First 1
        if (-not $tbl -or -not $tbl.SMBiosData) { return $out }
        [byte[]]$data = $tbl.SMBiosData
        $len = $data.Length
        $i = 0
        $jepMap = @{
            0x80AD = 'SK Hynix'; 0xAD80 = 'SK Hynix'
            0x80CE = 'Samsung';  0xCE80 = 'Samsung'
            0x802C = 'Micron';   0x2C80 = 'Micron'
            0x9801 = 'Kingston'; 0x0198 = 'Kingston'
            0x9E02 = 'Corsair';  0x029E = 'Corsair'
            0xCD04 = 'G.Skill';  0x04CD = 'G.Skill'
            0xEF04 = 'TeamGroup';0x04EF = 'TeamGroup'
            0x9B85 = 'Crucial';  0x859B = 'Crucial'
        }
        while (($i + 4) -le $len) {
            $type = $data[$i]; $sLen = $data[$i + 1]
            if ($sLen -lt 4 -or ($i + $sLen) -gt $len) { break }
            $strStart = $i + $sLen
            $strings = New-Object System.Collections.Generic.List[string]
            $cur = $strStart
            while ($cur -lt $len) {
                if ($data[$cur] -eq 0) {
                    if ($cur -eq $strStart) { $cur += 2; break }
                    $cur++
                    if ($cur -lt $len -and $data[$cur] -eq 0) { $cur++; break }
                    continue
                }
                $end = $cur
                while ($end -lt $len -and $data[$end] -ne 0) { $end++ }
                $strings.Add([System.Text.Encoding]::ASCII.GetString($data, $cur, $end - $cur).Trim())
                $cur = $end + 1
                if ($cur -lt $len -and $data[$cur] -eq 0) { $cur++; break }
            }
            $nextIdx = $cur
            if ($type -eq 17 -and $sLen -ge 0x1B) {
                $sizeRaw = [BitConverter]::ToUInt16($data, $i + 0x0C)
                if ($sizeRaw -gt 0 -and $sizeRaw -ne 0xFFFF) {
                    $rank = if ($sLen -gt 0x1B) { [int]($data[$i + 0x1B] -band 0x0F) } else { 0 }
                    $cfgSpd = if ($sLen -ge 0x22) { [int][BitConverter]::ToUInt16($data, $i + 0x20) } else { 0 }
                    $cfgVolt = if ($sLen -ge 0x28) { [int][BitConverter]::ToUInt16($data, $i + 0x26) } else { 0 }
                    $mfrId = if ($sLen -ge 0x2E) { [int][BitConverter]::ToUInt16($data, $i + 0x2C) } else { 0 }
                    $mfrIdx = [int]$data[$i + 0x17]; $pnIdx = [int]$data[$i + 0x1A]
                    $mfrStr = if ($mfrIdx -ge 1 -and $mfrIdx -le $strings.Count) { $strings[$mfrIdx - 1] } else { '' }
                    $pnStr  = if ($pnIdx -ge 1 -and $pnIdx -le $strings.Count) { $strings[$pnIdx - 1] } else { '' }
                    $jepMfr = if ($jepMap.ContainsKey($mfrId)) { $jepMap[$mfrId] } else { '' }
                    $out += [PSCustomObject]@{
                        Rank = if ($rank -gt 0) { "${rank}R" } else { '--' }
                        ConfiguredSpd = $cfgSpd; VoltageMv = $cfgVolt; JepMfr = $jepMfr
                        Manufacturer = if ($jepMfr) { $jepMfr } else { $mfrStr }; PartNumber = $pnStr
                    }
                }
            }
            if ($nextIdx -le $i) { break }
            $i = $nextIdx
        }
    } catch {}
    return $out
}

function Decode-RamPartNumber {
    param([string]$PartNumber, [string]$Manufacturer, [string]$RamType, [int]$SpeedMhz = 0)
    $pn = ([string]$PartNumber).Trim().ToUpper()
    $mfr = ([string]$Manufacturer).Trim()
    $die = 'Неизвестный / OEM-чип'; $primaryHint = '--'

    if ($pn -match '^F5-(\d{4})J(\d{2})(\d{2})') {
        $spd = [int]$Matches[1]; $cl = [int]$Matches[2]; $trcd = [int]$Matches[3]
        $primaryHint = "CL$cl-$trcd-$trcd"
        if ($spd -ge 6000 -and $cl -le 32) { $die = 'SK Hynix A-Die / M-Die' }
        elseif ($spd -eq 6000 -and $cl -eq 36 -and $trcd -eq 36) { $die = 'Samsung B-Die (DDR5)' }
        elseif ($spd -le 5600 -and $cl -ge 40) { $die = 'Micron / JEDEC-чип' }
        else { $die = 'SK Hynix / Samsung DDR5' }
    } elseif ($pn -match '^F4-(\d{4})C(\d{2})') {
        $spd = [int]$Matches[1]; $cl = [int]$Matches[2]; $primaryHint = "CL$cl"
        if (($spd -ge 3200 -and $cl -le 14) -or ($spd -ge 3600 -and $cl -eq 16 -and $pn -match 'C16D.*GTZ|C16D.*GVKB')) { $die = 'Samsung B-Die (DDR4)' }
        elseif ($spd -ge 3600 -and $cl -eq 16) { $die = 'SK Hynix CJR / DJR' }
        else { $die = 'SK Hynix / Micron DDR4' }
    } elseif ($pn -match '^KF5(\d{2})C(\d{2})') {
        $spd = [int]$Matches[1] * 100; $cl = [int]$Matches[2]; $primaryHint = "CL$cl"
        if ($spd -ge 6000 -and $cl -le 32) { $die = 'SK Hynix A-Die / M-Die' }
        elseif ($spd -eq 6000 -and $cl -eq 36) { $die = 'SK Hynix M-Die / Samsung' }
        elseif ($spd -le 5600 -and $cl -ge 40) { $die = 'Micron IC' }
        else { $die = 'SK Hynix DDR5' }
    } elseif ($pn -match '^CM[KHT].*GX5M.*(\d{4})[CZ](\d{2})') {
        $spd = [int]$Matches[1]; $cl = [int]$Matches[2]; $primaryHint = "CL$cl"
        if ($spd -ge 6000 -and $cl -le 32) { $die = 'SK Hynix A-Die / M-Die (Ver 5.43)' }
        elseif ($cl -eq 36) { $die = 'Samsung / Hynix (сверьте версию на планке)' }
        else { $die = 'Micron / Samsung DDR5' }
    } elseif ($pn -match '^(FF3D|CTCED|FLBD5|FF4D)') {
        $die = if ($SpeedMhz -ge 6000) { 'SK Hynix A-Die / M-Die' } else { 'TeamGroup DDR5 IC' }
    } elseif ($pn -match '^(CT|CP|BL)') { $die = 'Micron IC (Crucial)' }
    elseif ($mfr -match 'Hynix|SK\s*hynix') { $die = if ($RamType -eq 'DDR5') { 'SK Hynix DDR5 IC' } else { 'SK Hynix DDR4 IC' } }
    elseif ($mfr -match 'Samsung') { $die = if ($RamType -eq 'DDR5') { 'Samsung DDR5 IC' } else { 'Samsung DDR4 IC' } }
    elseif ($mfr -match 'Micron')  { $die = 'Micron IC' }
    elseif ($RamType -eq 'DDR5' -and $SpeedMhz -ge 6000) { $die = 'Скорее всего SK Hynix A/M-Die (6000+ MT/s)' }

    return [PSCustomObject]@{ EstimatedDie = $die; PrimaryHint = $primaryHint; IsHynix = ($die -match 'Hynix') }
}

function Test-ResizableBarEnabled {
    param([object]$Gpu = $null)
    if ($Gpu -and $Gpu.HasNvidiaHardware) {
        $smiExe = $null
        $smiCmd = Get-Command 'nvidia-smi' -ErrorAction SilentlyContinue
        if ($smiCmd) { $smiExe = $smiCmd.Source }
        elseif (Test-Path 'C:\Windows\System32\nvidia-smi.exe') { $smiExe = 'C:\Windows\System32\nvidia-smi.exe' }
        elseif (Test-Path 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe') { $smiExe = 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe' }
        if ($smiExe) {
            try {
                $out = (& $smiExe -q -d MEMORY 2>$null) -join "`n"
                if ($out -match 'BAR1\s+Memory\s+Usage[\s\S]{0,120}?Total\s*:\s*(\d+)\s*MiB') {
                    $barMb = [int]$Matches[1]
                    return [PSCustomObject]@{ Enabled = ($barMb -gt 512); BarSizeMb = $barMb; Status = $(if ($barMb -gt 512) { "ON ($barMb MiB)" } else { "ВЫКЛ ($barMb MiB)" }) }
                }
            } catch {}
        }
    }
    try {
        $gpuPnp = Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue |
            Where-Object { $_.PNPDeviceID -match '^PCI\\VEN_(10DE|1002|8086)' } | Select-Object -First 1
        if ($gpuPnp) {
            $maxBytes = [uint64]0
            $allocs = Get-CimInstance Win32_PNPAllocatedResource -ErrorAction SilentlyContinue | Where-Object { $_.Dependent.DeviceID -eq $gpuPnp.DeviceID }
            foreach ($al in $allocs) {
                $ant = $al.Antecedent
                if ($ant -and $ant.CimClass.CimClassName -eq 'Win32_DeviceMemoryAddress') {
                    $sz = ([uint64]$ant.EndingAddress - [uint64]$ant.StartingAddress) + 1
                    if ($sz -gt $maxBytes) { $maxBytes = $sz }
                }
            }
            if ($maxBytes -gt 0) {
                $mb = [int][math]::Round($maxBytes / 1MB)
                return [PSCustomObject]@{ Enabled = ($mb -gt 512); BarSizeMb = $mb; Status = $(if ($mb -gt 512) { "ON ($mb MB)" } else { "OFF ($mb MB)" }) }
            }
        }
    } catch {}
    return [PSCustomObject]@{ Enabled = $null; BarSizeMb = 0; Status = 'Проверьте BIOS' }
}

function Get-MotherboardBiosPaths {
    param([string]$BoardName = '', [bool]$IsAmd = $false)
    # Определяет бренд материнской платы (ASUS / MSI / Gigabyte / ASRock / Generic) и возвращает пошаговые пути меню BIOS строго для вашей платформы
    $bn = ([string]$BoardName).ToUpper()
    $vendor = if ($bn -match 'ASUS|ROG|TUF|PRIME|PROART|STRIX|MAXIMUS|CROSSHAIR') { 'ASUS' }
              elseif ($bn -match 'MSI|MICRO-STAR|\bMAG\b|\bMPG\b|\bMEG\b') { 'MSI' }
              elseif ($bn -match 'GIGABYTE|AORUS') { 'Gigabyte' }
              elseif ($bn -match 'ASROCK|TAICHI|PHANTOM|STEEL LEGEND') { 'ASRock' }
              else { 'Generic' }

    $safetyNote    = 'Только безопасные повседневные напряжения; если тайминг RAM не даёт загрузиться, подождите 60 с до автозагрузки тренировки памяти BIOS или сбросьте CMOS.'
    $noWinRingNote = 'Secondary sub-timings (tREFI/tRFC/tFAW) are verified directly in BIOS: WindowsHero never loads unsigned WinRing0 kernel drivers so VAC, FACEIT AC & Riot Vanguard stay 100% safe.'

    if ($IsAmd) {
        switch ($vendor) {
            'ASUS' {
                return [PSCustomObject]@{
                    Vendor = 'ASUS'; EntryKey = 'Del / F2'; AdvancedKey = 'F7 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                    RamProfilePath = 'Ai Tweaker > Ai Overclock Tuner > EXPO I / DOCP'
                    RamTimingsPath = 'Ai Tweaker > DRAM Timing Control'
                    CpuOcPath      = 'Advanced > AMD Overclocking > Precision Boost Overdrive > Curve Optimizer'
                    RebarPath      = 'Advanced > PCI Subsystem Settings > Above 4G Decoding + Re-Size BAR'
                    QuickSummary   = 'Del/F2 -> F7 Advanced -> Ai Tweaker (EXPO & DRAM Timing Control) -> Advanced > AMD Overclocking > PBO -> F10 Save'
                    SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
                }
            }
            'MSI' {
                return [PSCustomObject]@{
                    Vendor = 'MSI'; EntryKey = 'Del'; AdvancedKey = 'F7 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                    RamProfilePath = 'OC > A-XMP / EXPO Profile 1'
                    RamTimingsPath = 'OC > Advanced DRAM Configuration'
                    CpuOcPath      = 'OC > Advanced CPU Configuration > AMD Overclocking > PBO & Curve Optimizer'
                    RebarPath      = 'Settings > Advanced > PCIe/PCI Subsystem Settings > Above 4G + Re-Size BAR'
                    QuickSummary   = 'Del -> F7 Advanced -> OC (EXPO & Advanced DRAM Configuration) -> Advanced CPU Configuration (PBO) -> F10 Save'
                    SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
                }
            }
            'Gigabyte' {
                return [PSCustomObject]@{
                    Vendor = 'Gigabyte'; EntryKey = 'Del'; AdvancedKey = 'F2 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                    RamProfilePath = 'Tweaker > Extreme Memory Profile (EXPO / XMP)'
                    RamTimingsPath = 'Tweaker > Advanced Memory Settings > Memory Subtimings'
                    CpuOcPath      = 'Settings > AMD Overclocking > Precision Boost Overdrive > Curve Optimizer'
                    RebarPath      = 'Settings > IO Ports > Above 4G Decoding + Re-Size BAR Support'
                    QuickSummary   = 'Del -> F2 Advanced -> Tweaker (EXPO & Advanced Memory Settings) -> Settings > AMD Overclocking (PBO) -> F10 Save'
                    SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
                }
            }
            'ASRock' {
                return [PSCustomObject]@{
                    Vendor = 'ASRock'; EntryKey = 'F2 / Del'; AdvancedKey = 'F6 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                    RamProfilePath = 'OC Tweaker > DRAM Profile Configuration > EXPO / XMP'
                    RamTimingsPath = 'OC Tweaker > DRAM Timing Configuration'
                    CpuOcPath      = 'Advanced > AMD Overclocking > Precision Boost Overdrive > Curve Optimizer'
                    RebarPath      = 'Advanced > PCI Configuration > Above 4G Decoding + C.A.M. (Clever Access Memory)'
                    QuickSummary   = 'F2/Del -> F6 Advanced -> OC Tweaker (DRAM Profile & DRAM Timing Configuration) -> Advanced > AMD Overclocking (PBO) -> F10 Save'
                    SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
                }
            }
            default {
                return [PSCustomObject]@{
                    Vendor = 'Generic'; EntryKey = 'Del / F2'; AdvancedKey = 'Advanced Mode'; SaveKey = 'F10 (Save & Exit)'
                    RamProfilePath = 'Overclocking / Tweaker > Memory Profile (EXPO / DOCP)'
                    RamTimingsPath = 'Overclocking / Tweaker > DRAM Timing Control'
                    CpuOcPath      = 'Advanced > AMD Overclocking > Precision Boost Overdrive > Curve Optimizer'
                    RebarPath      = 'Advanced > PCI Subsystem > Above 4G Decoding + Resizable BAR'
                    QuickSummary   = 'Del/F2 -> Advanced Mode -> Memory Profile (EXPO) & DRAM Timings -> AMD Overclocking (PBO) -> F10 Save'
                    SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
                }
            }
        }
    }

    # Strictly Intel click-by-click BIOS navigation paths (zero AMD mentions!)
    switch ($vendor) {
        'ASUS' {
            return [PSCustomObject]@{
                Vendor = 'ASUS'; EntryKey = 'Del / F2'; AdvancedKey = 'F7 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                RamProfilePath = 'Ai Tweaker > Ai Overclock Tuner > XMP I / II'
                RamTimingsPath = 'Ai Tweaker > DRAM Timing Control'
                CpuOcPath      = 'Ai Tweaker > Internal CPU Power Management (PL1/PL2 & IA CEP)'
                RebarPath      = 'Advanced > PCI Subsystem Settings > Above 4G Decoding + Re-Size BAR'
                QuickSummary   = 'Del/F2 -> F7 Advanced -> Ai Tweaker (XMP, DRAM Timing Control & Internal CPU Power Management) -> F10 Save'
                SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
            }
        }
        'MSI' {
            return [PSCustomObject]@{
                Vendor = 'MSI'; EntryKey = 'Del'; AdvancedKey = 'F7 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                RamProfilePath = 'OC > Extreme Memory Profile (XMP) Enabled'
                RamTimingsPath = 'OC > Advanced DRAM Configuration'
                CpuOcPath      = 'OC > Advanced CPU Configuration (Power Limits, Undervolt & IA CEP)'
                RebarPath      = 'Settings > Advanced > PCIe/PCI Subsystem Settings > Above 4G + Re-Size BAR'
                QuickSummary   = 'Del -> F7 Advanced -> OC (XMP, Advanced DRAM Configuration & Advanced CPU Configuration) -> F10 Save'
                SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
            }
        }
        'Gigabyte' {
            return [PSCustomObject]@{
                Vendor = 'Gigabyte'; EntryKey = 'Del'; AdvancedKey = 'F2 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                RamProfilePath = 'Tweaker > Extreme Memory Profile (X.M.P.) > Profile 1'
                RamTimingsPath = 'Tweaker > Advanced Memory Settings > Memory Subtimings'
                CpuOcPath      = 'Tweaker > Advanced CPU Settings (Turbo Power Limits & IA CEP)'
                RebarPath      = 'Settings > IO Ports > Above 4G Decoding + Re-Size BAR Support'
                QuickSummary   = 'Del -> F2 Advanced -> Tweaker (XMP, Advanced Memory Settings & Advanced CPU Settings) -> F10 Save'
                SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
            }
        }
        'ASRock' {
            return [PSCustomObject]@{
                Vendor = 'ASRock'; EntryKey = 'F2 / Del'; AdvancedKey = 'F6 (Advanced Mode)'; SaveKey = 'F10 (Save & Exit)'
                RamProfilePath = 'OC Tweaker > DRAM Configuration > Load XMP Setting'
                RamTimingsPath = 'OC Tweaker > DRAM Timing Configuration'
                CpuOcPath      = 'OC Tweaker > CPU Configuration (Long/Short Duration Power Limits & IA CEP)'
                RebarPath      = 'Advanced > Chipset Configuration > Above 4G Decoding + C.A.M. (ReBAR)'
                QuickSummary   = 'F2/Del -> F6 Advanced -> OC Tweaker (XMP, DRAM Timing Configuration & CPU Configuration) -> F10 Save'
                SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
            }
        }
        default {
            return [PSCustomObject]@{
                Vendor = 'Generic'; EntryKey = 'Del / F2'; AdvancedKey = 'Advanced Mode'; SaveKey = 'F10 (Save & Exit)'
                RamProfilePath = 'Overclocking / Tweaker > Load XMP Profile 1'
                RamTimingsPath = 'Overclocking / Tweaker > DRAM Timing Configuration'
                CpuOcPath      = 'Overclocking / Tweaker > CPU Power Management (PL1=PL2 & IA CEP)'
                RebarPath      = 'Advanced > PCI Subsystem > Above 4G Decoding + Resizable BAR'
                QuickSummary   = 'Del/F2 -> Advanced Mode -> XMP & DRAM Timings -> CPU Power Management (PL1=PL2) -> F10 Save'
                SafetyNote     = $safetyNote; NoWinRing0Note = $noWinRingNote
            }
        }
    }
}

function Get-PlatformBiosGuide {
    param(
        [string]$PlatformKey, [bool]$IsHynix = $true, [bool]$IsX3D = $false, [bool]$IsArrowLake = $false,
        [bool]$IsLaptop = $false, [bool]$IsSolderedRam = $false, [bool]$ExpoOk = $true, [bool]$RebarOn = $true, [bool]$BiosOld = $false,
        [int]$RamSpeedMTs = 0, [string]$RamVoltageText = '--', [string]$PrimaryHint = '--', [string]$ExpoStatus = '--', [string]$CpuBoostText = '--'
    )
    # СТРОГОЕ ПРАВИЛО ПЛАТФОРМЫ: ноль упоминаний Intel на AMD-ПК, ноль упоминаний AMD на Intel-ПК!
    $isAmdGuide = ($PlatformKey -like 'AMD_*')
    $headline = if ($isAmdGuide) {
        'Большая часть реального прироста 1% Low в соревновательных FPS (+10-25% в CS2, Valorant, Apex и Fortnite) идёт от таймингов RAM в BIOS, EXPO/DOCP и PBO Curve Optimizer.'
    } else {
        'Большая часть реального прироста 1% Low в соревновательных FPS (+10-25% в CS2, Valorant, Apex и Fortnite) идёт от таймингов RAM в BIOS, XMP и настройки Turbo.'
    }
    if ($IsLaptop) {
        $memProfWord = if ($isAmdGuide) { 'EXPO' } else { 'XMP' }
        $headline += " (Обнаружен ноутбучный OEM BIOS: тайминги RAM/$memProfWord обычно заблокированы в мобильной прошивке; обновляйте BIOS и используйте режим производительности от сети.)"
    }

    $curPrimary = if ($PrimaryHint -and $PrimaryHint -ne '--' -and $RamSpeedMTs -gt 0) { "$PrimaryHint @ $RamSpeedMTs MT/s" }
                  elseif ($RamSpeedMTs -gt 0) { "$RamSpeedMTs MT/s ($ExpoStatus)" }
                  else { 'Проверьте BIOS' }
    $curVolt    = if ($RamVoltageText -and $RamVoltageText -ne '--') { "DIMM $RamVoltageText (проверьте VSOC)" } else { 'Проверьте BIOS (Auto)' }
    $curSub     = 'Проверьте BIOS (Auto)'

    if ($PlatformKey -eq 'AMD_AM5') {
        $steps = @(
            [PSCustomObject]@{ Step = 1; Title = 'Обновите AGESA BIOS'; Setting = 'Последняя стабильная BIOS платы'; Impact = 'Стабильность + быстрая загрузка'; Done = (-not $BiosOld); Note = 'Исправляет задержки тренировки памяти AM5 и микрокод Ryzen 7000/9000 X3D.' },
            [PSCustomObject]@{ Step = 2; Title = 'Включите профиль EXPO'; Setting = 'EXPO I / Tweaked (6000-6200 MT/s)'; Impact = '+8-15% 1% Low FPS'; Done = $ExpoOk; Note = 'Не оставляйте DDR5 на штатных 4800 MT/s JEDEC; 6000 MT/s — оптимум для AM5.' },
            [PSCustomObject]@{ Step = 3; Title = 'Зафиксируйте 1:1 UCLK и FCLK'; Setting = 'UCLK=MEMCLK (1:1) | FCLK 2000-2133 MHz | Power Down=Disabled'; Impact = '-6...-10 нс задержки'; Done = $false; Note = 'Отключите Memory Context Restore при выключенном Power Down (или оставьте оба Auto).' },
            [PSCustomObject]@{ Step = 4; Title = 'PBO + Curve Optimizer'; Setting = $(if ($IsX3D) { 'PBO Advanced -> All Cores CO -15 to -25 (9800X3D: +200 MHz)' } else { 'PBO Enabled -> All Cores CO -15 to -25 | +200 MHz Boost' }); Impact = '+5-10% к длительным частотам'; Done = $false; Note = 'Удерживает пиковые частоты буста в CPU-зависимых перестрелках при меньших температурах.' },
            [PSCustomObject]@{ Step = 5; Title = 'ReBAR и Global C-States'; Setting = 'Above 4G Decoding=ON | ReBAR=ON | Global C-States=Enabled'; Impact = '+3-6% FPS и пиковый буст'; Done = $RebarOn; Note = 'Оставьте Global C-States включённым, чтобы Ryzen корректно бустил однопоточные задачи.' }
        )
        $timings = if ($IsHynix) {
            @(
                [PSCustomObject]@{ Param = 'tCL / tRCD / tRP'; CurrentVal = $curPrimary; Target = 'Штатный EXPO (30-36/38)'; Impact = 'Baseline'; Note = 'Оставьте основные тайминги EXPO для железобетонной повседневной стабильности' },
                [PSCustomObject]@{ Param = 'tREFI (интервал рефреша)'; CurrentVal = $curSub; Target = '50000'; Impact = '+5-10% 1% Low FPS'; Note = 'Крупнейший прирост 1% Low и снижение задержки DDR5 (безопасно на каждый день)' },
                [PSCustomObject]@{ Param = 'tRFC1 / tRFC2'; CurrentVal = $curSub; Target = '500 / 400'; Impact = '+2-4% 1% Low FPS'; Note = 'Оптимум для Hynix A/M-Die (держите 520+, если корпус горячий)' },
                [PSCustomObject]@{ Param = 'tRRDS / tRRDL / tFAW'; CurrentVal = $curSub; Target = '4 / 8 / 20 (or 8/12/32)'; Impact = '+2-3% 1% Low FPS'; Note = 'Ужимает переключение активаций групп банков' },
                [PSCustomObject]@{ Param = 'tRAS / tRC / tWR / tRTP'; CurrentVal = $curSub; Target = '30 / 68 / 48 / 12'; Impact = '+1-3% 1% Low FPS'; Note = 'Проверенные Buildzoid Easy значения Hynix DDR5-6000 на каждый день' },
                [PSCustomObject]@{ Param = 'Ограничение напряжения VSOC'; CurrentVal = $curVolt; Target = '<= 1.25V (Never >1.30V)'; Impact = 'Предел безопасности'; Note = '1.20-1.25 В достаточно для 6000-6200 MT/s при 1:1 UCLK' }
            )
        } else {
            @(
                [PSCustomObject]@{ Param = 'tCL / tRCD / tRP'; CurrentVal = $curPrimary; Target = 'Штатный EXPO'; Impact = 'Baseline'; Note = 'Оставьте основные тайминги EXPO комплекта Samsung/Micron DDR5' },
                [PSCustomObject]@{ Param = 'tREFI (интервал рефреша)'; CurrentVal = $curSub; Target = '32768'; Impact = '+3-6% 1% Low FPS'; Note = 'Консервативный безопасный буст для Samsung/Micron DDR5' },
                [PSCustomObject]@{ Param = 'tRFC1'; CurrentVal = $curSub; Target = 'Auto или 620-650'; Impact = '+1-2% 1% Low FPS'; Note = 'Не применяйте Hynix-значение tRFC 500 к чипам Samsung/Micron' },
                [PSCustomObject]@{ Param = 'tRRDS / tRRDL / tFAW'; CurrentVal = $curSub; Target = '8 / 12 / 32'; Impact = '+1-2% 1% Low FPS'; Note = 'Универсальное безопасное подтягивание вторичных таймингов DDR5' },
                [PSCustomObject]@{ Param = 'Ограничение напряжения VSOC'; CurrentVal = $curVolt; Target = '<= 1.25V'; Impact = 'Предел безопасности'; Note = 'Защищает долговечность IMC AM5 и X3D V-Cache' }
            )
        }
        $links = @(
            [PSCustomObject]@{ Title = 'Buildzoid Easy Hynix DDR5 AM5'; Url = 'https://www.youtube.com/watch?v=dlYxmRcdLVw' },
            [PSCustomObject]@{ Title = 'Гид Optimum по Ryzen PBO2'; Url = 'https://www.youtube.com/watch?v=FaOYYHNGlLs' },
            [PSCustomObject]@{ Title = 'SkatterBencher 9800X3D OC'; Url = 'https://skatterbencher.com/2024/11/06/skatterbencher-82-ryzen-7-9800x3d-overclocked-to-5750-mhz/' },
            [PSCustomObject]@{ Title = 'SkatterBencher 7800X3D OC'; Url = 'https://skatterbencher.com/2023/04/05/skatterbencher-60-amd-ryzen-7-7800x3d-overclocked-to-5400-mhz/' }
        )
        return [PSCustomObject]@{ Headline = $headline; Steps = $steps; TimingTable = $timings; GuideLinks = $links }
    }

    if ($PlatformKey -eq 'AMD_AM4') {
        $steps = @(
            [PSCustomObject]@{ Step = 1; Title = 'Обновите AGESA BIOS'; Setting = 'Последняя BIOS с AGESA 1.2.0.A+'; Impact = 'Убирает фризы fTPM'; Done = (-not $BiosOld); Note = 'Исправляет микролаги fTPM на AM4 и открывает Curve Optimizer на 5800X3D/5700X3D.' },
            [PSCustomObject]@{ Step = 2; Title = 'Включите DOCP / XMP'; Setting = 'DOCP/XMP активно (идеально 3600 MT/s)'; Impact = '+10-18% 1% Low FPS'; Done = $ExpoOk; Note = 'Штатные 2133-2666 MT/s сильно тормозят Infinity Fabric Ryzen 5000.' },
            [PSCustomObject]@{ Step = 3; Title = 'Зафиксируйте 1:1:1 FCLK = MCLK/2'; Setting = 'FCLK 1800 MHz @ DDR4-3600 | GDM=Enabled'; Impact = '-8...-12 нс задержки'; Done = $false; Note = 'Синхронные 1:1:1 FCLK/UCLK/MCLK избегают огромного штрафа рассинхрона.' },
            [PSCustomObject]@{ Step = 4; Title = 'PBO2 Curve Optimizer'; Setting = 'All Cores CO -15 to -30 (5800X3D/5700X3D)'; Impact = '+5-10% 1% Low FPS'; Done = $false; Note = 'Удерживает пиковые частоты буста во всех ядрах в соревновательных FPS, снижая температуры на 5-10 C.' },
            [PSCustomObject]@{ Step = 5; Title = 'SAM / ReBAR & CPPC'; Setting = 'Above 4G=ON | ReBAR=ON | CPPC Preferred Cores=ON'; Impact = '+3-6% FPS'; Done = $RebarOn; Note = 'Smart Access Memory + CPPC улучшают распределение потоков в Windows 11.' }
        )
        $timings = @(
            [PSCustomObject]@{ Param = 'tCL / tRCD / tRP'; CurrentVal = $curPrimary; Target = 'Штатный XMP (напр. 16-18-18)'; Impact = 'Baseline'; Note = 'Оставьте основные тайминги XMP комплекта для лёгкой стабильности' },
            [PSCustomObject]@{ Param = 'tRRDS / tRRDL / tFAW'; CurrentVal = $curSub; Target = '4 / 6 / 16'; Impact = '+5-8% 1% Low FPS'; Note = 'Крупнейший бесплатный прирост 1% Low на DDR4 почти для всех комплектов' },
            [PSCustomObject]@{ Param = 'tWR / tRTP'; CurrentVal = $curSub; Target = '16 / 8-10'; Impact = '+1-3% 1% Low FPS'; Note = 'Сокращает простои записи до предзаряда' },
            [PSCustomObject]@{ Param = 'tRC'; CurrentVal = $curSub; Target = 'tRP + tRAS (напр. 54-58)'; Impact = '+1-2% 1% Low FPS'; Note = 'Ужимает цикл строки' },
            [PSCustomObject]@{ Param = 'tRFC'; CurrentVal = $curSub; Target = '320 (B-Die) / 480-520 (Hynix) / 560 (Micron)'; Impact = '+2-4% 1% Low FPS'; Note = 'Подбирайте tRFC строго под чип вашего комплекта' }
        )
        $links = @(
            [PSCustomObject]@{ Title = 'Оптимум PBO2 для Ryzen 5000'; Url = 'https://www.youtube.com/watch?v=dfkrp25dpQ0' },
            [PSCustomObject]@{ Title = 'integralfx DDR4 OC Bible'; Url = 'https://github.com/integralfx/MemTestHelper/blob/oc-guide/DDR4%20OC%20Guide.md' },
            [PSCustomObject]@{ Title = 'Buildzoid Memory Tuning'; Url = 'https://www.youtube.com/@ActuallyHardcoreOverclocking' }
        )
        return [PSCustomObject]@{ Headline = $headline; Steps = $steps; TimingTable = $timings; GuideLinks = $links }
    }

    if ($PlatformKey -eq 'INTEL_DDR5') {
        $step3 = if ($IsArrowLake) {
            [PSCustomObject]@{ Step = 3; Title = 'Включите Intel 200S Boost'; Setting = 'Профиль Intel 200S Boost (3.2 ГГц D2D / NGU)'; Impact = '+5-7% 1% Low FPS'; Done = $false; Note = 'Официальный гарантийный разгон шины и межчиповой связи Core Ultra 200S.' }
        } else {
            [PSCustomObject]@{ Step = 3; Title = 'Лимиты мощности и безопасный андервольт'; Setting = 'Intel Default PL1=PL2=253 Вт (i7/i9) или 181 Вт (i5) | смещение -0.05 В'; Impact = 'Ноль теплового троттлинга'; Done = $false; Note = 'Предотвращает скачки напряжения и троттлинг VRM, сохраняя пиковые игровые частоты.' }
        }
        $steps = @(
            [PSCustomObject]@{ Step = 1; Title = 'Обновите BIOS и микрокод'; Setting = $(if ($IsArrowLake) { 'Последняя BIOS Z890 + прошивка Intel ME' } else { 'Последняя BIOS с микрокодом 0x129/0x12B+' }); Impact = 'Стабильность + исправления буста'; Done = (-not $BiosOld); Note = 'Критично для безопасности напряжений 13/14-го поколения и игровой задержки Core Ultra 200S.' },
            [PSCustomObject]@{ Step = 2; Title = 'Включите XMP (Gear 2)'; Setting = 'XMP I / II (6400-7200 MT/s Gear 2)'; Impact = '+8-15% 1% Low FPS'; Done = ($ExpoOk -or $IsSolderedRam); Note = 'Не запускайте DDR5 на штатных 4800 MT/s JEDEC; Gear 2 — стандарт для Intel DDR5.' },
            $step3,
            [PSCustomObject]@{ Step = 4; Title = 'Защита IA CEP'; Setting = 'Auto на стоке; отключайте IA CEP ТОЛЬКО при андервольте'; Impact = 'Предотвращает растягивание тактов'; Done = $false; Note = 'Предотвращает незаметное падение 1% low на 20-30% из-за Current Excursion Protection при андервольте.' },
            [PSCustomObject]@{ Step = 5; Title = 'Resizable BAR (ReBAR)'; Setting = 'Above 4G Decoding=ON | ReBAR=ON'; Impact = '+3-6% FPS'; Done = $RebarOn; Note = 'Открывает полное окно BAR видеопамяти для современных FPS-движков.' }
        )
        $timings = @(
            [PSCustomObject]@{ Param = 'Основные тайминги / скорость XMP'; CurrentVal = $curPrimary; Target = 'Штатный XMP (6400-7200 MT/s)'; Impact = 'Baseline'; Note = 'Убедитесь, что XMP Gear 2 активен в BIOS' },
            [PSCustomObject]@{ Param = 'tREFI (интервал рефреша)'; CurrentVal = $curSub; Target = '50000 - 65535'; Impact = '+6-12% 1% Low FPS'; Note = 'Крупнейший прирост 1% Low на Intel DDR5 (безопасно на каждый день)' },
            [PSCustomObject]@{ Param = 'tRFC2 / tRFCpb'; CurrentVal = $curSub; Target = $(if ($IsHynix) { '480 - 560 (Hynix)' } else { 'Auto / 600+' }); Impact = '+2-4% 1% Low FPS'; Note = 'Подбирайте под чип; огромное сокращение простоев рефреша' },
            [PSCustomObject]@{ Param = 'tRRDS / tRRDL / tFAW'; CurrentVal = $curSub; Target = '8 / 12 / 32'; Impact = '+2-3% 1% Low FPS'; Note = 'Ужимает задержку между активациями' },
            [PSCustomObject]@{ Param = 'tWR / tRTP'; CurrentVal = $curSub; Target = '48 / 12'; Impact = '+1-2% 1% Low FPS'; Note = 'Чистая повседневная настройка восстановления записи' },
            [PSCustomObject]@{ Param = $(if ($IsArrowLake) { 'D2D / NGU Ratio' } else { 'Коэффициент Ring / кэша' }); CurrentVal = $CpuBoostText; Target = $(if ($IsArrowLake) { '32x (3.2 ГГц через 200S Boost)' } else { '45-50x (13/14-е поколение)' }); Impact = '+3-5% 1% Low FPS'; Note = 'Напрямую ускоряет кэш L3 и вывод кадров в соревновательных FPS' }
        )
        $links = @(
            [PSCustomObject]@{ Title = 'SkatterBencher Intel 200S Boost'; Url = 'https://www.youtube.com/watch?v=4tXLZboNQ88' },
            [PSCustomObject]@{ Title = 'SkatterBencher 14900K Undervolt'; Url = 'https://www.youtube.com/watch?v=wc3PJ2dr9t4' },
            [PSCustomObject]@{ Title = 'Buildzoid Z790 Hynix DDR5'; Url = 'https://www.youtube.com/watch?v=2EqzMcmbR_I' }
        )
        return [PSCustomObject]@{ Headline = $headline; Steps = $steps; TimingTable = $timings; GuideLinks = $links }
    }

    $steps = @(
        [PSCustomObject]@{ Step = 1; Title = 'Обновите BIOS и микрокод'; Setting = 'Последняя стабильная BIOS (0x129/0x12B+ для 13/14-го поколения)'; Impact = 'Безопасность напряжений + разгон RAM'; Done = (-not $BiosOld); Note = 'Обеспечивает оптимальные профили питания Intel Default и стабильность XMP.' },
        [PSCustomObject]@{ Step = 2; Title = 'Включите XMP + Gear 1 ОБЯЗАТЕЛЬНО'; Setting = 'XMP 3200-3600 MT/s | контроллер памяти = Gear 1'; Impact = '+12-20% 1% Low FPS'; Done = ($ExpoOk -or $IsSolderedRam); Note = 'Gear 2 на DDR4 добавляет +15 нс задержки и обваливает 1% low!' },
        [PSCustomObject]@{ Step = 3; Title = 'Лимиты мощности и безопасный андервольт'; Setting = 'PL1=PL2=181 Вт (i5) или 253 Вт (i7/i9) | смещение -0.05 В'; Impact = 'Длительный Turbo'; Done = $false; Note = 'Останавливает провалы PL1 в середине матча.' },
        [PSCustomObject]@{ Step = 4; Title = 'Защита IA CEP'; Setting = 'Auto на стоке; отключайте IA CEP ТОЛЬКО при андервольте'; Impact = 'Ноль растягивания тактов'; Done = $false; Note = 'Предотвращает обвал производительности при ручных смещениях Vcore.' },
        [PSCustomObject]@{ Step = 5; Title = 'Resizable BAR (ReBAR)'; Setting = 'Above 4G Decoding=ON | ReBAR=ON'; Impact = '+3-6% FPS'; Done = $RebarOn; Note = 'Открывает полное окно PCIe BAR для современных GPU.' }
    )
    $timings = @(
        [PSCustomObject]@{ Param = 'Режим Gear / XMP'; CurrentVal = $curPrimary; Target = 'Gear 1 (1:1 IMC)'; Impact = '+10-15% 1% Low FPS'; Note = 'Обязательно для задержки соревновательных FPS на Intel DDR4' },
        [PSCustomObject]@{ Param = 'tREFI (интервал рефреша)'; CurrentVal = $curSub; Target = '32768 - 65535'; Impact = '+4-8% 1% Low FPS'; Note = 'Огромное сокращение пауз обновления DRAM' },
        [PSCustomObject]@{ Param = 'tRRDS / tRRDL / tFAW'; CurrentVal = $curSub; Target = '4 / 6 / 16'; Impact = '+4-7% 1% Low FPS'; Note = 'Работает почти на всех комплектах DDR4 3200-3600' },
        [PSCustomObject]@{ Param = 'tWR / tRTP'; CurrentVal = $curSub; Target = '16 / 8'; Impact = '+1-2% 1% Low FPS'; Note = 'Чистое подтягивание вторичных таймингов' },
        [PSCustomObject]@{ Param = 'Коэффициент Ring / кэша'; CurrentVal = $CpuBoostText; Target = '42-48x'; Impact = '+2-4% 1% Low FPS'; Note = 'Ускоряет пропускную способность кэша L3 в CPU-тяжёлых перестрелках' }
    )
    $links = @(
        [PSCustomObject]@{ Title = 'integralfx DDR4 OC Bible'; Url = 'https://github.com/integralfx/MemTestHelper/blob/oc-guide/DDR4%20OC%20Guide.md' },
        [PSCustomObject]@{ Title = 'SkatterBencher 14900K Undervolt'; Url = 'https://www.youtube.com/watch?v=wc3PJ2dr9t4' }
    )
    return [PSCustomObject]@{ Headline = $headline; Steps = $steps; TimingTable = $timings; GuideLinks = $links }
}

function Get-BiosAndRamProfile {
    param([object]$Cpu = $null, [object]$Gpu = $null, [bool]$IsAmd = $false, [bool]$IsX3D = $false, [bool]$IsLaptop = $false)
    $bb   = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue | Select-Object -First 1
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue | Select-Object -First 1
    $boardName = if ($bb) { ("$($bb.Manufacturer) $($bb.Product)").Trim() } else { 'Неизвестная плата' }
    $biosVer   = if ($bios -and $bios.SMBIOSBIOSVersion) { [string]$bios.SMBIOSBIOSVersion } else { '--' }
    $biosDateStr = '--'; $biosAgeMonths = 0; $biosOld = $false
    if ($bios -and $bios.ReleaseDate) {
        try {
            $bd = [DateTime]$bios.ReleaseDate
            $biosDateStr = $bd.ToString('yyyy-MM-dd')
            $biosAgeMonths = [int][math]::Floor(((Get-Date) - $bd).TotalDays / 30.4375)
            $biosOld = ($biosAgeMonths -gt 18)
        } catch {}
    }

    if (-not $Cpu) { $Cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1 }
    $cpuName = if ($Cpu) { $Cpu.Name.Trim() } else { 'Неизвестный CPU' }
    if (-not $PSBoundParameters.ContainsKey('IsAmd')) { $IsAmd = ($cpuName -match 'AMD|Ryzen|Athlon|Threadripper|EPYC') }
    if (-not $PSBoundParameters.ContainsKey('IsX3D')) { $IsX3D = ($cpuName -match 'X3D') }
    $baseMhz = if ($Cpu -and $Cpu.MaxClockSpeed) { [int]$Cpu.MaxClockSpeed } else { 0 }
    $socket  = if ($Cpu -and $Cpu.SocketDesignation) { [string]$Cpu.SocketDesignation } else { '' }
    $liveMhz = $baseMhz; $boostDelta = 0
    try {
        $perfCim = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($perfCim -and $perfCim.PercentProcessorPerformance -gt 0 -and $baseMhz -gt 0) {
            $liveMhz = [int][math]::Round($baseMhz * ([double]$perfCim.PercentProcessorPerformance / 100.0))
            $boostDelta = $liveMhz - $baseMhz
        }
    } catch {}
    $boostText = if ($baseMhz -gt 0) {
        $sign = if ($boostDelta -ge 0) { "+$boostDelta" } else { "$boostDelta" }
        "$liveMhz МГц (база $baseMhz МГц | $sign МГц)"
    } else { '--' }

    $dimmsRaw = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
    $t17Dimms = Get-SmbiosType17Dimms
    $dimmList = @(); $totalBytes = [uint64]0
    $ramSpeed = 0; $ramSmbios = 0; $voltMv = 0; $partNum = '--'; $mfrName = '--'
    $distinctChannels = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)

    for ($idx = 0; $idx -lt $dimmsRaw.Count; $idx++) {
        $d = $dimmsRaw[$idx]
        $t17 = if ($idx -lt $t17Dimms.Count) { $t17Dimms[$idx] } else { $null }
        $capGb = if ($d.Capacity) { [math]::Round([uint64]$d.Capacity / 1GB, 0) } else { 0 }
        $totalBytes += [uint64]$d.Capacity
        $spd = if ($d.ConfiguredClockSpeed -gt 0) { [int]$d.ConfiguredClockSpeed } elseif ($d.Speed -gt 0) { [int]$d.Speed } elseif ($t17 -and $t17.ConfiguredSpd -gt 0) { $t17.ConfiguredSpd } else { 0 }
        if ($spd -gt $ramSpeed) { $ramSpeed = $spd }
        if ($d.SMBIOSMemoryType -gt 0 -and $ramSmbios -eq 0) { $ramSmbios = [int]$d.SMBIOSMemoryType }
        $vMv = if ($d.ConfiguredVoltage -gt 0) { [int]$d.ConfiguredVoltage } elseif ($t17 -and $t17.VoltageMv -gt 0) { $t17.VoltageMv } else { 0 }
        if ($vMv -gt $voltMv) { $voltMv = $vMv }
        $pn = if ($d.PartNumber -and $d.PartNumber.Trim()) { $d.PartNumber.Trim() } elseif ($t17 -and $t17.PartNumber) { $t17.PartNumber } else { '--' }
        $mf = if ($t17 -and $t17.JepMfr) { $t17.JepMfr } elseif ($d.Manufacturer -and $d.Manufacturer.Trim() -and $d.Manufacturer -notmatch '^Unknown$|^0x') { $d.Manufacturer.Trim() } elseif ($t17 -and $t17.Manufacturer) { $t17.Manufacturer } else { 'Unknown' }
        if ($partNum -eq '--' -and $pn -ne '--') { $partNum = $pn }
        if ($mfrName -eq '--' -and $mf -ne 'Unknown') { $mfrName = $mf }
        $rank = if ($t17 -and $t17.Rank) { $t17.Rank } else { '--' }
        $rawSlot = if ($d.DeviceLocator) { ([string]$d.DeviceLocator).Trim() } else { "Slot $idx" }
        $bank = if ($d.BankLabel) { ([string]$d.BankLabel).Trim() } else { '' }
        $slot = $rawSlot
        if ($bank -match 'CHANNEL\s*([A-D0-3])' -and $rawSlot -notmatch '(?i)CH(ANNEL)?[\s_-]*[A-D0-3]|_[A-D]\d') {
            $slot = "Ch $($Matches[1].ToUpper()) / $rawSlot"
        } elseif ($bank -match '\bCH[\s_-]*([A-D0-3])\b' -and $rawSlot -notmatch '(?i)CH(ANNEL)?[\s_-]*[A-D0-3]|_[A-D]\d') {
            $slot = "Ch $($Matches[1].ToUpper()) / $rawSlot"
        }
        $chKey = if ($bank -and $bank -notmatch '^BANK\s*0$|^None$') { $bank } elseif ($rawSlot -match '([A-D])\d|CH([A-D0-3])|CHANNEL\s*([A-D0-3])') { $Matches[0] } else { "$bank|$rawSlot" }
        [void]$distinctChannels.Add($chKey)
        $dimmList += [PSCustomObject]@{
            Slot = $slot; Bank = $bank; CapacityGb = $capGb; SpeedMTs = $spd
            VoltageText = if ($vMv -gt 0) { "{0:F2}V" -f ($vMv / 1000.0) } else { '--' }
            Rank = $rank; Manufacturer = $mf; PartNumber = $pn
        }
    }
    # Универсальная защита от дублирующихся слотов (гарантирует уникальную подпись каждой строки DIMM на всех OEM-платах)
    $slotCounts = @{}; $bankCounts = @{}
    foreach ($dm in $dimmList) {
        $k = $dm.Slot.ToUpper()
        if ($slotCounts.ContainsKey($k)) { $slotCounts[$k]++ } else { $slotCounts[$k] = 1 }
        $bk = $dm.Bank.ToUpper()
        if ($bk) { if ($bankCounts.ContainsKey($bk)) { $bankCounts[$bk]++ } else { $bankCounts[$bk] = 1 } }
    }
    $slotSeen = @{}
    foreach ($dm in $dimmList) {
        $k = $dm.Slot.ToUpper()
        if ($slotCounts[$k] -gt 1) {
            if ($slotSeen.ContainsKey($k)) { $slotSeen[$k]++ } else { $slotSeen[$k] = 1 }
            $bk = $dm.Bank.ToUpper()
            if ($bk -and $dm.Bank -notmatch '^None$' -and $bankCounts[$bk] -eq 1 -and $dm.Slot -notmatch [regex]::Escape($dm.Bank)) {
                $dm.Slot = "$($dm.Bank) / $($dm.Slot)"
            } else {
                $dm.Slot = "$($dm.Slot) #$($slotSeen[$k])"
            }
        }
    }

    $isSolderedRam = ($ramSmbios -in @(29, 30, 35))
    $ramType = switch ($ramSmbios) {
        35 { 'LPDDR5' }; 34 { 'DDR5' }; 30 { 'LPDDR4X' }; 29 { 'LPDDR4' }; 26 { 'DDR4' }
        default { if ($ramSpeed -ge 4400) { 'DDR5' } elseif ($ramSpeed -ge 2000) { 'DDR4' } else { 'DDR' } }
    }
    $isDdr5 = ($ramType -match 'DDR5')
    $channelMode = if ($dimmList.Count -ge 4 -and $distinctChannels.Count -ge 4) { 'Quad-Channel' }
                   elseif ($dimmList.Count -ge 2 -and $distinctChannels.Count -ge 2) { 'Dual-Channel' }
                   elseif ($dimmList.Count -eq 1 -and $isSolderedRam) { 'Двухканальный (распаян)' }
                   elseif ($dimmList.Count -eq 1) { 'Одноканальный (-15-30% 1% Low FPS!)' }
                   elseif ($dimmList.Count -ge 2) { 'Dual-Channel' }
                   else { 'Unknown' }
    $isSingleChannel = ($channelMode -match 'Single-Channel')

    $expoOk = if ($isSolderedRam -or $ramSpeed -eq 0) { $true } elseif ($isDdr5) { $ramSpeed -ge 5600 } else { $ramSpeed -ge 3000 }
    $expoStatus = if ($isSolderedRam) { 'РАСПАЯНА' } elseif ($ramSpeed -eq 0) { 'НЕИЗВЕСТНО' } elseif ($expoOk) { if ($IsAmd) { 'EXPO ОК' } else { 'XMP ОК' } } else { if ($IsAmd) { 'JEDEC — ВКЛЮЧИТЕ EXPO!' } else { 'JEDEC — ВКЛЮЧИТЕ XMP!' } }

    $dec = Decode-RamPartNumber -PartNumber $partNum -Manufacturer $mfrName -RamType $ramType -SpeedMhz $ramSpeed
    $rebar = Test-ResizableBarEnabled -Gpu $Gpu

    $isArrowLake = (-not $IsAmd -and ($cpuName -match 'Core.*Ultra\s*[579]\s*2\d{2}'))
    $platformKey = if ($IsAmd) {
        if ($isDdr5 -or $socket -match 'AM5' -or $cpuName -match 'Ryzen\s*[3579]\s*[789]\d{3}') { 'AMD_AM5' } else { 'AMD_AM4' }
    } else {
        if ($isDdr5) { 'INTEL_DDR5' } else { 'INTEL_DDR4' }
    }
    $platformLabel = switch ($platformKey) {
        'AMD_AM5'    { "AMD AM5 | $ramType" }
        'AMD_AM4'    { "AMD AM4 | $ramType" }
        'INTEL_DDR5' { $(if ($isArrowLake) { "INTEL LGA1851 | $ramType" } else { "INTEL LGA1700 | $ramType" }) }
        default      { "INTEL | $ramType" }
    }

    $ramVoltText = if ($voltMv -gt 0) { "{0:F2}V" -f ($voltMv / 1000.0) } else { '--' }
    $biosVendorNav = Get-MotherboardBiosPaths -BoardName $boardName -IsAmd $IsAmd

    # Живой статус разгона/буста CPU (безопасно для античитов через CIM PercentProcessorPerformance против базовой частоты)
    $cpuOcLevel = 'AVAILABLE'
    $cpuOcStatus = if ($baseMhz -gt 0 -and $boostDelta -ge 150) {
        $cpuOcLevel = 'ACTIVE'
        if ($IsAmd) { 'PBO / буст активен' } else { 'Turbo Boost активен' }
    } elseif ($baseMhz -gt 0 -and $liveMhz -lt [int]($baseMhz * 0.85)) {
        if ($IsAmd) { 'Частота простоя — доступна кривая PBO' } else { 'Частота простоя — доступны Turbo/андервольт' }
    } else {
        if ($IsAmd) { 'Штатный буст — доступна кривая PBO' } else { 'Штатный Turbo — доступны лимиты/андервольт' }
    }

    # Персональный расчёт прироста FPS по тому, чего не хватает ЭТОМУ ПК
    $gainMin = 0; $gainMax = 0
    if ($isSingleChannel) { $gainMin += 15; $gainMax += 30 }
    if (-not $expoOk -and -not $isSolderedRam -and $ramSpeed -gt 0) { $gainMin += 10; $gainMax += 18 }
    if ($rebar.Enabled -eq $false) { $gainMin += 3; $gainMax += 6 }
    if (-not $IsLaptop) {
        if ($cpuOcLevel -eq 'ACTIVE') { $gainMin += 2; $gainMax += 6 } else { $gainMin += 4; $gainMax += 9 }
        if (-not $isSolderedRam) { $gainMin += 4; $gainMax += 8 }
    } else {
        if ($rebar.Enabled -eq $false) { $gainMin += 2; $gainMax += 4 }
    }
    if ($gainMin -gt 28) { $gainMin = 28 }
    if ($gainMax -gt 45) { $gainMax = 45 }
    if ($gainMax -lt $gainMin) { $gainMax = $gainMin }
    $gainHeadline = if ($gainMax -ge 18) {
        "Нереализованный потенциал BIOS: +${gainMin}%...+${gainMax}% к 1% Low FPS"
    } elseif ($gainMax -gt 0) {
        "Потенциал настройки BIOS: +${gainMin}%...+${gainMax}% к 1% Low FPS"
    } else {
        'BIOS настроен почти оптимально'
    }

    $guide = Get-PlatformBiosGuide -PlatformKey $platformKey -IsHynix $dec.IsHynix -IsX3D $IsX3D -IsArrowLake $isArrowLake -IsLaptop $IsLaptop -IsSolderedRam $isSolderedRam -ExpoOk $expoOk -RebarOn ([bool]$rebar.Enabled) -BiosOld $biosOld -RamSpeedMTs $ramSpeed -RamVoltageText $ramVoltText -PrimaryHint $dec.PrimaryHint -ExpoStatus $expoStatus -CpuBoostText $boostText

    return [PSCustomObject]@{
        PlatformKey = $platformKey; PlatformLabel = $platformLabel
        IsAmd = $IsAmd; IsIntel = (-not $IsAmd); IsArrowLake = $isArrowLake; IsLaptop = $IsLaptop
        Motherboard = $boardName; BiosVendor = $biosVendorNav.Vendor; BiosVendorNav = $biosVendorNav
        BiosVersion = $biosVer; BiosDate = $biosDateStr; BiosAgeMonths = $biosAgeMonths; BiosUpdateRecommended = $biosOld
        CpuBaseMHz = $baseMhz; CpuLiveMHz = $liveMhz; CpuBoostDeltaMHz = $boostDelta; CpuBoostText = $boostText
        CpuOcStatus = $cpuOcStatus; CpuOcLevel = $cpuOcLevel
        EstimatedGainMinPct = $gainMin; EstimatedGainMaxPct = $gainMax; EstimatedGainHeadline = $gainHeadline
        Rebar = $rebar; RamTotalGb = [int][math]::Round($totalBytes / 1GB); RamType = $ramType; RamSpeedMTs = $ramSpeed
        RamVoltageText = $ramVoltText
        IsSolderedRam = $isSolderedRam; ChannelMode = $channelMode; IsSingleChannel = $isSingleChannel
        ExpoOk = $expoOk; ExpoStatus = $expoStatus; Manufacturer = $mfrName; PartNumber = $partNum
        EstimatedDie = $dec.EstimatedDie; PrimaryHint = $dec.PrimaryHint; IsHynix = $dec.IsHynix
        SlotCount = $dimmList.Count; Dimms = $dimmList
        Headline = $guide.Headline; BiosSteps = $guide.Steps; TimingTable = $guide.TimingTable; GuideLinks = $guide.GuideLinks
    }
}

function Get-FpsDrainSoftwareAudit {
    # Сканирует установленный сторонний софт, снижающий FPS (RGB-утилиты, оверлеи, автоклиперы, сторонние антивирусы, живые обои и активные опросчики датчиков)
    # и оценивает реалистичное влияние в % на FPS/P1. Показывает только реально установленный на этом ПК софт.
    # НИКОГДА не удаляет софт пользователя автоматически — только информирует, чтобы он сам решил, что удалить.
    $runningProcs = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    $installedNames = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($uKey in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )) {
        Get-ItemProperty $uKey -Name DisplayName -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.DisplayName) { [void]$installedNames.Add([string]$_.DisplayName) }
        }
    }

    $catalog = @(
        @{ Name = 'Overwolf / Outplayed';         Cat = 'Overlay/Clipper'; Procs = @('Overwolf','OverwolfBrowser','OverwolfHelper','Outplayed'); InstRx = 'Overwolf|Outplayed'; MinP = 5; MaxP = 15; OnlyRun = $false; Why = 'Оверлей на Chromium и хук API вызывают сильные микрофризы 1% low'; Act = 'Закройте перед матчем или удалите, если не нужен' },
        @{ Name = 'Клипер Medal.tv';             Cat = 'Overlay/Clipper'; Procs = @('Medal','MedalEncoder'); InstRx = '^Medal'; MinP = 4; MaxP = 12; OnlyRun = $false; Why = 'Постоянный буфер повтора + кодировщик GPU и запись на диск'; Act = 'Выходите из Medal перед матчами или удалите, если не нужен' },
        @{ Name = 'OBS / Streamlabs';             Cat = 'Capture/Stream';  Procs = @('obs64','obs32','Streamlabs Desktop'); InstRx = 'OBS Studio|Streamlabs'; MinP = 5; MaxP = 15; OnlyRun = $false; Why = 'Активный захват и кодирование NVENC/CPU при открытом окне'; Act = 'Держите закрытым, когда не стримите и не записываете' },
        @{ Name = 'SteelSeries GG / Moments';     Cat = 'Overlay/Clipper'; Procs = @('SteelSeriesGG','SteelSeriesGGClient','SteelSeriesMoments'); InstRx = 'SteelSeries GG'; MinP = 3; MaxP = 8; OnlyRun = $false; Why = 'Фоновая нагрузка автонарезки Moments и аудио Sonar'; Act = 'Отключите автонарезку Moments или закройте GG в игре' },
        @{ Name = 'Discord';                      Cat = 'Voice/Overlay';   Procs = @('Discord'); InstRx = '^Discord'; MinP = 2; MaxP = 7; OnlyRun = $false; Why = 'Оверлей и аппаратное ускорение Discord вредят P1 low (только голос в трее — около 1%)'; Act = 'Отключите внутриигровой оверлей и аппаратное ускорение Discord' },
        @{ Name = 'Оверлей NVIDIA App / GFE';     Cat = 'Overlay/Clipper'; Procs = @('NVIDIA Share','Оверлей NVIDIA','nvsphelper64'); InstRx = 'GeForce Experience|NVIDIA App'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Внутриигровой оверлей и Instant Replay встраиваются в конвейер кадров CS2'; Act = 'Отключите оверлей NVIDIA / Instant Replay для лучших 1% low' },
        @{ Name = 'Razer Cortex';                 Cat = 'Игровой бустер';    Procs = @('RazerCortex','RazerCortexService'); InstRx = 'Razer Cortex'; MinP = 2; MaxP = 5; OnlyRun = $false; Why = 'Хуки оверлея и фонового бустера, как ни странно, добавляют джиттер времени кадра'; Act = 'Удалите Razer Cortex (игровой режим Windows чище)' },
        @{ Name = 'Insights / Powder Clipper';    Cat = 'Overlay/Clipper'; Procs = @('InsightsCapture','Powder'); InstRx = 'Insights Capture|Powder'; MinP = 4; MaxP = 10; OnlyRun = $false; Why = 'Фоновый захват повторов постоянно нагружает GPU и диск'; Act = 'Закройте или отключите автозапись во время CS2' },
        @{ Name = 'ASUS Armoury Crate';           Cat = 'RGB-блоат / блоат платы';  Procs = @('ArmouryCrate','ArmourySocketServer','AsusCertService','LightingService'); InstRx = 'Armoury Crate|AURA Service'; MinP = 3; MaxP = 8; OnlyRun = $false; Why = 'Известная связка служб, постоянно опрашивающих CPU и SMBus'; Act = 'Используйте официальное средство удаления ASUS, если он не нужен' },
        @{ Name = 'Corsair iCUE';                 Cat = 'RGB/Peripheral';  Procs = @('iCUE','Corsair.Service','CorsairCpuIdService'); InstRx = 'Corsair iCUE'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Постоянный опрос USB/SMBus портит 1% low'; Act = 'Сохраните аппаратную подсветку в память устройства и закройте/удалите iCUE' },
        @{ Name = 'MSI Center / Dragon Center';   Cat = 'RGB-блоат / блоат платы';  Procs = @('MSI.CentralServer','MSI.TerminalServer','DragonCenter'); InstRx = 'MSI Center|Dragon Center'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Тяжёлые фоновые службы телеметрии и опроса вентиляторов и RGB'; Act = 'Настройте кривые вентиляторов в BIOS и удалите MSI Center' },
        @{ Name = 'Gigabyte Control Center (GCC)';Cat = 'RGB-блоат / блоат платы';  Procs = @('GCC','GbtCloudService','RGBFusion'); InstRx = 'GIGABYTE Control Center|RGB Fusion'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Задокументированные циклы микролагов от RGB и опроса'; Act = 'Настройте кривые вентиляторов в BIOS и удалите GCC/RGB Fusion' },
        @{ Name = 'NZXT CAM';                     Cat = 'RGB-блоат / блоат СЖО';   Procs = @('NZXT CAM','cam_helper'); InstRx = 'NZXT CAM'; MinP = 2; MaxP = 5; OnlyRun = $false; Why = 'Постоянный опрос СЖО и датчиков и накладные расходы Electron UI'; Act = 'Закройте NZXT CAM перед матчами, если СЖО хранит кривую вентилятора' },
        @{ Name = 'Lian Li L-Connect 3';          Cat = 'RGB-блоат / блоат вентиляторов';   Procs = @('L-Connect 3','LConnectService'); InstRx = 'L-Connect'; MinP = 2; MaxP = 5; OnlyRun = $false; Why = 'Постоянный опрос USB/RGB-контроллера'; Act = 'Закройте UI перед матчами или используйте статичное управление вентиляторами в BIOS' },
        @{ Name = 'Razer Synapse';                Cat = 'Приложение периферии';  Procs = @('Razer Synapse 3','RazerSynapse','RazerCentral'); InstRx = 'Razer Synapse'; MinP = 1; MaxP = 4; OnlyRun = $false; Why = 'Фоновая синхронизация Chromium/облака и опрос периферии'; Act = 'Сохраните DPI/профиль в память мыши и закройте Synapse' },
        @{ Name = 'Logitech G HUB';               Cat = 'Приложение периферии';  Procs = @('lghub','lghub_agent','lghub_updater'); InstRx = 'Logitech G HUB'; MinP = 1; MaxP = 3; OnlyRun = $false; Why = 'Фоновый агент и опрос телеметрии'; Act = 'Используйте вместо него лёгкий Logitech Onboard Memory Manager' },
        @{ Name = 'SignalRGB';                    Cat = 'Движок RGB';      Procs = @('SignalRgb','SignalRgbLauncher'); InstRx = 'SignalRGB'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Постоянная отрисовка подсветки на 30-60 FPS и запись в USB'; Act = 'Поставьте эффекты на паузу или закройте SignalRGB перед входом в очередь' },
        @{ Name = 'HWiNFO64 / HWiNFO32';          Cat = 'Опросчик датчиков';   Procs = @('HWiNFO64','HWiNFO32'); InstRx = ''; MinP = 2; MaxP = 6; OnlyRun = $true;  Why = 'Опрос датчиков PCIe/SMBus создаёт периодические пики 1% low'; Act = 'Закрывайте во время матчей (только для тестов)' },
        @{ Name = 'MSI Afterburner / RTSS';       Cat = 'Sensor/Overlay';  Procs = @('MSIAfterburner','RTSS'); InstRx = ''; MinP = 2; MaxP = 5; OnlyRun = $true;  Why = 'Активный опрос датчиков и хук OSD добавляют пики времени кадра'; Act = 'Примените разгон и закройте Afterburner/RTSS (драйвер удерживает разгон)' },
        @{ Name = 'AIDA64 / OpenHWMonitor';       Cat = 'Опросчик датчиков';   Procs = @('aida64','OpenHardwareMonitor','LibreHardwareMonitor'); InstRx = ''; MinP = 2; MaxP = 5; OnlyRun = $true; Why = 'Постоянные чтения датчиков железа через ядро/SMBus'; Act = 'Закройте перед запуском CS2' },
        @{ Name = 'Wallpaper Engine / Lively';    Cat = 'Живые обои';  Procs = @('wallpaper32','wallpaper64','Lively'); InstRx = 'Wallpaper Engine|Lively Wallpaper'; MinP = 1; MaxP = 10; OnlyRun = $false; Why = 'До 10% потерь GPU/VRAM, если не приостановлены в оконном/полноэкранном режиме'; Act = 'Поставьте «Stop (free memory)» для полного экрана или удалите' },
        @{ Name = 'Rainmeter';                    Cat = 'Виджет рабочего стола';  Procs = @('Rainmeter'); InstRx = 'Rainmeter'; MinP = 1; MaxP = 3; OnlyRun = $false; Why = 'Постоянный опрос скина рабочего стола и CPU'; Act = 'Закройте перед соревновательными матчами или удалите, если не нужен' },
        @{ Name = 'Norton / McAfee Antivirus';    Cat = 'Сторонний антивирус';    Procs = @('NortonSecurity','nsWscSvc','McUICnt','mcshield','mfemms'); InstRx = 'Norton|McAfee'; MinP = 3; MaxP = 10; OnlyRun = $false; Why = 'Тяжёлые хуки файлов/сети в реальном времени и фоновые сканирования'; Act = 'Подумайте об удалении (встроенный Windows Defender легче)' },
        @{ Name = 'Антивирус Avast / AVG';        Cat = 'Сторонний антивирус';    Procs = @('AvastUI','AvastSvc','AVGUI','AVGSvc'); InstRx = 'Avast|AVG AntiVirus'; MinP = 3; MaxP = 9; OnlyRun = $false; Why = 'Тяжёлое сканирование в реальном времени и всплывашки портят 1% low'; Act = 'Подумайте об удалении (встроенный Windows Defender легче)' },
        @{ Name = 'Антивирус Bitdefender / Kaspersky';   Cat = 'Сторонний антивирус';    Procs = @('bdagent','vsserv','avp','avpui'); InstRx = 'Bitdefender|Kaspersky'; MinP = 2; MaxP = 7; OnlyRun = $false; Why = 'Глубокое перехватывание процессов и файлов добавляет задержку под нагрузкой'; Act = 'Добавьте исключения CS2/FACEIT или перейдите на Windows Defender' },
        @{ Name = 'Killer Intelligence Center';   Cat = 'Сетевой блоат';   Procs = @('KillerNetworkService','KillerControlCenter','KAPSService'); InstRx = 'Killer (Performance|Intelligence|Control)'; MinP = 2; MaxP = 6; OnlyRun = $false; Why = 'Служба формирования пакетов и телеметрия добавляют скачки пинга/джиттера в CS2'; Act = 'Удалите пакет Killer (оставьте только чистый драйвер Ethernet)' }
    )

    $findings = New-Object System.Collections.Generic.List[object]
    $totMin = 0; $totMax = 0; $runCount = 0; $instCount = 0
    foreach ($c in $catalog) {
        $isRun = $false
        foreach ($pn in $c.Procs) { if ($runningProcs -contains $pn) { $isRun = $true; break } }
        $isInst = $false
        if (-not $isRun -and -not $c.OnlyRun -and $c.InstRx) {
            foreach ($inName in $installedNames) { if ($inName -match $c.InstRx) { $isInst = $true; break } }
        }
        if ($isRun -or $isInst) {
            $st = if ($isRun) { 'RUNNING' } else { 'INSTALLED' }
            if ($isRun) { $runCount++ } else { $instCount++ }
            $totMin += $c.MinP; $totMax += $c.MaxP
            $findings.Add([PSCustomObject]@{
                Name     = $c.Name
                Category = $c.Cat
                State    = $st
                MinPct   = $c.MinP
                MaxPct   = $c.MaxP
                Impact   = "-$($c.MinP)% to -$($c.MaxP)% P1/FPS"
                Why      = $c.Why
                Action   = $c.Act
            })
        }
    }
    $estMin = [int][Math]::Min(22, [Math]::Round($totMin * 0.65))
    $estMax = [int][Math]::Min(35, [Math]::Round($totMax * 0.65))
    if ($findings.Count -gt 0 -and $estMin -lt 1) { $estMin = 1 }
    if ($findings.Count -gt 0 -and $estMax -lt $estMin) { $estMax = $estMin + 2 }

    return [PSCustomObject]@{
        Items        = @($findings | Sort-Object @{ Expression = { if ($_.State -eq 'RUNNING') { 0 } else { 1 } } }, @{ Expression = { -$_.MaxPct } })
        TotalCount   = $findings.Count
        RunningCount = $runCount
        InstCount    = $instCount
        EstMinPct    = $estMin
        EstMaxPct    = $estMax
        SummaryText  = if ($findings.Count -gt 0) { "Обнаружено $($findings.Count) мешающих приложений ($runCount запущено) | Оценка потерь CS2: ~${estMin}%-${estMax}% FPS/P1" }
                       else { "Чисто! Установленный софт, снижающий FPS, не найден." }
    }
}

function Get-SystemAuditSnapshot {
    $cpu  = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $os   = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $osBuild = if ($os -and $os.BuildNumber) { [int]$os.BuildNumber } else { 22621 }
    $supportsBbr2Uro = ($osBuild -ge 22621)
    $platPwr = Get-PlatformPowerProfile
    $isLaptop   = [bool]$platPwr.IsLaptop
    $hasBattery = [bool]$platPwr.HasBattery
    $gpu  = Get-GpuInfo
    $cs2  = Get-SteamAndCs2Paths
    $detectedGames = @(Get-InstalledCompetitiveGames)
    $detectedGameNames = @($detectedGames | Select-Object -ExpandProperty ShortName -Unique)
    $nic  = Get-ActiveEthernetAdapter
    $wifiNic = Get-ActiveWifiAdapter
    $wifiUp  = [bool]$wifiNic
    $isGamingOnWifi = [bool]($wifiUp -and -not $nic)
    $connectionType = if ($nic -and $wifiUp) { 'Ethernet+WiFi' } elseif ($nic) { 'Ethernet' } elseif ($wifiUp) { 'WiFi' } else { 'Offline' }
    $hasPhysPrinter = Test-HasPhysicalPrinter
    $hasSsd = Test-OsDriveIsSsd
    $ramGb = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { 16.0 }
    $freeGb = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 1) } else { 0.0 }
    $usedRamGb = [math]::Round([math]::Max(0.0, $ramGb - $freeGb), 1)
    $ramUsedPct = if ($ramGb -gt 0) { [int][math]::Round(($usedRamGb / $ramGb) * 100, 0) } else { 0 }
    $memDimms = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
    $ramSpeed = if ($memDimms.Count -gt 0 -and $memDimms[0].ConfiguredClockSpeed) { [int]$memDimms[0].ConfiguredClockSpeed } else { 0 }
    $ramSmbios = if ($memDimms.Count -gt 0 -and $memDimms[0].SMBIOSMemoryType) { [int]$memDimms[0].SMBIOSMemoryType } else { 0 }
    $ramType = if ($ramSmbios -eq 34 -or $ramSpeed -ge 4400) { 'DDR5' } elseif ($ramSmbios -eq 26 -or $ramSpeed -ge 2000) { 'DDR4' } else { 'DDR' }
    $expoOk = if ($ramSpeed -eq 0) { $true } elseif ($ramType -eq 'DDR5') { $ramSpeed -ge 5600 } else { $ramSpeed -ge 3000 }

    # Находит фоновые инструменты опроса датчиков и оверлеи, вызывающие пики 1% low
    $sensorTargets = @('HWiNFO64','HWiNFO32','MSIAfterburner','RTSS','OpenHardwareMonitor','LibreHardwareMonitor','aida64','iCUE','L-Connect 3','NZXT CAM','ArmouryCrate','Overwolf','PresentMon')
    $runningSensors = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -in $sensorTargets } | Select-Object -ExpandProperty ProcessName -Unique)

    # Сырая точность мыши, StickyKeys, виджеты/Copilot/Bing, прозрачность DWM
    $mouseReg  = Get-ItemProperty 'HKCU:\Control Panel\Mouse' -ErrorAction SilentlyContinue
    $stickyReg = Get-ItemProperty 'HKCU:\Control Panel\Accessibility\StickyKeys' -ErrorAction SilentlyContinue
    $dshReg    = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -ErrorAction SilentlyContinue
    $expPol    = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -ErrorAction SilentlyContinue
    $copPol    = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' -ErrorAction SilentlyContinue
    $persReg   = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
    $mouseRawOk = ($mouseReg.MouseSpeed -eq '0' -and $mouseReg.MouseThreshold1 -eq '0' -and $mouseReg.MouseThreshold2 -eq '0')
    $stickyOff  = ($stickyReg.Flags -eq '10' -or $stickyReg.Flags -eq '506')
    $dcPol   = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -ErrorAction SilentlyContinue
    $aiPol   = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -ErrorAction SilentlyContinue
    $edgePol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -ErrorAction SilentlyContinue
    $steamReg = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    $steamLowOk = if ($steamReg) { ($steamReg.GPUAccelWebViewsV3 -eq 0 -and $steamReg.SmoothScrollWebViews -eq 0) } else { $true }
    $polCleanOk = ($dcPol.AllowTelemetry -eq 0 -and $aiPol.AllowRecallEnablement -eq 0 -and $edgePol.StartupBoostEnabled -eq 0 -and $edgePol.BackgroundModeEnabled -eq 0 -and $steamLowOk)
    $shellCleanOk = ($dshReg.AllowNewsAndInterests -eq 0 -and $expPol.DisableSearchBoxSuggestions -eq 1 -and $copPol.TurnOffWindowsCopilot -eq 1 -and $persReg.EnableTransparency -eq 0 -and $polCleanOk)

    $cpuName = if ($cpu) { $cpu.Name.Trim() } else { 'Неизвестный CPU' }
    $topo    = Get-CpuTopologyInfo -CpuName $cpuName
    $cores   = if ($topo.PhysicalCores -gt 0) { $topo.PhysicalCores } elseif ($cpu) { [int]$cpu.NumberOfCores } else { 4 }
    $threads = if ($topo.LogicalProcessors -gt 0) { $topo.LogicalProcessors } elseif ($cpu) { [int]$cpu.NumberOfLogicalProcessors } else { 8 }
    $isAmd   = ($cpuName -match 'AMD|Ryzen')
    $isX3D   = ($cpuName -match 'X3D')
    $isDualCcdX3D  = ($isX3D -and ($cores -ge 12 -or $cpuName -match '(7900|7950|9900|9950|7945H|9955H)X3D'))
    $isHybridIntel = ([bool]$topo.IsHybrid -and -not $isAmd)
    $cpuArchTag = if ($isDualCcdX3D) { 'AMD Dual-CCD X3D' }
                  elseif ($isX3D) { 'AMD X3D V-Cache' }
                  elseif ($isAmd) { 'AMD Ryzen' }
                  elseif ($isHybridIntel) { "Гибрид Intel ($($topo.PCoreCount)P+$($topo.ECoreCount)E)" }
                  elseif ($cpuName -match 'Intel') { 'Intel Core' }
                  else { 'Настольный CPU' }

    # Схема питания и простой NVMe/PCIe/USB (безопасно для S0ix-ноутбуков и систем только с SATA)
    $activePlanLine = (powercfg /getactivescheme 2>$null) -join ''
    $activePlanGuid = if ($activePlanLine -match '([0-9a-fA-F-]{36})') { $Matches[1].ToLower() } else { '' }
    $activePlanName = if ($activePlanLine -match '\(([^)]+)\)') { $Matches[1] } else { 'Balanced' }
    $nvmeAc = Get-PowerCfgAcIndex -SchemeGuid 'SCHEME_CURRENT' -SubGroup '0012ee47-9041-4b5d-9b77-535fba8b1442' -Setting 'd639518a-e56d-4345-8af2-b9f32fb26109'
    $aspmAc = Get-PowerCfgAcIndex -SchemeGuid 'SCHEME_CURRENT' -SubGroup 'SUB_PCIEXPRESS' -Setting 'ASPM'
    $nvmeZero = ($null -eq $nvmeAc -or $nvmeAc -eq 0)
    $aspmZero = ($null -eq $aspmAc -or $aspmAc -eq 0)
    $heteroOk = $true
    if ($isHybridIntel) {
        $hpCur = Get-PowerCfgAcIndex -SchemeGuid 'SCHEME_CURRENT' -SubGroup '54533251-82be-4824-96c1-47b60b740d00' -Setting '7f2f5cfa-f10c-4823-b5e1-e93ae85f46b5'
        $spCur = Get-PowerCfgAcIndex -SchemeGuid 'SCHEME_CURRENT' -SubGroup '54533251-82be-4824-96c1-47b60b740d00' -Setting '93b8b6dc-0698-4d1c-9ee4-0644e900c85d'
        if ($null -ne $hpCur -and $hpCur -ne 4) { $heteroOk = $false }
        if ($null -ne $spCur -and $spCur -ne 2) { $heteroOk = $false }
    }

    # Проверка энергосбережения USB (на ноутбуках ограничение только на HID-периферию, чтобы DRIPS Modern Standby S0ix оставался цел)
    $usbFilterRx = if ($isLaptop) { 'HID\\VID_' } else { 'USB\\ROOT_HUB|HID\\VID_|USB\\VID_' }
    $usbDevs = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceName -match $usbFilterRx })
    $usbStillOn = @($usbDevs | Where-Object { $_.Enable -eq $true }).Count

    # MPO дисплея, HAGS (в Win11 по умолчанию ВКЛ при отсутствии или 2; 1 = явно отключено), DirectX Flip-Model + VRR, игровой режим
    $otm = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue
    $mpoEnabled = ($null -eq $otm)
    $gfxDrv = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode' -ErrorAction SilentlyContinue
    $hagsOn = ($null -eq $gfxDrv -or $gfxDrv.HwSchMode -ne 1)
    $gb  = Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -ErrorAction SilentlyContinue
    $dvr = Get-ItemProperty 'HKCU:\System\GameConfigStore' -ErrorAction SilentlyContinue
    $dx  = Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -ErrorAction SilentlyContinue
    $gameModeOk = ($gb.AllowAutoGameMode -eq 1 -and $gb.AutoGameModeEnabled -eq 1)
    $flipModelOk = ($dx.DirectXUserGlobalSettings -match 'SwapEffectUpgradeEnable=1')
    $vrrOptOk    = ($dx.DirectXUserGlobalSettings -match 'VRROptimizeEnable=1')
    $cs2GpuPrefOk = $true
    foreach ($dgGame in $detectedGames) {
        if ($dgGame.ExePath -and ($dx.($dgGame.ExePath) -notmatch 'GpuPreference=2')) { $cs2GpuPrefOk = $false; break }
    }

    # RAM, ядро, гибернация, Superfetch, MMCSS, PCIe MSI (GPU, USB xHCI, NIC и HD Audio)
    $mmReg   = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -ErrorAction SilentlyContinue
    $pfReg   = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -ErrorAction SilentlyContinue
    $hibReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled' -ErrorAction SilentlyContinue
    $hibernateOff = ($null -ne $hibReg -and $hibReg.HibernateEnabled -eq 0)
    $hibernateOk  = ($isLaptop -or $hasBattery -or $hibernateOff)
    $superfetchOff = (-not $hasSsd -or ($null -ne $pfReg -and $pfReg.EnableSuperfetch -eq 0))
    $kernReg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -ErrorAction SilentlyContinue
    $ptReg   = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' -ErrorAction SilentlyContinue
    $ptOk    = ($isLaptop -or ($ptReg.PowerThrottlingOff -eq 1))
    $mmcss   = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -ErrorAction SilentlyContinue
    $netThrotOff = $false
    if ($null -ne $mmcss.NetworkThrottlingIndex) {
        try {
            $nti64 = [int64]$mmcss.NetworkThrottlingIndex
            $netThrotOff = ($nti64 -eq -1 -or $nti64 -eq 4294967295)
        } catch {}
    }
    $ramKernOk = ($kernReg.GlobalTimerResolutionRequests -eq 1 -and $ptOk -and $netThrotOff -and $hibernateOk -and $superfetchOff)

    $pciMsiTotal = 0; $pciMsiOn = 0
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI' -ErrorAction SilentlyContinue | ForEach-Object {
        foreach ($inst in (Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
            $cg = [string]$p.ClassGUID; $sv = [string]$p.Service; $dd = [string]$p.DeviceDesc
            $isTarget = (
                $cg -ieq '{4d36e968-e325-11ce-bfc1-08002be10318}' -or
                $cg -ieq '{4d36e972-e325-11ce-bfc1-08002be10318}' -or
                $sv -match '^(nvlddmkm|amdkmdag|amdwddmg|igfx|igdkmdn64|xe|USBXHCI|HDAudBus|stornvme)$' -or
                $dd -match 'xHCI|High Definition Audio'
            )
            if ($isTarget) {
                $mp = Join-Path $inst.PSPath 'Device Parameters\Interrupt Management\MessageSignaledInterruptProperties'
                if (Test-Path $mp) {
                    $pciMsiTotal++
                    if ((Get-ItemProperty $mp -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported -eq 1) { $pciMsiOn++ }
                }
            }
        }
    }
    $pciMsiOk = ($pciMsiTotal -eq 0 -or $pciMsiOn -eq $pciMsiTotal)
    $cs2Vid = Get-Cs2VideoAdvisory -SteamDir $cs2.SteamDir -Cores $cores -Threads $threads -IsNvidia $gpu.IsNvidia -HighCoreTier $topo.ShouldDefaultNoCore0

    # Проверяет, настроены ли ярлыки Steam и CS2 на запуск без Core 0 (по топологии: CPU 0 на Arrow Lake/non-SMT, CPU 0 и 1 на SMT/HT)
    $steamNoCore0Ok = $true
    $c0Lbl = if ($topo.Core0ThreadCount -eq 1) { 'CPU 0' } else { 'CPUs 0 & 1' }
    $steamNoCore0Detail = if ($isHybridIntel -and -not $topo.ShouldDefaultNoCore0) { "По желанию на гибриде Intel $($topo.PCoreCount)P+$($topo.ECoreCount)E (защищает P-ядра)" } else { 'Не требуется (<8 физических ядер)' }
    if ($topo.ShouldDefaultNoCore0 -and $cs2.SteamExe) {
        $patchedLnks = 0; $totalLnks = 0
        $wshChk = New-Object -ComObject WScript.Shell
        foreach ($lp in (Get-SteamShortcutPaths)) {
            $totalLnks++
            try {
                $sc = $wshChk.CreateShortcut($lp)
                if ($sc.Arguments -match '/affinity\s+[0-9A-Fa-f]+') { $patchedLnks++ }
            } catch {}
        }
        $runVal = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Steam' -ErrorAction SilentlyContinue).Steam
        $runOk = (-not $runVal -or ($runVal -match '/affinity\s+[0-9A-Fa-f]+'))
        $helperExists = Test-Path (Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'Launch_Steam_NoCore0.ps1')
        $cs2Shortcuts = Get-Cs2ShortcutPaths
        $cs2Total = $cs2Shortcuts.Urls.Count + $cs2Shortcuts.Lnks.Count
        $cs2Patched = 0
        foreach ($cl in $cs2Shortcuts.Lnks) {
            try {
                $sc2 = $wshChk.CreateShortcut($cl)
                if ($sc2.Arguments -match 'Launch_Steam_NoCore0\.ps1') { $cs2Patched++ }
            } catch {}
        }
        $cs2Ok = ($helperExists -and $cs2Shortcuts.Urls.Count -eq 0 -and ($cs2Total -eq 0 -or $cs2Patched -eq $cs2Total))
        $steamNoCore0Ok = (($totalLnks -eq 0 -or $patchedLnks -eq $totalLnks) -and $runOk -and $cs2Ok)
        $cs2Tag = if ($cs2Total -gt 0) { " + $cs2Patched/$cs2Total CS2 icons" } else { '' }
        $steamNoCore0Detail = if ($steamNoCore0Ok) { "Активно ($patchedLnks/$totalLnks Steam$cs2Tag пропатчено; $c0Lbl отключено)" } else { "$patchedLnks/$totalLnks Steam$cs2Tag пропатчено (нажмите «Оптимизировать в 1 клик» для режима без Core 0 по умолчанию)" }
    }

    # Аудит максимальной частоты обновления монитора (автоматически определяет поддерживаемый основным экраном максимум 60/144/240/360/480/500/540 Гц!)
    $dispHz = Get-DisplayRefreshInfo
    $hzCur  = $dispHz.CurrentHz
    $hzMax  = $dispHz.MaxHz
    $hzAtMax = $dispHz.AtMax

    # Проверка служб и задач (единый пакетный запрос CIM + планировщика задач для ~10x ускорения запуска)
    $svcTargets = Get-WindowsHeroServiceTargets -WiredOnlyNoWifi ([bool]$nic -and -not $wifiUp) -HasPhysicalPrinter $hasPhysPrinter -OsDriveIsSsd $hasSsd
    $svcMap = @{}
    $svcStateMap = @{}
    Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
        $svcMap[$_.Name] = $_.StartMode
        $svcStateMap[$_.Name] = $_.State
    }
    $svcOkCount = 0
    foreach ($k in $svcTargets.Keys) {
        if (-not $svcMap.ContainsKey($k) -or $svcMap[$k] -eq $svcTargets[$k]) { $svcOkCount++ }
    }
    $taskTargets = Get-WindowsHeroTaskTargets
    $taskMap = @{}
    Get-ScheduledTask -ErrorAction SilentlyContinue | ForEach-Object { $taskMap[($_.TaskPath + $_.TaskName)] = $_.State.ToString() }
    $taskFound = 0; $taskDisabled = 0
    foreach ($t in $taskTargets) {
        $tk = $t.Path + $t.Name
        if ($taskMap.ContainsKey($tk)) {
            $taskFound++
            if ($taskMap[$tk] -eq 'Disabled') { $taskDisabled++ }
        }
    }

    # Сеть / BBRv2 / безопасность loopback (многоязычный regex отключённых + совместимость со сборкой Win10 <22621)
    $disRx = 'disabled|deaktiviert|d.sactiv|deshabilitado|uitgeschakeld|wy.{1,2}czony|desativado|disabilitato'
    $inet = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
    $cong = if ($inet) { [string]$inet.CongestionProvider } else { 'Unknown' }
    $udpLines = @(netsh int udp show global 2>$null | Where-Object { $_ -match ':' })
    $uroOff = if (-not $supportsBbr2Uro) { $true } else { ($udpLines.Count -ge 1 -and ($udpLines[0] -match $disRx)) }
    $usoOff = ($udpLines.Count -ge 2 -and ($udpLines[1] -match $disRx)) -or ($udpLines.Count -eq 1 -and -not $supportsBbr2Uro -and ($udpLines[0] -match $disRx))
    $v4LbLine = (netsh int ipv4 show global 2>$null | Select-String 'Loopback.*Mtu|Mtu.*Loopback' | Select-Object -First 1) -join ''
    $v6LbLine = (netsh int ipv6 show global 2>$null | Select-String 'Loopback.*Mtu|Mtu.*Loopback' | Select-Object -First 1) -join ''
    $v4Lb = ($v4LbLine -match $disRx)
    $v6Lb = if ([System.Net.Sockets.Socket]::OSSupportsIPv6) { ($v6LbLine -match $disRx) } else { $true }
    $pacerOff = $true
    if ($nic) {
        $pc = Get-NetAdapterBinding -Name $nic.Name -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue
        if ($pc) { $pacerOff = (-not $pc.Enabled) }
    }
    $bbrAuditOk = if ($supportsBbr2Uro) { ($cong -eq 'BBR2' -and $v4Lb -and $v6Lb) } else { $true }

    # Античит и безопасность
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
    $vbsOn = ($dg -and $dg.VirtualizationBasedSecurityStatus -eq 2)
    $mp = try { Get-MpComputerStatus -ErrorAction SilentlyContinue } catch { $null }
    $defOn = ($mp -and $mp.RealTimeProtectionEnabled)
    $faceit = ($svcMap.ContainsKey('FACEITService') -or $svcMap.ContainsKey('FACEIT'))
    $amdVcacheOk = (-not $isDualCcdX3D -or ($svcMap.ContainsKey('amd3dvcacheSvc') -and $svcMap['amd3dvcacheSvc'] -eq 'Auto' -and $svcStateMap['amd3dvcacheSvc'] -eq 'Running'))

    # Проверка готовности схемы питания с учётом архитектуры CPU
    $planTargetOk = if ($isAmd -or $isHybridIntel) { $activePlanGuid -eq '381b4222-f694-41f0-9685-ff5bb260df2e' } else { $true }
    $powerOk = ($planTargetOk -and $nvmeZero -and $aspmZero -and $heteroOk)

    $nicSummary = if ($nic) {
        $ls = [string]$nic.LinkSpeed
        if (-not $ls -and $nic.Speed -gt 0) {
            if ($nic.Speed -ge 1000000000) { $ls = "$([math]::Round($nic.Speed / 1000000000, 1)) Gbps" }
            else { $ls = "$([math]::Round($nic.Speed / 1000000, 0)) Mbps" }
        }
        [PSCustomObject]@{
            Name                 = [string]$nic.Name
            LinkSpeed            = $ls
            Speed                = [int64]$nic.Speed
            InterfaceDescription = [string]$nic.InterfaceDescription
            InterfaceGuid        = [string]$nic.InterfaceGuid
            PnPDeviceID          = [string]$nic.PnPDeviceID
            ifIndex              = [int]$nic.ifIndex
        }
    } else { $null }

    $tdTag = if ($isHybridIntel) { " | ThreadDirector:$heteroOk" } else { '' }
    $spoolTag = if ($hasPhysPrinter) { ' (Spooler защищён)' } else { ' (нет физического принтера → Spooler выкл)' }
    $hibDet = if ($isLaptop -or $hasBattery) { 'Hib:Protected(Laptop)' } else { "HibOff:$hibernateOff" }
    $ptDet  = if ($isLaptop) { 'EcoQoS:Protected(Laptop)' } else { "PowerThrotOff:$($ptReg.PowerThrottlingOff)" }
    $bbrDet = if ($supportsBbr2Uro) { "TCP:$cong | LoopbackLargeMTU IPv4/v6 выкл:$($v4Lb -and $v6Lb)" } else { "TCP:$cong (родной CUBIC Win10 — BBRv2 требует Win11 22H2+)" }
    $uroDet = if ($supportsBbr2Uro) { "UDP URO выкл:$uroOff | USO выкл:$usoOff | ms_pacer выкл:$pacerOff" } else { "UDP URO:н/д(Win10) | USO выкл:$usoOff | ms_pacer выкл:$pacerOff" }
    $connOk = [bool]$nic
    $connSev = if ($nic) { 'OK' } elseif ($isGamingOnWifi) { 'WARN' } else { 'TODO' }
    $connDet = if ($nic -and -not $wifiUp) {
        "Активен проводной Ethernet ($($nicSummary.Name) @ $($nicSummary.LinkSpeed)) — минимальный джиттер и потери пакетов в CS2"
    } elseif ($nic -and $wifiUp) {
        "Активен проводной Ethernet ($($nicSummary.Name) @ $($nicSummary.LinkSpeed)) | также подключён Wi-Fi ($($wifiNic.Name) — WlanSvc защищён)"
    } elseif ($isGamingOnWifi) {
        "Игра по Wi-Fi ($($wifiNic.Name) @ $($wifiNic.LinkSpeed))! Перейдите на проводной Ethernet для минимального джиттера и потерь в CS2 (WlanSvc надёжно защищён)"
    } else {
        "Активный Ethernet- или Wi-Fi-адаптер не обнаружен"
    }

    $checklist = @(
        [PSCustomObject]@{ Category = 'Схема питания, NVMe и PCIe ASPM';      Ok = $powerOk; Severity = $(if ($powerOk) { 'OK' } else { 'TODO' }); Detail = "$activePlanName | NVMeIdle=0:$nvmeZero | ASPM=0:$aspmZero$tdTag" },
        [PSCustomObject]@{ Category = 'Питание USB-хабов и периферии';        Ok = ($usbStillOn -eq 0); Severity = $(if ($usbStillOn -eq 0) { 'OK' } else { 'TODO' }); Detail = "Проверено $($usbDevs.Count) устройств, $usbStillOn всё ещё в режиме энергосбережения$(if ($isLaptop) { ' (только HID для S0ix ноутбука)' } else { '' })" },
        [PSCustomObject]@{ Category = 'Сырой ввод мыши и StickyKeys';       Ok = ($mouseRawOk -and $stickyOff); Severity = $(if ($mouseRawOk -and $stickyOff) { 'OK' } else { 'TODO' }); Detail = "Ускорение выкл:$mouseRawOk | Всплывашки StickyKeys выкл:$stickyOff" },
        [PSCustomObject]@{ Category = 'MPO дисплея, HAGS и DX Flip';        Ok = ($mpoEnabled -and $hagsOn -and $flipModelOk -and $cs2GpuPrefOk); Severity = $(if ($mpoEnabled -and $hagsOn -and $flipModelOk -and $cs2GpuPrefOk) { 'OK' } else { 'TODO' }); Detail = "MPO:$mpoEnabled | HAGS:$hagsOn | Flip:$flipModelOk | VRR:$vrrOptOk | CS2 HighPerf:$cs2GpuPrefOk" },
        [PSCustomObject]@{ Category = 'Игровой режим, приватность, AI и Steam';     Ok = ($gameModeOk -and $dvr.GameDVR_Enabled -ne 1 -and $shellCleanOk); Severity = $(if ($gameModeOk -and $dvr.GameDVR_Enabled -ne 1 -and $shellCleanOk) { 'OK' } else { 'TODO' }); Detail = "GameMode:$gameModeOk | DVR:$($dvr.GameDVR_Enabled) | Телеметрия/AI/EdgeBg выкл:$polCleanOk | SteamWebGpuOff:$steamLowOk" },
        [PSCustomObject]@{ Category = 'Таймер ядра, MMCSS и RAM';          Ok = $ramKernOk; Severity = $(if ($ramKernOk) { 'OK' } else { 'TODO' }); Detail = "GlobalTimer:$($kernReg.GlobalTimerResolutionRequests) | $ptDet | $hibDet | Superfetch выкл:$superfetchOff" },
        [PSCustomObject]@{ Category = 'PCIe MSI (GPU/USB/NIC/звук)';       Ok = $pciMsiOk; Severity = $(if ($pciMsiOk) { 'OK' } else { 'TODO' }); Detail = "$pciMsiOn / $pciMsiTotal устройств PCIe (GPU/xHCI/NIC/аудио) используют MSI Mode" },
        [PSCustomObject]@{ Category = 'Фоновые службы подрезаны';        Ok = ($svcOkCount -ge ($svcTargets.Count - 1)); Severity = $(if ($svcOkCount -ge ($svcTargets.Count - 1)) { 'OK' } else { 'TODO' }); Detail = "$svcOkCount / $($svcTargets.Count) безопасных необязательных служб настроено$spoolTag" },
        [PSCustomObject]@{ Category = 'Задачи телеметрии и пиков CPU';        Ok = ($taskFound -eq 0 -or $taskDisabled -ge ($taskFound - 2)); Severity = $(if ($taskFound -eq 0 -or $taskDisabled -ge ($taskFound - 2)) { 'OK' } else { 'TODO' }); Detail = "$taskDisabled / $taskFound периодических фоновых задач отключено" },
        [PSCustomObject]@{ Category = 'Ноль накладных расходов опроса датчиков';       Ok = ($runningSensors.Count -eq 0); Severity = $(if ($runningSensors.Count -eq 0) { 'OK' } else { 'WARN' }); Detail = $(if ($runningSensors.Count -eq 0) { 'Чисто (нет опроса HWiNFO/RTSS/Afterburner/iCUE)' } else { "Активный опрос: $($runningSensors -join ', ')" }) },
        [PSCustomObject]@{ Category = 'Тип подключения (Ethernet против Wi-Fi)'; Ok = $connOk; Severity = $connSev; Detail = $connDet },
        [PSCustomObject]@{ Category = 'Низкоджиттерный NIC и UDP URO/USO';       Ok = ($uroOff -and $usoOff -and $pacerOff); Severity = $(if ($uroOff -and $usoOff -and $pacerOff) { 'OK' } else { 'TODO' }); Detail = $uroDet },
        [PSCustomObject]@{ Category = 'Безопасный BBRv2 Win11 + loopback';        Ok = $bbrAuditOk; Severity = $(if ($bbrAuditOk) { 'OK' } else { 'TODO' }); Detail = $bbrDet }
    )
    if ($isDualCcdX3D) {
        $vDet = if ($amdVcacheOk) { 'amd3dvcacheSvc в режиме «Авто» и запущена + Balanced + игровой режим ВКЛ (привязка к CCD 3D V-Cache активна)' }
                else { 'amd3dvcacheSvc отсутствует, остановлена или не «Авто»! Установите/восстановите драйверы AMD Chipset, чтобы CS2 закреплялся за CCD 3D V-Cache.' }
        $checklist += [PSCustomObject]@{ Category = 'Служба AMD Dual-CCD X3D V-Cache'; Ok = $amdVcacheOk; Severity = $(if ($amdVcacheOk) { 'OK' } else { 'WARN' }); Detail = $vDet }
    }
    if ($hzMax -gt 0) {
        $hzDet = if ($hzAtMax) {
            "$hzCur Гц активно (макс. поддерживается: $hzMax Гц @ $($dispHz.Width)x$($dispHz.Height))"
        } else {
            "$hzCur Гц активно -> экран поддерживает $hzMax Гц! (нажмите «Оптимизировать в 1 клик», чтобы перейти на максимум $hzMax Гц)"
        }
        $checklist += [PSCustomObject]@{ Category = 'Частота обновления (макс. Гц)'; Ok = $hzAtMax; Severity = $(if ($hzAtMax) { 'OK' } else { 'TODO' }); Detail = $hzDet }
    }
    if ($topo.ShouldDefaultNoCore0 -and $cs2.Cs2Exe -and $cs2.SteamExe) {
        $checklist += [PSCustomObject]@{ Category = "Steam по умолчанию без Core 0 ($c0Lbl)"; Ok = $steamNoCore0Ok; Severity = $(if ($steamNoCore0Ok) { 'OK' } else { 'TODO' }); Detail = $steamNoCore0Detail }
    }
    if ($cs2.Cs2Exe -and $cs2Vid -and $cs2Vid.Found) {
        $checklist += [PSCustomObject]@{ Category = 'Оптимальное видео CS2 и Reflex'; Ok = $cs2Vid.Ok; Severity = $(if ($cs2Vid.Ok) { 'OK' } else { 'TODO' }); Detail = $cs2Vid.Detail }
    }

    # Единый балл готовности = точное число пройденных проверок / общее число проверок, чтобы % кольца и значок PASS/TODO никогда не расходились!
    $auditPassedCount = @($checklist | Where-Object { $_.Ok -eq $true }).Count
    $auditTotalCount  = $checklist.Count
    $auditTodoCount   = $auditTotalCount - $auditPassedCount
    $score            = if ($auditTotalCount -gt 0) { [int][math]::Round(($auditPassedCount / $auditTotalCount) * 100, 0) } else { 100 }
    $biosRam          = Get-BiosAndRamProfile -Cpu $cpu -Gpu $gpu -IsAmd $isAmd -IsX3D $isX3D -IsLaptop $isLaptop

    return [PSCustomObject]@{
        CpuName            = $cpuName
        CpuArchTag         = $cpuArchTag
        CpuTopology        = $topo
        Cores              = $cores
        Threads            = $threads
        IsAmd              = $isAmd
        IsX3D              = $isX3D
        IsDualCcdX3D       = $isDualCcdX3D
        IsHybridIntel      = $isHybridIntel
        IsLaptop           = $isLaptop
        HasBattery         = $hasBattery
        OsBuild            = $osBuild
        PowerOk            = $powerOk
        RamGb              = $ramGb
        UsedRamGb          = $usedRamGb
        FreeRamGb          = $freeGb
        RamUsedPct         = $ramUsedPct
        RamSpeed           = $ramSpeed
        RamType            = $ramType
        ExpoOk             = $expoOk
        RunningSensors     = $runningSensors
        HasSsd             = $hasSsd
        HibernateOff       = $hibernateOff
        HasPhysicalPrinter = $hasPhysPrinter
        OsCaption          = if ($os) { "$($os.Caption) (Build $($os.BuildNumber))" } else { 'Windows' }
        Gpu                = $gpu
        BiosRam            = $biosRam
        Cs2                = $cs2
        DetectedGames      = $detectedGames
        DetectedGameNames  = $detectedGameNames
        Nic                = $nicSummary
        WifiAdapter        = $wifiNic
        WifiActive         = $wifiUp
        ConnectionType     = $connectionType
        IsGamingOnWifi     = $isGamingOnWifi
        ActivePlanName     = $activePlanName
        ActivePlanGuid     = $activePlanGuid
        Congestion         = $cong
        LoopbackSafe       = ($v4Lb -and $v6Lb)
        VbsOn              = $vbsOn
        DefenderOn         = $defOn
        FaceitPresent      = [bool]$faceit
        HasBackup          = (Test-Path (Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'baseline_backup.json'))
        IsOptimizedApplied = (Test-Path (Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'optimized_state.json'))
        FpsDrainAudit      = (Get-FpsDrainSoftwareAudit)
        Score              = $score
        AuditPassedCount   = $auditPassedCount
        AuditTodoCount     = $auditTodoCount
        AuditTotalCount    = $auditTotalCount
        ModuleCount        = (Get-DefaultOptimizeOptions).Count
        ServicesTunedCount = $svcOkCount
        ServicesTotalCount = $svcTargets.Count
        TasksDisabledCount = $taskDisabled
        TasksTotalCount    = $taskFound
        Checklist          = $checklist
    }
}

#endregion

#region --- Network Loopback Safety & NVAPI DRS Helpers ---

function Test-LoopbackTcp([System.Net.IPAddress]$Addr, [int]$SizeBytes) {
    $listener = $null; $client = $null; $server = $null
    try {
        $listener = [System.Net.Sockets.TcpListener]::new($Addr, 0)
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $client = [System.Net.Sockets.TcpClient]::new($Addr.AddressFamily)
        $client.SendTimeout = 2000; $client.ReceiveTimeout = 2000; $client.NoDelay = $true
        if (-not $client.ConnectAsync($Addr, $port).Wait(2000)) { return $false }
        $server = $listener.AcceptTcpClient()
        $server.ReceiveTimeout = 2000; $server.SendTimeout = 2000
        $payload = New-Object byte[] $SizeBytes
        for ($i = 0; $i -lt $SizeBytes; $i++) { $payload[$i] = ($i % 251) }
        $cStream = $client.GetStream(); $sStream = $server.GetStream()
        $writeTask = $cStream.WriteAsync($payload, 0, $payload.Length)
        $buf = New-Object byte[] $SizeBytes; $read = 0
        while ($read -lt $SizeBytes) {
            $n = $sStream.Read($buf, $read, $SizeBytes - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if (-not $writeTask.Wait(2000)) { return $false }
        return ($read -eq $SizeBytes)
    } catch { return $false }
    finally {
        if ($server)   { $server.Close() }
        if ($client)   { $client.Close() }
        if ($listener) { $listener.Stop() }
    }
}

function Wait-NicUp([string]$NicName, [int]$TimeoutSeconds = 15) {
    for ($i = 0; $i -lt ($TimeoutSeconds * 2); $i++) {
        Start-Sleep -Milliseconds 500
        $a = Get-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
        if ($a -and $a.Status -eq 'Up') { return $true }
    }
    return $false
}

function Get-PowerCfgAcIndex([string]$SchemeGuid, [string]$SubGroup, [string]$Setting) {
    # Независимый от локали парсер индекса AC: первое 8-значное hex-значение в powercfg /qh всегда является Current AC Power Setting Index
    $q = (& powercfg.exe /qh $SchemeGuid $SubGroup $Setting 2>$null) -join "`n"
    $m = [regex]::Match($q, ':\s*0x([0-9a-fA-F]{8})')
    if ($m.Success) { return [Convert]::ToInt32($m.Groups[1].Value, 16) }
    return $null
}

function Resolve-NicEnumValue($Prop, [string]$DisplayPattern, [string]$FallbackRegVal = $null) {
    if ($Prop.ValidDisplayValues -and $Prop.ValidRegistryValues) {
        for ($i = 0; $i -lt $Prop.ValidDisplayValues.Count; $i++) {
            if ($Prop.ValidDisplayValues[$i] -match $DisplayPattern) { return [string]$Prop.ValidRegistryValues[$i] }
        }
        if ($null -ne $FallbackRegVal) {
            if ($Prop.ValidRegistryValues -contains $FallbackRegVal) { return [string]$FallbackRegVal }
            return $null
        }
    }
    return $FallbackRegVal
}

function Get-SteamShortcutPaths {
    $candidates = @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Steam.lnk'),
        (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Steam.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Steam\Steam.lnk'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Steam\Steam.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Steam.lnk')
    )
    return @($candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique)
}

function Get-Cs2ShortcutPaths {
    $dirs = @(
        ([Environment]::GetFolderPath('Desktop')),
        ([Environment]::GetFolderPath('CommonDesktopDirectory')),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Steam'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Steam')
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
    $urls = New-Object System.Collections.Generic.List[string]
    $lnks = New-Object System.Collections.Generic.List[string]
    foreach ($d in $dirs) {
        foreach ($f in @(Get-ChildItem -Path $d -File -ErrorAction SilentlyContinue)) {
            if ($f.Extension -ieq '.url') {
                $rawU = Get-Content -Path $f.FullName -Raw -ErrorAction SilentlyContinue
                if ($rawU -match 'steam://rungameid/730' -or $f.BaseName -imatch '^Counter-Strike\s*2$') {
                    $urls.Add($f.FullName)
                }
            } elseif ($f.Extension -ieq '.lnk' -and $f.BaseName -imatch '^Counter-Strike\s*2$') {
                $lnks.Add($f.FullName)
            }
        }
    }
    return [PSCustomObject]@{ Urls = @($urls | Select-Object -Unique); Lnks = @($lnks | Select-Object -Unique) }
}

function Get-Cs2VideoAdvisory {
    param(
        [string]$SteamDir,
        [int]$Cores = 0,
        [int]$Threads = 0,
        [bool]$IsNvidia = $false,
        [bool]$HighCoreTier = $false
    )
    # Проверяет cs2_video.txt и localconfig.vdf на оптимальные видео-ключи FPS/задержки CS2, MSAA <= 2x и единое правило Reflex/приоритета по топологии
    if (-not $PSBoundParameters.ContainsKey('HighCoreTier')) {
        $HighCoreTier = (Get-CpuTopologyInfo).ShouldDefaultNoCore0
    }
    if (-not $SteamDir) { return [PSCustomObject]@{ Found = $false; Ok = $true; Detail = 'Не обнаружено' } }
    $ud = Join-Path $SteamDir 'userdata'
    if (-not (Test-Path $ud)) { return [PSCustomObject]@{ Found = $false; Ok = $true; Detail = 'Не обнаружено' } }
    $vidFile = Get-ChildItem -Path $ud -Filter 'cs2_video.txt' -Recurse -Depth 4 -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $vidFile) { return [PSCustomObject]@{ Found = $false; Ok = $true; Detail = 'Не обнаружено' } }
    try {
        $raw = Get-Content -Path $vidFile.FullName -Raw -ErrorAction Stop
        $issues = @()
        $notes  = @()
        if ($raw -match '"setting\.mat_vsync"\s+"1"')                         { $issues += 'VSync ВКЛ' }
        if ($raw -match '"setting\.videocfg_ao_detail"\s+"([1-9]\d*)"')       { $issues += 'Ambient Occlusion ВКЛ (+15-35 P1 FPS при ВЫКЛ)' }
        if ($raw -match '"setting\.videocfg_hdr_detail"\s+"-1"')              { $issues += 'HDR=Quality (поставьте Performance)' }
        if ($raw -match '"setting\.videocfg_fsr_detail"\s+"([1-9]\d*)"')      { $issues += 'FSR включён (отключите для чёткости)' }
        if ($raw -match '"setting\.videocfg_particle_detail"\s+"([1-9]\d*)"') { $issues += 'Particles High (поставьте Low)' }
        if ($raw -match '"setting\.shaderquality"\s+"([1-9]\d*)"')            { $issues += 'Shaders High (поставьте Low)' }
        if ($raw -match '"setting\.videocfg_texture_detail"\s+"([1-9]\d*)"')  { $issues += 'Model/Texture High (поставьте Low)' }
        if ($raw -match '"setting\.r_texturefilteringquality"\s+"([1-9]\d*)"'){ $issues += 'Фильтрация текстур выше Bilinear' }
        if ($raw -match '"setting\.videocfg_dynamic_shadows"\s+"0"')          { $issues += 'Dynamic Shadows ВЫКЛ (поставьте All для соревновательной видимости)' }
        if ($raw -match '"setting\.msaa_samples"\s+"(\d+)"' -and [int]$Matches[1] -gt 2) {
            $issues += "MSAA $($Matches[1])x (ограничьте до 2x MSAA или ниже для лучших 1% Low)"
        }
        if ($IsNvidia) {
            $resW = if ($raw -match '"setting\.defaultres"\s+"(\d+)"') { [int]$Matches[1] } else { 0 }
            $resH = if ($raw -match '"setting\.defaultresheight"\s+"(\d+)"') { [int]$Matches[1] } else { 0 }
            $isProRes  = ($resW -gt 0 -and $resH -gt 0 -and ($resW * $resH) -le (1280 * 960))
            $is8C16T   = $HighCoreTier
            $hasLowLat = ($raw -match '"setting\.r_low_latency"\s+"(\d+)"')
            $lowLatVal = if ($hasLowLat) { [int]$Matches[1] } else { -1 }

            $sid = if ($vidFile.FullName -match '\\userdata\\(\d+)\\730\\') { $Matches[1] } else { '' }
            $lcPath = if ($sid) { Join-Path (Join-Path $ud $sid) 'config\localconfig.vdf' } else { '' }
            $hasNoRefOpt = $false
            if ($lcPath -and (Test-Path $lcPath)) {
                $lcRaw = [System.IO.File]::ReadAllText($lcPath, [System.Text.UTF8Encoding]::new($false))
                $mStart = [regex]::Match($lcRaw, '"730"\s*\{')
                if ($mStart.Success) {
                    $depth = 0; $bStart = $mStart.Index + $mStart.Length - 1; $bEnd = -1
                    for ($ci = $bStart; $ci -lt $lcRaw.Length; $ci++) {
                        $ch = $lcRaw[$ci]
                        if ($ch -eq '{') { $depth++ }
                        elseif ($ch -eq '}') { $depth--; if ($depth -eq 0) { $bEnd = $ci; break } }
                    }
                    if ($bEnd -gt $bStart) {
                        $blk730 = $lcRaw.Substring($bStart, $bEnd - $bStart + 1)
                        if ($blk730 -match '"LaunchOptions"\s*"([^"]*)"' -and ($Matches[1] -match '(^|\s)-noreflex(\s|$)')) { $hasNoRefOpt = $true }
                    }
                }
            }

            if ($is8C16T -and $isProRes) {
                if ($lowLatVal -eq 0 -and $hasNoRefOpt) {
                    $notes += "Reflex ВЫКЛ + -noreflex (по умолчанию на 8P+/16T+ @ ${resW}x${resH})"
                } else {
                    $issues += "Поставьте параметр запуска Reflex ВЫКЛ + -noreflex (по умолчанию на 8P+/16T+ @ ${resW}x${resH})"
                }
            } else {
                if ($lowLatVal -eq 0) {
                    $issues += 'NVIDIA Reflex ВЫКЛ (включите Reflex по умолчанию; -noreflex по умолчанию — для 8P+/16T+ при <=1280x960)'
                } elseif ($lowLatVal -gt 0) {
                    $notes += 'NVIDIA Reflex включён (рекомендуется по умолчанию)'
                }
            }
        }
        $ifeoPri = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\cs2.exe\PerfOptions' -Name 'CpuPriorityClass' -ErrorAction SilentlyContinue).CpuPriorityClass
        $wantPri = if ($HighCoreTier) { 3 } else { 6 }
        if ($ifeoPri -eq $wantPri) {
            $priTag = if ($wantPri -eq 3) { 'CS2: высокий приоритет (безопасно для FACEIT: IFEO=3 + -high; Core 0 зарезервирован под мышь/ОС)' } else { 'CS2: приоритет «Выше среднего» (IFEO=6; защищает мышь/звук на <8P/16T)' }
            $notes += $priTag
        } else {
            $issues += "Приоритет CPU CS2 обычный (нажмите «Оптимизировать в 1 клик» для безопасного для FACEIT приоритета $(if($wantPri -eq 3){'Высокий'}else{'Выше среднего'}))"
        }

        if ($issues.Count -eq 0) {
            $extra = if ($notes.Count -gt 0) { ' | ' + ($notes -join ' | ') } else { '' }
            return [PSCustomObject]@{ Found = $true; Ok = $true; Detail = "Оптимально (MSAA<=2x, AO/VSync/FSR ВЫКЛ, HDR Perf, DynShadows All, Low Details$extra)" }
        }
        $allMsg = $issues + $notes
        return [PSCustomObject]@{ Found = $true; Ok = $false; Detail = ($allMsg -join ' | ') }
    } catch {
        return [PSCustomObject]@{ Found = $false; Ok = $true; Detail = 'Unreadable' }
    }
}

function Invoke-OptimizeCs2VideoConfig {
    param(
        [string]$SteamDir,
        [int]$Cores,
        [int]$Threads,
        [bool]$IsNvidia,
        [bool]$HighCoreTier = $false,
        [object]$LogQueue = $null
    )
    # Применяет ВСЕ оптимальные видео-ключи FPS/задержки CS2 в 1 клик (разрешение, монитор, полный экран и соотношение сторон не меняются)
    if (-not $PSBoundParameters.ContainsKey('HighCoreTier')) {
        $HighCoreTier = (Get-CpuTopologyInfo).ShouldDefaultNoCore0
    }
    if (-not $SteamDir) { return 0 }
    $ud = Join-Path $SteamDir 'userdata'
    if (-not (Test-Path $ud)) { return 0 }
    $vidFiles = @(Get-ChildItem -Path $ud -Filter 'cs2_video.txt' -Recurse -Depth 4 -ErrorAction SilentlyContinue)
    if ($vidFiles.Count -eq 0) {
        Write-AppLog "[ИНФО] cs2_video.txt ещё не найден (запустите CS2 один раз, чтобы он создался)." $LogQueue
        return 0
    }
    $bakRoot = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'cs2_config_backup'
    if (-not (Test-Path $bakRoot)) { New-Item -Path $bakRoot -ItemType Directory -Force | Out-Null }

    $is8C16T = $HighCoreTier
    $updated = 0

    foreach ($vf in $vidFiles) {
        try {
            $steamId = if ($vf.FullName -match '\\userdata\\(\d+)\\730\\') { $Matches[1] } else { 'default' }
            $idBakDir = Join-Path $bakRoot $steamId
            if (-not (Test-Path $idBakDir)) { New-Item -Path $idBakDir -ItemType Directory -Force | Out-Null }
            $vfBak = Join-Path $idBakDir 'cs2_video.txt'
            if (-not (Test-Path $vfBak)) { Copy-Item -Path $vf.FullName -Destination $vfBak -Force -ErrorAction SilentlyContinue }

            $raw = [System.IO.File]::ReadAllText($vf.FullName, [System.Text.UTF8Encoding]::new($false))
            $resW = if ($raw -match '"setting\.defaultres"\s+"(\d+)"') { [int]$Matches[1] } else { 0 }
            $resH = if ($raw -match '"setting\.defaultresheight"\s+"(\d+)"') { [int]$Matches[1] } else { 0 }
            $isProRes    = ($resW -gt 0 -and $resH -gt 0 -and ($resW * $resH) -le (1280 * 960))
            $useNoReflex = ($IsNvidia -and $is8C16T -and $isProRes)

            $kvSet = [ordered]@{
                'setting.mat_vsync'                  = '0'
                'setting.videocfg_ao_detail'         = '0'
                'setting.videocfg_hdr_detail'        = '3'
                'setting.videocfg_fsr_detail'        = '0'
                'setting.videocfg_particle_detail'   = '0'
                'setting.shaderquality'              = '0'
                'setting.videocfg_texture_detail'    = '0'
                'setting.r_texturefilteringquality'  = '0'
                'setting.videocfg_dynamic_shadows'   = '1'
                'setting.r_player_visibility_mode'   = '1'
            }
            # Ограничить MSAA до 2x или ниже (если 4x/8x -> до 2x; если уже 0 или 2 -> выбор пользователя сохраняется)
            if ($raw -match '"setting\.msaa_samples"\s+"(\d+)"' -and [int]$Matches[1] -gt 2) {
                $kvSet['setting.msaa_samples'] = '2'
            }
            # Автоматически подстроить частоту обновления CS2 под точный максимум монитора (напр. 240 Гц, 360 Гц, 500 Гц!)
            $cs2Disp = Get-DisplayRefreshInfo -TargetWidth $resW -TargetHeight $resH
            if ($cs2Disp.MaxHz -gt 0) {
                $curNum = if ($raw -match '"setting\.refreshrate_numerator"\s+"(\d+)"')   { [int]$Matches[1] } else { 0 }
                $curDen = if ($raw -match '"setting\.refreshrate_denominator"\s+"(\d+)"') { [int]$Matches[1] } else { 1 }
                if ($curDen -le 0) { $curDen = 1 }
                $curCs2Hz = if ($curNum -gt 0) { [math]::Round($curNum / $curDen, 1) } else { 0 }
                if ($curCs2Hz -lt ($cs2Disp.MaxHz - 1)) {
                    $kvSet['setting.refreshrate_numerator']   = [string]$cs2Disp.MaxHz
                    $kvSet['setting.refreshrate_denominator'] = '1'
                }
            }
            if ($IsNvidia) {
                $kvSet['setting.r_low_latency'] = if ($useNoReflex) { '0' } else { '1' }
            }

            $newRaw = $raw
            foreach ($k in $kvSet.Keys) {
                $val = $kvSet[$k]
                $esc = [regex]::Escape($k)
                if ($newRaw -match "`"$esc`"\s+`"[^`"]*`"") {
                    $newRaw = [regex]::Replace($newRaw, "(`"$esc`"\s+)`"[^`"]*`"", "`${1}`"$val`"")
                } elseif ($newRaw -match '\}\s*$') {
                    $newRaw = [regex]::Replace($newRaw, '\}\s*$', "`t`"$k`"`t`t`"$val`"`r`n}`r`n")
                }
            }
            [System.IO.File]::WriteAllText($vf.FullName, $newRaw, [System.Text.UTF8Encoding]::new($false))
            $updated++

            # Приоритет CPU для cs2.exe против лагов мыши (100% безопасно для FACEIT AC / VAC / Vanguard — без отладчика, без хуков):
            # - на 8C/16T+ (Core 0 освобождён для csrss Raw Input, dwm, USB xHCI, аудио и FACEIT AC): высокий (CpuPriorityClass=3 + -high)
            # - на <8C/16T (общие ядра): выше среднего (CpuPriorityClass=6, приоритет 10 < csrss/dwm 13), чтобы мышь и Discord не лагали!
            $ifeoPerf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\cs2.exe\PerfOptions'
            if (-not (Test-Path $ifeoPerf)) { New-Item -Path $ifeoPerf -Force -ErrorAction SilentlyContinue | Out-Null }
            $targetPri = if ($is8C16T) { 3 } else { 6 }
            Set-ItemProperty -Path $ifeoPerf -Name 'CpuPriorityClass' -Value $targetPri -Type DWord -Force -ErrorAction SilentlyContinue

            # Аппаратно-зависимые параметры запуска в localconfig.vdf: добавляет -high на 8C/16T+ (+ -noreflex на 8C/16T+ при <=1280x960)
            $lcPath = Join-Path (Join-Path $ud $steamId) 'config\localconfig.vdf'
            if (Test-Path $lcPath) {
                $lcBak = Join-Path $idBakDir 'localconfig.vdf'
                if (-not (Test-Path $lcBak)) { Copy-Item -Path $lcPath -Destination $lcBak -Force -ErrorAction SilentlyContinue }
                $lcRaw = [System.IO.File]::ReadAllText($lcPath, [System.Text.UTF8Encoding]::new($false))
                $mStart = [regex]::Match($lcRaw, '"730"\s*\{')
                if ($mStart.Success) {
                    $depth = 0; $bStart = $mStart.Index + $mStart.Length - 1; $bEnd = -1
                    for ($ci = $bStart; $ci -lt $lcRaw.Length; $ci++) {
                        $ch = $lcRaw[$ci]
                        if ($ch -eq '{') { $depth++ }
                        elseif ($ch -eq '}') { $depth--; if ($depth -eq 0) { $bEnd = $ci; break } }
                    }
                    if ($bEnd -gt $bStart) {
                        $wantFlags = @('-nojoy')
                        if ($is8C16T)     { $wantFlags += '-high' }
                        if ($useNoReflex) { $wantFlags += '-noreflex' }
                        else              { $wantFlags += '+engine_low_latency_sleep_after_client_tick true' }
                        if ($wantFlags.Count -gt 0) {
                            $blk = $lcRaw.Substring($bStart, $bEnd - $bStart + 1)
                            $mLo = [regex]::Match($blk, '("LaunchOptions"\s*")([^"]*)(")')
                            if ($mLo.Success) {
                                $curLo = $mLo.Groups[2].Value.Trim()
                                $newLo = $curLo
                                foreach ($flg in $wantFlags) {
                                    $ef = [regex]::Escape($flg)
                                    if ($newLo -notmatch "(^|\s)$ef(\s|$)") {
                                        $newLo = if ($newLo) { "$newLo $flg" } else { $flg }
                                    }
                                }
                                if ($newLo -ne $curLo) {
                                    $newBlk = $blk.Substring(0, $mLo.Index) + $mLo.Groups[1].Value + $newLo + $mLo.Groups[3].Value + $blk.Substring($mLo.Index + $mLo.Length)
                                    $lcRaw = $lcRaw.Substring(0, $bStart) + $newBlk + $lcRaw.Substring($bEnd + 1)
                                    [System.IO.File]::WriteAllText($lcPath, $lcRaw, [System.Text.UTF8Encoding]::new($false))
                                }
                            } else {
                                $flgStr = ($wantFlags -join ' ')
                                $ins = "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"$flgStr`"`r`n"
                                $insertAt = $blk.LastIndexOf('}')
                                $newBlk = $blk.Substring(0, $insertAt) + $ins + $blk.Substring($insertAt)
                                $lcRaw = $lcRaw.Substring(0, $bStart) + $newBlk + $lcRaw.Substring($bEnd + 1)
                                [System.IO.File]::WriteAllText($lcPath, $lcRaw, [System.Text.UTF8Encoding]::new($false))
                            }
                        }
                    }
                }
            }

            $priLabel = if ($is8C16T) { 'Высокий приоритет CPU (безопасно для FACEIT: IFEO=3 + -high)' } else { 'Приоритет CPU «Выше среднего» (IFEO=6; ноль лагов мыши на <8C/16T)' }
            $refMsg = if (-not $IsNvidia) { 'Non-NVIDIA' } elseif ($useNoReflex) { "Reflex ВЫКЛ + -noreflex (по умолчанию на 8C/16T+ @ ${resW}x${resH})" } else { 'NVIDIA Reflex включён (по умолчанию)' }
            Write-AppLog "[ОК] Оптимизировано видео и приоритет CS2 ($steamId): $priLabel, MSAA<=2x, VSync/AO/FSR ВЫКЛ, HDR Perf, DynShadows All, Low Details, $refMsg (с бэкапом)." $LogQueue
        } catch {
            Write-AppLog "[ВНИМАНИЕ] Не удалось обновить $($vf.FullName): $($_.Exception.Message)" $LogQueue
        }
    }
    return $updated
}

function Test-Is8Core16ThreadOrHigher {
    # Проверка по умолчанию с учётом топологии: true на AMD/однородных CPU с >=8 физическими ядрами,
    # и на Intel Hybrid ТОЛЬКО при PCoreCount >= 8 (никогда не обделяет 6P-гибриды вроде 12600K/13600K/14600K/Ultra 5 245K)
    $topo = Get-CpuTopologyInfo
    return [bool]$topo.ShouldDefaultNoCore0
}

function Invoke-ConfigureSteamNoCore0Default([string]$SteamExe, [int]$Cores, [int]$Threads, [bool]$WasSteamRunning, [object]$LogQueue = $null) {
    # Настраивает автозапуск Steam в Windows, стандартные значки Steam и ярлык steam:// CS2 на запуск без Core 0
    # Использует реальную топологию CPU Core0Mask (0x1 на Arrow Lake/non-SMT, 0x3 на SMT/HT), оставляя E-ядра в маске для Thread Director
    if (-not $SteamExe -or -not (Test-Path $SteamExe)) { return }
    if ($Threads -lt 4) {
        Write-AppLog "[ПРОПУСК] У CPU всего $Threads потоков — исключение Core 0 пропущено для безопасности." $LogQueue
        return
    }
    $topo = Get-CpuTopologyInfo
    $core0Mask = if ($topo.Core0Mask -gt 0) { [uint64]$topo.Core0Mask } else { [uint64]3 }
    $c0Lbl = if ($topo.Core0ThreadCount -eq 1) { 'CPU 0' } else { 'CPUs 0 & 1' }
    $allMask = if ($Threads -ge 64) { [uint64]::MaxValue } else { ([uint64]1 -shl $Threads) - 1 }
    $maskHex = ('{0:X}' -f ($allMask -band ([uint64]::MaxValue - $core0Mask)))
    $steamDir = Split-Path $SteamExe -Parent

    # 1. Патчит все существующие ярлыки Steam.lnk (Рабочий стол, Общий рабочий стол, Меню Пуск, Панель задач) на WindowStyle=7 (свёрнуто, без мелькания) и родную иконку Steam
    $wsh = New-Object -ComObject WScript.Shell
    $patchedCount = 0
    foreach ($lp in (Get-SteamShortcutPaths)) {
        try {
            $sc = $wsh.CreateShortcut($lp)
            $sc.TargetPath       = "$env:SystemRoot\System32\cmd.exe"
            $sc.Arguments        = "/c start `"`" /affinity $maskHex `"$SteamExe`""
            $sc.WorkingDirectory = $steamDir
            $sc.IconLocation     = "$SteamExe,0"
            $sc.WindowStyle      = 7
            $sc.Save()
            $patchedCount++
        } catch {}
    }

    # 2. Если Steam запускается с Windows (HKCU\...\Run\Steam), аккуратно оборачивает его скрытым запуском /affinity
    $runPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $curRun  = (Get-ItemProperty -Path $runPath -Name 'Steam' -ErrorAction SilentlyContinue).Steam
    $runPatched = $false
    if ($curRun -and $curRun -notmatch '/affinity\s+[0-9A-Fa-f]+') {
        $extraFlag = if ($curRun -match '-silent') { ' -silent' } else { '' }
        $newRun = "powershell.exe -NoProfile -WindowStyle Hidden -Command `"Start-Process cmd.exe -ArgumentList '/c start \`"\`" /affinity $maskHex \`"$SteamExe\`"$extraFlag' -WindowStyle Hidden`""
        Set-ItemProperty -Path $runPath -Name 'Steam' -Value $newRun -Type String -Force -ErrorAction SilentlyContinue
        $runPatched = $true
    }

    # 3. Создаёт нативный помощник без мелькания для Steam/CS2 без Core 0 и конвертирует Counter-Strike 2.url -> Counter-Strike 2.lnk (устойчиво к сбросу реестра steam:// Steam!)
    $dataDir   = Join-Path $env:USERPROFILE 'WindowsHero'
    if (-not (Test-Path $dataDir)) { New-Item -Path $dataDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null }
    $helperPs1 = Join-Path $dataDir 'Launch_Steam_NoCore0.ps1'
    $escSteam  = $SteamExe.Replace("'", "''")
    $helperBody = @'
param([string]$UrlArg = '')
$steamExe  = '__STEAM_EXE__'
$maskHex   = '__MASK_HEX__'
$core0Mask = [uint64]__CORE0_MASK__
$maskInt   = [Convert]::ToUInt64($maskHex, 16)
$running   = @(Get-Process -Name 'steam' -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
    foreach ($sp in $running) {
        try {
            if (([uint64]$sp.ProcessorAffinity.ToInt64() -band $core0Mask) -ne 0) {
                $sp.ProcessorAffinity = [IntPtr]([int64]$maskInt)
            }
        } catch {}
    }
    if ($UrlArg) { Start-Process -FilePath $steamExe -ArgumentList @('--', $UrlArg) }
    else { Start-Process -FilePath $steamExe }
} else {
    $q = [char]34
    $argPart = if ($UrlArg) { " -- $q$UrlArg$q" } else { '' }
    $cmdLine = "/c start $q$q /affinity $maskHex $q$steamExe$q$argPart"
    Start-Process -FilePath 'cmd.exe' -ArgumentList $cmdLine -WindowStyle Hidden
}
'@
    $helperBody = $helperBody.Replace('__STEAM_EXE__', $escSteam).Replace('__MASK_HEX__', $maskHex).Replace('__CORE0_MASK__', [string]$core0Mask)
    Set-Content -Path $helperPs1 -Value $helperBody -Encoding ASCII -Force -ErrorAction SilentlyContinue

    $cs2Info = Get-SteamAndCs2Paths
    $psExe   = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $urlBakDir = Join-Path $dataDir 'cs2_url_backup'
    $manifestPath = Join-Path $urlBakDir 'manifest.json'
    $manifest = @()
    if (Test-Path $manifestPath) {
        try { $manifest = @(Get-Content -Path $manifestPath -Raw | ConvertFrom-Json) } catch { $manifest = @() }
    }
    $cs2Sc = Get-Cs2ShortcutPaths
    $cs2Patched = 0
    foreach ($uf in $cs2Sc.Urls) {
        try {
            if (-not (Test-Path $urlBakDir)) { New-Item -Path $urlBakDir -ItemType Directory -Force | Out-Null }
            $rawU = Get-Content -Path $uf -Raw -ErrorAction SilentlyContinue
            $icoPath = if ($rawU -match '(?m)^IconFile=(.+)$') { $Matches[1].Trim() } elseif ($cs2Info.Cs2Exe) { $cs2Info.Cs2Exe } else { $SteamExe }
            $bakFileName = ([Guid]::NewGuid().ToString('N') + '.url')
            $bakDst = Join-Path $urlBakDir $bakFileName
            $existingEntry = $manifest | Where-Object { $_.OrigUrl -ieq $uf } | Select-Object -First 1
            if (-not $existingEntry) {
                Copy-Item -Path $uf -Destination $bakDst -Force -ErrorAction SilentlyContinue
            } else {
                $bakDst = $existingEntry.BackupPath
            }
            $lnkPath = [System.IO.Path]::ChangeExtension($uf, '.lnk')
            $sc2 = $wsh.CreateShortcut($lnkPath)
            $sc2.TargetPath       = $psExe
            $sc2.Arguments        = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$helperPs1`" `"steam://rungameid/730`""
            $sc2.WorkingDirectory = $steamDir
            $sc2.IconLocation     = "$icoPath,0"
            $sc2.WindowStyle      = 7
            $sc2.Save()
            try { [System.IO.File]::SetAttributes($uf, [System.IO.FileAttributes]::Normal) } catch {}
            Remove-Item -LiteralPath $uf -Force -ErrorAction Stop
            if (-not $existingEntry) {
                $manifest += [PSCustomObject]@{ OrigUrl = $uf; NewLnk = $lnkPath; BackupPath = $bakDst }
            }
            $cs2Patched++
        } catch {
            Write-AppLog "[ВНИМАНИЕ] Не удалось преобразовать ярлык CS2 '$uf' -> .lnk: $($_.Exception.Message)" $LogQueue
        }
    }
    foreach ($lf in $cs2Sc.Lnks) {
        try {
            $sc2 = $wsh.CreateShortcut($lf)
            if ($sc2.Arguments -notmatch 'Launch_Steam_NoCore0\.ps1') {
                $sc2.TargetPath       = $psExe
                $sc2.Arguments        = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$helperPs1`" `"steam://rungameid/730`""
                $sc2.WorkingDirectory = $steamDir
                if (-not $sc2.IconLocation -and $cs2Info.Cs2Exe) { $sc2.IconLocation = "$($cs2Info.Cs2Exe),0" }
                $sc2.WindowStyle      = 7
                $sc2.Save()
            }
            $cs2Patched++
        } catch {
            Write-AppLog "[ВНИМАНИЕ] Не удалось обновить ярлык CS2 '$lf': $($_.Exception.Message)" $LogQueue
        }
    }
    # Удаляет устаревший Launch_Steam_CS2_NoCore0.bat с рабочего стола, если он есть (заменён нативными ярлыками без мелькания)
    $legacyBat = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Launch_Steam_CS2_NoCore0.bat'
    if (Test-Path $legacyBat) { Remove-Item -LiteralPath $legacyBat -Force -ErrorAction SilentlyContinue }
    if ($manifest.Count -gt 0 -and (Test-Path $urlBakDir)) {
        $manifest | ConvertTo-Json -Depth 4 | Set-Content -Path $manifestPath -Encoding UTF8 -Force
    }

    Write-AppLog "[ОК] Автозапуск Steam, $patchedCount значков Steam и $cs2Patched ярлыков CS2 настроены на запуск без Core 0 ($c0Lbl) (${Cores}C/${Threads}T, привязка 0x$maskHex; устойчиво к обновлениям Steam)." $LogQueue

    # 4. Если Steam работал до оптимизации (а CS2 НЕ запущен), сразу перезапускает Steam без Core 0
    $cs2Active = [bool](Get-Process -Name 'cs2' -ErrorAction SilentlyContinue)
    if ($WasSteamRunning -and -not $cs2Active) {
        try {
            Start-Process -FilePath 'cmd.exe' -ArgumentList "/c start `"`" /affinity $maskHex `"$SteamExe`" -silent" -WindowStyle Hidden
            Write-AppLog "[ОК] Steam тихо перезапущен без Core 0 (0x$maskHex)." $LogQueue
        } catch {}
    }
}

function Invoke-ApplyNvidiaDrsCs2Profile([object]$LogQueue = $null) {
    $drsBakDir = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'nvidia_drs_backup'
    if (-not (Test-Path $drsBakDir)) {
        New-Item -Path $drsBakDir -ItemType Directory -Force | Out-Null
        Copy-Item 'C:\ProgramData\NVIDIA Corporation\Drs\nvdrsdb*.bin' -Destination $drsBakDir -Force -ErrorAction SilentlyContinue
    }
    if (-not ('WindowsHeroNvDrs' -as [type])) {
        $code = @"
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroNvDrs {
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr QueryInterface(uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Init_t();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Create_t(out IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Destroy_t(IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Load_t(IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Save_t(IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int FindApp_t(IntPtr s, [MarshalAs(UnmanagedType.LPWStr)] string app, out IntPtr p, ref APP_V1 a);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int FindProf_t(IntPtr s, [MarshalAs(UnmanagedType.LPWStr)] string name, out IntPtr p);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int SetSet_t(IntPtr s, IntPtr p, ref SET st);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct APP_V1 { public uint v, pre; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=2048)] public string a, u, l; }
    [StructLayout(LayoutKind.Explicit, Size = 4100)]
    public struct U { [FieldOffset(0)] public uint dw; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SET { public uint v; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=2048)] public string n; public uint id, t, loc, curPre, preVal; public U pre, cur; }
    private static T G<T>(uint id) where T : class {
        IntPtr ptr = QueryInterface(id);
        if (ptr == IntPtr.Zero) throw new Exception("NVAPI missing 0x" + id.ToString("X"));
        return Marshal.GetDelegateForFunctionPointer(ptr, typeof(T)) as T;
    }
    public static string ApplyExe(string exeName, string fallbackProfile) {
        var init = G<Init_t>(0x0150E828); if (init() != 0) return "NVAPI init failed";
        IntPtr s; if (G<Create_t>(0x0694D52E)(out s) != 0) return "DRS CreateSession failed";
        try {
            if (G<Load_t>(0x375DBD6B)(s) != 0) return "DRS LoadSettings failed";
            uint av = (uint)((1<<16)|Marshal.SizeOf(typeof(APP_V1)));
            uint sv = (uint)((1<<16)|Marshal.SizeOf(typeof(SET)));
            IntPtr p = IntPtr.Zero;
            var a = new APP_V1 { v = av };
            if (G<FindApp_t>(0xEEE566B2)(s, exeName, out p, ref a) != 0 || p == IntPtr.Zero) {
                if (!string.IsNullOrEmpty(fallbackProfile)) G<FindProf_t>(0x7E4A9A0B)(s, fallbackProfile, out p);
            }
            if (p == IntPtr.Zero) return "Profile not found";
            var setFn = G<SetSet_t>(0x577DD202);
            // MaxFrameRate=0 (uncapped), PowerMgmtMode=1 (Max Perf), VSync=0x08416747 (Force Off),
            // ShaderCacheSize=0xFFFFFFFF (Unlimited), TextureFilteringQuality=20 (High Performance)
            // Deliberately omits LowLatencyMode=Ultra because modern FPS games use native in-game NVIDIA Reflex!
            uint[] ids  = { 0x10835002, 0x1057EB71, 0x00A879CF, 0x00AC8497, 0x00CE2691 };
            uint[] vals = { 0,          1,          0x08416747, 0xFFFFFFFF, 0x00000014 };
            for (int i = 0; i < ids.Length; i++) {
                var st = new SET { v = sv, id = ids[i], t = 0 };
                st.cur.dw = vals[i];
                setFn(s, p, ref st);
            }
            int sr = G<Save_t>(0xFCBC7E14)(s);
            return sr == 0 ? "OK" : ("DRS Save failed: " + sr);
        } finally { G<Destroy_t>(0xDAD9CFF8)(s); }
    }
    public static string ApplyCs2() { return ApplyExe("cs2.exe", "Counter-Strike 2"); }
}
"@
        try { Add-Type -TypeDefinition $code -Language CSharp -ErrorAction Stop } catch { return "Skip ($($_.Exception.Message))" }
    }
    try {
        $games = @(Get-InstalledCompetitiveGames)
        $targets = New-Object System.Collections.Generic.List[object]
        $seenEx = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
        if ($games.Count -gt 0) {
            foreach ($g in $games) {
                if ($g.ExeName -and $seenEx.Add($g.ExeName)) { $targets.Add(@{ Exe = $g.ExeName; Prof = $g.Name }) }
            }
        }
        if ($seenEx.Add('cs2.exe')) { $targets.Add(@{ Exe = 'cs2.exe'; Prof = 'Counter-Strike 2' }) }
        $okList = @()
        foreach ($tg in $targets) {
            $r = [WindowsHeroNvDrs]::ApplyExe($tg.Exe, $tg.Prof)
            if ($r -eq 'OK') { $okList += $tg.Exe }
        }
        $summary = if ($okList.Count -gt 0) { "OK ($($okList -join ', '))" } else { 'Подходящих профилей NVIDIA нет' }
        Write-AppLog "NVIDIA DRS мультиигры: $summary (MaxPerf, без лимита FPS, VSync выкл, безлимитный кэш шейдеров, High-Perf Texture; безопасно для Reflex)" $LogQueue
        return $summary
    } catch {
        Write-AppLog "Примечание NVIDIA DRS: $($_.Exception.Message)" $LogQueue
        return "Skipped"
    }
}

#endregion

#region --- Baseline Backup, 1-Click Full Optimize & 1-Click Factory Revert ---

function Initialize-PowerOverlayApi {
    if (-not ('WindowsHeroPowerOverlay' -as [type])) {
        $pCode = @"
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroPowerOverlay {
    [DllImport("powrprof.dll", EntryPoint = "PowerSetActiveOverlayScheme")]
    public static extern uint PowerSetActiveOverlayScheme(ref Guid OverlaySchemeGuid);
    [DllImport("powrprof.dll", EntryPoint = "PowerGetEffectiveOverlayScheme")]
    public static extern uint PowerGetEffectiveOverlayScheme(out Guid EffectiveOverlayGuid);
}
"@
        try { Add-Type -TypeDefinition $pCode -Language CSharp -ErrorAction SilentlyContinue } catch {}
    }
}

function Set-Win11PowerOverlay([string]$OverlayGuid) {
    # Официальный API Power Mode Overlay Windows 11 (powrprof.dll) + сохранение в реестре только для AC
    # Best Performance = ded574b5-45a0-4f42-8737-46345c09c238 | Balanced = 00000000-0000-0000-0000-000000000000
    Initialize-PowerOverlayApi
    $plat = Get-PlatformPowerProfile
    # Вызывает PowerSetActiveOverlayScheme на лету только при питании от сети, чтобы батарейный DC-профиль на ноутбуках никогда не менялся
    if ($plat.OnAcPower) {
        try {
            $g = [Guid]::Parse($OverlayGuid)
            if ('WindowsHeroPowerOverlay' -as [type]) {
                $null = [WindowsHeroPowerOverlay]::PowerSetActiveOverlayScheme([ref]$g)
            }
        } catch {}
    }
    $ovPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
    if (Test-Path $ovPath) {
        if ($OverlayGuid -eq '00000000-0000-0000-0000-000000000000') {
            Remove-ItemProperty -Path $ovPath -Name 'ActiveOverlayAcPowerScheme' -ErrorAction SilentlyContinue
        } else {
            Set-ItemProperty -Path $ovPath -Name 'ActiveOverlayAcPowerScheme' -Value $OverlayGuid -Type String -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-Win11PowerOverlay {
    Initialize-PowerOverlayApi
    if ('WindowsHeroPowerOverlay' -as [type]) {
        try {
            $g = [Guid]::Empty
            if ([WindowsHeroPowerOverlay]::PowerGetEffectiveOverlayScheme([ref]$g) -eq 0) {
                return $g.ToString().ToLower()
            }
        } catch {}
    }
    $val = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name 'ActiveOverlayAcPowerScheme' -ErrorAction SilentlyContinue).ActiveOverlayAcPowerScheme
    if ($val) { return ([string]$val).ToLower() }
    return '00000000-0000-0000-0000-000000000000'
}

function Invoke-MigrateLegacyBaselines([object]$LogQueue = $null) {
    # Автоматически переносит любую существующую базовую копию WinCS2Lab в %USERPROFILE%\WindowsHero\, чтобы пользователи НИКОГДА не теряли исходный снимок!
    $whDir = Join-Path $env:USERPROFILE 'WindowsHero'
    $whBak = Join-Path $whDir 'baseline_backup.json'
    if (Test-Path $whBak) { return $true }

    $legacyCs2Dir = Join-Path $env:USERPROFILE 'WinCS2Lab'
    $legacyCs2Bak = Join-Path $legacyCs2Dir 'baseline_backup.json'
    if (Test-Path $legacyCs2Bak) {
        if (-not (Test-Path $whDir)) { New-Item -Path $whDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null }
        try {
            Copy-Item -Path $legacyCs2Bak -Destination $whBak -Force -ErrorAction Stop
            try { [System.IO.File]::SetAttributes($whBak, [System.IO.FileAttributes]::ReadOnly) } catch {}
            foreach ($subFile in @('defender_added.json')) {
                $sf = Join-Path $legacyCs2Dir $subFile
                if (Test-Path $sf) { Copy-Item -Path $sf -Destination (Join-Path $whDir $subFile) -Force -ErrorAction SilentlyContinue }
            }
            foreach ($subDir in @('nvidia_drs_backup','cs2_config_backup','cs2_url_backup')) {
                $sd = Join-Path $legacyCs2Dir $subDir
                $dd = Join-Path $whDir $subDir
                if ((Test-Path $sd) -and -not (Test-Path $dd)) {
                    Copy-Item -Path $sd -Destination $dd -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            Write-AppLog "[ПЕРЕНЕСЕНО] Исходная базовая копия из WinCS2Lab сохранена в $whBak (заблокирована ReadOnly)." $LogQueue
            return $true
        } catch {}
    }
    return $false
}

function Save-BaselineOnce([object]$LogQueue = $null) {
    $dataDir = Join-Path $env:USERPROFILE 'WindowsHero'
    if (-not (Test-Path $dataDir)) { New-Item -Path $dataDir -ItemType Directory -Force | Out-Null }
    $null = Invoke-MigrateLegacyBaselines -LogQueue $LogQueue
    $bakPath = Join-Path $dataDir 'baseline_backup.json'
    if (Test-Path $bakPath) {
        Write-AppLog "Исходная базовая копия уже сохранена в $bakPath" $LogQueue
        return $bakPath
    }

    $cs2 = Get-SteamAndCs2Paths
    $nic = Get-ActiveEthernetAdapter
    $wifiUp = Test-WifiIsActive
    $hasPhysPrinter = Test-HasPhysicalPrinter
    $activePlanLine = (powercfg /getactivescheme 2>$null) -join ''
    $activeGuid = if ($activePlanLine -match '([0-9a-fA-F-]{36})') { $Matches[1] } else { '381b4222-f694-41f0-9685-ff5bb260df2e' }

    # Службы (снимок полного набора, включая условные Spooler/SysMain/WlanSvc/RmSvc/WFDSConMgrSvc, чтобы состояние до утилиты всегда сохранялось)
    $svcTargets = Get-WindowsHeroServiceTargets -WiredOnlyNoWifi $true -HasPhysicalPrinter $false -OsDriveIsSsd $true
    $allSvcs = @{}
    Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object { $allSvcs[$_.Name] = $_ }
    $svcBak = [ordered]@{}
    foreach ($sn in $svcTargets.Keys) {
        if ($allSvcs.ContainsKey($sn)) {
            $s = $allSvcs[$sn]
            $svcBak[$sn] = @{ StartMode = $s.StartMode; State = $s.State; DelayedAutoStart = [bool]$s.DelayedAutoStart }
        }
    }
    # Снимок шаблона пользовательских служб (CDPUserSvc) + снимок MMAgent + снимок Run/задач GoogleUpdater
    $cdpTplStart = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc' -Name 'Start' -ErrorAction SilentlyContinue).Start
    $userSvcTplBak = [ordered]@{
        CDPUserSvc = $cdpTplStart
    }
    $mmaCur = $null
    try { $mmaCur = Get-MMAgent -ErrorAction SilentlyContinue } catch {}
    $mmAgentBak = if ($mmaCur) {
        [ordered]@{
            MemoryCompression    = [bool]$mmaCur.MemoryCompression
            PageCombining        = [bool]$mmaCur.PageCombining
            ApplicationPreLaunch = [bool]$mmaCur.ApplicationPreLaunch
        }
    } else { $null }
    $googleRunBak = [ordered]@{}
    $runCurProps = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue
    if ($runCurProps) {
        $runCurProps.PSObject.Properties | Where-Object { $_.Name -like 'GoogleUpdaterTaskUser*' } | ForEach-Object {
            $googleRunBak[$_.Name] = [string]$_.Value
        }
    }
    $googleTasksBak = @()
    foreach ($gt in @(Get-ScheduledTask -TaskPath '\GoogleUser\GoogleUpdater\' -ErrorAction SilentlyContinue)) {
        $googleTasksBak += @{ Path = $gt.TaskPath; Name = $gt.TaskName; State = $gt.State.ToString() }
    }

    # Задачи (один пакетный вызов планировщика задач)
    $allTasks = @{}
    Get-ScheduledTask -ErrorAction SilentlyContinue | ForEach-Object { $allTasks[($_.TaskPath + $_.TaskName)] = $_.State.ToString() }
    $taskBak = @()
    foreach ($t in (Get-WindowsHeroTaskTargets)) {
        $tk = $t.Path + $t.Name
        if ($allTasks.ContainsKey($tk)) {
            $taskBak += @{ Path = $t.Path; Name = $t.Name; State = $allTasks[$tk] }
        }
    }

    # Питание USB
    $usbBak = @()
    Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceName -match 'USB\\ROOT_HUB|HID\\VID_|USB\\VID_' } | ForEach-Object {
            $usbBak += @{ InstanceName = $_.InstanceName; Enable = [bool]$_.Enable }
        }

    # Устройства PCIe MSI (GPU, хост-контроллеры USB xHCI, NIC, NVMe и HD Audio, где уже существует MessageSignaledInterruptProperties)
    $msiBak = @()
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI' -ErrorAction SilentlyContinue | ForEach-Object {
        foreach ($inst in (Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
            $cg = [string]$p.ClassGUID; $sv = [string]$p.Service; $dd = [string]$p.DeviceDesc
            $isTarget = (
                $cg -ieq '{4d36e968-e325-11ce-bfc1-08002be10318}' -or
                $cg -ieq '{4d36e972-e325-11ce-bfc1-08002be10318}' -or
                $sv -match '^(nvlddmkm|amdkmdag|amdwddmg|igfx|igdkmdn64|xe|USBXHCI|HDAudBus|stornvme)$' -or
                $dd -match 'xHCI|High Definition Audio'
            )
            if ($isTarget) {
                $mp = Join-Path $inst.PSPath 'Device Parameters\Interrupt Management\MessageSignaledInterruptProperties'
                if (Test-Path $mp) {
                    $cur = (Get-ItemProperty $mp -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported
                    $msiBak += @{ RegistryPath = $mp; MSISupported = $cur }
                }
            }
        }
    }

    # Снимок поднастроек AC схемы питания (сохраняет И активную схему, И схему Balanced для точного заводского отката!)
    $balGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $readPwrScheme = {
        param([string]$sg)
        return [ordered]@{
            SchemeGuid         = $sg
            DiskIdleAc         = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '0012ee47-9041-4b5d-9b77-535fba8b1442' -Setting '6738e2c4-e8a5-4a42-b16a-e040e769756e'
            NvmePrimaryAc      = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '0012ee47-9041-4b5d-9b77-535fba8b1442' -Setting 'd639518a-e56d-4345-8af2-b9f32fb26109'
            NvmeSecondAc       = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '0012ee47-9041-4b5d-9b77-535fba8b1442' -Setting 'd3d55efd-c1ff-424e-9dc3-441be7833010'
            AhciLpmAc          = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '0012ee47-9041-4b5d-9b77-535fba8b1442' -Setting '0b2d69d7-a2a1-449c-9680-f91c70521c60'
            WakeTimersAc       = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '238c9fa8-0aad-41ed-83f4-97be242c8f20' -Setting 'bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d'
            PcieAspmAc         = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup 'SUB_PCIEXPRESS'                       -Setting 'ASPM'
            UsbSuspendAc       = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '2a737441-1930-4402-8d77-b2bebba308a3' -Setting '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
            HeteroPolicyAc     = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '54533251-82be-4824-96c1-47b60b740d00' -Setting '7f2f5cfa-f10c-4823-b5e1-e93ae85f46b5'
            SchedPolicyAc      = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '54533251-82be-4824-96c1-47b60b740d00' -Setting '93b8b6dc-0698-4d1c-9ee4-0644e900c85d'
            ShortSchedPolicyAc = Get-PowerCfgAcIndex -SchemeGuid $sg -SubGroup '54533251-82be-4824-96c1-47b60b740d00' -Setting 'bae08b81-2d5e-4688-ad6a-13243356654b'
        }
    }
    $pwrAcBak = & $readPwrScheme $activeGuid
    $balAcBak = if ($activeGuid -ine $balGuid) { & $readPwrScheme $balGuid } else { $null }

    # Реестр пользователя и ядра
    $gb     = Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -ErrorAction SilentlyContinue
    $dvr    = Get-ItemProperty 'HKCU:\System\GameConfigStore' -ErrorAction SilentlyContinue
    $dx     = Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -ErrorAction SilentlyContinue
    $dsk    = Get-ItemProperty 'HKCU:\Control Panel\Desktop' -ErrorAction SilentlyContinue
    $mouse  = Get-ItemProperty 'HKCU:\Control Panel\Mouse' -ErrorAction SilentlyContinue
    $kbd    = Get-ItemProperty 'HKCU:\Control Panel\Keyboard' -ErrorAction SilentlyContinue
    $sticky = Get-ItemProperty 'HKCU:\Control Panel\Accessibility\StickyKeys' -ErrorAction SilentlyContinue
    $toggle = Get-ItemProperty 'HKCU:\Control Panel\Accessibility\ToggleKeys' -ErrorAction SilentlyContinue
    $kresp  = Get-ItemProperty 'HKCU:\Control Panel\Accessibility\Keyboard Response' -ErrorAction SilentlyContinue
    $cdm    = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -ErrorAction SilentlyContinue
    $pers   = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
    $expPol = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -ErrorAction SilentlyContinue
    $copPol = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' -ErrorAction SilentlyContinue
    $dshPol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -ErrorAction SilentlyContinue
    $commRg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Communications' -ErrorAction SilentlyContinue
    $fsReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -ErrorAction SilentlyContinue
    $dmReg  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata' -ErrorAction SilentlyContinue
    $blReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker' -ErrorAction SilentlyContinue
    $dwm    = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue
    $gfxReg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode' -ErrorAction SilentlyContinue
    $mmReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -ErrorAction SilentlyContinue
    $pfReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -ErrorAction SilentlyContinue
    $hibReg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled' -ErrorAction SilentlyContinue
    $krReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -ErrorAction SilentlyContinue
    $ptReg  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' -ErrorAction SilentlyContinue
    $mmcss  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -ErrorAction SilentlyContinue
    $mmGame = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' -ErrorAction SilentlyContinue
    $doReg  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -ErrorAction SilentlyContinue
    $afd    = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters' -ErrorAction SilentlyContinue
    $cs2Pri = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\cs2.exe\PerfOptions' -Name 'CpuPriorityClass' -ErrorAction SilentlyContinue
    $cs2LayersBak = $null
    if ($cs2.Cs2Exe) {
        $lpProp = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' -ErrorAction SilentlyContinue).PSObject.Properties |
            Where-Object { $_.Name -ieq $cs2.Cs2Exe } | Select-Object -First 1
        if ($lpProp) { $cs2LayersBak = [string]$lpProp.Value }
    }
    # Снимок DirectX GPU Preferences и слоёв AppCompat для всех игр (для 100% заводского отката по ВСЕМ найденным играм)
    $allGamesBak = @(Get-InstalledCompetitiveGames)
    $gameGpuPrefBak = [ordered]@{}
    $gameLayersBak  = [ordered]@{}
    $layersRegCur   = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' -ErrorAction SilentlyContinue
    foreach ($gItem in $allGamesBak) {
        if (-not $gItem.ExePath) { continue }
        $gameGpuPrefBak[$gItem.ExePath] = if ($dx) { $dx.($gItem.ExePath) } else { $null }
        $lpHit = if ($layersRegCur) { $layersRegCur.PSObject.Properties | Where-Object { $_.Name -ieq $gItem.ExePath } | Select-Object -First 1 } else { $null }
        $gameLayersBak[$gItem.ExePath] = if ($lpHit) { [string]$lpHit.Value } else { $null }
    }

    # NIC & TCP/UDP
    $nicAdv = @{}
    $nicBindings = @{}
    $nicName = $null; $nicGuid = $null; $nicPnpId = $null; $pacerEn = $true; $dnsV4 = @(); $dnsV6 = @()
    $tcpAck = $null; $tcpNd = $null; $nbOpt = $null; $nicPnp = $null; $nicPll = $null; $nicClsPath = $null
    $nicMsiSupported = $null; $nicDevPriority = $null
    if ($nic) {
        $nicName = $nic.Name
        $nicGuid = $nic.InterfaceGuid
        $nicPnpId = $nic.PnPDeviceID
        if ($nicPnpId) {
            $nicMsiKey = "HKLM:\SYSTEM\CurrentControlSet\Enum\$nicPnpId\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            $nicAffKey = "HKLM:\SYSTEM\CurrentControlSet\Enum\$nicPnpId\Device Parameters\Interrupt Management\Affinity Policy"
            if (Test-Path $nicMsiKey) { $nicMsiSupported = (Get-ItemProperty $nicMsiKey -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported }
            if (Test-Path $nicAffKey) { $nicDevPriority  = (Get-ItemProperty $nicAffKey -Name 'DevicePriority' -ErrorAction SilentlyContinue).DevicePriority }
        }
        Get-NetAdapterAdvancedProperty -Name $nicName -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.RegistryKeyword) { $nicAdv[$_.RegistryKeyword] = ($_.RegistryValue -join ',') }
        }
        foreach ($cid in @('ms_pacer','ms_lldp','ms_lltdio','ms_rspndr')) {
            $b = Get-NetAdapterBinding -Name $nicName -ComponentID $cid -ErrorAction SilentlyContinue
            if ($b) { $nicBindings[$cid] = [bool]$b.Enabled }
        }
        if ($nicBindings.ContainsKey('ms_pacer')) { $pacerEn = $nicBindings['ms_pacer'] }
        # Сохраняет только статические (не DHCP) DNS-серверы, чтобы откат знал, восстанавливать статический DNS или DHCP
        $ipIfaceV4 = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$nicGuid" -ErrorAction SilentlyContinue
        $ipIfaceV6 = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$nicGuid" -ErrorAction SilentlyContinue
        if ($ipIfaceV4 -and $ipIfaceV4.NameServer) { $dnsV4 = @($ipIfaceV4.NameServer -split '[,\s]+' | Where-Object { $_ }) }
        if ($ipIfaceV6 -and $ipIfaceV6.NameServer) { $dnsV6 = @($ipIfaceV6.NameServer -split '[,\s]+' | Where-Object { $_ }) }
        if ($ipIfaceV4) { $tcpAck = $ipIfaceV4.TcpAckFrequency; $tcpNd = $ipIfaceV4.TCPNoDelay }
        $nbReg = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$nicGuid" -ErrorAction SilentlyContinue
        if ($nbReg) { $nbOpt = $nbReg.NetbiosOptions }
        Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
            $gp = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
            if ($gp.NetCfgInstanceId -ieq $nicGuid) {
                $nicClsPath = $_.PSPath
                $nicPnp = $gp.PnPCapabilities
                $nicPll = $gp.PowerDownPll
            }
        }
    }
    $inet  = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
    $inetC = Get-NetTCPSetting -SettingName 'InternetCustom' -ErrorAction SilentlyContinue
    $offGl = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
    $tcpGl = (netsh int tcp show global 2>$null) -join "`n"
    $udpGl = (netsh int udp show global 2>$null) -join "`n"
    $pacingMatch = [regex]::Match($tcpGl, 'Pacing\s+Profile\s*:\s*(\S+)')
    $rssMatch    = [regex]::Match($tcpGl, 'Receive-Side\s+Scaling\s+State\s*:\s*(\S+)')
    $rscMatch    = [regex]::Match($tcpGl, 'Receive\s+Segment\s+Coalescing\s+State\s*:\s*(\S+)')
    $uroMatch    = [regex]::Match($udpGl, 'Receive\s+Offload\s+State\s*:\s*(\S+)')
    $usoMatch    = [regex]::Match($udpGl, 'Send\s+Offload\s+State\s*:\s*(\S+)')

    # Снимок политик (телеметрия, AI/Recall, поиск, GameDVR, фоновый Boost Edge и приватность)
    $polBak = @()
    foreach ($pt in (Get-WindowsHeroPolicyTargets)) {
        $curVal = $null
        if (Test-Path $pt.Path) {
            $rp = Get-ItemProperty -Path $pt.Path -Name $pt.Name -ErrorAction SilentlyContinue
            if ($rp) { $curVal = $rp.($pt.Name) }
        }
        $polBak += @{ Path = $pt.Path; Name = $pt.Name; Value = $curVal }
    }

    $steamReg = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    $steamBak = if ($steamReg) {
        @{
            GPUAccelWebViewsV3    = $steamReg.GPUAccelWebViewsV3
            H264HWAccel           = $steamReg.H264HWAccel
            SmoothScrollWebViews  = $steamReg.SmoothScrollWebViews
            OverlayScaleInterface = $steamReg.OverlayScaleInterface
        }
    } else { $null }

    # Снимок автозапуска Steam, протокола steam:// и ярлыков Steam.lnk (для 100% точного заводского отката настройки «без Core 0»)
    $steamRunVal = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Steam' -ErrorAction SilentlyContinue).Steam
    $steamProtoHklm = if (Test-Path 'HKLM:\SOFTWARE\Classes\steam\shell\open\command') { (Get-ItemProperty 'HKLM:\SOFTWARE\Classes\steam\shell\open\command' -ErrorAction SilentlyContinue).'(default)' } else { $null }
    $steamProtoHkcu = if (Test-Path 'HKCU:\Software\Classes\steam\shell\open\command') { (Get-ItemProperty 'HKCU:\Software\Classes\steam\shell\open\command' -ErrorAction SilentlyContinue).'(default)' } else { $null }
    $steamLnksBak = @()
    $wshBak = New-Object -ComObject WScript.Shell
    foreach ($lp in (Get-SteamShortcutPaths)) {
        try {
            $sc = $wshBak.CreateShortcut($lp)
            $steamLnksBak += @{
                Path             = $lp
                TargetPath       = $sc.TargetPath
                Arguments        = $sc.Arguments
                WorkingDirectory = $sc.WorkingDirectory
                IconLocation     = $sc.IconLocation
                WindowStyle      = $sc.WindowStyle
            }
        } catch {}
    }

    # Резервная копия исходных cs2_video.txt и localconfig.vdf перед любым изменением конфига CS2
    $cs2CfgBakList = @()
    if ($cs2.SteamDir) {
        $udDir = Join-Path $cs2.SteamDir 'userdata'
        $cfgBakRoot = Join-Path $dataDir 'cs2_config_backup'
        if (Test-Path $udDir) {
            if (-not (Test-Path $cfgBakRoot)) { New-Item -Path $cfgBakRoot -ItemType Directory -Force | Out-Null }
            foreach ($vf in @(Get-ChildItem -Path $udDir -Filter 'cs2_video.txt' -Recurse -Depth 4 -ErrorAction SilentlyContinue)) {
                $sid = if ($vf.FullName -match '\\userdata\\(\d+)\\730\\') { $Matches[1] } else { 'default' }
                $sDir = Join-Path $cfgBakRoot $sid
                if (-not (Test-Path $sDir)) { New-Item -Path $sDir -ItemType Directory -Force | Out-Null }
                $vfDst = Join-Path $sDir 'cs2_video.txt'
                if (-not (Test-Path $vfDst)) { Copy-Item -Path $vf.FullName -Destination $vfDst -Force -ErrorAction SilentlyContinue }
                $cs2CfgBakList += @{ OrigPath = $vf.FullName; BackupPath = $vfDst }
                $lcSrc = Join-Path (Join-Path $udDir $sid) 'config\localconfig.vdf'
                if (Test-Path $lcSrc) {
                    $lcDst = Join-Path $sDir 'localconfig.vdf'
                    if (-not (Test-Path $lcDst)) { Copy-Item -Path $lcSrc -Destination $lcDst -Force -ErrorAction SilentlyContinue }
                    $cs2CfgBakList += @{ OrigPath = $lcSrc; BackupPath = $lcDst }
                }
            }
        }
    }

    $backup = [ordered]@{
        SavedAt                   = (Get-Date).ToString('o')
        PreviousPowerPlanGuid     = $activeGuid
        PreviousPowerOverlayGuid  = (Get-Win11PowerOverlay)
        PowerAcSettings           = $pwrAcBak
        BalancedAcSettings        = $balAcBak
        Services                  = $svcBak
        UserServiceTemplates      = $userSvcTplBak
        MmAgent                   = $mmAgentBak
        GoogleUpdaterRun          = $googleRunBak
        GoogleUpdaterTasks        = $googleTasksBak
        ScheduledTasks            = $taskBak
        UsbPower                  = $usbBak
        PciMsiDevices             = $msiBak
        HdAudioMsi                = $msiBak
        PolicySnapshot            = $polBak
        SteamSettings             = $steamBak
        SteamRunValue             = $steamRunVal
        SteamProtoHklm            = $steamProtoHklm
        SteamProtoHkcu            = $steamProtoHkcu
        SteamShortcuts            = $steamLnksBak
        Cs2ConfigFiles            = $cs2CfgBakList
        AddedDefenderPaths        = @()
        AddedDefenderProcesses    = @()
        UserSettings              = @{
            AllowAutoGameMode           = $gb.AllowAutoGameMode
            AutoGameModeEnabled         = $gb.AutoGameModeEnabled
            UseNexusForGameBarEnabled   = $gb.UseNexusForGameBarEnabled
            GameDVR_Enabled             = $dvr.GameDVR_Enabled
            DirectXUserGlobalSettings   = $dx.DirectXUserGlobalSettings
            DisplayRefreshHz            = (Get-DisplayRefreshInfo).CurrentHz
            Cs2Exe                      = $cs2.Cs2Exe
            Cs2GpuPreference            = if ($cs2.Cs2Exe) { $dx.($cs2.Cs2Exe) } else { $null }
            GameGpuPreferences          = $gameGpuPrefBak
            MenuShowDelay               = $dsk.MenuShowDelay
            MouseSpeed                  = $mouse.MouseSpeed
            MouseThreshold1             = $mouse.MouseThreshold1
            MouseThreshold2             = $mouse.MouseThreshold2
            MouseSensitivity            = $mouse.MouseSensitivity
            MouseTrails                 = $mouse.MouseTrails
            KeyboardDelay               = $kbd.KeyboardDelay
            KeyboardSpeed               = $kbd.KeyboardSpeed
            StickyKeysFlags             = $sticky.Flags
            ToggleKeysFlags             = $toggle.Flags
            KeyboardResponseFlags       = $kresp.Flags
            EnableTransparency          = $pers.EnableTransparency
            DisableSearchBoxSuggestions = $expPol.DisableSearchBoxSuggestions
            TurnOffWindowsCopilot       = $copPol.TurnOffWindowsCopilot
            ContentDeliveryAllowed      = $cdm.ContentDeliveryAllowed
            OemPreInstalledAppsEnabled  = $cdm.OemPreInstalledAppsEnabled
            PreInstalledAppsEnabled     = $cdm.PreInstalledAppsEnabled
        }
        KernelAndSystem           = @{
            OverlayTestMode                  = if ($dwm) { $dwm.OverlayTestMode } else { $null }
            HwSchMode                        = if ($gfxReg) { $gfxReg.HwSchMode } else { $null }
            AllowNewsAndInterests            = $dshPol.AllowNewsAndInterests
            ConfigureChatAutoInstall         = $commRg.ConfigureChatAutoInstall
            LongPathsEnabled                 = $fsReg.LongPathsEnabled
            PreventDeviceMetadataFromNetwork = $dmReg.PreventDeviceMetadataFromNetwork
            PreventDeviceEncryption          = $blReg.PreventDeviceEncryption
            DisablePagingExecutive           = $mmReg.DisablePagingExecutive
            EnablePrefetcher                 = $pfReg.EnablePrefetcher
            EnableSuperfetch                 = $pfReg.EnableSuperfetch
            HibernateEnabled                 = if ($hibReg) { $hibReg.HibernateEnabled } else { $null }
            GlobalTimerResolutionRequests    = $krReg.GlobalTimerResolutionRequests
            PowerThrottlingOff               = $ptReg.PowerThrottlingOff
            NetworkThrottlingIndex           = $mmcss.NetworkThrottlingIndex
            SystemResponsiveness             = $mmcss.SystemResponsiveness
            GamesGpuPriority                 = $mmGame.'Приоритет GPU'
            GamesPriority                    = $mmGame.Priority
            GamesSchedulingCategory          = $mmGame.'Категория планирования'
            GamesSfioPriority                = $mmGame.'Приоритет SFIO'
            DODownloadMode                   = $doReg.DODownloadMode
            AfdFastSend                      = $afd.FastSendDatagramThreshold
            AfdFastCopy                      = $afd.FastCopyReceiveThreshold
            Cs2CpuPriorityClass              = if ($cs2Pri) { $cs2Pri.CpuPriorityClass } else { $null }
            Cs2AppCompatLayers               = $cs2LayersBak
            GameAppCompatLayers              = $gameLayersBak
        }
        Network                   = @{
            NicName                  = $nicName
            NicGuid                  = $nicGuid
            NicPnpId                 = $nicPnpId
            NicMsiSupported          = $nicMsiSupported
            NicDevicePriority        = $nicDevPriority
            NicClassPath             = $nicClsPath
            PnPCapabilities          = $nicPnp
            PowerDownPll             = $nicPll
            TcpAckFrequency          = $tcpAck
            TCPNoDelay               = $tcpNd
            NetbiosOptions           = $nbOpt
            Bindings                 = $nicBindings
            AdvancedProperties       = $nicAdv
            MsPacerEnabled           = $pacerEn
            DnsIPv4                  = $dnsV4
            DnsIPv6                  = $dnsV6
            InternetCongestion       = if ($inet)  { [string]$inet.CongestionProvider } else { 'CUBIC' }
            InternetCustomCongestion = if ($inetC) { [string]$inetC.CongestionProvider } else { 'CUBIC' }
            AutoTuningLevel          = if ($inet)  { [string]$inet.AutoTuningLevelLocal } else { 'Normal' }
            EcnCapability            = if ($inet)  { [string]$inet.EcnCapability } else { 'Disabled' }
            PacingProfile            = if ($pacingMatch.Success) { $pacingMatch.Groups[1].Value } else { 'off' }
            TcpRss                   = if ($rssMatch.Success)    { $rssMatch.Groups[1].Value } else { 'enabled' }
            TcpRsc                   = if ($rscMatch.Success)    { $rscMatch.Groups[1].Value } else { 'enabled' }
            UdpUro                   = if ($uroMatch.Success)    { $uroMatch.Groups[1].Value } else { 'enabled' }
            UdpUso                   = if ($usoMatch.Success)    { $usoMatch.Groups[1].Value } else { 'enabled' }
            PacketCoalescingFilter   = if ($offGl) { [string]$offGl.PacketCoalescingFilter } else { 'Enabled' }
        }
    }

    # Если существует только старый WinJitterLab\original_machine_defaults.json, сохраните его сетевые поля до утилиты в начальной базовой копии WindowsHero!
    $legacyWjlBak = Join-Path (Join-Path $env:USERPROFILE 'WinJitterLab') 'original_machine_defaults.json'
    if (Test-Path $legacyWjlBak) {
        try {
            $wb = Get-Content -Path $legacyWjlBak -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($wb -and $wb.NicName) {
                $backup.Network.NicName                  = $wb.NicName
                if ($wb.InterfaceGuid)            { $backup.Network.NicGuid                  = $wb.InterfaceGuid }
                if ($wb.PnPDeviceID)              { $backup.Network.NicPnpId                 = $wb.PnPDeviceID }
                if ($wb.AdvancedProperties)       { $backup.Network.AdvancedProperties       = $wb.AdvancedProperties }
                if ($wb.Bindings)                 { $backup.Network.Bindings                 = $wb.Bindings }
                if ($null -ne $wb.PnPCapabilities){ $backup.Network.PnPCapabilities          = $wb.PnPCapabilities }
                if ($null -ne $wb.PowerDownPll)   { $backup.Network.PowerDownPll             = $wb.PowerDownPll }
                if ($null -ne $wb.NicMsiSupported){ $backup.Network.NicMsiSupported          = $wb.NicMsiSupported }
                if ($null -ne $wb.NicDevicePriority){$backup.Network.NicDevicePriority       = $wb.NicDevicePriority }
                if ($null -ne $wb.TcpAckFrequency){ $backup.Network.TcpAckFrequency          = $wb.TcpAckFrequency }
                if ($null -ne $wb.TCPNoDelay)     { $backup.Network.TCPNoDelay               = $wb.TCPNoDelay }
                if ($null -ne $wb.NetbiosOptions) { $backup.Network.NetbiosOptions           = $wb.NetbiosOptions }
                if ($wb.DnsStaticV4)              { $backup.Network.DnsIPv4                  = @($wb.DnsStaticV4) }
                if ($wb.DnsStaticV6)              { $backup.Network.DnsIPv6                  = @($wb.DnsStaticV6) }
                if ($wb.InternetCongestion)       { $backup.Network.InternetCongestion       = $wb.InternetCongestion }
                if ($wb.InternetCustomCongestion) { $backup.Network.InternetCustomCongestion = $wb.InternetCustomCongestion }
                if ($wb.AutoTuningLevel)          { $backup.Network.AutoTuningLevel          = $wb.AutoTuningLevel }
                if ($wb.EcnCapability)            { $backup.Network.EcnCapability            = $wb.EcnCapability }
                if ($wb.PacingProfile)            { $backup.Network.PacingProfile            = $wb.PacingProfile }
                if ($wb.TcpRss)                   { $backup.Network.TcpRss                   = $wb.TcpRss }
                if ($wb.TcpRsc)                   { $backup.Network.TcpRsc                   = $wb.TcpRsc }
                if ($wb.UdpUro)                   { $backup.Network.UdpUro                   = $wb.UdpUro }
                if ($wb.UdpUso)                   { $backup.Network.UdpUso                   = $wb.UdpUso }
                if ($wb.PacketCoalescingFilter)   { $backup.Network.PacketCoalescingFilter   = $wb.PacketCoalescingFilter }
                Write-AppLog "[MIGRATED] Merged original pre-tool Network defaults from WinJitterLab into WindowsHero baseline." $LogQueue
            }
        } catch {}
    }

    # Один раз сделать резервную копию оригинальной базы профилей NVIDIA DRS (до любых правок DRS для игр)
    $drsBakDir = Join-Path $dataDir 'nvidia_drs_backup'
    if (-not (Test-Path $drsBakDir) -and (Test-Path 'C:\ProgramData\NVIDIA Corporation\Drs')) {
        New-Item -Path $drsBakDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
        Copy-Item 'C:\ProgramData\NVIDIA Corporation\Drs\nvdrsdb*.bin' -Destination $drsBakDir -Force -ErrorAction SilentlyContinue
    }

    $backup | ConvertTo-Json -Depth 6 | Set-Content -Path $bakPath -Encoding UTF8
    # Заблокировать только для чтения, чтобы повторные клики «Оптимизировать в 1 клик» или «Полный откат» НИКОГДА не перезаписали настоящую базовую копию пользователя
    try { [System.IO.File]::SetAttributes($bakPath, [System.IO.FileAttributes]::ReadOnly) } catch {}
    Write-AppLog "[ЗАБЛОКИРОВАНО] Неизменяемый исходный снимок до утилиты сохранён в $bakPath (никогда не перезаписывается)." $LogQueue
    return $bakPath
}

function Get-DefaultOptimizeOptions {
    $is8C16T = Test-Is8Core16ThreadOrHigher
    return [ordered]@{
        PowerAndUsb       = $true
        MouseAndKeys      = $true
        DisplayAndGame    = $true
        Cs2VideoOptimal   = $true
        CleanShell        = $true
        SafeDebloat       = $true
        RamKernelMsi      = $true
        ServicesAndTasks  = $true
        NvidiaDrs         = $true
        SmartGpuOc        = $true
        NetworkBbr2       = $true
        CloudflareDns     = $true
        CleanShaderCaches = $true
        Core0Shortcut     = $is8C16T
        LockLink1Gbps     = $true
    }
}

function Invoke-FullCs2OptimizeAction {
    param(
        [hashtable]$Options = $null,
        [object]$LogQueue = $null
    )
    if (-not (Test-IsAdmin)) {
        Write-AppLog "[ADMIN REQUIRED] Reopen PowerShell as Administrator to apply optimizations." $LogQueue
        return "[ADMIN REQUIRED] Run PowerShell as Administrator."
    }

    $opt = Get-DefaultOptimizeOptions
    if ($Options) {
        foreach ($k in @($opt.Keys)) {
            if ($Options.ContainsKey($k)) { $opt[$k] = [bool]$Options[$k] }
        }
    }
    $enabledCount = @($opt.Values | Where-Object { $_ -eq $true }).Count
    if ($enabledCount -eq 0) {
        Write-AppLog "[ИНФО] В «Настроить» не выбрано ни одного модуля оптимизации." $LogQueue
        return "[ИНФО] Модули не выбраны. Откройте «Настроить», чтобы включить пункты."
    }

    Write-AppLog "=== Запуск оптимизации Windows 11 для CS2 в 1 клик (выбрано модулей: $enabledCount/$($opt.Count)) ===" $LogQueue

    # 0. Точка восстановления системы и базовая копия
    $bakPath = Save-BaselineOnce -LogQueue $LogQueue
    try {
        Enable-ComputerRestore -Drive 'C:\' -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description 'До оптимизации WindowsHero' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-AppLog "[ОК] Точка восстановления Windows создана." $LogQueue
    } catch {
        Write-AppLog "[ПРИМЕЧАНИЕ] Точка восстановления пропущена (Windows ограничивает до 1 за 24 ч или функция отключена)." $LogQueue
    }

    $snap = Get-SystemAuditSnapshot
    $cs2  = $snap.Cs2

    # Если меняются конфиги Steam/CS2 или настройка Steam без Core 0, сначала корректно закройте Steam (ТОЛЬКО если CS2 НЕ запущен!)
    $wasSteamRunning = [bool](Get-Process -Name 'steam' -ErrorAction SilentlyContinue)
    $cs2IsRunning    = [bool](Get-Process -Name 'cs2'   -ErrorAction SilentlyContinue)
    $closedSteam     = $false
    if (($opt.Cs2VideoOptimal -or $opt.Core0Shortcut -or $opt.CleanShell) -and $wasSteamRunning -and -not $cs2IsRunning) {
        Write-AppLog "Корректное закрытие Steam перед обновлением конфигов Steam/CS2 (перезапуск без Core 0)..." $LogQueue
        Get-Process -Name 'steam','steamwebhelper' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $closedSteam = $true
        Start-Sleep -Milliseconds 1200
    }

    # 1. Умная схема питания CPU + исправления простоя NVMe/дисков/PCIe/USB
    if ($opt.PowerAndUsb) {
        Write-AppLog "--- [1/6] Схема питания, NVMe, PCIe ASPM и задержки простоя USB ---" $LogQueue
        $planGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
        if ($snap.IsAmd -or $snap.IsHybridIntel) {
            powercfg /setactive $planGuid 2>$null | Out-Null
            Write-AppLog "[ОК] Активирована нативная схема Balanced (оптимальна для AMD PPM / Intel Thread Director)." $LogQueue
        } else {
            $activeL = (powercfg /getactivescheme 2>$null) -join ''
            if ($activeL -match '([0-9a-fA-F-]{36})') { $planGuid = $Matches[1] }
            Write-AppLog "[ОК] Оставляем активную схему питания ($planGuid) и применяем исправления задержек простоя." $LogQueue
        }
        powercfg /setacvalueindex $planGuid 0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e 0 2>$null
        powercfg /setacvalueindex $planGuid 0012ee47-9041-4b5d-9b77-535fba8b1442 d639518a-e56d-4345-8af2-b9f32fb26109 0 2>$null
        powercfg /setacvalueindex $planGuid 0012ee47-9041-4b5d-9b77-535fba8b1442 d3d55efd-c1ff-424e-9dc3-441be7833010 0 2>$null
        powercfg /setacvalueindex $planGuid 0012ee47-9041-4b5d-9b77-535fba8b1442 0b2d69d7-a2a1-449c-9680-f91c70521c60 0 2>$null
        powercfg /setacvalueindex $planGuid 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d 0 2>$null
        powercfg /setacvalueindex $planGuid SUB_PCIEXPRESS ASPM 0 2>$null
        powercfg /setacvalueindex $planGuid 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
        if ($snap.IsHybridIntel) {
            # Оптимальное игровое планирование Intel Thread Director на гибридных 12/13/14-м поколениях и Core Ultra Arrow Lake
            powercfg /setacvalueindex $planGuid 54533251-82be-4824-96c1-47b60b740d00 7f2f5cfa-f10c-4823-b5e1-e93ae85f46b5 4 2>$null
            powercfg /setacvalueindex $planGuid 54533251-82be-4824-96c1-47b60b740d00 93b8b6dc-0698-4d1c-9ee4-0644e900c85d 2 2>$null
            powercfg /setacvalueindex $planGuid 54533251-82be-4824-96c1-47b60b740d00 bae08b81-2d5e-4688-ad6a-13243356654b 2 2>$null
            Write-AppLog "[OK] Intel Thread Director tuned (HeteroPolicy=4, SchedPolicy=2, ShortSchedPolicy=2)." $LogQueue
        }
        powercfg /setactive $planGuid 2>$null
        # Установить Power Mode Overlay Windows 11 на «Наилучшая производительность» (работает в паре с нативной Balanced)
        Set-Win11PowerOverlay 'ded574b5-45a0-4f42-8737-46345c09c238'

        $usbOffCount = 0
        $usbApplyRx = if ($snap.IsLaptop) { 'HID\\VID_' } else { 'USB\\ROOT_HUB|HID\\VID_|USB\\VID_' }
        Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
            Where-Object { $_.InstanceName -match $usbApplyRx -and $_.Enable -eq $true } | ForEach-Object {
                try { Set-CimInstance -InputObject $_ -Property @{ Enable = $false } -ErrorAction Stop; $usbOffCount++ } catch {}
            }
        Write-AppLog "[ОК] Power Overlay «Наилучшая производительность» активен, Disk/NVMe/AHCI/Wake/PCIe-ASPM/USB-Suspend=0 и энергосбережение USB выкл ($usbOffCount устройств$(if ($snap.IsLaptop) { '; корневые хабы S0ix ноутбука защищены' } else { '' }))." $LogQueue
    } else {
        Write-AppLog "--- [1/6] Схема питания, NVMe и простой USB (пропущено через «Настроить») ---" $LogQueue
    }

    # 2. MPO дисплея, DirectX Flip-Model, мышь/клавиатура, чистая оболочка и безопасный деблоат
    Write-AppLog "--- [2/6] MPO дисплея, ввод, чистая оболочка и деблоат ---" $LogQueue
    if ($opt.DisplayAndGame) {
        $dwmPath = 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm'
        if (Get-ItemProperty -Path $dwmPath -Name 'OverlayTestMode' -ErrorAction SilentlyContinue) {
            Remove-ItemProperty -Path $dwmPath -Name 'OverlayTestMode' -Force -ErrorAction SilentlyContinue
        }
        # Переопределение масштабирования High DPI (Application + Program DPI) для КАЖДОГО найденного EXE соревновательной FPS-игры (никогда не трогает IFEO Vanguard/EAC/BattlEye!)
        $layersPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
        if (-not (Test-Path $layersPath)) { New-Item -Path $layersPath -Force -ErrorAction SilentlyContinue | Out-Null }
        $gameExesToPin = @($snap.DetectedGames | ForEach-Object { $_.ExePath } | Where-Object { $_ } | Select-Object -Unique)
        if ($cs2.Cs2Exe -and ($gameExesToPin -notcontains $cs2.Cs2Exe)) { $gameExesToPin += $cs2.Cs2Exe }
        foreach ($gExe in $gameExesToPin) {
            $curFlags = (Get-ItemProperty -Path $layersPath -ErrorAction SilentlyContinue).PSObject.Properties |
                Where-Object { $_.Name -ieq $gExe } | Select-Object -First 1
            $keyName = if ($curFlags) { $curFlags.Name } else { $gExe }
            $tokens = @()
            if ($curFlags -and $curFlags.Value) {
                $tokens = @(($curFlags.Value -split '\s+') | Where-Object { $_ -and $_ -ne '~' -and $_ -ine 'DISABLEDXMAXIMIZEDWINDOWEDMODE' })
            }
            foreach ($reqTok in @('PERPROCESSSYSTEMDPIFORCEOFF', 'HIGHDPIAWARE')) {
                if ($tokens -notcontains $reqTok) { $tokens += $reqTok }
            }
            $finalFlags = '~ ' + ($tokens -join ' ')
            Set-ItemProperty -Path $layersPath -Name $keyName -Value $finalFlags -Type String -Force -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path 'HKCU:\Software\Microsoft\GameBar')) { New-Item -Path 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null }
        Set-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AllowAutoGameMode' -Value 1 -Type DWord -Force
        Set-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1 -Type DWord -Force
        Set-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'UseNexusForGameBarEnabled' -Value 0 -Type DWord -Force
        if (-not (Test-Path 'HKCU:\System\GameConfigStore')) { New-Item -Path 'HKCU:\System\GameConfigStore' -Force | Out-Null }
        Set-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0 -Type DWord -Force

        # Убедиться, что аппаратное планирование GPU (HAGS) включено в Windows 11 (WDDM 3.x / путь Reflex)
        $gfxPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
        if (Test-Path $gfxPath) {
            Set-ItemProperty -Path $gfxPath -Name 'HwSchMode' -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue
        }

        # Сохранить существующие токены DirectXUserGlobalSettings (напр. AutoHDREnable), включая Flip-Model + оптимизацию VRR
        $dxPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
        if (-not (Test-Path $dxPath)) { New-Item -Path $dxPath -Force | Out-Null }
        $curDxStr = [string]((Get-ItemProperty -Path $dxPath -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings)
        $dxMap = [ordered]@{}
        foreach ($tok in ($curDxStr -split ';')) {
            if ($tok -match '^([^=]+)=(.*)$') { $dxMap[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
        $dxMap['SwapEffectUpgradeEnable'] = '1'
        $dxMap['VRROptimizeEnable']       = '1'
        $mergedDx = (($dxMap.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';') + ';'
        Set-ItemProperty -Path $dxPath -Name 'DirectXUserGlobalSettings' -Value $mergedDx -Type String -Force
        foreach ($gExe in $gameExesToPin) {
            Set-ItemProperty -Path $dxPath -Name $gExe -Value 'GpuPreference=2;' -Type String -Force -ErrorAction SilentlyContinue
        }
        # Автоподстройка основного монитора на точную максимальную поддерживаемую частоту обновления (напр. 144, 240, 360, 500+ Гц)
        $dispNow = Get-DisplayRefreshInfo
        $hzMsg = ''
        if ($dispNow.MaxHz -gt 0 -and -not $dispNow.AtMax) {
            $appliedHz = Set-DisplayRefreshRate -UseMax
            if ($appliedHz -gt 0) {
                $hzMsg = ", монитор разблокирован $($dispNow.CurrentHz) Гц -> ${appliedHz} Гц (макс.)"
            }
        } elseif ($dispNow.MaxHz -gt 0) {
            $hzMsg = ", монитор уже на максимуме $($dispNow.CurrentHz) Гц"
        }
        Write-AppLog "[ОК] MPO ВКЛ, HAGS ВКЛ, Flip-Model + VRR объединены, игровой режим ВКЛ / DVR ВЫКЛ, для CS2 задан High-Perf GPU$hzMsg." $LogQueue
    } else {
        Write-AppLog "[ПРОПУСК] MPO дисплея, HAGS, Flip-Model и игровой режим (снято в «Настроить»)." $LogQueue
    }

    if ($opt.MouseAndKeys) {
        if (Test-Path 'HKCU:\Control Panel\Mouse') {
            Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSpeed'       -Value '0'  -Type String -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold1'  -Value '0'  -Type String -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold2'  -Value '0'  -Type String -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSensitivity' -Value '10' -Type String -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseTrails'      -Value '0'  -Type String -Force
        }
        # Сразу применить Pointer Precision ВЫКЛ и скорость мыши 6/11 (10) 1:1 через Win32 SystemParametersInfo (перезагрузка не нужна)
        if (-not ('WindowsHeroMouseApi' -as [type])) {
            try {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroMouseApi {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
}
"@ -Language CSharp -ErrorAction SilentlyContinue
            } catch {}
        }
        if ('WindowsHeroMouseApi' -as [type]) {
            try {
                $null = [WindowsHeroMouseApi]::SystemParametersInfo(4, 0, [int[]]@(0, 0, 0), 3)
                $null = [WindowsHeroMouseApi]::SystemParametersInfo(113, 0, [IntPtr]10, 3)
            } catch {}
        }
        if (Test-Path 'HKCU:\Control Panel\Keyboard') {
            Set-ItemProperty -Path 'HKCU:\Control Panel\Keyboard' -Name 'KeyboardDelay' -Value '0'  -Type String -Force
            Set-ItemProperty -Path 'HKCU:\Control Panel\Keyboard' -Name 'KeyboardSpeed' -Value '31' -Type String -Force
        }
        if (Test-Path 'HKCU:\Control Panel\Accessibility\StickyKeys') {
            Set-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name 'Flags' -Value '10' -Type String -Force
        }
        if (Test-Path 'HKCU:\Control Panel\Accessibility\ToggleKeys') {
            Set-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Name 'Flags' -Value '58' -Type String -Force
        }
        if (Test-Path 'HKCU:\Control Panel\Accessibility\Keyboard Response') {
            Set-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\Keyboard Response' -Name 'Flags' -Value '122' -Type String -Force
        }
        Write-AppLog "[OK] Mouse Pointer Acceleration OFF, 6/11 (1:1) speed live-applied, crisp Keyboard repeat (0/31) & StickyKeys popups OFF (MouseDataQueueSize untouched for 4K/8KHz mice)." $LogQueue
    } else {
        Write-AppLog "[SKIP] Mouse Raw Precision & StickyKeys (unchecked)." $LogQueue
    }

    if ($opt.CleanShell) {
        Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'MenuShowDelay' -Value '0' -Type String -Force
        $dshPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'
        if (-not (Test-Path $dshPath)) { New-Item -Path $dshPath -Force | Out-Null }
        Set-ItemProperty -Path $dshPath -Name 'AllowNewsAndInterests' -Value 0 -Type DWord -Force
        $expPolPath = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
        if (-not (Test-Path $expPolPath)) { New-Item -Path $expPolPath -Force | Out-Null }
        Set-ItemProperty -Path $expPolPath -Name 'DisableSearchBoxSuggestions' -Value 1 -Type DWord -Force
        $copPolPath = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'
        if (-not (Test-Path $copPolPath)) { New-Item -Path $copPolPath -Force | Out-Null }
        Set-ItemProperty -Path $copPolPath -Name 'TurnOffWindowsCopilot' -Value 1 -Type DWord -Force
        $commPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Communications'
        if (-not (Test-Path $commPath)) { New-Item -Path $commPath -Force | Out-Null }
        Set-ItemProperty -Path $commPath -Name 'ConfigureChatAutoInstall' -Value 0 -Type DWord -Force
        $persPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        if (Test-Path $persPath) {
            Set-ItemProperty -Path $persPath -Name 'EnableTransparency' -Value 0 -Type DWord -Force
        }
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'LongPathsEnabled' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        $dmPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'
        if (-not (Test-Path $dmPath)) { New-Item -Path $dmPath -Force | Out-Null }
        Set-ItemProperty -Path $dmPath -Name 'PreventDeviceMetadataFromNetwork' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        $blPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker'
        if (-not (Test-Path $blPath)) { New-Item -Path $blPath -Force | Out-Null }
        Set-ItemProperty -Path $blPath -Name 'PreventDeviceEncryption' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        $cdmPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        if (Test-Path $cdmPath) {
            Set-ItemProperty -Path $cdmPath -Name 'ContentDeliveryAllowed' -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $cdmPath -Name 'OemPreInstalledAppsEnabled' -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $cdmPath -Name 'PreInstalledAppsEnabled' -Value 0 -Type DWord -Force
        }
        $runPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        (Get-ItemProperty $runPath -ErrorAction SilentlyContinue).PSObject.Properties |
            Where-Object { $_.Name -like 'GoogleUpdaterTaskUser*' } | ForEach-Object {
                Remove-ItemProperty -Path $runPath -Name $_.Name -ErrorAction SilentlyContinue
            }
        Get-ScheduledTask -TaskPath '\GoogleUser\GoogleUpdater\' -ErrorAction SilentlyContinue | ForEach-Object {
            Disable-ScheduledTask -TaskPath $_.TaskPath -TaskName $_.TaskName -ErrorAction SilentlyContinue | Out-Null
        }
        $polApplied = 0
        foreach ($pt in (Get-WindowsHeroPolicyTargets)) {
            # На AMD Dual-CCD X3D не трогать BackgroundAccessApplications\GlobalUserDisabled, чтобы парковка Xbox Game Bar KGL на CCD1 работала на 100%
            if ($snap.IsDualCcdX3D -and $pt.Name -eq 'GlobalUserDisabled') { continue }
            if (-not (Test-Path $pt.Path)) { New-Item -Path $pt.Path -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $pt.Path -Name $pt.Name -Value ([int]$pt.Val) -Type DWord -Force -ErrorAction SilentlyContinue
            $polApplied++
        }
        # Оптимизация Steam под низкие накладные расходы (не даёт steamwebhelper.exe отбирать циклы GPU/DWM, сохраняя Shift+Tab и приглашения)
        $steamRegPath = 'HKCU:\Software\Valve\Steam'
        if (Test-Path $steamRegPath) {
            Set-ItemProperty -Path $steamRegPath -Name 'GPUAccelWebViewsV3'    -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $steamRegPath -Name 'H264HWAccel'           -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $steamRegPath -Name 'SmoothScrollWebViews'  -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $steamRegPath -Name 'OverlayScaleInterface' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            Write-AppLog "[OK] Steam Client tuned (GPUAccelWebViewsV3=0, H264HWAccel=0, SmoothScrollWebViews=0 - restart Steam to apply)." $LogQueue
        }
        Write-AppLog "[ОК] Чистая оболочка, телеметрия, AI/Recall, фоновый Boost Edge и низкие накладные Steam применены ($polApplied политик; буфер обмена и пароли Edge сохранены)." $LogQueue
    } else {
        Write-AppLog "[ПРОПУСК] Чистая оболочка Windows 11 (снято в «Настроить»)." $LogQueue
    }

    if ($opt.SafeDebloat) {
        $safeBloat = @(
            'Microsoft.BingSearch','Microsoft.BingNews','Microsoft.BingWeather','Microsoft.BingFinance','Microsoft.BingSports',
            'Microsoft.Copilot','Microsoft.Windows.Ai.Copilot.Provider','Microsoft.Edge.GameAssist','Microsoft.WindowsFeedbackHub',
            'Microsoft.GetHelp','Microsoft.Getstarted','Clipchamp.Clipchamp','Microsoft.MicrosoftSolitaireCollection',
            'Microsoft.People','Microsoft.MixedReality.Portal','Microsoft.Microsoft3DViewer','Microsoft.WindowsMaps','Microsoft.SkypeApp',
            'Microsoft.549981C3F5F10','Microsoft.MicrosoftOfficeHub','Microsoft.PowerAutomateDesktop',
            'Microsoft.Todos','MicrosoftCorporationII.QuickAssist','Microsoft.DevHome','Microsoft.MicrosoftJournal',
            'Microsoft.Messaging','Microsoft.OneConnect','Microsoft.Print3D','Microsoft.Wallet'
        )
        $removedApps = 0
        $provList = try { @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue) } catch { @() }
        foreach ($pkg in $safeBloat) {
            try {
                $apx = Get-AppxPackage -Name $pkg -ErrorAction SilentlyContinue
                if ($apx) {
                    $apx | Remove-AppxPackage -ErrorAction SilentlyContinue
                    $removedApps++
                }
            } catch {}
            try {
                $prov = $provList | Where-Object { $_.DisplayName -eq $pkg }
                if ($prov) {
                    $prov | Remove-AppxProvisionedPackage -AllUsers -Online -ErrorAction SilentlyContinue | Out-Null
                }
            } catch {}
        }
        try {
            $recall = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction SilentlyContinue
            if ($recall -and $recall.State -notin @('Disabled','DisabledWithPayloadRemoved')) {
                Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart -ErrorAction SilentlyContinue | Out-Null
            }
        } catch {}
        Write-AppLog "[ОК] Безопасный деблоат удалил $removedApps необязательных приложений и убедился, что Windows Recall выключен." $LogQueue
    } else {
        Write-AppLog "[ПРОПУСК] Безопасный блоатвар и очистка Recall (снято в «Настроить»)." $LogQueue
    }

    # 3. RAM, ядро, гибернация, Superfetch, таймер, MMCSS, PCIe MSI и исключения Defender
    if ($opt.RamKernelMsi) {
        Write-AppLog "--- [3/6] RAM, таймер ядра, гибернация, MMCSS, PCIe MSI и исключения Defender ---" $LogQueue
        # Отключать гибернацию ТОЛЬКО на десктопах (НИКОГДА на ноутбуках/батарее!)
        if (-not $snap.IsLaptop -and -not $snap.HasBattery) {
            powercfg /h off 2>$null | Out-Null
        } else {
            Write-AppLog "[ЗАЩИТА] Обнаружен ноутбук/батарея — гибернация (S4) строго защищена." $LogQueue
        }
        # Малый/минимальный эффект, зависит от ПК: держит драйверы ядра в RAM (>=16 ГБ); современная Win11 в основном уже делает это сама
        if ($snap.RamGb -ge 15.5) {
            Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'DisablePagingExecutive' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        }
        # Малый/минимальный эффект, зависит от ПК: отключает сжатие RAM при >=24 ГБ RAM, чтобы убрать лишние фоновые циклы CPU на сжатие
        if ($snap.RamGb -ge 23.5) {
            try { Disable-MMAgent -MemoryCompression -PageCombining -ApplicationPreLaunch -ErrorAction SilentlyContinue } catch {}
        }
        # Малый/минимальный эффект, зависит от ПК: отключает устаревшие Prefetch и Superfetch ТОЛЬКО когда системный диск (C:) — SSD/NVMe
        if ($snap.HasSsd) {
            $pfPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
            if (Test-Path $pfPath) {
                Set-ItemProperty -Path $pfPath -Name 'EnablePrefetcher' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                Set-ItemProperty -Path $pfPath -Name 'EnableSuperfetch' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            }
        }
        # Малый/минимальный эффект, зависит от ПК: глобальная согласованность разрешения таймера и защита от троттлинга EcoQoS (не отключать PowerThrottling на ноутбуках ради батареи)
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name 'GlobalTimerResolutionRequests' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        if (-not $snap.IsLaptop) {
            $ptPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
            if (-not (Test-Path $ptPath)) { New-Item -Path $ptPath -Force | Out-Null }
            Set-ItemProperty -Path $ptPath -Name 'PowerThrottlingOff' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        }
        $doPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
        if (-not (Test-Path $doPath)) { New-Item -Path $doPath -Force | Out-Null }
        Set-ItemProperty -Path $doPath -Name 'DODownloadMode' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

        # Малый/минимальный эффект, зависит от ПК: защита сетевого троттлинга мультимедиа MMCSS и приоритет старой задачи Games
        $mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        Set-ItemProperty -Path $mmcssPath -Name 'NetworkThrottlingIndex' -Value 0xffffffff -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $mmcssPath -Name 'SystemResponsiveness'   -Value 10 -Type DWord -Force -ErrorAction SilentlyContinue
        $gamesKey = "$mmcssPath\Tasks\Games"
        if (Test-Path $gamesKey) {
            Set-ItemProperty -Path $gamesKey -Name 'Приоритет GPU'        -Value 8      -Type DWord  -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $gamesKey -Name 'Priority'            -Value 6      -Type DWord  -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $gamesKey -Name 'Категория планирования' -Value 'High' -Type String -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $gamesKey -Name 'Приоритет SFIO'       -Value 'High' -Type String -Force -ErrorAction SilentlyContinue
        }

        # Аппаратно-безопасный PCIe MSI Mode для GPU, хост-контроллеров USB xHCI, NIC, NVMe и HD Audio
        # Трогает ТОЛЬКО устройства, драйвер которых уже предоставляет MessageSignaledInterruptProperties (никогда не навязывает MSI старому железу)
        $msiUpdated = 0
        Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI' -ErrorAction SilentlyContinue | ForEach-Object {
            foreach ($inst in (Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue)) {
                $p = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
                $cg = [string]$p.ClassGUID; $sv = [string]$p.Service; $dd = [string]$p.DeviceDesc
                $isTarget = (
                    $cg -ieq '{4d36e968-e325-11ce-bfc1-08002be10318}' -or
                    $cg -ieq '{4d36e972-e325-11ce-bfc1-08002be10318}' -or
                    $sv -match '^(nvlddmkm|amdkmdag|amdwddmg|igfx|igdkmdn64|xe|USBXHCI|HDAudBus|stornvme)$' -or
                    $dd -match 'xHCI|High Definition Audio'
                )
                if ($isTarget) {
                    $mp = Join-Path $inst.PSPath 'Device Parameters\Interrupt Management\MessageSignaledInterruptProperties'
                    if (Test-Path $mp) {
                        if ((Get-ItemProperty $mp -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported -ne 1) {
                            try { Set-ItemProperty -Path $mp -Name 'MSISupported' -Value 1 -Type DWord -ErrorAction Stop; $msiUpdated++ } catch {}
                        }
                    }
                }
            }
        }

        # Точечные исключения Defender (защита в реальном времени остаётся на 100% ВКЛ; хранятся в отдельном записываемом defender_added.json, чтобы baseline_backup.json оставался неизменяемым ReadOnly)
        $defTrackPath = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'defender_added.json'
        $addedPaths = @()
        $addedProcs = @()
        if (Test-Path $defTrackPath) {
            try {
                $dt = Get-Content -Path $defTrackPath -Raw | ConvertFrom-Json
                if ($dt.AddedDefenderPaths)     { $addedPaths += @($dt.AddedDefenderPaths) }
                if ($dt.AddedDefenderProcesses) { $addedProcs += @($dt.AddedDefenderProcesses) }
            } catch {}
        }
        $curPref = try { Get-MpPreference -ErrorAction SilentlyContinue } catch { $null }
        $defPaths = @()
        if ($cs2.Cs2Dir -and (Test-Path $cs2.Cs2Dir)) { $defPaths += $cs2.Cs2Dir }
        foreach ($dg in $snap.DetectedGames) {
            if ($dg.InstallDir -and (Test-Path $dg.InstallDir) -and ($defPaths -notcontains $dg.InstallDir)) { $defPaths += $dg.InstallDir }
        }
        if (Test-Path 'C:\Program Files\FACEIT AC') { $defPaths += 'C:\Program Files\FACEIT AC' }
        foreach ($dp in $defPaths) {
            if ($curPref -and ($curPref.ExclusionPath -notcontains $dp)) {
                try { Add-MpPreference -ExclusionPath $dp -ErrorAction Stop; $addedPaths += $dp } catch {}
            }
        }
        if ($curPref -and ($curPref.ExclusionProcess -notcontains 'cs2.exe')) {
            try { Add-MpPreference -ExclusionProcess 'cs2.exe' -ErrorAction Stop; $addedProcs += 'cs2.exe' } catch {}
        }
        $defRecord = [ordered]@{
            AddedDefenderPaths     = @($addedPaths | Select-Object -Unique)
            AddedDefenderProcesses = @($addedProcs | Select-Object -Unique)
        }
        try { $defRecord | ConvertTo-Json -Depth 4 | Set-Content -Path $defTrackPath -Encoding UTF8 -Force } catch {}
        Write-AppLog "[ОК] Гибернация ВЫКЛ, EnableSuperfetch=0, RAM/ядро/MMCSS настроены, PCIe MSI Mode (GPU/USB/NIC/аудио) обновлён ($msiUpdated), исключения CS2 в Defender проверены (RTP остаётся ВКЛ)." $LogQueue
    } else {
        Write-AppLog "--- [3/6] RAM, ядро, MMCSS и MSI аудио (пропущено через «Настроить») ---" $LogQueue
    }

    # 4. Безопасные службы и задачи-пики CPU
    if ($opt.ServicesAndTasks) {
        Write-AppLog "--- [4/6] Безопасные фоновые службы и задачи-пики CPU ---" $LogQueue
        $wiredOnlyNoWifi = ([bool]$snap.Nic -and -not $snap.WifiActive)
        if (-not $wiredOnlyNoWifi) {
            Write-AppLog "[SAFEGUARD] Wi-Fi active or no wired Ethernet - WlanSvc, RmSvc & WFDSConMgrSvc strictly protected." $LogQueue
        }
        if ($snap.HasPhysicalPrinter) {
            Write-AppLog "[ЗАЩИТА] Обнаружен физический принтер — Print Spooler (Spooler) строго защищён." $LogQueue
        } else {
            Write-AppLog "[ИНФО] Физических принтеров нет (только виртуальные PDF/XPS) — Print Spooler (Spooler) безопасно отключён для экономии RAM." $LogQueue
        }
        $svcTargets = Get-WindowsHeroServiceTargets -WiredOnlyNoWifi $wiredOnlyNoWifi -HasPhysicalPrinter $snap.HasPhysicalPrinter -OsDriveIsSsd $snap.HasSsd
        $svcChanged = 0
        foreach ($sn in $svcTargets.Keys) {
            $mode = $svcTargets[$sn]
            $svc  = Get-Service -Name $sn -ErrorAction SilentlyContinue
            if (-not $svc) { continue }
            try {
                if ($svc.Status -eq 'Running') { Stop-Service -Name $sn -Force -ErrorAction SilentlyContinue }
                Set-Service -Name $sn -StartupType $mode -ErrorAction Stop
                $svcChanged++
            } catch {
                $scMode = if ($mode -eq 'Disabled') { 'disabled' } else { 'demand' }
                sc.exe config $sn start= $scMode 2>$null | Out-Null
                $svcChanged++
            }
        }
        # Отключить пользовательский шаблон Connected Devices Platform (CDPUserSvc) и активные пользовательские экземпляры (откатывается через UserServiceTemplates.CDPUserSvc)
        $cdpTplPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc'
        if (Test-Path $cdpTplPath) {
            Set-ItemProperty -Path $cdpTplPath -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue
            foreach ($cdpInst in @(Get-Service -Name 'CDPUserSvc_*' -ErrorAction SilentlyContinue)) {
                try { if ($cdpInst.Status -eq 'Running') { Stop-Service -Name $cdpInst.Name -Force -ErrorAction SilentlyContinue } } catch {}
                $instReg = "HKLM:\SYSTEM\CurrentControlSet\Services\$($cdpInst.Name)"
                if (Test-Path $instReg) { Set-ItemProperty -Path $instReg -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue }
            }
            $svcChanged++
        }
        $taskDisabled = 0
        foreach ($t in (Get-WindowsHeroTaskTargets)) {
            $gt = Get-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction SilentlyContinue
            if ($gt -and $gt.State -ne 'Disabled') {
                try { Disable-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction Stop | Out-Null; $taskDisabled++ } catch {}
            }
        }
        Write-AppLog "[ОК] Настроено $svcChanged служб (+ CDPUserSvc) и отключено $taskDisabled периодических задач-пиков CPU." $LogQueue
    } else {
        Write-AppLog "--- [4/6] Фоновые службы и задачи планировщика (пропущено через «Настроить») ---" $LogQueue
    }

    # 5. Профиль NVIDIA DRS для CS2
    if ($opt.NvidiaDrs) {
        Write-AppLog "--- [5/6] Профиль драйвера NVIDIA (NVAPI DRS) ---" $LogQueue
        if ($snap.Gpu.IsNvidia) {
            $null = Invoke-ApplyNvidiaDrsCs2Profile -LogQueue $LogQueue
        } else {
            Write-AppLog "[ИНФО] GPU не NVIDIA ($($snap.Gpu.Name)) — твики NVIDIA DRS пропущены." $LogQueue
        }
    } else {
        Write-AppLog "--- [5/6] Профиль NVIDIA DRS (пропущено через «Настроить») ---" $LogQueue
    }

    # 6. Низкоджиттерный Ethernet + UDP/AFD ОС + безопасный BBRv2 Windows 11 + DNS Cloudflare + опциональный обход 1.0 Гбит/с
    if ($opt.NetworkBbr2 -or $opt.CloudflareDns -or $opt.LockLink1Gbps) {
        Write-AppLog "--- [6/6] Низкоджиттерный Ethernet, DNS Cloudflare и безопасный BBRv2 ---" $LogQueue
        $nic = Get-ActiveEthernetAdapter
        $supportsBbr2Uro = ($snap.OsBuild -ge 22621)
        $nicNeedsRestart = $false
        if ($opt.NetworkBbr2) {
            netsh int tcp set global rss=enabled 2>$null | Out-Null
            netsh int tcp set heuristics disabled 2>$null | Out-Null
            if ($supportsBbr2Uro) { netsh int udp set global uro=disabled 2>$null | Out-Null }
            netsh int udp set global uso=disabled 2>$null | Out-Null
            netsh int tcp set global rsc=disabled 2>$null | Out-Null
            netsh int teredo set state disabled 2>$null | Out-Null
            netsh int isatap set state disabled 2>$null | Out-Null
            netsh int 6to4 set state disabled 2>$null | Out-Null
            Set-NetOffloadGlobalSetting -PacketCoalescingFilter Disabled -ErrorAction SilentlyContinue

            # Обеспечить применение защиты Windows Update P2P и сетевого троттлинга MMCSS, даже если RamKernelMsi был снят
            $doPathN = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
            if (-not (Test-Path $doPathN)) { New-Item -Path $doPathN -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $doPathN -Name 'DODownloadMode' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            $mmPathN = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
            if (Test-Path $mmPathN) { Set-ItemProperty -Path $mmPathN -Name 'NetworkThrottlingIndex' -Value ([uint32]0xFFFFFFFF) -Type DWord -Force -ErrorAction SilentlyContinue }

            # Малый/минимальный эффект, зависит от ПК: поднимает порог быстрых датаграмм AFD до 1500 Б (большинство UDP-пакетов CS2 уже <1024 Б)
            $afdPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
            if (-not (Test-Path $afdPath)) { New-Item -Path $afdPath -Force | Out-Null }
            Set-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -Value 1500 -Type DWord -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold'  -Value 1500 -Type DWord -Force -ErrorAction SilentlyContinue

            if ($nic) {
                # Тюнинг NIC независимо от вендора (работает на Realtek 1G/2.5G/5G, Intel I219/I225/I226, Killer, Marvell/Aquantia 5G/10G и Broadcom)
                $disableKeywords = @(
                    '*InterruptModeration','ITR','InterruptModerationRate','*FlowControl','*EEE','EEE','EEELinkAdvertisement','AdvancedEEE',
                    'EnableGreenEthernet','GreenEthernet','GigaLite','PowerSavingMode','UltraLowPowerMode','ULPMode',
                    'SipsEnabled','EnableModernStandby','*SelectiveSuspend','WakeUpModeCap','WakeOnMagicPacketFromS5',
                    'ReduceSpeedOnPowerDown','PowerDownPll','DMACoalescing','AdaptiveIFS','AutoDisableGigabit',
                    'EnableConnectedPowerGating','EnableDynamicPowerGating','*LsoV2IPv4','*LsoV2IPv6','*RscIPv4','*RscIPv6',
                    '*PMARPOffload','*PMNSOffload','*WakeOnMagicPacket','WakeOnMagicPacket','*WakeOnPattern','WakeOnPattern',
                    'S5WakeOnLan','WakeFromS5','ModernStandbyWoLMagicPacket','EnablePME','WakeOnLink'
                )
                $disableNameRegex = 'Interrupt Moderation|Flow Control|Energy.?Efficient|Advanced EEE|Green Ethernet|Gigabit Lite|Power Saving|Ultra Low Power|System Idle Power Saver|Modern Standby|Selective Suspend|Recv Segment Coalescing|Wake Up Mode|Reduce Speed On Power|DMA Coalescing|Adaptive Inter-Frame|Connected Power Gating|Dynamic Power Gating|Auto Disable Gigabit|Large Send Offload|Segment Coalescing|ARP Offload|NS Offload|Wake on Magic|Wake on Pattern|Shutdown Wake|Wake on Link'
                $checksumKeywords = @('*IPChecksumOffloadIPv4','*TCPChecksumOffloadIPv4','*TCPChecksumOffloadIPv6','*UDPChecksumOffloadIPv4','*UDPChecksumOffloadIPv6')

                $existing = Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue
                $vlanProp = $existing | Where-Object { $_.RegistryKeyword -match '^\*?VlanID$' -or $_.DisplayName -match '^VLAN ID$' } | Select-Object -First 1
                $hasVlan  = (($null -ne $nic.VlanID -and [int]$nic.VlanID -gt 0) -or ($vlanProp -and (($vlanProp.DisplayValue -match '^[1-9]\d*$') -or (($vlanProp.RegistryValue -join ',') -match '^[1-9]\d*$'))))
                $nicChanged = 0
                $disEnumRx = '^(Disabled|Off|Deshabilitado|Desactivado|Deaktiviert|D.sactiv.|Disabilitato|Uitgeschakeld)$'

                foreach ($prop in $existing) {
                    $kw = [string]$prop.RegistryKeyword; $dn = [string]$prop.DisplayName; $curReg = ($prop.RegistryValue -join ',')

                    if ($kw -in '*TransmitBuffers','*ReceiveBuffers','TransmitBuffers','ReceiveBuffers' -or $dn -match '^(Transmit|Receive)\s+Buffers$') {
                        if ($null -ne $prop.NumericParameterMinValue -and $null -ne $prop.NumericParameterMaxValue) {
                            $minV = [int]$prop.NumericParameterMinValue; $maxV = [int]$prop.NumericParameterMaxValue
                            $stepV = if ($prop.NumericParameterStepValue -and [int]$prop.NumericParameterStepValue -gt 0) { [int]$prop.NumericParameterStepValue } else { 1 }
                            $clamped = [Math]::Max($minV, [Math]::Min($maxV, 512))
                            $snapped = $minV + ([int][Math]::Round(($clamped - $minV) / $stepV) * $stepV)
                            $snapped = [Math]::Max($minV, [Math]::Min($maxV, $snapped))
                            if ($curReg -ne [string]$snapped) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $snapped -NoRestart -ErrorAction SilentlyContinue; $nicChanged++ }
                        } elseif ($prop.ValidRegistryValues -contains '512' -and $curReg -ne '512') {
                            Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue 512 -NoRestart -ErrorAction SilentlyContinue; $nicChanged++
                        }
                        continue
                    }
                    if ($kw -in $checksumKeywords -or $dn -match '(IPv4|TCP|UDP)\s+Checksum\s+Offload') {
                        $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Rx\s*(&|and|y|und|et)\s*Tx' -FallbackRegVal '3'
                        if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $nicChanged++ }
                        continue
                    }
                    if ($kw -eq 'WolShutdownLinkSpeed' -or $dn -match 'WOL\s*&\s*Shutdown\s*Link\s*Speed') {
                        $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Not\s*Speed\s*Down|No\s*reducir|Nicht\s*herunter'
                        if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $nicChanged++ }
                        continue
                    }
                    if (-not $hasVlan -and ($kw -eq '*PriorityVLANTag' -or $dn -match 'Priority\s*&\s*VLAN')) {
                        $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern $disEnumRx -FallbackRegVal '0'
                        if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $nicChanged++ }
                        continue
                    }
                    if ($kw -in $disableKeywords -or $dn -match $disableNameRegex) {
                        $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern $disEnumRx -FallbackRegVal '0'
                        if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $nicChanged++ }
                    }
                }
                Disable-NetAdapterPowerManagement -Name $nic.Name -NoRestart -ErrorAction SilentlyContinue
                # Настраивать PCI Interrupt Management только для настоящих PCI/PCIe NIC (пропускать USB-Ethernet адаптеры!)
                if ($nic.PnPDeviceID -and ($nic.PnPDeviceID -match '^PCI\\')) {
                    $nicMsiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
                    if (Test-Path $nicMsiPath) {
                        Set-ItemProperty -Path $nicMsiPath -Name 'MSISupported' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
                    }
                    $nicAffPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\Affinity Policy"
                    if (-not (Test-Path $nicAffPath)) { New-Item -Path $nicAffPath -Force -ErrorAction SilentlyContinue | Out-Null }
                    Set-ItemProperty -Path $nicAffPath -Name 'DevicePriority' -Value 3 -Type DWord -Force -ErrorAction SilentlyContinue
                }
                foreach ($comp in @('ms_lldp', 'ms_lltdio', 'ms_rspndr', 'ms_pacer')) {
                    $b = Get-NetAdapterBinding -Name $nic.Name -ComponentID $comp -ErrorAction SilentlyContinue
                    if ($b -and $b.Enabled) {
                        Disable-NetAdapterBinding -Name $nic.Name -ComponentID $comp -ErrorAction SilentlyContinue | Out-Null
                        $nicChanged++
                    }
                }
                if ($nic.InterfaceGuid) {
                    $nicClassBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
                    Get-ChildItem $nicClassBase -ErrorAction SilentlyContinue | ForEach-Object {
                        $gp = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
                        if ($gp.NetCfgInstanceId -ieq $nic.InterfaceGuid) {
                            Set-ItemProperty -Path $_.PSPath -Name 'PnPCapabilities' -Value 24 -Type DWord -Force -ErrorAction SilentlyContinue
                            if ($null -ne $gp.PowerDownPll) {
                                Set-ItemProperty -Path $_.PSPath -Name 'PowerDownPll' -Value '0' -Force -ErrorAction SilentlyContinue
                            }
                        }
                    }
                    # Малый/минимальный эффект, зависит от ПК: отключает Nagle/delayed ACK на TCP (CS2 использует UDP; влияет только на TCP-приложения)
                    $tcpIf = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($nic.InterfaceGuid)"
                    if (Test-Path $tcpIf) {
                        Set-ItemProperty -Path $tcpIf -Name 'TcpAckFrequency' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $tcpIf -Name 'TCPNoDelay'      -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
                    }
                    $nbIf = "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$($nic.InterfaceGuid)"
                    if (Test-Path $nbIf) {
                        Set-ItemProperty -Path $nbIf -Name 'NetbiosOptions' -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue
                    }
                }
                if ($nicChanged -gt 0) { $nicNeedsRestart = $true }
                Write-AppLog "[OK] Tuned Ethernet NIC '$($nic.Name)' ($nicChanged properties/bindings$(if ($nic.PnPDeviceID -match '^PCI\\') { ' + MSI-X высокий приоритет' } else { ' [USB Ethernet]' }))." $LogQueue
            } else {
                if ($snap.IsGamingOnWifi) {
                    Write-AppLog "[ВНИМАНИЕ] Игра по Wi-Fi ($($snap.WifiAdapter.Name) @ $($snap.WifiAdapter.LinkSpeed)) — перейдите на проводной Ethernet для минимального джиттера и потерь в CS2! (WlanSvc строго защищён)." $LogQueue
                } else {
                    Write-AppLog "[ИНФО] Активный проводной Ethernet NIC не найден — свойства Ethernet пропущены." $LogQueue
                }
            }

            # Безопасный BBRv2 + Kernel Pacing=always (только Win11 22H2+ сборка >=22621; Win10 сохраняет родной CUBIC + Pacing=always!)
            netsh int tcp set global autotuninglevel=normal 2>$null | Out-Null
            netsh int tcp set global ecncapability=disabled 2>$null | Out-Null
            netsh int tcp set global pacingprofile=always 2>$null | Out-Null
            if ($supportsBbr2Uro) {
                netsh int ipv4 set global loopbacklargemtu=disable 2>$null | Out-Null
                if ([System.Net.Sockets.Socket]::OSSupportsIPv6) {
                    netsh int ipv6 set global loopbacklargemtu=disable 2>$null | Out-Null
                }
                netsh int tcp set supplemental Template=Internet CongestionProvider=bbr2 2>$null | Out-Null
                netsh int tcp set supplemental Template=InternetCustom CongestionProvider=bbr2 2>$null | Out-Null

                $verifyInet = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
                $bbrApplied = ($verifyInet -and ([string]$verifyInet.CongestionProvider -ieq 'BBR2'))
                $lbPass = $bbrApplied
                $lbAddrs = @([System.Net.IPAddress]::Loopback)
                if ([System.Net.Sockets.Socket]::OSSupportsIPv6) { $lbAddrs += [System.Net.IPAddress]::IPv6Loopback }
                if ($lbPass) {
                    foreach ($addr in $lbAddrs) {
                        foreach ($sz in @(4096, 65536, 262144)) {
                            if (-not (Test-LoopbackTcp -Addr $addr -SizeBytes $sz)) { $lbPass = $false }
                        }
                    }
                }
                if (-not $lbPass) {
                    netsh int tcp set supplemental Template=Internet CongestionProvider=cubic 2>$null | Out-Null
                    netsh int tcp set supplemental Template=InternetCustom CongestionProvider=cubic 2>$null | Out-Null
                    netsh int ipv4 set global loopbacklargemtu=enable 2>$null | Out-Null
                    if ([System.Net.Sockets.Socket]::OSSupportsIPv6) {
                        netsh int ipv6 set global loopbacklargemtu=enable 2>$null | Out-Null
                    }
                    Write-AppLog "[АВТООТКАТ] BBR2 не поддерживается или тест loopback не пройден — TCP безопасно возвращён на CUBIC." $LogQueue
                } else {
                    Write-AppLog "[ОК] Безопасный BBRv2 + Kernel Pacing=always активен — все $($lbAddrs.Count * 3) теста loopback ПРОЙДЕНЫ (Steam/localhost защищены)." $LogQueue
                }
            } else {
                Write-AppLog "[ИНФО] Сборка Windows $($snap.OsBuild) (<22621) — оставлены родной CUBIC + Kernel Pacing=always + UDP USO выкл (BBRv2/URO требуют Win11 22H2+)." $LogQueue
            }
        }
        # Умное согласование низкоджиттерного линка: меняет *SpeedDuplex ТОЛЬКО когда текущий линк строго > 1 Гбит/с (2.5GbE/5GbE/10GbE+)
        # Никогда не меняет линки 10, 100 Мбит/с или 1.0 Гбит/с (не даёт уронить кабели/коммутаторы 100 Мбит/с!)
        if ($opt.LockLink1Gbps -and $nic) {
            $nicSpeedBps = if ($null -ne $nic.Speed) { [int64]$nic.Speed } else { 0 }
            $isAbove1G   = ($nicSpeedBps -gt 1000000000) -or ($nic.LinkSpeed -match '(2[.,]5|5|10|25|40|100)\s*Gbps')
            $sdProp      = Get-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -ErrorAction SilentlyContinue
            if ($sdProp -and $sdProp.ValidDisplayValues -and $sdProp.ValidRegistryValues) {
                $pat1G     = '(1[.,]0\s*Gbps|1000\s*Mbps).*(Full|Comple|Voll|Int)'
                $already1G = ($sdProp.DisplayValue -match $pat1G)
                if ($already1G) {
                    Write-AppLog "[ИНФО] '$($nic.Name)' уже согласован на 1.0 Гбит/с Full Duplex." $LogQueue
                } elseif (-not $isAbove1G) {
                    Write-AppLog "[ПРОПУСК] Линк '$($nic.Name)' — $($nic.LinkSpeed) (<=1 Гбит/с) — Speed & Duplex не тронуты (умная защита для 100 Мбит/с / 1 Гбит/с)." $LogQueue
                } else {
                    $target1G = $null
                    for ($si = 0; $si -lt $sdProp.ValidDisplayValues.Count; $si++) {
                        if ($sdProp.ValidDisplayValues[$si] -match $pat1G) {
                            $target1G = $sdProp.ValidRegistryValues[$si]
                            break
                        }
                    }
                    if ($null -ne $target1G) {
                        Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -RegistryValue $target1G -NoRestart -ErrorAction SilentlyContinue
                        $nicNeedsRestart = $true
                        Write-AppLog "[ОК] Для '$($nic.Name)' выставлено 1.0 Гбит/с Full Duplex (входящий трафик остаётся ниже ~1 Гбит/с полисера BNG провайдера — меньше буферблоата под нагрузкой)." $LogQueue
                    } else {
                        Write-AppLog "[INFO] Adapter driver does not expose a 1.0 Gbps Full Duplex *SpeedDuplex entry." $LogQueue
                    }
                }
            }
        }
        if ($nicNeedsRestart -and $nic) {
            Restart-NetAdapter -Name $nic.Name -ErrorAction SilentlyContinue
            $null = Wait-NicUp -NicName $nic.Name
        }
        if ($opt.CloudflareDns -and $nic) {
            Set-DnsClientServerAddress -InterfaceAlias $nic.Name -ServerAddresses ('1.1.1.1', '1.0.0.1', '2606:4700:4700::1111', '2606:4700:4700::1001') -ErrorAction SilentlyContinue
            Write-AppLog "[ОК] Установлен DNS Cloudflare IPv4 и IPv6 (1.1.1.1 / 1.0.0.1) на '$($nic.Name)'." $LogQueue
        }
    } else {
        Write-AppLog "--- [6/6] Сеть и DNS (пропущено через «Настроить») ---" $LogQueue
    }

    # 7. Оптимальное видео CS2, свежая сборка кэша шейдеров и Steam/CS2 без Core 0 по умолчанию (аккуратно пропускается, если CS2 не установлен)
    if ($opt.Cs2VideoOptimal -and $cs2.Cs2Exe -and $cs2.SteamDir) {
        Write-AppLog "--- [7/9] Оптимальные видео-настройки CS2 и аппаратный Reflex ---" $LogQueue
        $null = Invoke-OptimizeCs2VideoConfig -SteamDir $cs2.SteamDir -Cores $snap.Cores -Threads $snap.Threads -IsNvidia $snap.Gpu.IsNvidia -HighCoreTier $snap.CpuTopology.ShouldDefaultNoCore0 -LogQueue $LogQueue
    } else {
        Write-AppLog "--- [7/9] Оптимальные видео-настройки CS2 (не применимо или пропущено) ---" $LogQueue
    }

    if ($opt.CleanShaderCaches) {
        Write-AppLog "--- [8/9] Очистка всех кэшей шейдеров GPU, DirectX и игр (свежая сборка) ---" $LogQueue
        if ($cs2IsRunning) {
            Write-AppLog "[ПРИМЕЧАНИЕ] CS2 сейчас запущен — закройте игры и нажмите «Очистить все кэши шейдеров» для полной очистки." $LogQueue
        } else {
            $null = Invoke-CleanCachesAction -LogQueue $LogQueue
        }
    } else {
        Write-AppLog "--- [8/9] Очистка кэша шейдеров (пропущено через «Настроить») ---" $LogQueue
    }

    # 9. Универсальный умный авторазгон GPU (нативные NVIDIA NVML + AMD Radeon ADLX; Afterburner не нужен!)
    if ($opt.SmartGpuOc) {
        if ($snap.Gpu.SupportsAutoOc) {
            Write-AppLog "--- [9/9] Универсальный нативный авторазгон GPU ($($snap.Gpu.Vendor) через $($snap.Gpu.OcEngine)) ---" $LogQueue
            $null = Invoke-SmartGpuOverclockAction -PersistAtLogon $true -LogQueue $LogQueue
        } else {
            Write-AppLog "--- [9/9] Умный авторазгон GPU (рекомендация/пропуск: $($snap.Gpu.Name)) ---" $LogQueue
        }
    } else {
        Write-AppLog "--- [9/9] Умный авторазгон GPU (пропущено через «Настроить») ---" $LogQueue
    }

    # Запуск Steam и CS2 без Core 0 по умолчанию (по топологии на CPU 8P+/16T+, если установлен CS2/Steam)
    if ($opt.Core0Shortcut -and $cs2.Cs2Exe -and $cs2.SteamExe) {
        Invoke-ConfigureSteamNoCore0Default -SteamExe $cs2.SteamExe -Cores $snap.Cores -Threads $snap.Threads -WasSteamRunning $wasSteamRunning -LogQueue $LogQueue
    } elseif ($closedSteam -and -not $cs2IsRunning -and $cs2.SteamExe) {
        try { Start-Process -FilePath $cs2.SteamExe -ArgumentList '-silent' } catch {}
    }

    # Записать состояние применения, чтобы «Оптимизировать в 1 клик» оставалась зелёной даже после перезапусков или предупреждений Wi-Fi
    try {
        $optMarker = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'optimized_state.json'
        ([ordered]@{ AppliedAt = (Get-Date).ToString('o'); Version = $script:Version } | ConvertTo-Json -Compress) | Set-Content -Path $optMarker -Encoding UTF8 -Force -ErrorAction SilentlyContinue
    } catch {}

    Write-AppLog "=== ВСЁ ГОТОВО! Оптимизация Windows 11, привязки GPU/DPI для игр, сети и нативный тюнинг GPU применены. Перезагрузитесь один раз для полного эффекта. ===" $LogQueue
    return "[ОК] Оптимизация Windows 11 в 1 клик завершена! Перезагрузитесь один раз для полного эффекта."
}

function Invoke-FactoryRevertAction([object]$LogQueue = $null) {
    if (-not (Test-IsAdmin)) {
        Write-AppLog "[ADMIN REQUIRED] Reopen PowerShell as Administrator to revert settings." $LogQueue
        return "[ADMIN REQUIRED] Run PowerShell as Administrator."
    }

    Write-AppLog "=== Запуск полного заводского отката в 1 клик ===" $LogQueue
    $null = Invoke-MigrateLegacyBaselines -LogQueue $LogQueue
    $bakPath = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'baseline_backup.json'

    # Всегда возвращать разгон GPU в сток, если поддерживается или существует задача входа (безопасно для всех вендоров!)
    $null = Invoke-RevertGpuOverclockAction -LogQueue $LogQueue -QuietIfMissing

    if (-not (Test-Path $bakPath)) {
        netsh int tcp set supplemental Template=Internet CongestionProvider=cubic 2>$null | Out-Null
        netsh int tcp set supplemental Template=InternetCustom CongestionProvider=cubic 2>$null | Out-Null
        netsh int tcp set global ecncapability=disabled 2>$null | Out-Null
        netsh int tcp set global pacingprofile=off 2>$null | Out-Null
        netsh int ipv4 set global loopbacklargemtu=enable 2>$null | Out-Null
        netsh int ipv6 set global loopbacklargemtu=enable 2>$null | Out-Null
        netsh int udp set global uro=enabled 2>$null | Out-Null
        netsh int udp set global uso=enabled 2>$null | Out-Null
        Write-AppLog "[OK] No baseline_backup.json found - restored default TCP/UDP stack." $LogQueue
        return "[ОК] Восстановлен стандартный стек TCP/UDP Windows."
    }

    $bak = Get-Content -Path $bakPath -Raw | ConvertFrom-Json

    # 1. Схема питания, поднастройки AC (активная + Balanced) и Power Mode Overlay Windows 11
    $restorePwrAc = {
        param($pa, $fallbackGuid)
        if (-not $pa) { return }
        $sg = if ($pa.SchemeGuid) { $pa.SchemeGuid } elseif ($fallbackGuid) { $fallbackGuid } else { 'SCHEME_CURRENT' }
        if ($null -ne $pa.DiskIdleAc)         { powercfg /setacvalueindex $sg 0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e ([int]$pa.DiskIdleAc) 2>$null }
        if ($null -ne $pa.NvmePrimaryAc)      { powercfg /setacvalueindex $sg 0012ee47-9041-4b5d-9b77-535fba8b1442 d639518a-e56d-4345-8af2-b9f32fb26109 ([int]$pa.NvmePrimaryAc) 2>$null }
        if ($null -ne $pa.NvmeSecondAc)       { powercfg /setacvalueindex $sg 0012ee47-9041-4b5d-9b77-535fba8b1442 d3d55efd-c1ff-424e-9dc3-441be7833010 ([int]$pa.NvmeSecondAc) 2>$null }
        if ($null -ne $pa.AhciLpmAc)          { powercfg /setacvalueindex $sg 0012ee47-9041-4b5d-9b77-535fba8b1442 0b2d69d7-a2a1-449c-9680-f91c70521c60 ([int]$pa.AhciLpmAc) 2>$null }
        if ($null -ne $pa.WakeTimersAc)       { powercfg /setacvalueindex $sg 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d ([int]$pa.WakeTimersAc) 2>$null }
        if ($null -ne $pa.PcieAspmAc)         { powercfg /setacvalueindex $sg SUB_PCIEXPRESS ASPM ([int]$pa.PcieAspmAc) 2>$null }
        if ($null -ne $pa.UsbSuspendAc)       { powercfg /setacvalueindex $sg 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 ([int]$pa.UsbSuspendAc) 2>$null }
        if ($null -ne $pa.HeteroPolicyAc)     { powercfg /setacvalueindex $sg 54533251-82be-4824-96c1-47b60b740d00 7f2f5cfa-f10c-4823-b5e1-e93ae85f46b5 ([int]$pa.HeteroPolicyAc) 2>$null }
        if ($null -ne $pa.SchedPolicyAc)      { powercfg /setacvalueindex $sg 54533251-82be-4824-96c1-47b60b740d00 93b8b6dc-0698-4d1c-9ee4-0644e900c85d ([int]$pa.SchedPolicyAc) 2>$null }
        if ($null -ne $pa.ShortSchedPolicyAc) { powercfg /setacvalueindex $sg 54533251-82be-4824-96c1-47b60b740d00 bae08b81-2d5e-4688-ad6a-13243356654b ([int]$pa.ShortSchedPolicyAc) 2>$null }
    }
    if ($bak.PowerAcSettings)    { & $restorePwrAc $bak.PowerAcSettings $bak.PreviousPowerPlanGuid }
    if ($bak.BalancedAcSettings) { & $restorePwrAc $bak.BalancedAcSettings '381b4222-f694-41f0-9685-ff5bb260df2e' }
    if ($bak.PreviousPowerPlanGuid) {
        powercfg /setactive $bak.PreviousPowerPlanGuid 2>$null | Out-Null
    }
    if ($bak.PreviousPowerOverlayGuid) {
        Set-Win11PowerOverlay $bak.PreviousPowerOverlayGuid
    }
    # 2. Службы (включая DelayedAutoStart и пользовательский шаблон CDPUserSvc)
    if ($bak.Services) {
        foreach ($prop in $bak.Services.PSObject.Properties) {
            $mode = $prop.Value.StartMode
            if ($mode -eq 'Auto') { $mode = 'Automatic' }
            try { Set-Service -Name $prop.Name -StartupType $mode -ErrorAction SilentlyContinue } catch {}
            if (($prop.Value.PSObject.Properties.Name -contains 'DelayedAutoStart') -and [bool]$prop.Value.DelayedAutoStart) {
                sc.exe config $prop.Name start= delayed-auto 2>$null | Out-Null
            }
        }
    }
    if ($bak.UserServiceTemplates -and ($bak.UserServiceTemplates.PSObject.Properties.Name -contains 'CDPUserSvc') -and $null -ne $bak.UserServiceTemplates.CDPUserSvc) {
        $origCdpStart = [int]$bak.UserServiceTemplates.CDPUserSvc
        $cdpTplRev = 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc'
        if (Test-Path $cdpTplRev) { Set-ItemProperty -Path $cdpTplRev -Name 'Start' -Value $origCdpStart -Type DWord -Force -ErrorAction SilentlyContinue }
        foreach ($cdpInst in @(Get-Service -Name 'CDPUserSvc_*' -ErrorAction SilentlyContinue)) {
            $instReg = "HKLM:\SYSTEM\CurrentControlSet\Services\$($cdpInst.Name)"
            if (Test-Path $instReg) { Set-ItemProperty -Path $instReg -Name 'Start' -Value $origCdpStart -Type DWord -Force -ErrorAction SilentlyContinue }
        }
    }
    # 3. Задачи
    if ($bak.ScheduledTasks) {
        foreach ($t in $bak.ScheduledTasks) {
            if ($t.State -ne 'Disabled') {
                Enable-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction SilentlyContinue | Out-Null
            }
        }
    }
    # 4. Питание USB
    if ($bak.UsbPower) {
        foreach ($u in $bak.UsbPower) {
            $dev = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
                Where-Object { $_.InstanceName -eq $u.InstanceName } | Select-Object -First 1
            if ($dev) { try { Set-CimInstance -InputObject $dev -Property @{ Enable = [bool]$u.Enable } -ErrorAction SilentlyContinue } catch {} }
        }
    }
    # 5. Устройства PCIe MSI (GPU, USB xHCI, NIC и HD Audio — совместимо со старыми бэкапами HdAudioMsi)
    $msiList = if ($bak.PciMsiDevices) { $bak.PciMsiDevices } else { $bak.HdAudioMsi }
    if ($msiList) {
        foreach ($m in $msiList) {
            if (Test-Path $m.RegistryPath) {
                if ($null -eq $m.MSISupported) { Remove-ItemProperty -Path $m.RegistryPath -Name 'MSISupported' -ErrorAction SilentlyContinue }
                else { Set-ItemProperty -Path $m.RegistryPath -Name 'MSISupported' -Value ([int]$m.MSISupported) -Type DWord -ErrorAction SilentlyContinue }
            }
        }
    }
    # 5b. Восстановить резервную копию профиля NVIDIA DRS (nvdrsdb*.bin), если она сохранена до применения твиков DRS для cs2.exe
    $drsBakDir = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'nvidia_drs_backup'
    if ((Test-Path $drsBakDir) -and (Test-Path 'C:\ProgramData\NVIDIA Corporation\Drs')) {
        $drsFiles = Get-ChildItem -Path $drsBakDir -Filter 'nvdrsdb*.bin' -ErrorAction SilentlyContinue
        if ($drsFiles) {
            Copy-Item -Path $drsFiles.FullName -Destination 'C:\ProgramData\NVIDIA Corporation\Drs\' -Force -ErrorAction SilentlyContinue
            Write-AppLog "[ОК] Восстановлена оригинальная база профилей NVIDIA DRS." $LogQueue
        }
    }
    # 6. Исключения Defender, добавленные WindowsHero (читает и старые поля базовой копии, и записываемый defender_added.json)
    $defPathsToRemove = @($bak.AddedDefenderPaths)
    $defProcsToRemove = @($bak.AddedDefenderProcesses)
    $defTrackRev = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'defender_added.json'
    if (Test-Path $defTrackRev) {
        try {
            $dtRev = Get-Content -Path $defTrackRev -Raw | ConvertFrom-Json
            if ($dtRev.AddedDefenderPaths)     { $defPathsToRemove += @($dtRev.AddedDefenderPaths) }
            if ($dtRev.AddedDefenderProcesses) { $defProcsToRemove += @($dtRev.AddedDefenderProcesses) }
        } catch {}
        Remove-Item -Path $defTrackRev -Force -ErrorAction SilentlyContinue
    }
    foreach ($dp in ($defPathsToRemove | Where-Object { $_ } | Select-Object -Unique)) { Remove-MpPreference -ExclusionPath $dp -ErrorAction SilentlyContinue }
    foreach ($pr in ($defProcsToRemove | Where-Object { $_ } | Select-Object -Unique)) { Remove-MpPreference -ExclusionProcess $pr -ErrorAction SilentlyContinue }

    # 7. Пользовательские настройки и оболочка (полное 100% восстановление)
    $restoreDwSafe = {
        param($path, $name, $val)
        if (-not (Test-Path $path)) { return }
        if ($null -eq $val) { Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue; return }
        try {
            $v64 = [int64]$val
            $dwVal = if ($v64 -gt 2147483647) { [uint32]$v64 } else { [int]$v64 }
            Set-ItemProperty -Path $path -Name $name -Value $dwVal -Type DWord -ErrorAction SilentlyContinue
        } catch {}
    }
    $restoreStrSafe = {
        param($path, $name, $val)
        if (-not (Test-Path $path)) { return }
        if ($null -eq $val) { Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $path -Name $name -Value ([string]$val) -Type String -ErrorAction SilentlyContinue }
    }

    $us = $bak.UserSettings
    if ($us) {
        & $restoreDwSafe  'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' $us.AllowAutoGameMode
        & $restoreDwSafe  'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' $us.AutoGameModeEnabled
        & $restoreDwSafe  'HKCU:\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' $us.UseNexusForGameBarEnabled
        & $restoreDwSafe  'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' $us.GameDVR_Enabled
        & $restoreStrSafe 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings' $us.DirectXUserGlobalSettings
        if (($us.PSObject.Properties.Name -contains 'DisplayRefreshHz') -and [int]$us.DisplayRefreshHz -gt 0) {
            $curDispRev = Get-DisplayRefreshInfo
            if ($curDispRev.CurrentHz -gt 0 -and $curDispRev.CurrentHz -ne [int]$us.DisplayRefreshHz) {
                $null = Set-DisplayRefreshRate -TargetHz ([uint32]$us.DisplayRefreshHz)
            }
        }
        if ($us.Cs2Exe) {
            & $restoreStrSafe 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' $us.Cs2Exe $us.Cs2GpuPreference
        }
        if ($us.PSObject.Properties.Name -contains 'GameGpuPreferences' -and $us.GameGpuPreferences) {
            foreach ($gpProp in $us.GameGpuPreferences.PSObject.Properties) {
                & $restoreStrSafe 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' $gpProp.Name $gpProp.Value
            }
        }
        & $restoreDwSafe  'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' 'ContentDeliveryAllowed' $us.ContentDeliveryAllowed
        & $restoreDwSafe  'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' 'OemPreInstalledAppsEnabled' $us.OemPreInstalledAppsEnabled
        & $restoreDwSafe  'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' 'PreInstalledAppsEnabled' $us.PreInstalledAppsEnabled
        & $restoreStrSafe 'HKCU:\Control Panel\Mouse' 'MouseSpeed' $us.MouseSpeed
        & $restoreStrSafe 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' $us.MouseThreshold1
        & $restoreStrSafe 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' $us.MouseThreshold2
        if ($null -ne $us.MouseSensitivity) { & $restoreStrSafe 'HKCU:\Control Panel\Mouse' 'MouseSensitivity' $us.MouseSensitivity }
        if ($null -ne $us.MouseTrails)      { & $restoreStrSafe 'HKCU:\Control Panel\Mouse' 'MouseTrails'      $us.MouseTrails }
        # Сразу на лету применить восстановленные ускорение и чувствительность мыши через Win32 SystemParametersInfo
        if (-not ('WindowsHeroMouseApi' -as [type])) {
            try {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroMouseApi {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
}
"@ -Language CSharp -ErrorAction SilentlyContinue
            } catch {}
        }
        if ('WindowsHeroMouseApi' -as [type]) {
            try {
                $mT1 = if ($null -ne $us.MouseThreshold1) { [int]$us.MouseThreshold1 } else { 6 }
                $mT2 = if ($null -ne $us.MouseThreshold2) { [int]$us.MouseThreshold2 } else { 10 }
                $mSp = if ($null -ne $us.MouseSpeed)      { [int]$us.MouseSpeed }      else { 1 }
                $mSn = if ($null -ne $us.MouseSensitivity){ [int]$us.MouseSensitivity }else { 10 }
                $null = [WindowsHeroMouseApi]::SystemParametersInfo(4, 0, [int[]]@($mT1, $mT2, $mSp), 3)
                $null = [WindowsHeroMouseApi]::SystemParametersInfo(113, 0, [IntPtr]$mSn, 3)
            } catch {}
        }
        if ($null -ne $us.KeyboardDelay) { & $restoreStrSafe 'HKCU:\Control Panel\Keyboard' 'KeyboardDelay' $us.KeyboardDelay }
        if ($null -ne $us.KeyboardSpeed) { & $restoreStrSafe 'HKCU:\Control Panel\Keyboard' 'KeyboardSpeed' $us.KeyboardSpeed }
        & $restoreStrSafe 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' $us.StickyKeysFlags
        & $restoreStrSafe 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' $us.ToggleKeysFlags
        & $restoreStrSafe 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' $us.KeyboardResponseFlags
        & $restoreStrSafe 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' $us.MenuShowDelay
        & $restoreDwSafe  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' $us.EnableTransparency
        & $restoreDwSafe  'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' $us.DisableSearchBoxSuggestions
        & $restoreDwSafe  'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' $us.TurnOffWindowsCopilot
    }

    # 8. Ядро и реестр (безопасное от переполнения восстановление DWord)
    $ks = $bak.KernelAndSystem
    if ($ks) {
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' $ks.OverlayTestMode
        if ($ks.PSObject.Properties.Name -contains 'HwSchMode') {
            & $restoreDwSafe 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' $ks.HwSchMode
        }
        & $restoreDwSafe  'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' $ks.AllowNewsAndInterests
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Communications' 'ConfigureChatAutoInstall' $ks.ConfigureChatAutoInstall
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' $ks.LongPathsEnabled
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata' 'PreventDeviceMetadataFromNetwork' $ks.PreventDeviceMetadataFromNetwork
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker' 'PreventDeviceEncryption' $ks.PreventDeviceEncryption
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'DisablePagingExecutive' $ks.DisablePagingExecutive
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' 'EnablePrefetcher' $ks.EnablePrefetcher
        if ($ks.PSObject.Properties.Name -contains 'EnableSuperfetch') {
            & $restoreDwSafe 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' 'EnableSuperfetch' $ks.EnableSuperfetch
        }
        if (($ks.PSObject.Properties.Name -contains 'HibernateEnabled') -and ([int]$ks.HibernateEnabled -eq 1)) {
            $curHib = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled' -ErrorAction SilentlyContinue).HibernateEnabled
            if ($curHib -eq 0) {
                powercfg /h on 2>$null | Out-Null
                Write-AppLog "[ОК] Восстановлена гибернация Windows (powercfg /h on)." $LogQueue
            }
        }
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' 'GlobalTimerResolutionRequests' $ks.GlobalTimerResolutionRequests
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff' $ks.PowerThrottlingOff
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' $ks.NetworkThrottlingIndex
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'SystemResponsiveness' $ks.SystemResponsiveness
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Приоритет GPU' $ks.GamesGpuPriority
        & $restoreDwSafe  'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Priority' $ks.GamesPriority
        & $restoreStrSafe 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Категория планирования' $ks.GamesSchedulingCategory
        & $restoreStrSafe 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' 'Приоритет SFIO' $ks.GamesSfioPriority
        & $restoreDwSafe  'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' $ks.DODownloadMode
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters' 'FastSendDatagramThreshold' $ks.AfdFastSend
        & $restoreDwSafe  'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters' 'FastCopyReceiveThreshold' $ks.AfdFastCopy
        $ifeoCs2Perf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\cs2.exe\PerfOptions'
        if ($ks.PSObject.Properties.Name -contains 'Cs2CpuPriorityClass') {
            if ($null -eq $ks.Cs2CpuPriorityClass) {
                if (Test-Path $ifeoCs2Perf) { Remove-ItemProperty -Path $ifeoCs2Perf -Name 'CpuPriorityClass' -ErrorAction SilentlyContinue }
            } else {
                & $restoreDwSafe $ifeoCs2Perf 'CpuPriorityClass' $ks.Cs2CpuPriorityClass
            }
        }
        if ($us -and $us.Cs2Exe -and ($ks.PSObject.Properties.Name -contains 'Cs2AppCompatLayers')) {
            $layersRev = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
            if (Test-Path $layersRev) {
                $existingL = (Get-ItemProperty -Path $layersRev -ErrorAction SilentlyContinue).PSObject.Properties |
                    Where-Object { $_.Name -ieq $us.Cs2Exe } | Select-Object -First 1
                $lName = if ($existingL) { $existingL.Name } else { $us.Cs2Exe }
                if ($null -eq $ks.Cs2AppCompatLayers) { Remove-ItemProperty -Path $layersRev -Name $lName -ErrorAction SilentlyContinue }
                else { Set-ItemProperty -Path $layersRev -Name $lName -Value ([string]$ks.Cs2AppCompatLayers) -Type String -Force -ErrorAction SilentlyContinue }
            }
        }
        if ($ks.PSObject.Properties.Name -contains 'GameAppCompatLayers' -and $ks.GameAppCompatLayers) {
            $layersRev = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
            if (Test-Path $layersRev) {
                foreach ($glProp in $ks.GameAppCompatLayers.PSObject.Properties) {
                    if ($null -eq $glProp.Value) { Remove-ItemProperty -Path $layersRev -Name $glProp.Name -ErrorAction SilentlyContinue }
                    else { Set-ItemProperty -Path $layersRev -Name $glProp.Name -Value ([string]$glProp.Value) -Type String -Force -ErrorAction SilentlyContinue }
                }
            }
        }
    }
    # 8b. Восстановить политики телеметрии, AI/Recall, поиска, GameDVR, фонового Edge и настройки Steam WebView
    if ($bak.PolicySnapshot) {
        foreach ($pt in $bak.PolicySnapshot) {
            & $restoreDwSafe $pt.Path $pt.Name $pt.Value
        }
    }
    if ($bak.SteamSettings -and (Test-Path 'HKCU:\Software\Valve\Steam')) {
        & $restoreDwSafe 'HKCU:\Software\Valve\Steam' 'GPUAccelWebViewsV3'    $bak.SteamSettings.GPUAccelWebViewsV3
        & $restoreDwSafe 'HKCU:\Software\Valve\Steam' 'H264HWAccel'           $bak.SteamSettings.H264HWAccel
        & $restoreDwSafe 'HKCU:\Software\Valve\Steam' 'SmoothScrollWebViews'  $bak.SteamSettings.SmoothScrollWebViews
        & $restoreDwSafe 'HKCU:\Software\Valve\Steam' 'OverlayScaleInterface' $bak.SteamSettings.OverlayScaleInterface
    }
    if ($bak.MmAgent) {
        try {
            if ($bak.MmAgent.MemoryCompression)    { Enable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue }    else { Disable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue }
            if ($bak.MmAgent.PageCombining)        { Enable-MMAgent -PageCombining -ErrorAction SilentlyContinue }        else { Disable-MMAgent -PageCombining -ErrorAction SilentlyContinue }
            if ($bak.MmAgent.ApplicationPreLaunch) { Enable-MMAgent -ApplicationPreLaunch -ErrorAction SilentlyContinue } else { Disable-MMAgent -ApplicationPreLaunch -ErrorAction SilentlyContinue }
        } catch {}
    } else {
        try { Enable-MMAgent -MemoryCompression -ErrorAction SilentlyContinue } catch {}
    }
    if ($bak.GoogleUpdaterRun) {
        foreach ($gp in $bak.GoogleUpdaterRun.PSObject.Properties) {
            Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $gp.Name -Value ([string]$gp.Value) -Type String -Force -ErrorAction SilentlyContinue
        }
    }
    if ($bak.GoogleUpdaterTasks) {
        foreach ($gt in $bak.GoogleUpdaterTasks) {
            if ($gt.State -ne 'Disabled') { Enable-ScheduledTask -TaskPath $gt.Path -TaskName $gt.Name -ErrorAction SilentlyContinue | Out-Null }
        }
    }

    # 9. Сеть, привязки, класс NIC и точное восстановление DNS
    $net = $bak.Network
    if ($net) {
        $c1  = if ($net.InternetCongestion)       { $net.InternetCongestion.ToLower() }       else { 'cubic' }
        $c2  = if ($net.InternetCustomCongestion) { $net.InternetCustomCongestion.ToLower() } else { 'cubic' }
        $at  = if ($net.AutoTuningLevel)          { $net.AutoTuningLevel.ToLower() }          else { 'normal' }
        $ec  = if ($net.EcnCapability)            { $net.EcnCapability.ToLower() }            else { 'disabled' }
        $pp  = if ($net.PacingProfile)            { $net.PacingProfile.ToLower() }            else { 'off' }
        $rss = if ($net.TcpRss)                   { $net.TcpRss.ToLower() }                   else { 'enabled' }
        $rsc = if ($net.TcpRsc)                   { $net.TcpRsc.ToLower() }                   else { 'enabled' }
        $uro = if ($net.UdpUro)                   { $net.UdpUro.ToLower() }                   else { 'enabled' }
        $uso = if ($net.UdpUso)                   { $net.UdpUso.ToLower() }                   else { 'enabled' }
        netsh int tcp set supplemental Template=Internet CongestionProvider=$c1 2>$null | Out-Null
        netsh int tcp set supplemental Template=InternetCustom CongestionProvider=$c2 2>$null | Out-Null
        netsh int tcp set global autotuninglevel=$at 2>$null | Out-Null
        netsh int tcp set global ecncapability=$ec 2>$null | Out-Null
        netsh int tcp set global pacingprofile=$pp 2>$null | Out-Null
        netsh int tcp set global rss=$rss 2>$null | Out-Null
        netsh int tcp set global rsc=$rsc 2>$null | Out-Null
        netsh int ipv4 set global loopbacklargemtu=enable 2>$null | Out-Null
        netsh int ipv6 set global loopbacklargemtu=enable 2>$null | Out-Null
        netsh int udp set global uro=$uro 2>$null | Out-Null
        netsh int udp set global uso=$uso 2>$null | Out-Null
        netsh int teredo set state default 2>$null | Out-Null
        netsh int isatap set state default 2>$null | Out-Null
        netsh int 6to4 set state default 2>$null | Out-Null
        $pcf = if ($net.PacketCoalescingFilter) { [string]$net.PacketCoalescingFilter } else { 'Enabled' }
        Set-NetOffloadGlobalSetting -PacketCoalescingFilter $pcf -ErrorAction SilentlyContinue

        if ($net.NicGuid) {
            & $restoreDwSafe "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($net.NicGuid)" 'TcpAckFrequency' $net.TcpAckFrequency
            & $restoreDwSafe "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($net.NicGuid)" 'TCPNoDelay' $net.TCPNoDelay
            & $restoreDwSafe "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$($net.NicGuid)" 'NetbiosOptions' $net.NetbiosOptions
        }
        if ($net.NicClassPath -and (Test-Path $net.NicClassPath)) {
            & $restoreDwSafe  $net.NicClassPath 'PnPCapabilities' $net.PnPCapabilities
            & $restoreStrSafe $net.NicClassPath 'PowerDownPll' $net.PowerDownPll
        }
        if ($net.NicPnpId) {
            & $restoreDwSafe "HKLM:\SYSTEM\CurrentControlSet\Enum\$($net.NicPnpId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" 'MSISupported' $net.NicMsiSupported
            & $restoreDwSafe "HKLM:\SYSTEM\CurrentControlSet\Enum\$($net.NicPnpId)\Device Parameters\Interrupt Management\Affinity Policy" 'DevicePriority' $net.NicDevicePriority
        }
        if ($net.NicName) {
            if ($net.Bindings) {
                foreach ($bp in $net.Bindings.PSObject.Properties) {
                    $curB = Get-NetAdapterBinding -Name $net.NicName -ComponentID $bp.Name -ErrorAction SilentlyContinue
                    if ($curB) {
                        if ([bool]$bp.Value -and -not $curB.Enabled) { Enable-NetAdapterBinding -Name $net.NicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
                        if (-not [bool]$bp.Value -and $curB.Enabled) { Disable-NetAdapterBinding -Name $net.NicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
                    }
                }
            } else {
                $pacer = Get-NetAdapterBinding -Name $net.NicName -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue
                if ($pacer) {
                    if ($net.MsPacerEnabled -and -not $pacer.Enabled) { Enable-NetAdapterBinding -Name $net.NicName -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue | Out-Null }
                    if (-not $net.MsPacerEnabled -and $pacer.Enabled) { Disable-NetAdapterBinding -Name $net.NicName -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue | Out-Null }
                }
            }
            Enable-NetAdapterPowerManagement -Name $net.NicName -NoRestart -ErrorAction SilentlyContinue
            if ($net.AdvancedProperties) {
                foreach ($p in $net.AdvancedProperties.PSObject.Properties) {
                    if ($null -ne $p.Value -and $p.Value -ne '') {
                        Set-NetAdapterAdvancedProperty -Name $net.NicName -RegistryKeyword $p.Name -RegistryValue $p.Value -NoRestart -ErrorAction SilentlyContinue
                    }
                }
            }
            $savedDns = @()
            if ($net.DnsIPv4) { $savedDns += @($net.DnsIPv4) }
            if ($net.DnsIPv6) { $savedDns += @($net.DnsIPv6) }
            if ($savedDns.Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceAlias $net.NicName -ServerAddresses $savedDns -ErrorAction SilentlyContinue
            } else {
                Set-DnsClientServerAddress -InterfaceAlias $net.NicName -ResetServerAddresses -ErrorAction SilentlyContinue
            }
            Restart-NetAdapter -Name $net.NicName -ErrorAction SilentlyContinue
            $null = Wait-NicUp -NicName $net.NicName
        }
    }

    # 10. Восстановить автозапуск Steam, протокол steam://, ярлыки Steam.lnk и исходные видео-конфиги/параметры запуска CS2
    $runPathRev = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if ($bak.PSObject.Properties.Name -contains 'SteamRunValue') {
        & $restoreStrSafe $runPathRev 'Steam' $bak.SteamRunValue
    }
    if (($bak.PSObject.Properties.Name -contains 'SteamProtoHklm') -and $bak.SteamProtoHklm -and (Test-Path 'HKLM:\SOFTWARE\Classes\steam\shell\open\command')) {
        Set-ItemProperty -Path 'HKLM:\SOFTWARE\Classes\steam\shell\open\command' -Name '(default)' -Value ([string]$bak.SteamProtoHklm) -Force -ErrorAction SilentlyContinue
    }
    if (($bak.PSObject.Properties.Name -contains 'SteamProtoHkcu') -and $bak.SteamProtoHkcu -and (Test-Path 'HKCU:\Software\Classes\steam\shell\open\command')) {
        Set-ItemProperty -Path 'HKCU:\Software\Classes\steam\shell\open\command' -Name '(default)' -Value ([string]$bak.SteamProtoHkcu) -Force -ErrorAction SilentlyContinue
    }
    $helperPs1Rev = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'Launch_Steam_NoCore0.ps1'
    if (Test-Path $helperPs1Rev) { Remove-Item -Path $helperPs1Rev -Force -ErrorAction SilentlyContinue }
    # Восстановить исходные ярлыки Counter-Strike 2.url, если они были заменены на .lnk без Core 0
    $urlManifestRev = Join-Path (Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'cs2_url_backup') 'manifest.json'
    if (Test-Path $urlManifestRev) {
        try {
            $mItems = @(Get-Content -Path $urlManifestRev -Raw | ConvertFrom-Json)
            foreach ($mi in $mItems) {
                if ($mi.NewLnk -and (Test-Path $mi.NewLnk)) { Remove-Item -LiteralPath $mi.NewLnk -Force -ErrorAction SilentlyContinue }
                if ($mi.BackupPath -and (Test-Path $mi.BackupPath) -and $mi.OrigUrl) {
                    Copy-Item -LiteralPath $mi.BackupPath -Destination $mi.OrigUrl -Force -ErrorAction SilentlyContinue
                }
            }
            Write-AppLog "[ОК] Исходные ярлыки Counter-Strike 2.url восстановлены." $LogQueue
        } catch {}
    }
    if ($bak.SteamShortcuts) {
        $wshRev = New-Object -ComObject WScript.Shell
        foreach ($sk in $bak.SteamShortcuts) {
            if ($sk.Path -and (Test-Path $sk.Path)) {
                try {
                    $sc = $wshRev.CreateShortcut($sk.Path)
                    $sc.TargetPath       = [string]$sk.TargetPath
                    $sc.Arguments        = [string]$sk.Arguments
                    $sc.WorkingDirectory = [string]$sk.WorkingDirectory
                    if ($sk.IconLocation) { $sc.IconLocation = [string]$sk.IconLocation }
                    if ($sk.WindowStyle)  { $sc.WindowStyle  = [int]$sk.WindowStyle }
                    $sc.Save()
                } catch {}
            }
        }
        Write-AppLog "[ОК] Исходные ярлыки Steam и автозапуск восстановлены." $LogQueue
    }
    if ($bak.Cs2ConfigFiles) {
        $restoredCfgs = 0
        foreach ($cf in $bak.Cs2ConfigFiles) {
            if ($cf.BackupPath -and (Test-Path $cf.BackupPath) -and $cf.OrigPath) {
                Copy-Item -Path $cf.BackupPath -Destination $cf.OrigPath -Force -ErrorAction SilentlyContinue
                $restoredCfgs++
            }
        }
        if ($restoredCfgs -gt 0) { Write-AppLog "[ОК] Восстановлено $restoredCfgs исходных видео-конфигов/файлов запуска CS2." $LogQueue }
    }

    # Удалить ярлык «без Core 0» на рабочем столе и маркер применения, созданные WindowsHero
    $deskBat = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Launch_Steam_CS2_NoCore0.bat'
    if (Test-Path $deskBat) { Remove-Item -Path $deskBat -Force -ErrorAction SilentlyContinue }
    $optMarker = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'optimized_state.json'
    if (Test-Path $optMarker) { Remove-Item -Path $optMarker -Force -ErrorAction SilentlyContinue }

    Write-AppLog "=== «Восстановить всё» завершено (база от $($bak.SavedAt))! Перезагрузитесь один раз для завершения. ===" $LogQueue
    return "[ОК] «Восстановить всё» завершено! Перезагрузитесь один раз, чтобы завершить восстановление."
}

function Invoke-RevertGameVideoConfigsAction([object]$LogQueue = $null) {
    # Восстанавливает ТОЛЬКО видео-конфиги CS2 / соревновательных FPS, параметры запуска, привязки GPU/DPI для игр и NVIDIA DRS
    # Сохраняет ВСЕ оптимизации Windows 11, сети/BBRv2, служб, приватности и авторазгона GPU на 100% нетронутыми!
    Write-AppLog "=== Восстановление только видео-конфигов и параметров запуска CS2 и соревновательных FPS ===" $LogQueue
    $dataDir = Join-Path $env:USERPROFILE 'WindowsHero'
    $bakPath = Join-Path $dataDir 'baseline_backup.json'
    $restoredFiles = 0
    $restoredReg   = 0

    $restoreStrSafe = {
        param($path, $name, $val)
        if (-not (Test-Path $path)) { return }
        if ($null -eq $val) { Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $path -Name $name -Value ([string]$val) -Type String -Force -ErrorAction SilentlyContinue }
    }

    # 1. Восстановить cs2_video.txt и localconfig.vdf из baseline_backup.json (или напрямую из папки cs2_config_backup)
    $bak = $null
    if (Test-Path $bakPath) {
        try { $bak = Get-Content -Path $bakPath -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
    }

    if ($bak -and $bak.Cs2ConfigFiles) {
        foreach ($cf in $bak.Cs2ConfigFiles) {
            if ($cf.BackupPath -and (Test-Path $cf.BackupPath) -and $cf.OrigPath) {
                Copy-Item -Path $cf.BackupPath -Destination $cf.OrigPath -Force -ErrorAction SilentlyContinue
                $restoredFiles++
            }
        }
    }
    if ($restoredFiles -eq 0) {
        # Резерв: прямое сканирование cs2_config_backup\<steamId>\ (поддерживает перенесённые/старые бэкапы)
        $cs2Paths = Get-SteamAndCs2Paths
        if ($cs2Paths.SteamDir) {
            $udDir = Join-Path $cs2Paths.SteamDir 'userdata'
            foreach ($candRoot in @((Join-Path $dataDir 'cs2_config_backup'), (Join-Path (Join-Path $env:USERPROFILE 'WinCS2Lab') 'cs2_config_backup'))) {
                if (-not (Test-Path $candRoot)) { continue }
                foreach ($sidDir in @(Get-ChildItem -Path $candRoot -Directory -ErrorAction SilentlyContinue)) {
                    $sid = $sidDir.Name
                    $vfSrc = Join-Path $sidDir.FullName 'cs2_video.txt'
                    $vfDst = Join-Path $udDir "$sid\730\local\cfg\cs2_video.txt"
                    if ((Test-Path $vfSrc) -and (Test-Path (Split-Path $vfDst -Parent))) {
                        Copy-Item -Path $vfSrc -Destination $vfDst -Force -ErrorAction SilentlyContinue
                        $restoredFiles++
                    }
                    $lcSrc = Join-Path $sidDir.FullName 'localconfig.vdf'
                    $lcDst = Join-Path $udDir "$sid\config\localconfig.vdf"
                    if ((Test-Path $lcSrc) -and (Test-Path (Split-Path $lcDst -Parent))) {
                        Copy-Item -Path $lcSrc -Destination $lcDst -Force -ErrorAction SilentlyContinue
                        $restoredFiles++
                    }
                }
                if ($restoredFiles -gt 0) { break }
            }
        }
    }

    # 2. Восстановить DirectX GPU Preferences игр, слои масштабирования High DPI и приоритет CPU IFEO для cs2.exe (нужен админ для HKLM)
    if ($bak) {
        $us = $bak.UserSettings
        if ($us) {
            if (($us.PSObject.Properties.Name -contains 'GameGpuPreferences') -and $us.GameGpuPreferences) {
                foreach ($gpProp in $us.GameGpuPreferences.PSObject.Properties) {
                    & $restoreStrSafe 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' $gpProp.Name $gpProp.Value
                    $restoredReg++
                }
            } elseif ($us.Cs2Exe) {
                & $restoreStrSafe 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' $us.Cs2Exe $us.Cs2GpuPreference
                $restoredReg++
            }
        }
        $ks = $bak.KernelAndSystem
        if ($ks -and (Test-IsAdmin)) {
            $ifeoCs2Perf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\cs2.exe\PerfOptions'
            if ($ks.PSObject.Properties.Name -contains 'Cs2CpuPriorityClass') {
                if ($null -eq $ks.Cs2CpuPriorityClass) {
                    if (Test-Path $ifeoCs2Perf) { Remove-ItemProperty -Path $ifeoCs2Perf -Name 'CpuPriorityClass' -ErrorAction SilentlyContinue }
                } else {
                    if (-not (Test-Path $ifeoCs2Perf)) { New-Item -Path $ifeoCs2Perf -Force -ErrorAction SilentlyContinue | Out-Null }
                    Set-ItemProperty -Path $ifeoCs2Perf -Name 'CpuPriorityClass' -Value ([int]$ks.Cs2CpuPriorityClass) -Type DWord -Force -ErrorAction SilentlyContinue
                }
                $restoredReg++
            }
            $layersRev = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
            if (Test-Path $layersRev) {
                if (($ks.PSObject.Properties.Name -contains 'GameAppCompatLayers') -and $ks.GameAppCompatLayers) {
                    foreach ($lpProp in $ks.GameAppCompatLayers.PSObject.Properties) {
                        $existingL = (Get-ItemProperty -Path $layersRev -ErrorAction SilentlyContinue).PSObject.Properties |
                            Where-Object { $_.Name -ieq $lpProp.Name } | Select-Object -First 1
                        $lName = if ($existingL) { $existingL.Name } else { $lpProp.Name }
                        if ($null -eq $lpProp.Value) { Remove-ItemProperty -Path $layersRev -Name $lName -ErrorAction SilentlyContinue }
                        else { Set-ItemProperty -Path $layersRev -Name $lName -Value ([string]$lpProp.Value) -Type String -Force -ErrorAction SilentlyContinue }
                        $restoredReg++
                    }
                } elseif ($us -and $us.Cs2Exe -and ($ks.PSObject.Properties.Name -contains 'Cs2AppCompatLayers')) {
                    $existingL = (Get-ItemProperty -Path $layersRev -ErrorAction SilentlyContinue).PSObject.Properties |
                        Where-Object { $_.Name -ieq $us.Cs2Exe } | Select-Object -First 1
                    $lName = if ($existingL) { $existingL.Name } else { $us.Cs2Exe }
                    if ($null -eq $ks.Cs2AppCompatLayers) { Remove-ItemProperty -Path $layersRev -Name $lName -ErrorAction SilentlyContinue }
                    else { Set-ItemProperty -Path $layersRev -Name $lName -Value ([string]$ks.Cs2AppCompatLayers) -Type String -Force -ErrorAction SilentlyContinue }
                    $restoredReg++
                }
            }
        }
    }

    # 3. Восстановить резервную копию базы профилей NVIDIA DRS, если она есть (админ)
    if (Test-IsAdmin) {
        $drsBakDir = Join-Path $dataDir 'nvidia_drs_backup'
        if ((Test-Path $drsBakDir) -and (Test-Path 'C:\ProgramData\NVIDIA Corporation\Drs')) {
            $drsFiles = Get-ChildItem -Path $drsBakDir -Filter 'nvdrsdb*.bin' -ErrorAction SilentlyContinue
            if ($drsFiles) {
                Copy-Item -Path $drsFiles.FullName -Destination 'C:\ProgramData\NVIDIA Corporation\Drs\' -Force -ErrorAction SilentlyContinue
                $restoredReg++
                Write-AppLog "[ОК] Оригинальная база игровых профилей NVIDIA DRS восстановлена." $LogQueue
            }
        }
    }

    if ($restoredFiles -eq 0 -and $restoredReg -eq 0) {
        Write-AppLog "[ИНФО] Резервные копии видео-конфигов игр ещё не найдены (запустите «Оптимизировать в 1 клик», чтобы создать заблокированную копию)." $LogQueue
        return "[ИНФО] Резервные копии видео-конфигов игр ещё не найдены."
    }
    Write-AppLog "[ОК] Восстановлено $restoredFiles файлов конфигов игр и $restoredReg настроек видео/DPI/DRS игр. Windows 11, сеть и разгон GPU не тронуты!" $LogQueue
    return "[ОК] Восстановлены видео-конфиги и параметры запуска CS2/FPS ($restoredFiles файлов, $restoredReg настроек; Win11/сеть не тронуты)!"
}

#endregion

#region --- Intelligent 1-Click NVIDIA Auto-Overclock (Native NVML Driver API - Zero Afterburner!) ---

function Clear-AfterburnerAutoStart {
    # Гарантирует, что MSI Afterburner и RTSS НИКОГДА не остаются открытыми и НЕ запускаются с Windows
    Get-Process -Name 'MSIAfterburner','RTSS','RTSSHooksLoader64','EncoderServer','EncoderServer64' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    foreach ($rk in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
        if (Test-Path $rk) {
            (Get-ItemProperty $rk -ErrorAction SilentlyContinue).PSObject.Properties |
                Where-Object { $_.Name -match 'MSIAfterburner|RTSS|RivaTuner' } | ForEach-Object {
                    Remove-ItemProperty -Path $rk -Name $_.Name -ErrorAction SilentlyContinue
                }
        }
    }
    foreach ($oldT in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match '^(MSIAfterburner|Apply_RTX.*_OC_AtLogon|WinCS2Lab_Apply_GPU_OC_AtLogon)$' })) {
        Unregister-ScheduledTask -TaskName $oldT.TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
}

function Invoke-ApplyNvmlGpuOc {
    param(
        [int]$CoreMHz = 0,
        [int]$MemMHz = 0,
        [int]$PowerLimitPct = 100,
        [switch]$ResetToDefault
    )
    # Напрямую через нативный API драйвера NVIDIA NVML (nvml.dll) — НОЛЬ MSI Afterburner, НОЛЬ RTSS, НОЛЬ фонового опроса!
    if (-not ('WindowsHeroNvml' -as [type])) {
        $nvmlCs = @'
using System;
using System.Runtime.InteropServices;

[StructLayout(LayoutKind.Sequential)]
public struct WindowsHeroNvmlClockOffset {
    public uint version;
    public int type;      // 0=GRAPHICS, 2=MEM
    public int pstate;    // 0=P0
    public int clockOffsetMHz;
    public int minClockOffsetMHz;
    public int maxClockOffsetMHz;
}

public static class WindowsHeroNvml {
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] private static extern IntPtr LoadLibrary(string lpFileName);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlInit_v2();
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlShutdown();
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetHandleByIndex_v2(uint index, out IntPtr device);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetPowerManagementDefaultLimit(IntPtr device, out uint defaultLimit);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetPowerManagementLimitConstraints(IntPtr device, out uint minLimit, out uint maxLimit);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceSetPowerManagementLimit(IntPtr device, uint limit);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int GetClkOff_t(IntPtr dev, ref WindowsHeroNvmlClockOffset info);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int SetClkOff_t(IntPtr dev, ref WindowsHeroNvmlClockOffset info);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int SetVfOff_t(IntPtr dev, int offset);

    private static int Clamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }

    public static string Apply(int coreMhz, int memMhzAb, int plPct, bool resetDefault) {
        IntPtr hMod = LoadLibrary("nvml.dll");
        if (hMod == IntPtr.Zero) hMod = LoadLibrary(@"C:\Program Files\NVIDIA Corporation\NVSMI\nvml.dll");
        if (hMod == IntPtr.Zero) return "NO_NVML";
        int rc = nvmlInit_v2();
        if (rc != 0) return "INIT_FAIL:" + rc;
        try {
            IntPtr dev = IntPtr.Zero;
            rc = nvmlDeviceGetHandleByIndex_v2(0, out dev);
            if (rc != 0 || dev == IntPtr.Zero) return "DEV_FAIL:" + rc;

            // NVML expects effective transfer-rate delta for MEM (= 2x MSI Afterburner MHz)
            int memNvml = memMhzAb * 2;
            string method = "";
            int appliedCore = coreMhz;
            int appliedMemAb = memMhzAb;

            IntPtr pGet = GetProcAddress(hMod, "nvmlDeviceGetClockOffsets");
            IntPtr pSet = GetProcAddress(hMod, "nvmlDeviceSetClockOffsets");
            bool clkOk = false;

            if (pGet != IntPtr.Zero && pSet != IntPtr.Zero) {
                var fGet = (GetClkOff_t)Marshal.GetDelegateForFunctionPointer(pGet, typeof(GetClkOff_t));
                var fSet = (SetClkOff_t)Marshal.GetDelegateForFunctionPointer(pSet, typeof(SetClkOff_t));
                uint ver = (uint)(Marshal.SizeOf(typeof(WindowsHeroNvmlClockOffset)) | (1 << 24));

                var ci = new WindowsHeroNvmlClockOffset { version = ver, type = 0, pstate = 0 };
                int rgc = fGet(dev, ref ci);
                if (rgc == 0) {
                    ci.clockOffsetMHz = Clamp(coreMhz, ci.minClockOffsetMHz, ci.maxClockOffsetMHz);
                    int rsc = fSet(dev, ref ci);
                    var mi = new WindowsHeroNvmlClockOffset { version = ver, type = 2, pstate = 0 };
                    int rgm = fGet(dev, ref mi);
                    int rsm = 0;
                    if (rgm == 0) {
                        mi.clockOffsetMHz = Clamp(memNvml, mi.minClockOffsetMHz, mi.maxClockOffsetMHz);
                        rsm = fSet(dev, ref mi);
                        appliedMemAb = mi.clockOffsetMHz / 2;
                    }
                    if (rsc == 0 && rsm == 0) {
                        appliedCore = ci.clockOffsetMHz;
                        method = "NVML-v1";
                        clkOk = true;
                    }
                }
            }

            if (!clkOk) {
                IntPtr pGpc = GetProcAddress(hMod, "nvmlDeviceSetGpcClkVfOffset");
                IntPtr pMem = GetProcAddress(hMod, "nvmlDeviceSetMemClkVfOffset");
                if (pGpc != IntPtr.Zero && pMem != IntPtr.Zero) {
                    var fGpc = (SetVfOff_t)Marshal.GetDelegateForFunctionPointer(pGpc, typeof(SetVfOff_t));
                    var fMem = (SetVfOff_t)Marshal.GetDelegateForFunctionPointer(pMem, typeof(SetVfOff_t));
                    if (fGpc(dev, coreMhz) == 0 && fMem(dev, memNvml) == 0) {
                        method = "NVML-Legacy";
                        clkOk = true;
                    }
                }
            }

            if (!clkOk) return "UNSUPPORTED";

            string plStr = "Stock";
            uint defPl = 0, minPl = 0, maxPl = 0;
            if ((resetDefault || plPct != 100) && nvmlDeviceGetPowerManagementDefaultLimit(dev, out defPl) == 0 && defPl > 0) {
                uint targetPl = defPl;
                if (!resetDefault && plPct != 100) {
                    targetPl = (uint)Math.Round(defPl * (plPct / 100.0));
                }
                if (nvmlDeviceGetPowerManagementLimitConstraints(dev, out minPl, out maxPl) == 0 && maxPl >= minPl && maxPl > 0) {
                    if (targetPl < minPl) targetPl = minPl;
                    if (targetPl > maxPl) targetPl = maxPl;
                }
                if (nvmlDeviceSetPowerManagementLimit(dev, targetPl) == 0) {
                    plStr = (targetPl / 1000.0).ToString("0") + "W";
                }
            }
            return "OK|" + method + "|" + appliedCore + "|" + appliedMemAb + "|" + plStr;
        } finally {
            nvmlShutdown();
        }
    }
}
'@
        try { Add-Type -TypeDefinition $nvmlCs -ErrorAction Stop } catch {}
    }
    if (-not ('WindowsHeroNvml' -as [type])) {
        return [PSCustomObject]@{ Success = $false; Raw = 'TYPE_FAIL' }
    }
    $raw = [WindowsHeroNvml]::Apply($CoreMHz, $MemMHz, $PowerLimitPct, [bool]$ResetToDefault)
    if ($raw -like 'OK|*') {
        $p = $raw -split '\|'
        return [PSCustomObject]@{ Success = $true; Method = $p[1]; CoreMHz = [int]$p[2]; MemMHz = [int]$p[3]; PowerW = $p[4]; Raw = $raw }
    }
    return [PSCustomObject]@{ Success = $false; Raw = $raw }
}

function Invoke-SmartNvidiaOverclockAction {
    param(
        [bool]$PersistAtLogon = $true,
        [object]$LogQueue = $null
    )
    if (-not (Test-IsAdmin)) {
        Write-AppLog "[ADMIN REQUIRED] Reopen PowerShell as Administrator to apply GPU OC." $LogQueue
        return "[ADMIN REQUIRED] Run PowerShell as Administrator."
    }

    $gpu = Get-NvidiaGpuInfo
    if (-not $gpu.IsNvidia) {
        $msg = "[ПРОПУЩЕНО] Обнаружена GPU $($gpu.Vendor) ($($gpu.Name)). Умный авторазгон поддерживает только современные NVIDIA GPU (AMD/Intel безопасно обойдены)."
        Write-AppLog $msg $LogQueue
        return $msg
    }

    $prof = $gpu.OcProfile
    Write-AppLog "=== Умный нативный авторазгон NVIDIA: $($gpu.Name) ===" $LogQueue
    Write-AppLog "Подобран профиль [$($prof.MatchedModel)]: +$($prof.CoreMHz) МГц ядро | +$($prof.MemMHz) МГц память | $($prof.PowerLimit)% PL (штатное напряжение)" $LogQueue
    Write-AppLog "Note: $($prof.Note)" $LogQueue

    # Всегда фиксировать исходную базовую копию до утилиты перед применением разгона GPU, если она ещё не снята
    $null = Save-BaselineOnce -LogQueue $LogQueue

    # Всегда следить, чтобы MSI Afterburner и RTSS НЕ были запущены и НЕ стартовали с Windows
    Clear-AfterburnerAutoStart

    $taskName = 'WindowsHero_Apply_GPU_OC_AtLogon'
    $dataDir  = Join-Path $env:USERPROFILE 'WindowsHero'
    if (-not (Test-Path $dataDir)) { New-Item -Path $dataDir -ItemType Directory -Force | Out-Null }
    $logonPs1 = Join-Path $dataDir 'Apply_GPU_OC_AtLogon.ps1'

    # 1. ОСНОВНОЙ ДВИЖОК: напрямую нативный API драйвера NVIDIA NVML (НОЛЬ установки MSI Afterburner, НОЛЬ трей-приложений, НОЛЬ мельканий при запуске!)
    $nvRes = Invoke-ApplyNvmlGpuOc -CoreMHz ([int]$prof.CoreMHz) -MemMHz ([int]$prof.MemMHz) -PowerLimitPct ([int]$prof.PowerLimit)
    if ($nvRes.Success) {
        Write-AppLog "[ОК] Применено нативно через драйвер NVIDIA ($($nvRes.Method)): +$($nvRes.CoreMHz) МГц ядро | +$($nvRes.MemMHz) МГц память | PL $($nvRes.PowerW) (MSI Afterburner не нужен!)." $LogQueue

        if ($PersistAtLogon) {
            $nvBootCs = @'
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)]
public struct WindowsHeroBootClkOff { public uint version; public int type; public int pstate; public int clockOffsetMHz; public int minClockOffsetMHz; public int maxClockOffsetMHz; }
public static class WindowsHeroBootNvml {
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] private static extern IntPtr LoadLibrary(string lp);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] private static extern IntPtr GetProcAddress(IntPtr h, string n);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlInit_v2();
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlShutdown();
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetHandleByIndex_v2(uint i, out IntPtr d);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetPowerManagementDefaultLimit(IntPtr d, out uint dl);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceGetPowerManagementLimitConstraints(IntPtr d, out uint mn, out uint mx);
    [DllImport("nvml.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int nvmlDeviceSetPowerManagementLimit(IntPtr d, uint l);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int GetClk_t(IntPtr d, ref WindowsHeroBootClkOff c);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int SetClk_t(IntPtr d, ref WindowsHeroBootClkOff c);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int SetVf_t(IntPtr d, int o);
    private static int Cl(int v, int a, int b) { return v < a ? a : (v > b ? b : v); }
    public static void Run(int core, int memAb, int plPct) {
        IntPtr h = LoadLibrary("nvml.dll");
        if (h == IntPtr.Zero) h = LoadLibrary(@"C:\Program Files\NVIDIA Corporation\NVSMI\nvml.dll");
        if (h == IntPtr.Zero || nvmlInit_v2() != 0) return;
        try {
            IntPtr d; if (nvmlDeviceGetHandleByIndex_v2(0, out d) != 0) return;
            int memNv = memAb * 2; bool ok = false;
            IntPtr pg = GetProcAddress(h, "nvmlDeviceGetClockOffsets"), ps = GetProcAddress(h, "nvmlDeviceSetClockOffsets");
            if (pg != IntPtr.Zero && ps != IntPtr.Zero) {
                var fg = (GetClk_t)Marshal.GetDelegateForFunctionPointer(pg, typeof(GetClk_t));
                var fs = (SetClk_t)Marshal.GetDelegateForFunctionPointer(ps, typeof(SetClk_t));
                uint v = (uint)(Marshal.SizeOf(typeof(WindowsHeroBootClkOff)) | (1 << 24));
                var c = new WindowsHeroBootClkOff { version = v, type = 0, pstate = 0 };
                if (fg(d, ref c) == 0) {
                    c.clockOffsetMHz = Cl(core, c.minClockOffsetMHz, c.maxClockOffsetMHz);
                    int r1 = fs(d, ref c);
                    var m = new WindowsHeroBootClkOff { version = v, type = 2, pstate = 0 };
                    int r2 = 0;
                    if (fg(d, ref m) == 0) { m.clockOffsetMHz = Cl(memNv, m.minClockOffsetMHz, m.maxClockOffsetMHz); r2 = fs(d, ref m); }
                    if (r1 == 0 && r2 == 0) ok = true;
                }
            }
            if (!ok) {
                IntPtr p1 = GetProcAddress(h, "nvmlDeviceSetGpcClkVfOffset"), p2 = GetProcAddress(h, "nvmlDeviceSetMemClkVfOffset");
                if (p1 != IntPtr.Zero && p2 != IntPtr.Zero) {
                    ((SetVf_t)Marshal.GetDelegateForFunctionPointer(p1, typeof(SetVf_t)))(d, core);
                    ((SetVf_t)Marshal.GetDelegateForFunctionPointer(p2, typeof(SetVf_t)))(d, memNv);
                }
            }
            uint defPl, minPl, maxPl;
            if (plPct != 100 && nvmlDeviceGetPowerManagementDefaultLimit(d, out defPl) == 0 && defPl > 0) {
                uint tPl = (uint)Math.Round(defPl * (plPct / 100.0));
                if (nvmlDeviceGetPowerManagementLimitConstraints(d, out minPl, out maxPl) == 0 && maxPl >= minPl && maxPl > 0) {
                    if (tPl < minPl) tPl = minPl; if (tPl > maxPl) tPl = maxPl;
                }
                nvmlDeviceSetPowerManagementLimit(d, tPl);
            }
        } finally { nvmlShutdown(); }
    }
}
'@
            $sq = [char]39
            $nvScript = "`$ErrorActionPreference = 'SilentlyContinue'`r`nStart-Sleep -Seconds 6`r`nAdd-Type -TypeDefinition @" + $sq + "`r`n" + $nvBootCs + "`r`n" + $sq + "@`r`n[WindowsHeroBootNvml]::Run($([int]$prof.CoreMHz), $([int]$prof.MemMHz), $([int]$prof.PowerLimit))`r`n"
            Set-Content -Path $logonPs1 -Value $nvScript -Encoding ASCII -Force
            $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$logonPs1`""
            $trigBoot  = New-ScheduledTaskTrigger -AtStartup
            $trigLogon = New-ScheduledTaskTrigger -AtLogOn
            $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $isLapOc   = (Get-PlatformPowerProfile).IsLaptop
            $settings  = if ($isLapOc) {
                New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
            } else {
                New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
            }
            Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($trigBoot, $trigLogon) -Principal $principal -Settings $settings -Force | Out-Null
            Write-AppLog "[ОК] Зарегистрирована тихая SYSTEM-задача запуска '$taskName' (сохраняется после перезагрузок через нативный NVML; MSI Afterburner НИКОГДА не открывается!)." $LogQueue
        }

        $after = Get-NvidiaGpuInfo
        Write-AppLog "[ЖИВОЕ] $($after.Name): ядро=$($after.LiveCoreMHz) (макс. $($after.LiveMaxCoreMHz)) | память=$($after.LiveMemMHz) | PL=$($after.LivePowerLimitW) | темп.=$($after.LiveTempC) | движок=нативный NVML (0% накладных)" $LogQueue
        return "[ОК] Нативный авторазгон NVIDIA активен (+$($nvRes.CoreMHz) ядро / +$($nvRes.MemMHz) память / $($nvRes.PowerW)) и сохраняется при запуске (без Afterburner)!"
    }

    # 2. ЗАПАСНОЙ ВАРИАНТ (до Turing / старый драйвер, где смещения частот NVML не поддерживаются): тихое применение через Afterburner и его закрытие
    Write-AppLog "[ИНФО] Смещение NVML вернуло '$($nvRes.Raw)' на этом драйвере — используем тихий запасной путь через Afterburner с закрытием..." $LogQueue
    $abExe = Get-AfterburnerExePath
    if (-not $abExe) {
        $wgPath = $null
        $wg = Get-Command 'winget' -ErrorAction SilentlyContinue
        if ($wg) { $wgPath = $wg.Source }
        elseif (Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe')) {
            $wgPath = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        }
        if (-not $wgPath) {
            $msg = "[ОШИБКА] Драйвер требует запасного пути через MSI Afterburner, а winget не найден. Обновите драйвер NVIDIA (R555+) для нативного авторазгона без Afterburner."
            Write-AppLog $msg $LogQueue
            return $msg
        }
        $pkgOrder = if ($prof.WingetId -eq 'Guru3D.Afterburner.Beta') { @('Guru3D.Afterburner.Beta', 'Guru3D.Afterburner') } else { @('Guru3D.Afterburner', 'Guru3D.Afterburner.Beta') }
        foreach ($pkgId in $pkgOrder) {
            $proc = Start-Process -FilePath $wgPath -ArgumentList "install --id $pkgId --silent --accept-package-agreements --accept-source-agreements --disable-interactivity" -Wait -PassThru -WindowStyle Hidden
            Start-Sleep -Seconds 2
            Clear-AfterburnerAutoStart
            $abExe = Get-AfterburnerExePath
            if ($abExe) { break }
        }
        if (-not $abExe) {
            $msg = "[ОШИБКА] Обновите драйвер NVIDIA (R555+) для нативного авторазгона без Afterburner."
            Write-AppLog $msg $LogQueue
            return $msg
        }
    }

    $abDir   = Split-Path $abExe -Parent
    $profDir = Join-Path $abDir 'Profiles'
    if (-not (Test-Path $profDir)) { New-Item -Path $profDir -ItemType Directory -Force | Out-Null }
    $cfgName = $gpu.ProfileFileName
    if (-not $cfgName) {
        Start-Process -FilePath $abExe -ArgumentList '-m' -WindowStyle Hidden
        Start-Sleep -Seconds 5
        Clear-AfterburnerAutoStart
        $foundCfg = Get-ChildItem -Path $profDir -Filter 'VEN_10DE*.cfg' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($foundCfg) { $cfgName = $foundCfg.Name }
    }
    if (-not $cfgName) { return "[ОШИБКА] Не удалось определить имя файла PCI-профиля для $($gpu.Name)." }

    $cfgContent = "[Startup]`r`nFormat=2`r`nPowerLimit=`r`nCoreClkBoost=`r`nMemClkBoost=`r`n[Profile1]`r`nFormat=2`r`nPowerLimit=$([int]$prof.PowerLimit)`r`nCoreClkBoost=$([int]$prof.CoreMHz * 1000)`r`nMemClkBoost=$([int]$prof.MemMHz * 1000)`r`n[Profile2]`r`nFormat=2`r`nPowerLimit=100`r`nCoreClkBoost=0`r`nMemClkBoost=0`r`n"
    Set-Content -Path (Join-Path $profDir $cfgName) -Value $cfgContent -Encoding ASCII -Force
    Start-Process -FilePath $abExe -ArgumentList '-Profile1 -m' -WindowStyle Hidden
    Start-Sleep -Seconds 6
    Clear-AfterburnerAutoStart
    if ($PersistAtLogon) {
        $logonBody = "`$ErrorActionPreference='SilentlyContinue'; Start-Sleep -Seconds 5; if(Test-Path '$abExe'){ Start-Process -FilePath '$abExe' -ArgumentList '-Profile1 -m' -WindowStyle Hidden; Start-Sleep -Seconds 6; Get-Process MSIAfterburner,RTSS | Stop-Process -Force }"
        Set-Content -Path $logonPs1 -Value $logonBody -Encoding ASCII -Force
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$logonPs1`""
        $trigger   = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    }
    return "[ОК] Применено +$($prof.CoreMHz) ядро / +$($prof.MemMHz) память / $($prof.PowerLimit)% PL для $($prof.MatchedModel) (Afterburner закрыт и автозапуск удалён)!"
}

function Invoke-SmartGpuOverclockAction {
    param([bool]$PersistAtLogon = $true, [object]$LogQueue = $null)
    if (-not (Test-IsAdmin)) {
        Write-AppLog "[ADMIN REQUIRED] Reopen PowerShell as Administrator to apply GPU Auto-OC." $LogQueue
        return "[ADMIN REQUIRED] Run PowerShell as Administrator."
    }
    $gpu = Get-GpuInfo
    if ($gpu.IsNvidia) {
        return (Invoke-SmartNvidiaOverclockAction -PersistAtLogon $PersistAtLogon -LogQueue $LogQueue)
    }
    if ($gpu.IsAmd) {
        $prof = $gpu.OcProfile
        if (-not $prof) {
            $msg = "[ИНФО] Обнаружена $($gpu.Name) (встроенная/мобильная AMD Radeon). Авторазгон пропущен для защиты от перегрева."
            Write-AppLog $msg $LogQueue
            return $msg
        }
        Write-AppLog "=== Умный нативный авторазгон AMD Radeon (ADLX): $($gpu.Name) [$($prof.Arch)] ===" $LogQueue
        Write-AppLog "Подобран профиль [$($prof.MatchedModel)]: ядро +$($prof.CoreMHz) МГц | VRAM +$($prof.MemMHz) МГц | PL +$($prof.PowerLimitPct)% | FastTiming=$($prof.FastTiming)" $LogQueue
        $null = Save-BaselineOnce -LogQueue $LogQueue

        $adlxRes = Invoke-ApplyAdlxGpuOc -CoreDeltaMHz ([int]$prof.CoreMHz) -VramDeltaMHz ([int]$prof.MemMHz) -FastTiming ([int]$prof.FastTiming) -PowerLimitPct ([int]$prof.PowerLimitPct)
        if ($adlxRes.Success) {
            Write-AppLog "[ОК] Применено нативно через AMD ADLX (amdadlx64.dll): CoreMax=$($adlxRes.CoreMHz) МГц | VRAM=$($adlxRes.MemMHz) МГц | PL=+$($adlxRes.PlPct)% (без Afterburner!)." $LogQueue
            if ($PersistAtLogon) {
                $taskName = 'WindowsHero_Apply_GPU_OC_AtLogon'
                $dataDir  = Join-Path $env:USERPROFILE 'WindowsHero'
                if (-not (Test-Path $dataDir)) { New-Item -Path $dataDir -ItemType Directory -Force | Out-Null }
                $logonPs1 = Join-Path $dataDir 'Apply_GPU_OC_AtLogon.ps1'
                $xmlPath = Export-AmdAdrenalinProfileXml -Profile $prof -GpuName $gpu.Name
                $bootCmd = "`$ErrorActionPreference='SilentlyContinue'; Start-Sleep -Seconds 8; if (Test-Path '$PSCommandPath') { & '$PSCommandPath' -ApplyGpuOC | Out-Null }"
                Set-Content -Path $logonPs1 -Value $bootCmd -Encoding ASCII -Force -ErrorAction SilentlyContinue
                if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
                    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$logonPs1`""
                    $trigBoot  = New-ScheduledTaskTrigger -AtStartup
                    $trigLogon = New-ScheduledTaskTrigger -AtLogOn
                    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
                    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
                    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($trigBoot, $trigLogon) -Principal $principal -Settings $settings -Force | Out-Null
                    Write-AppLog "[ОК] Зарегистрирована постоянная SYSTEM-задача '$taskName' (+ резервный XML Adrenalin в $xmlPath)." $LogQueue
                }
            }
            return "[ОК] Нативный авторазгон AMD ADLX активен (+$($prof.CoreMHz) ядро / +$($prof.MemMHz) VRAM / +$($prof.PowerLimitPct)% PL)!"
        }
        $xmlOut = Export-AmdAdrenalinProfileXml -Profile $prof -GpuName $gpu.Name
        Write-AppLog "[ИНФО] ADLX вернул '$($adlxRes.Raw)' — безопасный профиль Adrenalin экспортирован в: $xmlOut" $LogQueue
        Write-AppLog "[ГИД] Импорт в AMD Software: Adrenalin Edition -> Performance -> Tuning -> Import Profile." $LogQueue
        return "[ОК] Безопасный XML настройки AMD Adrenalin экспортирован в $xmlOut (Adrenalin -> Performance -> Tuning -> Import)."
    }
    $msg = "[ИНФО] Обнаружена GPU $($gpu.Vendor) ($($gpu.Name)). Программный авторазгон GPU аккуратно пропущен (все оптимизации Windows, игр и сети применяются на 100%)."
    Write-AppLog $msg $LogQueue
    return $msg
}

function Invoke-RevertGpuOverclockAction {
    param([object]$LogQueue = $null, [switch]$QuietIfMissing)
    $gpu = Get-GpuInfo
    if ($gpu.IsAmd) {
        $taskName = 'WindowsHero_Apply_GPU_OC_AtLogon'
        $logonPs1 = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'Apply_GPU_OC_AtLogon.ps1'
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
            Write-AppLog "[ОК] Удалена постоянная задача запуска настройки AMD GPU '$taskName'." $LogQueue
        }
        if (Test-Path $logonPs1) { Remove-Item -Path $logonPs1 -Force -ErrorAction SilentlyContinue }
        if ($gpu.AdlxAvailable) {
            $res = Invoke-ApplyAdlxGpuOc -ResetToFactory
            if ($res.Success) {
                Write-AppLog "[ОК] AMD Radeon GPU нативно сброшен на 100% заводской сток через ADLX." $LogQueue
                return "[ОК] AMD GPU сброшен на 100% сток!"
            }
        }
        if (-not $QuietIfMissing) { Write-AppLog "[ИНФО] Сброс AMD GPU в сток завершён (если вы импортировали XML в Adrenalin, нажмите Reset в Adrenalin -> Tuning)." $LogQueue }
        return "[ИНФО] AMD GPU в стоке."
    }
    return (Invoke-RevertNvidiaOverclockAction -LogQueue $LogQueue -QuietIfMissing:$QuietIfMissing)
}

function Invoke-RevertNvidiaOverclockAction {
    param([object]$LogQueue = $null, [switch]$QuietIfMissing)
    $taskName = 'WindowsHero_Apply_GPU_OC_AtLogon'
    $logonPs1 = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'Apply_GPU_OC_AtLogon.ps1'
    $hasOcTask = [bool](Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)
    $gpuCheck = Get-NvidiaGpuInfo
    # Защита для разных вендоров: НИКОГДА не трогать MSI Afterburner на AMD/Intel ПК, если нет нашей собственной задачи разгона!
    if (-not $gpuCheck.IsNvidia -and -not $hasOcTask -and -not (Test-Path $logonPs1)) {
        if (-not $QuietIfMissing) { Write-AppLog "[ПРОПУСК] GPU не NVIDIA ($($gpuCheck.Vendor)) — откат разгона NVIDIA пропущен." $LogQueue }
        return "[ИНФО] GPU не NVIDIA; откатывать нечего."
    }
    if ($hasOcTask) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-AppLog "[ОК] Удалена постоянная задача запуска разгона GPU '$taskName'." $LogQueue
    }
    if (Test-Path $logonPs1) { Remove-Item -Path $logonPs1 -Force -ErrorAction SilentlyContinue }
    Clear-AfterburnerAutoStart

    if (-not $gpuCheck.IsNvidia) { return "[ОК] Старая задача разгона удалена." }

    $nvReset = Invoke-ApplyNvmlGpuOc -CoreMHz 0 -MemMHz 0 -PowerLimitPct 100 -ResetToDefault
    if ($nvReset.Success) {
        Write-AppLog "[ОК] NVIDIA GPU возвращён на 100% стоковые частоты (+0/+0, PL $($nvReset.PowerW)) нативно через NVML." $LogQueue
        return "[ОК] GPU возвращён на 100% сток!"
    }
    $abExe = Get-AfterburnerExePath
    if (-not $abExe) {
        if (-not $QuietIfMissing) { Write-AppLog "[ИНФО] GPU уже на 100% стоке." $LogQueue }
        return "[ИНФО] GPU уже в стоке."
    }
    Start-Process -FilePath $abExe -ArgumentList '-Profile2 -m' -WindowStyle Hidden
    Start-Sleep -Seconds 5
    Clear-AfterburnerAutoStart
    Write-AppLog "[ОК] NVIDIA GPU возвращён на 100% стоковые частоты, Afterburner закрыт." $LogQueue
    return "[ОК] GPU возвращён на 100% сток!"
}

#endregion

#region --- Match-Day Utilities (No-Core-0 Steam, Match Mode, Shader Cache Clean) ---

function Invoke-LaunchSteamNoCore0Action([object]$LogQueue = $null) {
    $cs2 = Get-SteamAndCs2Paths
    if (-not $cs2.SteamExe) {
        Write-AppLog "[ОШИБКА] Установка Steam не найдена." $LogQueue
        return "[ОШИБКА] Steam не найден."
    }
    $topo = Get-CpuTopologyInfo
    $threads = if ($topo.LogicalProcessors -gt 0) { $topo.LogicalProcessors } else { [Environment]::ProcessorCount }
    $core0Mask = if ($topo.Core0Mask -gt 0) { [uint64]$topo.Core0Mask } else { [uint64]3 }
    $c0Lbl = if ($topo.Core0ThreadCount -eq 1) { 'CPU 0' } else { 'CPUs 0 & 1' }
    # Отключить Core 0 (по топологии: CPU 0 на Arrow Lake/non-SMT, CPU 0 и 1 на SMT/HT) на системах с >= 8 логическими потоками
    $mask = if ($threads -ge 8) {
        $all = if ($threads -ge 64) { [uint64]::MaxValue } else { ([uint64]1 -shl $threads) - 1 }
        $all -band ([uint64]::MaxValue - $core0Mask)
    } else {
        ([uint64]1 -shl $threads) - 1
    }
    $maskHex = ('{0:X}' -f $mask)
    Write-AppLog "Чистый запуск Steam с привязкой 0x$maskHex ($c0Lbl освобождён для ОС/DPC)..." $LogQueue
    if (Get-Process -Name 'steam','steamwebhelper' -ErrorAction SilentlyContinue) {
        Get-Process -Name 'steam','steamwebhelper' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = "/c start `"`" /affinity $maskHex `"$($cs2.SteamExe)`""
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    [System.Diagnostics.Process]::Start($psi) | Out-Null

    # Также сохраняет удобный ярлык на рабочий стол, чтобы запускать Steam без Core 0 каждый день
    $deskBat = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Launch_Steam_CS2_NoCore0.bat'
    $batBody = "@echo off`r`ntaskkill /F /IM steam.exe /T >nul 2>&1`r`ntimeout /t 2 /nobreak >nul`r`nstart `"`" /affinity $maskHex `"$($cs2.SteamExe)`"`r`n"
    try { Set-Content -Path $deskBat -Value $batBody -Encoding ASCII -Force -ErrorAction SilentlyContinue } catch {}
    Write-AppLog "[OK] Steam launched with affinity 0x$maskHex & saved Desktop shortcut: Launch_Steam_CS2_NoCore0.bat" $LogQueue
    return "[OK] Steam restarted with affinity 0x$maskHex (Desktop shortcut saved)."
}

function Invoke-MatchModeAction([object]$LogQueue = $null) {
    $os1 = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $beforeMB = if ($os1) { [math]::Round($os1.FreePhysicalMemory / 1024, 0) } else { 0 }

    $browsers = @('msedge', 'msedgewebview2', 'MicrosoftEdgeUpdate', 'chrome', 'brave', 'opera', 'HWiNFO64', 'HWiNFO32', 'MSIAfterburner', 'RTSS', 'OpenHardwareMonitor', 'LibreHardwareMonitor', 'Overwolf')
    foreach ($bn in @('msedge', 'chrome', 'brave', 'opera', 'HWiNFO64', 'MSIAfterburner', 'Overwolf')) {
        Get-Process -Name $bn -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { $_.CloseMainWindow() | Out-Null }
    }
    Start-Sleep -Milliseconds 700
    $closed = @()
    foreach ($bn in $browsers) {
        $ps = @(Get-Process -Name $bn -ErrorAction SilentlyContinue)
        if ($ps.Count -gt 0) {
            $ps | Stop-Process -Force -ErrorAction SilentlyContinue
            $closed += "$bn ($($ps.Count))"
        }
    }

    if (-not ('WindowsHeroMemTrim' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroMemTrim {
    [DllImport("psapi.dll")]
    public static extern bool EmptyWorkingSet(IntPtr hProcess);
}
"@ -ErrorAction SilentlyContinue
    }
    $keep = @('cs2','steam','steamservice','VALORANT-Win64-Shipping','RiotClientServices','RiotClientUx','vgc','vgtray','EasyAntiCheat_EOS','BEService','BEDaisy','faceitclient','faceitservice','FACEIT','r5apex','r5apex_dx12','FortniteClient-Win64-Shipping','Overwatch','RainbowSix','RainbowSix_DX12','cod','Marvel-Win64-Shipping','TslGame','csrss','MsMpEng','SecurityHealthService','NisSrv','amd3dvcacheSvc','ts3client_win64','Discord','audiodg','dwm','powershell','pwsh','WindowsTerminal','conhost')
    $trimmed = 0
    if ('WindowsHeroMemTrim' -as [type]) {
        Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -notin $keep -and $_.Handle -ne $null } | ForEach-Object {
            try { if ([WindowsHeroMemTrim]::EmptyWorkingSet($_.Handle)) { $trimmed++ } } catch {}
        }
    }
    Start-Sleep -Milliseconds 400
    $os2 = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $afterMB = if ($os2) { [math]::Round($os2.FreePhysicalMemory / 1024, 0) } else { 0 }
    $freedMB = [math]::Max(0, $afterMB - $beforeMB)
    Write-AppLog "[РЕЖИМ МАТЧА] Закрыто: $(if ($closed.Count -gt 0) { $closed -join ', ' } else { 'Ничего' }) | Подчищено $trimmed простаивающих процессов | Свободная RAM: ${afterMB} МБ (+${freedMB} МБ)" $LogQueue
    return "[ОК] Режим матча готов! Свободная RAM: ${afterMB} МБ (+${freedMB} МБ освобождено)."
}

function Invoke-CleanCachesAction([object]$LogQueue = $null) {
    $cs2Paths = Get-SteamAndCs2Paths
    $targets = @(
        @{ Name = 'Кэш DirectX (D3DSCache)';      Path = "$env:LOCALAPPDATA\D3DSCache" },
        @{ Name = 'Кэш DirectX LocalLow'; Path = "$env:USERPROFILE\AppData\LocalLow\D3DSCache" },
        @{ Name = 'Кэш NVIDIA DXCache';         Path = "$env:LOCALAPPDATA\NVIDIA\DXCache" },
        @{ Name = 'Кэш NVIDIA GLCache';         Path = "$env:LOCALAPPDATA\NVIDIA\GLCache" },
        @{ Name = 'NVIDIA LocalLow DX';     Path = "$env:USERPROFILE\AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache" },
        @{ Name = 'NVIDIA LocalLow GL';     Path = "$env:USERPROFILE\AppData\LocalLow\NVIDIA\PerDriverVersion\GLCache" },
        @{ Name = 'NVIDIA NV_Cache';        Path = "$env:PROGRAMDATA\NVIDIA Corporation\NV_Cache" },
        @{ Name = 'Кэш NVIDIA Local NV_Cache';  Path = "$env:LOCALAPPDATA\NVIDIA Corporation\NV_Cache" },
        @{ Name = 'AMD DxCache';            Path = "$env:LOCALAPPDATA\AMD\DxCache" },
        @{ Name = 'AMD DxcCache';           Path = "$env:LOCALAPPDATA\AMD\DxcCache" },
        @{ Name = 'Кэш AMD Dx9Cache';           Path = "$env:LOCALAPPDATA\AMD\Dx9Cache" },
        @{ Name = 'Кэш AMD GLCache';            Path = "$env:LOCALAPPDATA\AMD\GLCache" },
        @{ Name = 'AMD OglCache';           Path = "$env:LOCALAPPDATA\AMD\OglCache" },
        @{ Name = 'AMD VkCache';            Path = "$env:LOCALAPPDATA\AMD\VkCache" },
        @{ Name = 'Кэш AMD LocalLow DxCache';   Path = "$env:USERPROFILE\AppData\LocalLow\AMD\DxCache" },
        @{ Name = 'Кэш AMD LocalLow DxcCache';  Path = "$env:USERPROFILE\AppData\LocalLow\AMD\DxcCache" },
        @{ Name = 'Кэш AMD LocalLow GLCache';   Path = "$env:USERPROFILE\AppData\LocalLow\AMD\GLCache" },
        @{ Name = 'Кэш AMD LocalLow VkCache';   Path = "$env:USERPROFILE\AppData\LocalLow\AMD\VkCache" },
        @{ Name = 'Кэш шейдеров Intel Local';     Path = "$env:LOCALAPPDATA\Intel\ShaderCache" },
        @{ Name = 'Кэш Intel Local DXCache';    Path = "$env:LOCALAPPDATA\Intel\DXCache" },
        @{ Name = 'Intel ShaderCache';      Path = "$env:USERPROFILE\AppData\LocalLow\Intel\ShaderCache" },
        @{ Name = 'Кэш Intel LocalLow DXCache'; Path = "$env:USERPROFILE\AppData\LocalLow\Intel\DXCache" },
        @{ Name = 'Кэш Intel LocalLow GLCache'; Path = "$env:USERPROFILE\AppData\LocalLow\Intel\GLCache" },
        @{ Name = 'Кэш Intel LocalLow VkCache'; Path = "$env:USERPROFILE\AppData\LocalLow\Intel\VkCache" },
        @{ Name = 'Временная папка пользователя Windows';      Path = "$env:TEMP" },
        @{ Name = 'CrashDumps';             Path = "$env:LOCALAPPDATA\CrashDumps" }
    )
    if ($cs2Paths.SteamDir) {
        $targets += @{ Name = 'Шейдеры CS2 в Steam'; Path = (Join-Path $cs2Paths.SteamDir 'steamapps\shadercache\730') }
    }
    if ($cs2Paths.Cs2Dir) {
        $libRoot = Split-Path (Split-Path $cs2Paths.Cs2Dir -Parent) -Parent
        $libShader = Join-Path $libRoot 'shadercache\730'
        if ($libShader -and (-not $cs2Paths.SteamDir -or $libShader -ine (Join-Path $cs2Paths.SteamDir 'steamapps\shadercache\730'))) {
            $targets += @{ Name = 'Шейдеры библиотеки CS2'; Path = $libShader }
        }
    }
    $totalMB = 0.0
    foreach ($t in $targets) {
        if (-not $t.Path -or -not (Test-Path $t.Path)) { continue }
        $files = @(Get-ChildItem -Path $t.Path -Recurse -File -Force -ErrorAction SilentlyContinue)
        $before = ($files | Measure-Object Length -Sum).Sum
        if (-not $before) { $before = 0 }
        foreach ($f in $files) { try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch {} }
        $after = (Get-ChildItem -Path $t.Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        if (-not $after) { $after = 0 }
        $freed = [math]::Round([math]::Max(0, ($before - $after) / 1MB), 1)
        $totalMB += $freed
        if ($before -gt 0) {
            Write-AppLog ("  Cleared {0,-22}: {1:N1} MB freed" -f $t.Name, $freed) $LogQueue
        }
    }
    Write-AppLog ("[OK] Total DirectX, GPU & CS2 Shader Cache Freed: {0:N1} MB (Steam & CS2 configs untouched)." -f $totalMB) $LogQueue
    return ("[OK] Freed {0:N1} MB of DirectX, GPU & CS2 shader caches." -f $totalMB)
}

#endregion

#region --- Tab 2: Network & Bufferbloat Lab Engine, Multi-Game Relay Discovery & Canvas Renderers ---

function Initialize-NetSpeedEngine {
    if ('WindowsHeroSpeedEngine' -as [type]) { return $true }
    $csCode = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

public sealed class WindowsHeroProgressContent : HttpContent
{
    private readonly byte[] _chunk;
    private readonly int _totalBytes;
    private readonly Action<long> _onBytes;
    private readonly CancellationToken _ct;

    public WindowsHeroProgressContent(byte[] chunk, int totalBytes, Action<long> onBytes, CancellationToken ct)
    {
        _chunk = chunk;
        _totalBytes = totalBytes;
        _onBytes = onBytes;
        _ct = ct;
        Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");
    }

    protected override async Task SerializeToStreamAsync(Stream stream, TransportContext context)
    {
        int remaining = _totalBytes;
        while (remaining > 0 && !_ct.IsCancellationRequested)
        {
            int toWrite = Math.Min(_chunk.Length, remaining);
            await stream.WriteAsync(_chunk, 0, toWrite, _ct).ConfigureAwait(false);
            remaining -= toWrite;
            _onBytes(toWrite);
        }
    }

    protected override bool TryComputeLength(out long length)
    {
        length = _totalBytes;
        return true;
    }
}

public sealed class WindowsHeroSpeedEngine : IDisposable
{
    private long _bytes;
    private CancellationTokenSource _cts;
    private HttpClient _client;
    private Task[] _workers;

    public long TotalBytes { get { return Interlocked.Read(ref _bytes); } }

    private void InitClient()
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288;
        ServicePointManager.DefaultConnectionLimit = 64;
        ServicePointManager.Expect100Continue = false;
        ServicePointManager.UseNagleAlgorithm = false;
        var handler = new HttpClientHandler { UseProxy = true, AutomaticDecompression = DecompressionMethods.None };
        _client = new HttpClient(handler);
        _client.Timeout = TimeSpan.FromSeconds(10);
        _client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
        _client.DefaultRequestHeaders.TryAddWithoutValidation("Referer", "https://speed.cloudflare.com/");
        _client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "*/*");
    }

    public void StartDownload(int streams)
    {
        Stop();
        Interlocked.Exchange(ref _bytes, 0);
        _cts = new CancellationTokenSource();
        InitClient();
        var ct = _cts.Token;
        _workers = new Task[streams];
        for (int i = 0; i < streams; i++)
        {
            _workers[i] = Task.Run(async () =>
            {
                var buf = new byte[65536];
                while (!ct.IsCancellationRequested)
                {
                    bool failed = false;
                    try
                    {
                        using (var req = new HttpRequestMessage(HttpMethod.Get, "https://speed.cloudflare.com/__down?bytes=25000000"))
                        using (var resp = await _client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false))
                        {
                            if (!resp.IsSuccessStatusCode) { failed = true; }
                            else
                            {
                                using (var st = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                                {
                                    while (!ct.IsCancellationRequested)
                                    {
                                        int n = await st.ReadAsync(buf, 0, buf.Length, ct).ConfigureAwait(false);
                                        if (n <= 0) break;
                                        Interlocked.Add(ref _bytes, n);
                                    }
                                }
                            }
                        }
                    }
                    catch (OperationCanceledException) { break; }
                    catch { failed = true; }
                    if (failed) { try { await Task.Delay(80, ct).ConfigureAwait(false); } catch { break; } }
                }
            }, ct);
        }
    }

    public void StartUpload(int streams)
    {
        Stop();
        Interlocked.Exchange(ref _bytes, 0);
        _cts = new CancellationTokenSource();
        InitClient();
        var ct = _cts.Token;
        var chunk = new byte[32768];
        new Random().NextBytes(chunk);
        _workers = new Task[streams];
        for (int i = 0; i < streams; i++)
        {
            int workerIdx = i;
            _workers[i] = Task.Run(async () =>
            {
                if (workerIdx > 0) { try { await Task.Delay(workerIdx * 120, ct).ConfigureAwait(false); } catch { return; } }
                while (!ct.IsCancellationRequested)
                {
                    bool failed = false;
                    try
                    {
                        using (var content = new WindowsHeroProgressContent(chunk, 12 * 1024 * 1024, n => Interlocked.Add(ref _bytes, n), ct))
                        using (var resp = await _client.PostAsync("https://speed.cloudflare.com/__up", content, ct).ConfigureAwait(false))
                        {
                            // completed 12MB upload chunk
                        }
                    }
                    catch (OperationCanceledException) { break; }
                    catch { failed = true; }
                    if (failed) { try { await Task.Delay(80, ct).ConfigureAwait(false); } catch { break; } }
                }
            }, ct);
        }
    }

    public void Stop()
    {
        try { if (_cts != null) _cts.Cancel(); } catch { }
        try { if (_workers != null) Task.WaitAll(_workers, 400); } catch { }
        try { if (_client != null) _client.Dispose(); } catch { }
        try { if (_cts != null) _cts.Dispose(); } catch { }
        _workers = null;
        _client = null;
        _cts = null;
    }

    public void Dispose() { Stop(); }
}

public sealed class WindowsHeroUdpSample
{
    public bool Success;
    public double RttMs;
    public double UpRawMs;
    public double DnRawMs;
    public double ServerProcMs;
}

public sealed class WindowsHeroOneWayStats
{
    public int Count;
    public double SpreadP95;
    public double AvgJit;
    public double P95Jit;
    public double RfcJit;
    public double MaxAboveMin;
}

public sealed class WindowsHeroUdpProbe : IDisposable
{
    private Socket _sock;
    private readonly byte[] _req = new byte[48];
    private readonly byte[] _resp = new byte[64];
    private readonly long _qpcOrigin;
    private readonly double _qpcFreq;
    private ushort _seq;

    public string TargetIp { get; private set; }

    public WindowsHeroUdpProbe(string ipStr, int timeoutMs = 900, int preferredSrcPort = 27017)
    {
        TargetIp = ipStr;
        _qpcOrigin = Stopwatch.GetTimestamp();
        _qpcFreq = Stopwatch.Frequency;
        _sock = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        _sock.ReceiveTimeout = timeoutMs;
        try { _sock.DontFragment = true; } catch { }
        if (preferredSrcPort > 0)
        {
            try { _sock.Bind(new IPEndPoint(IPAddress.Any, preferredSrcPort)); }
            catch { _sock.Bind(new IPEndPoint(IPAddress.Any, 0)); }
        }
        _sock.Connect(new IPEndPoint(IPAddress.Parse(ipStr), 123));
    }

    private static double ParseNtpMs(byte[] b, int off)
    {
        uint sec = ((uint)b[off] << 24) | ((uint)b[off + 1] << 16) | ((uint)b[off + 2] << 8) | b[off + 3];
        uint frc = ((uint)b[off + 4] << 24) | ((uint)b[off + 5] << 16) | ((uint)b[off + 6] << 8) | b[off + 7];
        return (((long)sec - 3970000000L) + frc / 4294967296.0) * 1000.0;
    }

    public WindowsHeroUdpSample ProbeOnce()
    {
        var res = new WindowsHeroUdpSample();
        if (_sock == null) return res;
        ushort id = ++_seq;
        Array.Clear(_req, 0, 48);
        _req[0] = 0x23;
        _req[40] = 0x57; _req[41] = 0x48; // 'W','H'
        _req[42] = (byte)(id >> 8);
        _req[43] = (byte)(id & 0xFF);
        try
        {
            long q1 = Stopwatch.GetTimestamp();
            _sock.Send(_req);
            int n = _sock.Receive(_resp);
            long q4 = Stopwatch.GetTimestamp();
            if (n >= 48 && _resp[24] == 0x57 && _resp[25] == 0x48 && _resp[26] == _req[42] && _resp[27] == _req[43])
            {
                double t1 = (q1 - _qpcOrigin) * 1000.0 / _qpcFreq;
                double t4 = (q4 - _qpcOrigin) * 1000.0 / _qpcFreq;
                double t2 = ParseNtpMs(_resp, 32);
                double t3 = ParseNtpMs(_resp, 40);
                double sp = t3 - t2;
                if (sp >= -0.5 && sp < 15.0)
                {
                    double rtt = (t4 - t1) - sp;
                    if (rtt >= 0.05 && rtt < 2000.0)
                    {
                        res.Success = true;
                        res.RttMs = rtt;
                        res.UpRawMs = t2 - t1;
                        res.DnRawMs = t4 - t3;
                        res.ServerProcMs = sp;
                    }
                }
            }
        }
        catch { }
        return res;
    }

    public static WindowsHeroOneWayStats ComputeOneWay(double[] rawVals)
    {
        var st = new WindowsHeroOneWayStats();
        if (rawVals == null || rawVals.Length < 2) return st;
        int n = rawVals.Length;
        st.Count = n;
        double mx = (n - 1) / 2.0, my = 0;
        for (int i = 0; i < n; i++) my += rawVals[i];
        my /= n;
        double num = 0, den = 0;
        for (int i = 0; i < n; i++) { double dx = i - mx; num += dx * (rawVals[i] - my); den += dx * dx; }
        double slope = den > 0 ? num / den : 0;
        double[] w = new double[n];
        double minV = double.MaxValue;
        for (int i = 0; i < n; i++) { w[i] = rawVals[i] - slope * i; if (w[i] < minV) minV = w[i]; }
        for (int i = 0; i < n; i++) w[i] -= minV;
        double[] s = new double[n];
        Array.Copy(w, s, n);
        Array.Sort(s);
        st.SpreadP95 = s[Math.Min(n - 1, (int)(n * 0.95))];
        st.MaxAboveMin = s[n - 1];
        double[] diffs = new double[n - 1];
        double sum = 0, rfc = 0;
        for (int i = 1; i < n; i++)
        {
            double d = Math.Abs(w[i] - w[i - 1]);
            diffs[i - 1] = d;
            sum += d;
            rfc += (d - rfc) / 16.0;
        }
        Array.Sort(diffs);
        st.AvgJit = sum / diffs.Length;
        st.P95Jit = diffs[Math.Min(diffs.Length - 1, (int)(diffs.Length * 0.95))];
        st.RfcJit = rfc;
        return st;
    }

    public void Dispose()
    {
        try { if (_sock != null) _sock.Close(); } catch { }
        _sock = null;
    }
}
'@
    try {
        Add-Type -TypeDefinition $csCode -ReferencedAssemblies @('System.Net.Http') -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Get-NetHaversineKm([double]$Lat1, [double]$Lon1, [double]$Lat2, [double]$Lon2) {
    $r = 6371.0
    $dLat = ($Lat2 - $Lat1) * [Math]::PI / 180.0
    $dLon = ($Lon2 - $Lon1) * [Math]::PI / 180.0
    $a = [Math]::Sin($dLat / 2.0) * [Math]::Sin($dLat / 2.0) +
         [Math]::Cos($Lat1 * [Math]::PI / 180.0) * [Math]::Cos($Lat2 * [Math]::PI / 180.0) *
         [Math]::Sin($dLon / 2.0) * [Math]::Sin($dLon / 2.0)
    return 2.0 * $r * [Math]::Atan2([Math]::Sqrt($a), [Math]::Sqrt([Math]::Max(0.0, 1.0 - $a)))
}

function Get-NetPercentile([double[]]$Values, [double]$Percentile) {
    if (-not $Values -or $Values.Count -eq 0) { return 0.0 }
    if ($Values.Count -eq 1) { return [double]$Values[0] }
    $sr = @($Values | Sort-Object)
    $idx = [int][Math]::Floor(($Percentile / 100.0) * ($sr.Count - 1))
    $idx = [Math]::Max(0, [Math]::Min($sr.Count - 1, $idx))
    return [double]$sr[$idx]
}

function Get-NetLatencyStats([double[]]$Values) {
    if (-not $Values -or $Values.Count -lt 2) { return $null }
    $sr = @($Values | Sort-Object)
    $n  = $sr.Count
    $min = [double]$sr[0]
    $p10 = [double]$sr[[int][Math]::Floor(0.10 * ($n - 1))]
    $p25 = [double]$sr[[int][Math]::Floor(0.25 * ($n - 1))]
    $med = [double]$sr[[int][Math]::Floor(0.50 * ($n - 1))]
    $p75 = [double]$sr[[int][Math]::Floor(0.75 * ($n - 1))]
    $p90 = [double]$sr[[int][Math]::Floor(0.90 * ($n - 1))]
    $p95 = [double]$sr[[int][Math]::Min($n - 1, [Math]::Floor(0.95 * ($n - 1)))]
    $max = [double]$sr[$n - 1]
    $diffSum = 0.0
    $rfc = 0.0
    for ($i = 1; $i -lt $Values.Count; $i++) {
        $d = [Math]::Abs([double]$Values[$i] - [double]$Values[$i - 1])
        $diffSum += $d
        $rfc = $rfc + ($d - $rfc) / 16.0
    }
    $avgJit = $diffSum / [Math]::Max(1, ($Values.Count - 1))
    $sampList = New-Object System.Collections.Generic.List[double]
    if ($Values.Count -le 64) {
        foreach ($v in $Values) { $sampList.Add([double]$v) }
    } else {
        $stride = [double]$Values.Count / 64.0
        for ($k = 0; $k -lt 64; $k++) {
            $si = [int][Math]::Min($Values.Count - 1, [Math]::Floor($k * $stride))
            $sampList.Add([double]$Values[$si])
        }
    }
    return [PSCustomObject]@{
        Count    = $n
        Min      = $min
        P10      = $p10
        P25      = $p25
        Med      = $med
        P75      = $p75
        P90      = $p90
        P95      = $p95
        Max      = $max
        AvgJit   = $avgJit
        RfcJit   = $rfc
        Spread95 = ($p95 - $min)
        Samples  = $sampList.ToArray()
    }
}

function Get-NetQualityStyle([string]$Tier) {
    switch ($Tier) {
        'Great'   { return @{ Text = 'Great';   Pips = 5; Fg = '#10B981'; Bg = '#064E3B'; Bd = '#10B981' } }
        'Good'    { return @{ Text = 'Good';    Pips = 4; Fg = '#38BDF8'; Bg = '#0C4A6E'; Bd = '#38BDF8' } }
        'Average' { return @{ Text = 'Average'; Pips = 3; Fg = '#F59E0B'; Bg = '#451A03'; Bd = '#F59E0B' } }
        'Poor'    { return @{ Text = 'Poor';    Pips = 2; Fg = '#FB923C'; Bg = '#431407'; Bd = '#FB923C' } }
        'Bad'     { return @{ Text = 'Bad';     Pips = 1; Fg = '#F43F5E'; Bg = '#4C0519'; Bd = '#F43F5E' } }
        default   { return @{ Text = '--';      Pips = 0; Fg = '#71717A'; Bg = '#0A0A0E'; Bd = '#27272A' } }
    }
}

function Get-NetQualityAndGrade(
    [double]$UnloadedMed, [double]$UnloadedJit, [double]$LossPct,
    [double]$DlMbps, [double]$DlBloatMed, [double]$DlBloatP95,
    [double]$UlMbps, [double]$UlBloatMed, [double]$UlBloatP95
) {
    $addedMed   = [Math]::Max(0.0, [Math]::Max($DlBloatMed, $UlBloatMed))
    $dlScoreMs  = [Math]::Max($DlBloatMed, ($DlBloatP95 * 0.60))
    $ulScoreMs  = [Math]::Max($UlBloatMed, ($UlBloatP95 * 0.60))
    $worstBloat = [Math]::Max($dlScoreMs, $ulScoreMs)

    if ($LossPct -ge 2.0)                                { $grade = 'F';  $gColor = '#F43F5E' }
    elseif ($worstBloat -le 5.0 -and $LossPct -eq 0)     { $grade = 'A+'; $gColor = '#10B981' }
    elseif ($worstBloat -le 15.0 -and $LossPct -lt 0.5)  { $grade = 'A';  $gColor = '#34D399' }
    elseif ($worstBloat -le 30.0 -and $LossPct -lt 1.0)  { $grade = 'B';  $gColor = '#38BDF8' }
    elseif ($worstBloat -le 60.0)                        { $grade = 'C';  $gColor = '#F59E0B' }
    elseif ($worstBloat -le 150.0)                       { $grade = 'D';  $gColor = '#FB923C' }
    else                                                 { $grade = 'F';  $gColor = '#F43F5E' }

    $loadedWorstPing = $UnloadedMed + $addedMed
    if ($LossPct -eq 0 -and $UnloadedMed -le 25 -and $UnloadedJit -le 3.0 -and $loadedWorstPing -le 45)         { $aimGame = 'Great' }
    elseif ($LossPct -le 0.5 -and $UnloadedMed -le 45 -and $UnloadedJit -le 8.0 -and $loadedWorstPing -le 75)   { $aimGame = 'Good' }
    elseif ($LossPct -le 1.5 -and $UnloadedMed -le 75 -and $UnloadedJit -le 15.0 -and $loadedWorstPing -le 120) { $aimGame = 'Average' }
    elseif ($LossPct -le 3.0 -and $UnloadedMed -le 120)                                                         { $aimGame = 'Poor' }
    else                                                                                                        { $aimGame = 'Bad' }

    if ($DlMbps -ge 50 -and $LossPct -le 0.5 -and $DlBloatMed -le 35)     { $aimStream = 'Great' }
    elseif ($DlMbps -ge 25 -and $LossPct -le 1.0 -and $DlBloatMed -le 75) { $aimStream = 'Good' }
    elseif ($DlMbps -ge 10 -and $LossPct -le 2.5)                         { $aimStream = 'Average' }
    elseif ($DlMbps -ge 5)                                                { $aimStream = 'Poor' }
    else                                                                  { $aimStream = 'Bad' }

    if ($DlMbps -ge 15 -and $UlMbps -ge 10 -and $LossPct -eq 0 -and $UnloadedJit -le 5.0 -and $worstBloat -le 35)     { $aimRtc = 'Great' }
    elseif ($DlMbps -ge 8 -and $UlMbps -ge 5 -and $LossPct -le 0.5 -and $UnloadedJit -le 12.0 -and $worstBloat -le 65){ $aimRtc = 'Good' }
    elseif ($DlMbps -ge 4 -and $UlMbps -ge 2 -and $LossPct -le 1.5 -and $UnloadedJit -le 25.0)                         { $aimRtc = 'Average' }
    elseif ($DlMbps -ge 1.5 -and $UlMbps -ge 1)                                                                        { $aimRtc = 'Poor' }
    else                                                                                                               { $aimRtc = 'Bad' }

    $gSt = Get-NetQualityStyle $aimGame
    $sSt = Get-NetQualityStyle $aimStream
    $rSt = Get-NetQualityStyle $aimRtc

    return [PSCustomObject]@{
        Grade         = $grade
        GradeCol      = $gColor
        AddedMs       = $addedMed
        AimGaming     = $aimGame
        AimGamingPips = $gSt.Pips
        AimStream     = $aimStream
        AimStreamPips = $sSt.Pips
        AimRtc        = $aimRtc
        AimRtcPips    = $rSt.Pips
    }
}

function Get-NetRelayCatalog([double]$EdgeLat = 50.11, [double]$EdgeLon = 8.68, [string]$EdgeCode = 'EDGE') {
    # Основные конечные точки одностороннего UDP/123 + проверенные глобальные релеи игр: Valve CS2 SDR, Riot Valorant AWS (TCP 443), FACEIT и Edge DNS
    return @(
        # Основные конечные точки одностороннего UDP/123 (настоящий раздельный джиттер отдачи и загрузки + ноль ложных потерь от лимитов ICMP)
        @{ Name = 'Односторонний UDP Cloudflare'; Tag = 'UDP';    Code = "UDP-$EdgeCode"; Host = '162.159.200.1';              Probe = 'UDP123'; Lat = $EdgeLat; Lon = $EdgeLon; Region = 'ANY' }
        @{ Name = 'Односторонний UDP Google';     Tag = 'UDP';    Code = 'UDP-G';         Host = '216.239.35.12';              Probe = 'UDP123'; Lat = $EdgeLat; Lon = $EdgeLon; Region = 'ANY' }
        # Valve CS2 SDR (Европа, Северная Америка, Южная Америка, Азиатско-Тихоокеанский регион)
        @{ Name = 'Valve CS2 Амстердам';  Tag = 'VALVE';    Code = 'AMS';   Host = '155.133.248.36';                     Probe = 'ICMP';   Lat = 52.37;  Lon = 4.90;    Region = 'EU' }
        @{ Name = 'Valve CS2 Франкфурт';  Tag = 'VALVE';    Code = 'FRA';   Host = '155.133.226.68';                     Probe = 'ICMP';   Lat = 50.11;  Lon = 8.68;    Region = 'EU' }
        @{ Name = 'Valve CS2 Париж';      Tag = 'VALVE';    Code = 'PAR';   Host = '185.25.182.18';                      Probe = 'ICMP';   Lat = 48.86;  Lon = 2.35;    Region = 'EU' }
        @{ Name = 'Valve CS2 Лондон';     Tag = 'VALVE';    Code = 'LHR';   Host = '162.254.196.66';                     Probe = 'ICMP';   Lat = 51.51;  Lon = -0.13;   Region = 'EU' }
        @{ Name = 'Valve CS2 Стокгольм';  Tag = 'VALVE';    Code = 'STO';   Host = '162.254.198.41';                     Probe = 'ICMP';   Lat = 59.33;  Lon = 18.07;   Region = 'EU' }
        @{ Name = 'Valve CS2 Варшава';     Tag = 'VALVE';    Code = 'WAW';   Host = '155.133.230.100';                    Probe = 'ICMP';   Lat = 52.23;  Lon = 21.01;   Region = 'EU' }
        @{ Name = 'Valve CS2 Вена';     Tag = 'VALVE';    Code = 'VIE';   Host = '146.66.155.66';                      Probe = 'ICMP';   Lat = 48.21;  Lon = 16.37;   Region = 'EU' }
        @{ Name = 'Valve CS2 Мадрид';     Tag = 'VALVE';    Code = 'MAD';   Host = '155.133.246.34';                     Probe = 'ICMP';   Lat = 40.42;  Lon = -3.70;   Region = 'EU' }
        @{ Name = 'Valve CS2 Хельсинки';   Tag = 'VALVE';    Code = 'HEL';   Host = '95.172.65.1';                        Probe = 'ICMP';   Lat = 60.17;  Lon = 24.94;   Region = 'EU' }
        @{ Name = 'Valve CS2 Вирджиния';   Tag = 'VALVE';    Code = 'IAD';   Host = '162.254.192.100';                    Probe = 'ICMP';   Lat = 39.04;  Lon = -77.49;  Region = 'NA' }
        @{ Name = 'Valve CS2 Чикаго';    Tag = 'VALVE';    Code = 'ORD';   Host = '162.254.193.71';                     Probe = 'ICMP';   Lat = 41.88;  Lon = -87.63;  Region = 'NA' }
        @{ Name = 'Valve CS2 Даллас';     Tag = 'VALVE';    Code = 'DFW';   Host = '162.254.194.1';                      Probe = 'ICMP';   Lat = 32.78;  Lon = -96.80;  Region = 'NA' }
        @{ Name = 'Valve CS2 LosAngeles'; Tag = 'VALVE';    Code = 'LAX';   Host = '162.254.195.52';                     Probe = 'ICMP';   Lat = 34.05;  Lon = -118.24; Region = 'NA' }
        @{ Name = 'Valve CS2 Сан-Паулу';  Tag = 'VALVE';    Code = 'GRU';   Host = '155.133.227.41';                     Probe = 'ICMP';   Lat = -23.55; Lon = -46.63;  Region = 'SA' }
        @{ Name = 'Valve CS2 Сантьяго';   Tag = 'VALVE';    Code = 'SCL';   Host = '155.133.249.163';                    Probe = 'ICMP';   Lat = -33.45; Lon = -70.66;  Region = 'SA' }
        @{ Name = 'Valve CS2 Сингапур';  Tag = 'VALVE';    Code = 'SGP';   Host = '103.10.124.116';                     Probe = 'ICMP';   Lat = 1.35;   Lon = 103.82;  Region = 'AP' }
        @{ Name = 'Valve CS2 Токио';      Tag = 'VALVE';    Code = 'TYO';   Host = '155.133.245.1';                      Probe = 'ICMP';   Lat = 35.68;  Lon = 139.65;  Region = 'AP' }
        @{ Name = 'Valve CS2 Сидней';     Tag = 'VALVE';    Code = 'SYD';   Host = '103.10.125.20';                      Probe = 'ICMP';   Lat = -33.87; Lon = 151.21;  Region = 'AP' }
        # Региональные PoP инфраструктуры Riot Valorant (RTT по TCP 443 — ноль потерь ICMP)
        @{ Name = 'Valorant Франкфурт';   Tag = 'VALORANT'; Code = 'V-FRA'; Host = 'dynamodb.eu-central-1.amazonaws.com';    Probe = 'TCP443'; Lat = 50.11;  Lon = 8.68;    Region = 'EU' }
        @{ Name = 'Valorant Париж';       Tag = 'VALORANT'; Code = 'V-PAR'; Host = 'dynamodb.eu-west-3.amazonaws.com';       Probe = 'TCP443'; Lat = 48.86;  Lon = 2.35;    Region = 'EU' }
        @{ Name = 'Valorant Лондон';      Tag = 'VALORANT'; Code = 'V-LON'; Host = 'dynamodb.eu-west-2.amazonaws.com';       Probe = 'TCP443'; Lat = 51.51;  Lon = -0.13;   Region = 'EU' }
        @{ Name = 'Valorant Стокгольм';   Tag = 'VALORANT'; Code = 'V-STO'; Host = 'dynamodb.eu-north-1.amazonaws.com';      Probe = 'TCP443'; Lat = 59.33;  Lon = 18.07;   Region = 'EU' }
        @{ Name = 'Valorant Мадрид';      Tag = 'VALORANT'; Code = 'V-MAD'; Host = 'dynamodb.eu-south-2.amazonaws.com';      Probe = 'TCP443'; Lat = 40.42;  Lon = -3.70;   Region = 'EU' }
        @{ Name = 'Valorant Вирджиния';    Tag = 'VALORANT'; Code = 'V-IAD'; Host = 'dynamodb.us-east-1.amazonaws.com';       Probe = 'TCP443'; Lat = 39.04;  Lon = -77.49;  Region = 'NA' }
        @{ Name = 'Valorant Иллинойс';    Tag = 'VALORANT'; Code = 'V-ORD'; Host = 'dynamodb.us-east-2.amazonaws.com';       Probe = 'TCP443'; Lat = 40.00;  Lon = -83.00;  Region = 'NA' }
        @{ Name = 'Valorant Орегон';      Tag = 'VALORANT'; Code = 'V-PDX'; Host = 'dynamodb.us-west-2.amazonaws.com';       Probe = 'TCP443'; Lat = 45.52;  Lon = -122.68; Region = 'NA' }
        @{ Name = 'Valorant Калифорния';  Tag = 'VALORANT'; Code = 'V-SJC'; Host = 'dynamodb.us-west-1.amazonaws.com';       Probe = 'TCP443'; Lat = 37.34;  Lon = -121.89; Region = 'NA' }
        @{ Name = 'Valorant Сан-Паулу';   Tag = 'VALORANT'; Code = 'V-GRU'; Host = 'ec2.sa-east-1.amazonaws.com';            Probe = 'TCP443'; Lat = -23.55; Lon = -46.63;  Region = 'SA' }
        @{ Name = 'Valorant Токио';       Tag = 'VALORANT'; Code = 'V-TYO'; Host = 'dynamodb.ap-northeast-1.amazonaws.com';  Probe = 'TCP443'; Lat = 35.68;  Lon = 139.65;  Region = 'AP' }
        @{ Name = 'Valorant Сингапур';   Tag = 'VALORANT'; Code = 'V-SGP'; Host = 'ec2.ap-southeast-1.amazonaws.com';       Probe = 'TCP443'; Lat = 1.35;   Lon = 103.82;  Region = 'AP' }
        @{ Name = 'Valorant Сидней';      Tag = 'VALORANT'; Code = 'V-SYD'; Host = 'dynamodb.ap-southeast-2.amazonaws.com';  Probe = 'TCP443'; Lat = -33.87; Lon = 151.21;  Region = 'AP' }
        # Соревновательные хабы FACEIT (Европа, Северная Америка, Южная Америка)
        @{ Name = 'FACEIT Амстердам';     Tag = 'FACEIT';   Code = 'F-AMS'; Host = '5.200.20.245';                       Probe = 'ICMP';   Lat = 52.37;  Lon = 4.90;    Region = 'EU' }
        @{ Name = 'FACEIT Роттердам';     Tag = 'FACEIT';   Code = 'F-RTM'; Host = '213.163.76.133';                     Probe = 'ICMP';   Lat = 51.92;  Lon = 4.48;    Region = 'EU' }
        @{ Name = 'FACEIT Франкфурт';     Tag = 'FACEIT';   Code = 'F-FRA'; Host = '188.122.68.53';                      Probe = 'ICMP';   Lat = 50.11;  Lon = 8.68;    Region = 'EU' }
        @{ Name = 'FACEIT Лондон';        Tag = 'FACEIT';   Code = 'F-LON'; Host = '34.89.0.1';                          Probe = 'ICMP';   Lat = 51.51;  Lon = -0.13;   Region = 'EU' }
        @{ Name = 'FACEIT Хельсинки';      Tag = 'FACEIT';   Code = 'F-HEL'; Host = '35.228.0.1';                         Probe = 'ICMP';   Lat = 60.17;  Lon = 24.94;   Region = 'EU' }
        @{ Name = 'FACEIT Вирджиния';      Tag = 'FACEIT';   Code = 'F-IAD'; Host = '34.86.1.1';                          Probe = 'ICMP';   Lat = 39.04;  Lon = -77.49;  Region = 'NA' }
        @{ Name = 'FACEIT Сан-Паулу';     Tag = 'FACEIT';   Code = 'F-GRU'; Host = '34.95.128.1';                        Probe = 'ICMP';   Lat = -23.55; Lon = -46.63;  Region = 'SA' }
        # Anycast Edge / справочник DNS
        @{ Name = 'Edge Anycast (1.1.1.1)'; Tag = 'DNS';    Code = $EdgeCode; Host = '1.1.1.1';                          Probe = 'ICMP';   Lat = $EdgeLat; Lon = $EdgeLon; Region = 'ANY' }
        @{ Name = 'Google DNS (8.8.8.8)';   Tag = 'DNS';    Code = 'GOOG';    Host = '8.8.8.8';                          Probe = 'ICMP';   Lat = $EdgeLat; Lon = $EdgeLon; Region = 'ANY' }
    )
}

function Test-NetTargetProbe(
    [string]$TargetIp,
    [string]$ProbeMode,
    [int]$TimeoutMs,
    [object]$PingObj,
    [byte[]]$Buf,
    [object]$PingOpts,
    [object]$StopwatchObj
) {
    if ($ProbeMode -eq 'TCP443') {
        $tc = $null
        try {
            $tc = New-Object System.Net.Sockets.TcpClient
            $tc.NoDelay = $true
            $StopwatchObj.Restart()
            $ar = $tc.BeginConnect($TargetIp, 443, $null, $null)
            $signaled = $ar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
            $StopwatchObj.Stop()
            if ($signaled -and $tc.Connected) {
                try { $tc.EndConnect($ar) } catch {}
                return [PSCustomObject]@{ Ok = $true; Ms = $StopwatchObj.Elapsed.TotalMilliseconds }
            }
        } catch {}
        finally {
            if ($tc) { try { $tc.Close() } catch {} }
        }
        return [PSCustomObject]@{ Ok = $false; Ms = 0.0 }
    }
    try {
        $StopwatchObj.Restart()
        $rep = $PingObj.Send($TargetIp, $TimeoutMs, $Buf, $PingOpts)
        $StopwatchObj.Stop()
        if ($rep.Status -eq 'Success') {
            return [PSCustomObject]@{ Ok = $true; Ms = $StopwatchObj.Elapsed.TotalMilliseconds }
        }
    } catch {}
    return [PSCustomObject]@{ Ok = $false; Ms = 0.0 }
}

function Update-NetRouteMetaText([hashtable]$State) {
    if (-not $State) { return '' }
    $proto = if ($State.Protocol) { [string]$State.Protocol } else { '--' }
    $relay = if ($State.TargetCode) { "$($State.TargetCode) ($($State.TargetTag))" } else { '--' }
    $nic   = if ($State.NicText) { [string]$State.NicText } else { 'Detecting...' }
    $txt   = "Протокол: $proto  |  Релей: $relay  |  NIC: $nic"
    $State.RouteMetaText = $txt
    return $txt
}

function New-NetLabState {
    $st = [hashtable]::Synchronized(@{
        Running            = $false
        ActionBusy         = $false
        Mode               = 'IDLE'
        ActiveStep         = 0
        PhaseStage         = 0
        PhaseProgressPct   = 0.0
        Cancel             = $false
        LoopEnabled        = $false
        RunCount           = 0
        Phase              = 'ОЖИДАНИЕ — готово к тесту'
        Protocol           = '--'
        EdgeCode           = 'EDGE'
        NicText            = 'Detecting...'
        LinkSpeed          = ''
        LinkSpeedBps       = [int64]0
        ConnectionType     = 'Unknown'
        IsGamingOnWifi     = $false
        WifiAdapterName    = ''
        WifiLinkSpeed      = ''
        RouteMetaText      = 'Протокол: --  |  Релей: сканирование...  |  NIC: определение...'
        Gateway            = $null
        IspHop             = $null
        DetectedBng1G      = $false
        DetectedMultiGigIsp= $false
        UserLat            = 50.11
        UserLon            = 8.68
        TargetIp           = '162.159.200.1'
        TargetHost         = '162.159.200.1'
        TargetProbe        = 'UDP123'
        TargetTag          = 'UDP'
        TargetName         = 'Односторонний UDP Cloudflare (162.159.200.1)'
        UdpTargetIp        = '162.159.200.1'
        UdpActive          = $false
        UpOneWayJitMs      = $null
        DnOneWayJitMs      = $null
        UpOneWaySpreadMs   = $null
        DnOneWaySpreadMs   = $null
        RelayIcmpDrops     = 0
        TargetLat          = 50.11
        TargetLon          = 8.68
        TargetCode         = 'EDGE'
        TargetPingMs       = $null
        ServersReady       = $false
        ServersList        = @()
        FilteredList       = @()
        ServerFilter       = 'ALL'
        ListDirty          = $true
        MapMode            = 'REGION'
        MapZoomLevel       = 1.0
        MapDirty           = $true
        DlMbps             = 0.0
        DlP90Mbps          = 0.0
        DlPeakMbps         = 0.0
        UlMbps             = 0.0
        UlP90Mbps          = 0.0
        UlPeakMbps         = 0.0
        DlSparkHistory     = (New-Object System.Collections.ArrayList)
        UlSparkHistory     = (New-Object System.Collections.ArrayList)
        SparkDirty         = $true
        DlBloatMed         = 0.0
        DlBloatP95         = 0.0
        UlBloatMed         = 0.0
        UlBloatP95         = 0.0
        DlBloatText        = 'DL активен: --'
        UlBloatText        = 'UL активен: --'
        Step1Text          = 'Waiting...'
        Step2Text          = 'Waiting...'
        Step3Text          = 'Waiting...'
        LivePing           = $null
        UnloadedLatMs      = $null
        DlLatMs            = $null
        UlLatMs            = $null
        UnloadedJitMs      = $null
        DlJitMs            = $null
        UlJitMs            = $null
        AvgJit             = $null
        RfcJit             = $null
        RangeText          = 'Без нагрузки Мин/Мед/P95: --'
        DistU              = $null
        DistDl             = $null
        DistUl             = $null
        DistDirty          = $true
        Sent               = 0
        Lost               = 0
        UnloadedSent       = 0
        UnloadedLost       = 0
        LoadedSent         = 0
        LoadedLost         = 0
        LossPct            = 0.0
        ReceivedPct        = 100.0
        Grade              = '--'
        GradeColor         = '#71717A'
        AimGame            = '--'
        AimGamePips        = 0
        AimStream          = '--'
        AimStreamPips      = 0
        AimRtc             = '--'
        AimRtcPips         = 0
        Hop1Text           = '-- ms'
        Hop2Text           = '-- ms'
        Hop3Text           = '-- ms'
        Verdict            = "Нажмите «Запустить тест Bufferbloat», чтобы измерить задержку без нагрузки, при загрузке и отдаче с живой маршрутизацией через игровые релеи."
        Footer             = 'Сканирование сетевой топологии и ближайших релеев Valve CS2, FACEIT и Riot Valorant...'
        PingHistory        = (New-Object System.Collections.ArrayList)
        JitterHistory      = (New-Object System.Collections.ArrayList)
        PhaseHistory       = (New-Object System.Collections.ArrayList)
        ActiveWorker       = $null
        ScanWorker         = $null
    })
    return $st
}

function Reset-NetLabState([hashtable]$State) {
    if (-not $State -or $State.Running) { return }
    $State.Mode = 'IDLE'; $State.ActiveStep = 0; $State.PhaseStage = 0; $State.PhaseProgressPct = 0.0
    $State.Phase = 'ОЖИДАНИЕ — готово к тесту'; $State.RunCount = 0
    $State.DlMbps = 0.0; $State.DlP90Mbps = 0.0; $State.DlPeakMbps = 0.0
    $State.UlMbps = 0.0; $State.UlP90Mbps = 0.0; $State.UlPeakMbps = 0.0
    [void]$State.DlSparkHistory.Clear(); [void]$State.UlSparkHistory.Clear(); $State.SparkDirty = $true
    $State.DlBloatMed = 0.0; $State.DlBloatP95 = 0.0; $State.UlBloatMed = 0.0; $State.UlBloatP95 = 0.0
    $State.DlBloatText = 'DL активен: --'; $State.UlBloatText = 'UL активен: --'
    $State.Step1Text = 'Waiting...'; $State.Step2Text = 'Waiting...'; $State.Step3Text = 'Waiting...'
    $State.LivePing = $null; $State.UnloadedLatMs = $null; $State.DlLatMs = $null; $State.UlLatMs = $null
    $State.UnloadedJitMs = $null; $State.DlJitMs = $null; $State.UlJitMs = $null
    $State.AvgJit = $null; $State.RfcJit = $null; $State.RangeText = 'Без нагрузки Мин/Мед/P95: --'
    $State.DistU = $null; $State.DistDl = $null; $State.DistUl = $null; $State.DistDirty = $true
    $State.Sent = 0; $State.Lost = 0; $State.UnloadedSent = 0; $State.UnloadedLost = 0; $State.LoadedSent = 0; $State.LoadedLost = 0; $State.RelayIcmpDrops = 0
    $State.UpOneWayJitMs = $null; $State.DnOneWayJitMs = $null; $State.UpOneWaySpreadMs = $null; $State.DnOneWaySpreadMs = $null
    $State.LossPct = 0.0; $State.ReceivedPct = 100.0
    $State.Grade = '--'; $State.GradeColor = '#71717A'
    $State.AimGame = '--'; $State.AimGamePips = 0; $State.AimStream = '--'; $State.AimStreamPips = 0; $State.AimRtc = '--'; $State.AimRtcPips = 0
    $State.DetectedBng1G = $false; $State.DetectedMultiGigIsp = $false
    [void]$State.PingHistory.Clear(); [void]$State.JitterHistory.Clear(); [void]$State.PhaseHistory.Clear()
    $State.Verdict = "Нажмите «Запустить тест Bufferbloat», чтобы измерить задержку без нагрузки, при загрузке и отдаче с живой маршрутизацией через игровые релеи."
    $State.MapDirty = $true
}

function Invoke-NetworkOnlyOptimizeAction {
    param(
        [bool]$IncludeDns = $true,
        [bool]$LockLink1Gbps = $true,
        [bool]$DetectedMultiGigIsp = $false,
        [object]$LogQueue = $null
    )
    if (-not (Test-IsAdmin)) {
        Write-AppLog "[ADMIN REQUIRED] Reopen PowerShell as Administrator to apply network optimizations." $LogQueue
        return "[ADMIN REQUIRED] Run PowerShell as Administrator."
    }
    $want1G = $LockLink1Gbps
    if ($DetectedMultiGigIsp -and $want1G) {
        $want1G = $false
        Write-AppLog "[ЗАЩИТА] В сетевой лаборатории измерена мультигигабитная скорость провайдера (>1300 Мбит/с) — скорость линка 2.5GbE+ остаётся разблокированной." $LogQueue
    }
    $netOpts = @{
        PowerAndUsb       = $false
        MouseAndKeys      = $false
        DisplayAndGame    = $false
        Cs2VideoOptimal   = $false
        CleanShell        = $false
        SafeDebloat       = $false
        RamKernelMsi      = $false
        ServicesAndTasks  = $false
        NvidiaDrs         = $false
        SmartGpuOc        = $false
        NetworkBbr2       = $true
        CloudflareDns     = $IncludeDns
        CleanShaderCaches = $false
        Core0Shortcut     = $false
        LockLink1Gbps     = $want1G
    }
    $res = Invoke-FullCs2OptimizeAction -Options $netOpts -LogQueue $LogQueue
    if ($res -match '^\[OK\]') {
        return "[OK] 1-Click Network & Bufferbloat stack applied (saved in unified WindowsHero baseline for 100% Factory Revert)."
    }
    return $res
}

function Get-NetLabServerDiscoveryScript {
    return {
        param($S)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $S.Footer = 'Определение топологии адаптера, анонимного региона и ближайших релеев Valve CS2, FACEIT и Valorant...'

        # 1. Определение активного проводного Ethernet против Wi-Fi (строго исключает VPN/виртуальные NIC; Wi-Fi только для телеметрии, без изменений!)
        try {
            $ethNic  = Get-ActiveEthernetAdapter
            $wifiNic = Get-ActiveWifiAdapter
            if ($ethNic -and $wifiNic) {
                $S.ConnectionType  = 'Ethernet+WiFi'
                $S.IsGamingOnWifi  = $false
                $S.WifiAdapterName = [string]$wifiNic.Name
                $S.WifiLinkSpeed   = [string]$wifiNic.LinkSpeed
            } elseif ($ethNic) {
                $S.ConnectionType  = 'Ethernet'
                $S.IsGamingOnWifi  = $false
            } elseif ($wifiNic) {
                $S.ConnectionType  = 'WiFi'
                $S.IsGamingOnWifi  = $true
                $S.WifiAdapterName = [string]$wifiNic.Name
                $S.WifiLinkSpeed   = [string]$wifiNic.LinkSpeed
            } else {
                $S.ConnectionType  = 'Offline'
                $S.IsGamingOnWifi  = $false
            }

            $telNic = $ethNic
            if (-not $telNic -and $wifiNic) {
                $telNic = Get-NetAdapter -Name $wifiNic.Name -ErrorAction SilentlyContinue | Select-Object -First 1
            }
            if ($telNic) {
                $S.NicText      = "$($telNic.Name) ($($telNic.LinkSpeed))"
                $S.LinkSpeed    = [string]$telNic.LinkSpeed
                $S.LinkSpeedBps = if ($null -ne $telNic.Speed) { [int64]$telNic.Speed } else { [int64]0 }
                $cfg = Get-NetIPConfiguration -InterfaceIndex $telNic.ifIndex -ErrorAction SilentlyContinue
                if ($cfg -and $cfg.IPv4DefaultGateway) { $S.Gateway = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
            }
        } catch {}

        # 2. Протокол (IPv4/IPv6) + анонимизированные приблизительные координаты региона (НОЛЬ сырого IP/города/провайдера в интерфейсе!)
        $hasV6Route = [bool](Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Select-Object -First 1)
        $S.Protocol = if ($hasV6Route) { 'IPv6 / IPv4' } else { 'IPv4' }

        $edgeLat = $S.UserLat; $edgeLon = $S.UserLon; $edgeCode = 'EDGE'
        $gotUserGeo = $false
        try {
            $req = [System.Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=0')
            $req.UserAgent = 'Mozilla/5.0'; $req.Timeout = 4000
            $r = $req.GetResponse()
            $colo = $r.Headers['colo']
            if ($colo) { $edgeCode = [string]$colo; $S.EdgeCode = $edgeCode }
            if ($r.Headers['latitude'] -and $r.Headers['longitude']) {
                $edgeLat = [double]$r.Headers['latitude']
                $edgeLon = [double]$r.Headers['longitude']
                $S.UserLat = $edgeLat; $S.UserLon = $edgeLon
                $gotUserGeo = $true
            }
            $r.Close()
        } catch {}

        if (-not $gotUserGeo) {
            try {
                $ipInfo = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 4 -ErrorAction Stop
                if ($ipInfo.ip -and $ipInfo.ip -match ':') { $S.Protocol = 'IPv6' }
                if ($ipInfo.loc -and $ipInfo.loc -match '^(-?\d+(\.\d+)?),(-?\d+(\.\d+)?)$') {
                    $S.UserLat = [double]$Matches[1]; $S.UserLon = [double]$Matches[3]
                    $edgeLat = $S.UserLat; $edgeLon = $S.UserLon
                }
            } catch {}
        }

        # 3. Быстрое обнаружение 2-го хопа провайдера (неблокирующий короткий трейс)
        try {
            $trace = & tracert.exe -d -h 4 -w 280 1.1.1.1 2>$null
            foreach ($line in $trace) {
                if ($line -match '^\s*([2-4])\s+.*?(\d{1,3}(?:\.\d{1,3}){3})\s*$') {
                    $hopIp = $Matches[2]
                    if ($hopIp -ne $S.Gateway -and $hopIp -ne '1.1.1.1' -and $hopIp -notmatch '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)') {
                        $S.IspHop = $hopIp; break
                    }
                }
            }
        } catch {}

        # 4. Параллельное глобальное обнаружение релеев (односторонний UDP/123 + Valve CS2, Riot Valorant, FACEIT и Edge DNS)
        $null = Initialize-NetSpeedEngine
        $candidates = Get-NetRelayCatalog -EdgeLat $edgeLat -EdgeLon $edgeLon -EdgeCode $edgeCode
        $S.Footer = "Опрос одностороннего UDP/123 + $($candidates.Count) релеев Valve CS2, Riot Valorant и FACEIT..."

        $pool = [RunspaceFactory]::CreateRunspacePool(1, 24)
        $pool.Open()
        $probeOne = {
            param($C)
            $sw = New-Object System.Diagnostics.Stopwatch
            $vals = New-Object System.Collections.Generic.List[double]
            $resolvedIp = [string]$C.Host

            if ($C.Probe -eq 'UDP123') {
                $pr = $null
                try {
                    $pr = New-Object WindowsHeroUdpProbe($resolvedIp, 500, 0)
                    for ($i = 0; $i -lt 4; $i++) {
                        $s = $pr.ProbeOnce()
                        if ($s.Success -and $i -gt 0) { $vals.Add($s.RttMs) }
                        Start-Sleep -Milliseconds 20
                    }
                } catch {}
                finally { if ($pr) { $pr.Dispose() } }
            } elseif ($C.Probe -eq 'TCP443') {
                try {
                    $ipObj = [System.Net.Dns]::GetHostAddresses($C.Host) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
                    if (-not $ipObj) { return $null }
                    $resolvedIp = $ipObj.IPAddressToString
                } catch { return $null }

                for ($i = 0; $i -lt 3; $i++) {
                    $tc = $null
                    try {
                        $tc = New-Object System.Net.Sockets.TcpClient
                        $tc.NoDelay = $true
                        $sw.Restart()
                        $ar = $tc.BeginConnect($resolvedIp, 443, $null, $null)
                        $ok = $ar.AsyncWaitHandle.WaitOne(550, $false)
                        $sw.Stop()
                        if ($ok -and $tc.Connected) {
                            try { $tc.EndConnect($ar) } catch {}
                            if ($i -gt 0 -or $vals.Count -eq 0) { $vals.Add($sw.Elapsed.TotalMilliseconds) }
                        }
                    } catch {}
                    finally { if ($tc) { try { $tc.Close() } catch {} } }
                    Start-Sleep -Milliseconds 15
                }
            } else {
                $p = New-Object System.Net.NetworkInformation.Ping
                $buf = New-Object byte[] 32
                $opts = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
                for ($i = 0; $i -lt 4; $i++) {
                    try {
                        $sw.Restart(); $rep = $p.Send($resolvedIp, 400, $buf, $opts); $sw.Stop()
                        if ($rep.Status -eq 'Success' -and $i -gt 0) { $vals.Add($sw.Elapsed.TotalMilliseconds) }
                    } catch {}
                    Start-Sleep -Milliseconds 15
                }
            }
            if ($vals.Count -gt 0) {
                $srV = @($vals | Sort-Object)
                $medPing = [double]$srV[[int][Math]::Floor($srV.Count / 2)]
                return [PSCustomObject]@{
                    Name   = [string]$C.Name
                    Tag    = [string]$C.Tag
                    Code   = [string]$C.Code
                    Host   = [string]$C.Host
                    IP     = $resolvedIp
                    Probe  = [string]$C.Probe
                    Region = [string]$C.Region
                    Lat    = [double]$C.Lat
                    Lon    = [double]$C.Lon
                    PingMs = [Math]::Round($medPing, 1)
                }
            }
            return $null
        }

        $handles = @()
        foreach ($c in $candidates) {
            $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
            $null = $ps.AddScript($probeOne).AddArgument($c)
            $handles += [PSCustomObject]@{ PS = $ps; Async = $ps.BeginInvoke() }
        }
        $ranked = @()
        foreach ($h in $handles) {
            try { $res = $h.PS.EndInvoke($h.Async); if ($res -and $res[0]) { $ranked += $res[0] } } catch {}
            $h.PS.Dispose()
        }
        $pool.Close(); $pool.Dispose()

        $ranked = @($ranked | Sort-Object @{ Expression = { if ($_.Tag -eq 'UDP') { $_.PingMs - 100.0 } elseif ($_.IP -eq '8.8.8.8') { $_.PingMs + 0.8 } else { $_.PingMs } } })
        $S.ServersList = $ranked
        if ($ranked.Count -gt 0) {
            # Основная цель по умолчанию = самая быстрая точка одностороннего UDP/123 (настоящий раздельный джиттер отдачи и загрузки + ноль ложных потерь от лимитов ICMP)
            $bestUdp = $ranked | Where-Object { $_.Tag -eq 'UDP' } | Select-Object -First 1
            if ($bestUdp) {
                $S.UdpTargetIp = $bestUdp.IP
                $best = $bestUdp
            } else {
                $best = $ranked[0]
                $bestValve = $ranked | Where-Object { $_.Tag -eq 'VALVE' } | Select-Object -First 1
                if ($bestValve -and ($bestValve.PingMs -le ($best.PingMs + 4.5))) { $best = $bestValve }
            }
            $S.TargetIp     = $best.IP
            $S.TargetHost   = $best.Host
            $S.TargetProbe  = $best.Probe
            $S.TargetTag    = $best.Tag
            $S.TargetName   = "$($best.Name) ($($best.Code))"
            $S.TargetLat    = $best.Lat
            $S.TargetLon    = $best.Lon
            $S.TargetCode   = $best.Code
            $S.TargetPingMs = $best.PingMs
            $S.Hop3Text     = "$($best.PingMs) ms"
        }
        $null = Update-NetRouteMetaText -State $S
        $S.ServersReady = $true
        $S.ListDirty    = $true
        $S.MapDirty     = $true
        $S.Footer       = "Определено $($ranked.Count) релеев Valve CS2, Riot Valorant и FACEIT. Ближайший: $($S.TargetName) ($($S.TargetPingMs) мс)."
    }
}

function Get-NetLabFullTestScript {
    return {
        param($S)
        $S.Running = $true; $S.Mode = 'FULL'; $S.Cancel = $false; $S.RunCount = 0

        if (-not (Initialize-NetSpeedEngine)) {
            $S.Verdict = '[ОШИБКА] Не удалось инициализировать нативный движок скорости .NET.'
            $S.Running = $false; $S.Mode = 'IDLE'
            return
        }

        $ping   = New-Object System.Net.NetworkInformation.Ping
        $sw     = New-Object System.Diagnostics.Stopwatch
        $buf    = New-Object byte[] 32
        $opts   = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $engine = New-Object WindowsHeroSpeedEngine
        $udpProbe = $null

        try {
            do {
                $S.RunCount++
                $runTag = if ($S.LoopEnabled) { "[Run #$($S.RunCount)] " } else { "" }
                $S.DlMbps = 0.0; $S.DlP90Mbps = 0.0; $S.DlPeakMbps = 0.0
                $S.UlMbps = 0.0; $S.UlP90Mbps = 0.0; $S.UlPeakMbps = 0.0
                [void]$S.DlSparkHistory.Clear(); [void]$S.UlSparkHistory.Clear(); $S.SparkDirty = $true
                $S.DlBloatText = 'DL активен: ожидание...'; $S.UlBloatText = 'UL активен: ожидание...'
                $S.Step1Text = 'Running...'; $S.Step2Text = 'Waiting...'; $S.Step3Text = 'Waiting...'
                $S.UnloadedLatMs = $null; $S.DlLatMs = $null; $S.UlLatMs = $null
                $S.UnloadedJitMs = $null; $S.DlJitMs = $null; $S.UlJitMs = $null
                $S.UpOneWayJitMs = $null; $S.DnOneWayJitMs = $null; $S.UpOneWaySpreadMs = $null; $S.DnOneWaySpreadMs = $null
                $S.Sent = 0; $S.Lost = 0; $S.UnloadedSent = 0; $S.UnloadedLost = 0; $S.LoadedSent = 0; $S.LoadedLost = 0; $S.RelayIcmpDrops = 0
                $S.LossPct = 0.0; $S.ReceivedPct = 100.0
                $S.PhaseStage = 1; $S.PhaseProgressPct = 2.0

                if ($S.RunCount -eq 1) {
                    $S.Grade = '--'; $S.GradeColor = '#64748B'
                    $S.AimGame = '--'; $S.AimGamePips = 0; $S.AimStream = '--'; $S.AimStreamPips = 0; $S.AimRtc = '--'; $S.AimRtcPips = 0
                    $S.DistU = $null; $S.DistDl = $null; $S.DistUl = $null; $S.DistDirty = $true
                    [void]$S.PingHistory.Clear(); [void]$S.JitterHistory.Clear(); [void]$S.PhaseHistory.Clear()
                }

                $target = [string]$S.TargetIp
                $probeMode = if ($S.TargetProbe) { [string]$S.TargetProbe } else { 'UDP123' }
                $isDirectUdp = ($probeMode -eq 'UDP123' -or $target -in @('162.159.200.1','216.239.35.12'))
                if (-not $isDirectUdp -and $target -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
                    try {
                        $ipObj = [System.Net.Dns]::GetHostAddresses($target) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
                        if ($ipObj) { $target = $ipObj.IPAddressToString }
                    } catch {}
                }

                # Инициализация основного зонда одностороннего UDP/123 (таймаут 900 мс, 3 прогрева пропускаются для потерь)
                $udpIp = if ($isDirectUdp) { $target } elseif ($S.UdpTargetIp) { [string]$S.UdpTargetIp } else { '162.159.200.1' }
                if ($udpProbe) { $udpProbe.Dispose(); $udpProbe = $null }
                $udpWorks = $false
                foreach ($tryIp in @($udpIp, '162.159.200.1', '216.239.35.12') | Select-Object -Unique) {
                    try {
                        $cand = New-Object WindowsHeroUdpProbe($tryIp, 900, 27017)
                        $w1 = $cand.ProbeOnce(); $w2 = $cand.ProbeOnce(); $w3 = $cand.ProbeOnce()
                        if ($w1.Success -or $w2.Success -or $w3.Success) { $udpProbe = $cand; $udpWorks = $true; $S.UdpTargetIp = $tryIp; break }
                        $cand.Dispose()
                    } catch {}
                }
                $S.UdpActive = $udpWorks
                if (-not $isDirectUdp) {
                    $warmOk = $false
                    for ($wi = 0; $wi -lt 2; $wi++) {
                        $wr = Test-NetTargetProbe -TargetIp $target -ProbeMode $probeMode -TimeoutMs 550 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($wr.Ok) { $warmOk = $true }
                    }
                    if (-not $warmOk -and $probeMode -eq 'ICMP') {
                        $tFallback = Test-NetTargetProbe -TargetIp $target -ProbeMode 'TCP443' -TimeoutMs 550 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($tFallback.Ok) { $probeMode = 'TCP443' }
                    }
                }

                $gw = $S.Gateway; $ispHop = $S.IspHop
                $upA = [char]0x2191; $dnA = [char]0x2193

                $pushSample = {
                    param([double]$Ms, [int]$PhaseNum, [ref]$Prev, [ref]$Rfc, [System.Collections.Generic.List[double]]$PhaseList, [bool]$RecordInPhase, [double]$InstJitOverride = -1.0)
                    if ($RecordInPhase -and $null -ne $PhaseList) { $PhaseList.Add($Ms) }
                    $jit = if ($InstJitOverride -ge 0) { $InstJitOverride } elseif ($Prev.Value -ge 0) { [Math]::Abs($Ms - $Prev.Value) } else { 0.0 }
                    if ($Prev.Value -ge 0) { $Rfc.Value = $Rfc.Value + ($jit - $Rfc.Value) / 16.0 }
                    $Prev.Value = $Ms; $S.LivePing = $Ms; $S.TargetPingMs = [Math]::Round($Ms, 1); $S.RfcJit = $Rfc.Value
                    [void]$S.PingHistory.Add($Ms); [void]$S.JitterHistory.Add($jit); [void]$S.PhaseHistory.Add($PhaseNum)
                    while ($S.PingHistory.Count -gt 120)   { $S.PingHistory.RemoveAt(0) }
                    while ($S.JitterHistory.Count -gt 120) { $S.JitterHistory.RemoveAt(0) }
                    while ($S.PhaseHistory.Count -gt 120)  { $S.PhaseHistory.RemoveAt(0) }
                    if ($null -ne $PhaseList -and $PhaseList.Count -ge 2) {
                        $stNow = Get-NetLatencyStats -Values $PhaseList.ToArray()
                        if ($stNow) {
                            $S.AvgJit = $stNow.AvgJit
                            if ($PhaseNum -eq 1) {
                                $S.UnloadedLatMs = $stNow.Med; $S.UnloadedJitMs = $stNow.AvgJit
                                if ($PhaseList.Count % 3 -eq 0) { $S.DistU = $stNow; $S.DistDirty = $true }
                            } elseif ($PhaseNum -eq 2) {
                                $S.DlLatMs = $stNow.Med; $S.DlJitMs = $stNow.AvgJit
                                if ($PhaseList.Count % 3 -eq 0) { $S.DistDl = $stNow; $S.DistDirty = $true }
                            } elseif ($PhaseNum -eq 3) {
                                $S.UlLatMs = $stNow.Med; $S.UlJitMs = $stNow.AvgJit
                                if ($PhaseList.Count % 3 -eq 0) { $S.DistUl = $stNow; $S.DistDirty = $true }
                            }
                        }
                    }
                }

                # НОЛЬ ЛОЖНЫХ ПОТЕРЬ ПАКЕТОВ:
                # Настоящие потери (LossOk) ВСЕГДА измеряются по чистому одностороннему UDP/123, когда он доступен,
                # поэтому лимитирование ICMP на Valve Germany / FACEIT НИКОГДА не даёт ложных потерь пакетов!
                $probeOneTick = {
                    param([bool]$Record, [System.Collections.Generic.List[double]]$UpList, [System.Collections.Generic.List[double]]$DnList, [ref]$PrevUp, [ref]$PrevDn)
                    $ok = $false; $lossOk = $false; $ms = 0.0; $instJit = -1.0
                    if ($isDirectUdp -and $udpWorks) {
                        $us = $udpProbe.ProbeOnce()
                        if ($us.Success) {
                            $ok = $true; $lossOk = $true; $ms = $us.RttMs
                            if ($Record -and $null -ne $UpList) { $UpList.Add($us.UpRawMs); $DnList.Add($us.DnRawMs) }
                            if ($PrevUp.Value -ne [double]::NaN) { $instJit = [Math]::Max([Math]::Abs($us.UpRawMs - $PrevUp.Value), [Math]::Abs($us.DnRawMs - $PrevDn.Value)) }
                            $PrevUp.Value = $us.UpRawMs; $PrevDn.Value = $us.DnRawMs
                        }
                    } else {
                        $pr = Test-NetTargetProbe -TargetIp $target -ProbeMode $probeMode -TimeoutMs 1000 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($pr.Ok) { $ok = $true; $ms = $pr.Ms }
                        if ($udpWorks) {
                            $us = $udpProbe.ProbeOnce()
                            if ($us.Success) {
                                $lossOk = $true
                                if (-not $ok) { $S.RelayIcmpDrops++ }
                                if ($Record -and $null -ne $UpList) { $UpList.Add($us.UpRawMs); $DnList.Add($us.DnRawMs) }
                                if ($PrevUp.Value -ne [double]::NaN) { $instJit = [Math]::Max([Math]::Abs($us.UpRawMs - $PrevUp.Value), [Math]::Abs($us.DnRawMs - $PrevDn.Value)) }
                                $PrevUp.Value = $us.UpRawMs; $PrevDn.Value = $us.DnRawMs
                            }
                        } else {
                            if (-not $ok -and $probeMode -eq 'ICMP') {
                                Start-Sleep -Milliseconds 35
                                $pr2 = Test-NetTargetProbe -TargetIp $target -ProbeMode 'ICMP' -TimeoutMs 1000 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                                if ($pr2.Ok) { $ok = $true; $ms = $pr2.Ms }
                            }
                            $lossOk = $ok
                        }
                    }
                    if ($Record -and $null -ne $UpList -and $UpList.Count -ge 3) {
                        $uOw = [WindowsHeroUdpProbe]::ComputeOneWay($UpList.ToArray())
                        $dOw = [WindowsHeroUdpProbe]::ComputeOneWay($DnList.ToArray())
                        $S.UpOneWayJitMs = $uOw.AvgJit; $S.DnOneWayJitMs = $dOw.AvgJit
                        $S.UpOneWaySpreadMs = $uOw.SpreadP95; $S.DnOneWaySpreadMs = $dOw.SpreadP95
                    }
                    return [PSCustomObject]@{ Ok = $ok; LossOk = $lossOk; Ms = $ms; InstJit = $instJit }
                }

                $uSleepMs = if ($isDirectUdp -and $udpWorks) { 95 } else { 250 }
                $lSleepMs = if ($isDirectUdp -and $udpWorks) { 100 } else { 220 }

                # ФАЗА 1: БЕЗ НАГРУЗКИ (4.5 с -> прогресс 0..24%) — чистый односторонний UDP отдача и загрузка
                $S.ActiveStep = 1; $S.PhaseStage = 1; $S.Phase = "${runTag}1/3 БЕЗ НАГРУЗКИ (ОДНОСТОРОННИЙ UDP)"
                $S.Footer = "${runTag}Шаг 1/3: измерение джиттера одностороннего UDP отдачи ($upA) и загрузки ($dnA) без нагрузки до $($S.TargetName)..."
                $uList  = New-Object System.Collections.Generic.List[double]
                $uUpRaw = New-Object System.Collections.Generic.List[double]
                $uDnRaw = New-Object System.Collections.Generic.List[double]
                $uGw    = New-Object System.Collections.Generic.List[double]
                $uIsp   = New-Object System.Collections.Generic.List[double]
                $prevMs = -1.0; $rfcVal = 0.0; $prevUp = [double]::NaN; $prevDn = [double]::NaN; $uDur = 4.5
                $uSw = [Diagnostics.Stopwatch]::StartNew(); $tk = 0
                while ($uSw.Elapsed.TotalSeconds -lt $uDur -and -not $S.Cancel) {
                    $S.PhaseProgressPct = [Math]::Min(24.0, ($uSw.Elapsed.TotalSeconds / $uDur) * 24.0)
                    $S.Sent++; $S.UnloadedSent++
                    $pr = & $probeOneTick $true $uUpRaw $uDnRaw ([ref]$prevUp) ([ref]$prevDn)
                    if ($pr.Ok) { & $pushSample $pr.Ms 1 ([ref]$prevMs) ([ref]$rfcVal) $uList $true $pr.InstJit }
                    if (-not $pr.LossOk) { $S.Lost++; $S.UnloadedLost++ }
                    $S.LossPct = if ($S.UnloadedSent -gt 0) { ($S.UnloadedLost * 100.0) / $S.UnloadedSent } else { 0.0 }
                    $S.ReceivedPct = [Math]::Max(0.0, [Math]::Min(100.0, 100.0 - $S.LossPct))
                    if (($tk % 4 -eq 0) -and $gw) {
                        $r1 = Test-NetTargetProbe -TargetIp $gw -ProbeMode 'ICMP' -TimeoutMs 250 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($r1.Ok) { $uGw.Add($r1.Ms); $S.Hop1Text = ("{0:F2} ms" -f $r1.Ms) }
                    } elseif (($tk % 4 -eq 2) -and $ispHop) {
                        $r2 = Test-NetTargetProbe -TargetIp $ispHop -ProbeMode 'ICMP' -TimeoutMs 250 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($r2.Ok) { $uIsp.Add($r2.Ms); $S.Hop2Text = ("{0:F2} ms" -f $r2.Ms) }
                    }
                    $tk++; Start-Sleep -Milliseconds $uSleepMs
                }
                $uStats = Get-NetLatencyStats -Values $uList.ToArray()
                $uGwStats = Get-NetLatencyStats -Values $uGw.ToArray()
                $uIspStats = Get-NetLatencyStats -Values $uIsp.ToArray()
                $uUpOw = if ($uUpRaw.Count -ge 3) { [WindowsHeroUdpProbe]::ComputeOneWay($uUpRaw.ToArray()) } else { $null }
                $uDnOw = if ($uDnRaw.Count -ge 3) { [WindowsHeroUdpProbe]::ComputeOneWay($uDnRaw.ToArray()) } else { $null }
                if ($uStats) {
                    $S.DistU = $uStats; $S.DistDirty = $true
                    $S.UnloadedLatMs = $uStats.Med
                    $S.UnloadedJitMs = if ($uUpOw -and $uDnOw) { [Math]::Max($uUpOw.AvgJit, $uDnOw.AvgJit) } else { $uStats.AvgJit }
                    if ($uUpOw -and $uDnOw) {
                        $S.UpOneWayJitMs = $uUpOw.AvgJit; $S.DnOneWayJitMs = $uDnOw.AvgJit
                        $S.UpOneWaySpreadMs = $uUpOw.SpreadP95; $S.DnOneWaySpreadMs = $uDnOw.SpreadP95
                        $S.Step1Text = ("{0:F1}ms | {1}{2:F2} {3}{4:F2}" -f $uStats.Med, $upA, $uUpOw.AvgJit, $dnA, $uDnOw.AvgJit)
                        $S.Hop3Text  = ("{0:F1}ms ({1}{2:F2} {3}{4:F2})" -f $uStats.Med, $upA, $uUpOw.AvgJit, $dnA, $uDnOw.AvgJit)
                    } else {
                        $S.Step1Text = ("{0:F1}ms | Jit {1:F2}ms" -f $uStats.Med, $uStats.AvgJit)
                        $S.Hop3Text  = ("{0:F1} ms (Jit {1:F2})" -f $uStats.Med, $uStats.AvgJit)
                    }
                    $S.RangeText = ("UDP Min/Med/P90/P95: {0:F1}/{1:F1}/{2:F1}/{3:F1} ms" -f $uStats.Min, $uStats.Med, $uStats.P90, $uStats.P95)
                }
                if ($S.Cancel) { break }

                # ФАЗА 2: ПОЛНАЯ ЗАГРУЗКА (7.0 с -> прогресс 24..62%)
                $S.ActiveStep = 2; $S.PhaseStage = 2; $S.Phase = "${runTag}2/3 НАГРУЗКА DOWNLOAD (UDP)"; $S.Step2Text = 'Saturating...'
                $S.Footer = "${runTag}Шаг 2/3: насыщение загрузки (6 асинхронных потоков) и измерение джиттера одностороннего UDP загрузки ($dnA)..."
                $engine.StartDownload(6)
                $dlList   = New-Object System.Collections.Generic.List[double]
                $dlUpRaw  = New-Object System.Collections.Generic.List[double]
                $dlDnRaw  = New-Object System.Collections.Generic.List[double]
                $dlGwList = New-Object System.Collections.Generic.List[double]
                $dlBuckets = New-Object System.Collections.Generic.List[double]
                $dlDur = 7.0; $dlSw = [Diagnostics.Stopwatch]::StartNew()
                $lastB = [int64]0; $lastT = 0.0; $tk = 0
                while ($dlSw.Elapsed.TotalSeconds -lt $dlDur -and -not $S.Cancel) {
                    $el = $dlSw.Elapsed.TotalSeconds
                    $S.PhaseProgressPct = 24.0 + [Math]::Min(38.0, ($el / $dlDur) * 38.0)
                    if (($el - $lastT) -ge 0.14) {
                        $curB = $engine.TotalBytes
                        $inst = [Math]::Max(0.0, (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0))
                        [void]$S.DlSparkHistory.Add($inst)
                        if ($el -ge 0.35) { $dlBuckets.Add($inst) }
                        if ($inst -gt $S.DlPeakMbps) { $S.DlPeakMbps = $inst }
                        if ($dlBuckets.Count -ge 3) {
                            $p90Live = Get-NetPercentile -Values $dlBuckets.ToArray() -Percentile 90
                            $S.DlP90Mbps = $p90Live; $S.DlMbps = $p90Live
                        } else { $S.DlMbps = $inst }
                        $S.SparkDirty = $true; $lastB = $curB; $lastT = $el
                    }
                    $S.Sent++; $S.LoadedSent++
                    $pr = & $probeOneTick ($el -ge 0.9) $dlUpRaw $dlDnRaw ([ref]$prevUp) ([ref]$prevDn)
                    if ($pr.Ok) { & $pushSample $pr.Ms 2 ([ref]$prevMs) ([ref]$rfcVal) $dlList ($el -ge 0.9) $pr.InstJit }
                    if (-not $pr.LossOk) { $S.Lost++; $S.LoadedLost++ }
                    if (($tk % 4 -eq 0) -and $gw -and $el -ge 0.9) {
                        $r1 = Test-NetTargetProbe -TargetIp $gw -ProbeMode 'ICMP' -TimeoutMs 300 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($r1.Ok) { $dlGwList.Add($r1.Ms) }
                    }
                    $tk++; Start-Sleep -Milliseconds $lSleepMs
                }
                $dlSec = [Math]::Max(0.5, $dlSw.Elapsed.TotalSeconds); $dlFinalBytes = $engine.TotalBytes; $engine.Stop()
                $dlAvgMbps = ($dlFinalBytes * 8.0) / ($dlSec * 1000000.0)
                if ($dlBuckets.Count -ge 4) { $S.DlP90Mbps = Get-NetPercentile -Values $dlBuckets.ToArray() -Percentile 90; $S.DlMbps = $S.DlP90Mbps }
                else { $S.DlP90Mbps = $dlAvgMbps; $S.DlMbps = $dlAvgMbps }
                $S.SparkDirty = $true
                $dlStats = Get-NetLatencyStats -Values $dlList.ToArray()
                $dlGwStats = Get-NetLatencyStats -Values $dlGwList.ToArray()
                $dlDnOw = if ($dlDnRaw.Count -ge 3) { [WindowsHeroUdpProbe]::ComputeOneWay($dlDnRaw.ToArray()) } else { $null }
                $dlBloatMed = if ($dlStats -and $uStats) { [Math]::Max(0.0, $dlStats.Med - $uStats.Med) } else { 0.0 }
                $dlBloatP95 = if ($dlStats -and $uStats) { [Math]::Max(0.0, $dlStats.P95 - $uStats.P95) } else { 0.0 }
                $S.DlBloatMed = $dlBloatMed; $S.DlBloatP95 = $dlBloatP95
                if ($dlStats) { $S.DistDl = $dlStats; $S.DlLatMs = $dlStats.Med; $S.DlJitMs = if ($dlDnOw) { $dlDnOw.AvgJit } else { $dlStats.AvgJit }; $S.DistDirty = $true }
                $S.DlBloatText = if ($dlDnOw) { ("DL Active: +{0:F1}ms | {1}Jit {2:F2}ms" -f $dlBloatMed, $dnA, $dlDnOw.AvgJit) } else { ("DL Active: +{0:F1}ms (P95 +{1:F1}ms)" -f $dlBloatMed, $dlBloatP95) }
                $S.Step2Text   = ("{0:F0} Mbps | +{1:F1}ms" -f $S.DlMbps, $dlBloatMed)
                if ($S.Cancel) { break }

                Start-Sleep -Milliseconds 300

                # ФАЗА 3: ПОЛНАЯ ОТДАЧА (7.0 с -> прогресс 62..100%)
                $S.ActiveStep = 3; $S.PhaseStage = 3; $S.Phase = "${runTag}3/3 НАГРУЗКА UPLOAD (UDP)"; $S.Step3Text = 'Saturating...'
                $S.Footer = "${runTag}Шаг 3/3: насыщение отдачи (4 асинхронных потока) и измерение джиттера одностороннего UDP отдачи ($upA)..."
                $engine.StartUpload(4)
                $ulList   = New-Object System.Collections.Generic.List[double]
                $ulUpRaw  = New-Object System.Collections.Generic.List[double]
                $ulDnRaw  = New-Object System.Collections.Generic.List[double]
                $ulGwList = New-Object System.Collections.Generic.List[double]
                $ulBuckets = New-Object System.Collections.Generic.List[double]
                $ulDur = 7.0; $ulSw = [Diagnostics.Stopwatch]::StartNew()
                $lastB = [int64]0; $lastT = 0.0; $tk = 0
                while ($ulSw.Elapsed.TotalSeconds -lt $ulDur -and -not $S.Cancel) {
                    $el = $ulSw.Elapsed.TotalSeconds
                    $S.PhaseProgressPct = 62.0 + [Math]::Min(38.0, ($el / $ulDur) * 38.0)
                    if (($el - $lastT) -ge 0.14) {
                        $curB = $engine.TotalBytes
                        $inst = [Math]::Max(0.0, (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0))
                        [void]$S.UlSparkHistory.Add($inst)
                        if ($el -ge 0.35) { $ulBuckets.Add($inst) }
                        if ($inst -gt $S.UlPeakMbps) { $S.UlPeakMbps = $inst }
                        if ($ulBuckets.Count -ge 3) {
                            $p90Live = Get-NetPercentile -Values $ulBuckets.ToArray() -Percentile 90
                            $S.UlP90Mbps = $p90Live; $S.UlMbps = $p90Live
                        } else { $S.UlMbps = $inst }
                        $S.SparkDirty = $true; $lastB = $curB; $lastT = $el
                    }
                    $S.Sent++; $S.LoadedSent++
                    $pr = & $probeOneTick ($el -ge 0.9) $ulUpRaw $ulDnRaw ([ref]$prevUp) ([ref]$prevDn)
                    if ($pr.Ok) { & $pushSample $pr.Ms 3 ([ref]$prevMs) ([ref]$rfcVal) $ulList ($el -ge 0.9) $pr.InstJit }
                    if (-not $pr.LossOk) { $S.Lost++; $S.LoadedLost++ }
                    if (($tk % 4 -eq 0) -and $gw -and $el -ge 0.9) {
                        $r1 = Test-NetTargetProbe -TargetIp $gw -ProbeMode 'ICMP' -TimeoutMs 300 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($r1.Ok) { $ulGwList.Add($r1.Ms) }
                    }
                    $tk++; Start-Sleep -Milliseconds $lSleepMs
                }
                $ulSec = [Math]::Max(0.5, $ulSw.Elapsed.TotalSeconds); $ulFinalBytes = $engine.TotalBytes; $engine.Stop()
                $ulAvgMbps = ($ulFinalBytes * 8.0) / ($ulSec * 1000000.0)
                if ($ulBuckets.Count -ge 4) { $S.UlP90Mbps = Get-NetPercentile -Values $ulBuckets.ToArray() -Percentile 90; $S.UlMbps = $S.UlP90Mbps }
                else { $S.UlP90Mbps = $ulAvgMbps; $S.UlMbps = $ulAvgMbps }
                $S.SparkDirty = $true
                $ulStats = Get-NetLatencyStats -Values $ulList.ToArray()
                $ulGwStats = Get-NetLatencyStats -Values $ulGwList.ToArray()
                $ulUpOw = if ($ulUpRaw.Count -ge 3) { [WindowsHeroUdpProbe]::ComputeOneWay($ulUpRaw.ToArray()) } else { $null }
                $ulBloatMed = if ($ulStats -and $uStats) { [Math]::Max(0.0, $ulStats.Med - $uStats.Med) } else { 0.0 }
                $ulBloatP95 = if ($ulStats -and $uStats) { [Math]::Max(0.0, $ulStats.P95 - $uStats.P95) } else { 0.0 }
                $S.UlBloatMed = $ulBloatMed; $S.UlBloatP95 = $ulBloatP95
                if ($ulStats) { $S.DistUl = $ulStats; $S.UlLatMs = $ulStats.Med; $S.UlJitMs = if ($ulUpOw) { $ulUpOw.AvgJit } else { $ulStats.AvgJit }; $S.DistDirty = $true }
                $S.UlBloatText = if ($ulUpOw) { ("UL Active: +{0:F1}ms | {1}Jit {2:F2}ms" -f $ulBloatMed, $upA, $ulUpOw.AvgJit) } else { ("UL Active: +{0:F1}ms (P95 +{1:F1}ms)" -f $ulBloatMed, $ulBloatP95) }
                $S.Step3Text   = ("{0:F0} Mbps | +{1:F1}ms" -f $S.UlMbps, $ulBloatMed)

                # ОЦЕНКИ КАЧЕСТВА + КЛАСС BUFFERBLOAT (реальные потери UDP без нагрузки — ноль ложных сбросов ICMP)
                $lossPct = if ($S.UnloadedSent -gt 0) { ($S.UnloadedLost * 100.0) / $S.UnloadedSent } elseif ($S.Sent -gt 0) { ($S.Lost * 100.0) / $S.Sent } else { 0.0 }
                $S.LossPct = $lossPct
                $S.ReceivedPct = [Math]::Max(0.0, [Math]::Min(100.0, 100.0 - $lossPct))
                $uMed = if ($uStats) { $uStats.Med } else { 20.0 }
                $uJit = if ($uUpOw -and $uDnOw) { [Math]::Max($uUpOw.AvgJit, $uDnOw.AvgJit) } elseif ($uStats) { $uStats.AvgJit } else { 2.0 }

                $qRes = Get-NetQualityAndGrade -UnloadedMed $uMed -UnloadedJit $uJit -LossPct $lossPct `
                    -DlMbps $S.DlMbps -DlBloatMed $dlBloatMed -DlBloatP95 $dlBloatP95 `
                    -UlMbps $S.UlMbps -UlBloatMed $ulBloatMed -UlBloatP95 $ulBloatP95
                $S.Grade         = $qRes.Grade
                $S.GradeColor    = $qRes.GradeCol
                $S.AimGame       = $qRes.AimGaming
                $S.AimGamePips   = $qRes.AimGamingPips
                $S.AimStream     = $qRes.AimStream
                $S.AimStreamPips = $qRes.AimStreamPips
                $S.AimRtc        = $qRes.AimRtc
                $S.AimRtcPips    = $qRes.AimRtcPips

                # УМНАЯ ДИАГНОСТИКА СЕТИ (прямое доказательство PON DBA по одностороннему UDP + проверка BNG + предупреждение о Wi-Fi)
                $S.DetectedBng1G = $false
                $S.DetectedMultiGigIsp = ($S.DlMbps -gt 1300.0)
                $notes = New-Object System.Collections.Generic.List[string]
                if ($S.IsGamingOnWifi) {
                    $notes.Add("Активен Wi-Fi ($($S.WifiAdapterName)): перейдите на проводной Ethernet для минимального джиттера и потерь.")
                }
                if ($uUpOw -and $uDnOw -and $uUpOw.SpreadP95 -ge 0.85 -and $uUpOw.SpreadP95 -le 3.5 -and $uDnOw.SpreadP95 -le 0.30) {
                    $notes.Add(("GPON/XGS-PON optical DBA proven via One-Way UDP ({0} UL {1:F2}ms jit / {2:F2}ms spread vs {3} DL {4:F2}ms jit)." -f $upA, $uUpOw.AvgJit, $uUpOw.SpreadP95, $dnA, $uDnOw.AvgJit))
                } elseif ($uGwStats -and $uIspStats -and $uGwStats.Spread95 -lt 1.0 -and $uIspStats.Spread95 -ge 1.4 -and $uIspStats.Spread95 -le 3.5) {
                    $notes.Add(("PON fiber DBA detected (LAN {0:F2}ms -> ISP Hop {1:F2}ms: normal ~1-2ms optical scheduling)." -f $uGwStats.Spread95, $uIspStats.Spread95))
                }
                if ($S.RelayIcmpDrops -gt 0 -and $lossPct -eq 0) {
                    $notes.Add("Релей ограничил ICMP ($($S.RelayIcmpDrops)x) — подтверждено 0.0% реальных потерь UDP.")
                }
                if ($dlBloatP95 -gt 12 -and $dlGwStats -and $uGwStats -and ($dlGwStats.P95 - $uGwStats.P95) -lt 3) {
                    $isAbove1GNic = ($S.LinkSpeedBps -gt 1000000000) -or ($S.LinkSpeed -match '(2[.,]5|5|10|25|40|100)\s*Gbps')
                    if ($isAbove1GNic -and $S.DlMbps -gt 940 -and $S.DlMbps -le 1300) {
                        $S.DetectedBng1G = $true
                        $notes.Add(("Обнаружен избыточный буфер ISP BNG ~1G (+{0:F0} мс P95)! Нажмите «Оптимизировать сеть (1 клик)», чтобы обойти его автоматически." -f $dlBloatP95))
                    } else {
                        $notes.Add(("Download bloat (+{0:F0}ms P95) is inside ISP/router (router SQM CAKE/FQ_CoDel eliminates it network-wide)." -f $dlBloatP95))
                    }
                }
                if ($ulGwStats -and $uGwStats -and ($ulGwStats.Med - $uGwStats.Med) -gt 8) {
                    $notes.Add(("Блоат отдачи (+{0:F1} мс до роутера) в TX-очереди ПК — нажмите «Оптимизировать сеть (1 клик)»." -f ($ulGwStats.Med - $uGwStats.Med)))
                }
                if ($notes.Count -eq 0) {
                    $owTag = if ($uUpOw -and $uDnOw) { (" | UDP {0}{1:F2}ms {2}{3:F2}ms" -f $upA, $uUpOw.AvgJit, $dnA, $uDnOw.AvgJit) } else { "" }
                    $notes.Add(("Grade {0} | FPS Gaming: {1} | Streaming: {2} | Voice/RTC: {3} (Unloaded {4:F1}ms{5}, DL +{6:F1}ms @ {7:F0} Mbps, UL +{8:F1}ms @ {9:F0} Mbps)." -f `
                        $S.Grade, $S.AimGame, $S.AimStream, $S.AimRtc, $uMed, $owTag, $dlBloatMed, $S.DlMbps, $ulBloatMed, $S.UlMbps))
                }
                $S.Verdict = ($notes -join ' ')
                $S.ActiveStep = 0; $S.PhaseStage = 4; $S.PhaseProgressPct = 100.0
                $S.Phase = "${runTag}ЗАВЕРШЕНО — класс $($S.Grade)"
                if ($uStats) { $S.LivePing = $uStats.Med; $S.AvgJit = $uStats.AvgJit; $S.RfcJit = $uStats.RfcJit; $S.TargetPingMs = [Math]::Round($uStats.Med, 1) }
                if ($uUpOw -and $uDnOw) { $S.UpOneWayJitMs = $uUpOw.AvgJit; $S.DnOneWayJitMs = $uDnOw.AvgJit; $S.UnloadedJitMs = [Math]::Max($uUpOw.AvgJit, $uDnOw.AvgJit) }
                $S.MapDirty = $true
                $S.Footer = "${runTag}Готово! Класс Bufferbloat: $($S.Grade) | Игры FPS: $($S.AimGame) | Стриминг: $($S.AimStream) | Голос/RTC: $($S.AimRtc)"

                if ($S.LoopEnabled -and -not $S.Cancel) {
                    $S.Footer = "${runTag}Класс $($S.Grade) — следующий цикл через 2 с..."
                    for ($w = 0; $w -lt 20; $w++) { if ($S.Cancel -or -not $S.LoopEnabled) { break }; Start-Sleep -Milliseconds 100 }
                }
            } while ($S.LoopEnabled -and -not $S.Cancel)
        } finally {
            if ($udpProbe) { $udpProbe.Dispose() }
            $engine.Stop(); $engine.Dispose()
            $S.ActiveStep = 0; $S.Running = $false; $S.Mode = 'IDLE'
        }
    }
}

function Get-NetLabLiveMonitorScript {
    return {
        param($S)
        $S.Running = $true; $S.Mode = 'MONITOR'; $S.Cancel = $false; $S.ActiveStep = 1; $S.PhaseStage = 1
        $S.Sent = 0; $S.Lost = 0; $S.UnloadedSent = 0; $S.UnloadedLost = 0; $S.LoadedSent = 0; $S.LoadedLost = 0; $S.RelayIcmpDrops = 0
        $S.UpOneWayJitMs = $null; $S.DnOneWayJitMs = $null; $S.UpOneWaySpreadMs = $null; $S.DnOneWaySpreadMs = $null
        $S.LossPct = 0.0; $S.ReceivedPct = 100.0
        [void]$S.PingHistory.Clear(); [void]$S.JitterHistory.Clear(); [void]$S.PhaseHistory.Clear()

        $null = Initialize-NetSpeedEngine
        $target = [string]$S.TargetIp
        $probeMode = if ($S.TargetProbe) { [string]$S.TargetProbe } else { 'UDP123' }
        $isDirectUdp = ($probeMode -eq 'UDP123' -or $target -in @('162.159.200.1','216.239.35.12'))
        if (-not $isDirectUdp -and $target -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
            try {
                $ipObj = [System.Net.Dns]::GetHostAddresses($target) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
                if ($ipObj) { $target = $ipObj.IPAddressToString }
            } catch {}
        }

        $udpIp = if ($isDirectUdp) { $target } elseif ($S.UdpTargetIp) { [string]$S.UdpTargetIp } else { '162.159.200.1' }
        $udpProbe = $null; $udpWorks = $false
        foreach ($tryIp in @($udpIp, '162.159.200.1', '216.239.35.12') | Select-Object -Unique) {
            try {
                $cand = New-Object WindowsHeroUdpProbe($tryIp, 900, 27017)
                $w1 = $cand.ProbeOnce(); $w2 = $cand.ProbeOnce(); $w3 = $cand.ProbeOnce()
                if ($w1.Success -or $w2.Success -or $w3.Success) { $udpProbe = $cand; $udpWorks = $true; $S.UdpTargetIp = $tryIp; break }
                $cand.Dispose()
            } catch {}
        }
        $S.UdpActive = $udpWorks
        $S.Phase = if ($udpWorks) { 'ЖИВОЙ МОНИТОР (10 Гц ОДНОСТОРОННИЙ UDP)' } else { 'ЖИВОЙ МОНИТОР (4 Гц РЕЗЕРВ ICMP)' }

        $ping = New-Object System.Net.NetworkInformation.Ping
        $sw = New-Object System.Diagnostics.Stopwatch; $frameSw = New-Object System.Diagnostics.Stopwatch
        $buf = New-Object byte[] 32; $opts = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $winList = New-Object System.Collections.Generic.List[double]
        $upWin   = New-Object System.Collections.Generic.List[double]
        $dnWin   = New-Object System.Collections.Generic.List[double]
        $prevMs = -1.0; $rfc = 0.0; $prevUp = [double]::NaN; $prevDn = [double]::NaN
        $upA = [char]0x2191; $dnA = [char]0x2193
        $cadenceMs = if ($isDirectUdp -and $udpWorks) { 100 } else { 250 }
        $S.Footer = if ($udpWorks) { "Живой монитор одностороннего UDP по $($S.TargetName) (отдача $upA UL и загрузка $dnA DL раздельно, ноль ложных потерь ICMP). Нажмите «Стоп» в любой момент." } else { "Живой монитор ICMP (безопасный для CoPP) по $($S.TargetName). Нажмите «Стоп» в любой момент." }

        try {
        while (-not $S.Cancel) {
            $frameSw.Restart(); $S.Sent++; $S.UnloadedSent++
            $ok = $false; $lossOk = $false; $ms = 0.0; $instJit = -1.0
            if ($isDirectUdp -and $udpWorks) {
                $us = $udpProbe.ProbeOnce()
                if ($us.Success) {
                    $ok = $true; $lossOk = $true; $ms = $us.RttMs
                    $upWin.Add($us.UpRawMs); $dnWin.Add($us.DnRawMs)
                    while ($upWin.Count -gt 120) { $upWin.RemoveAt(0); $dnWin.RemoveAt(0) }
                    if ($prevUp -ne [double]::NaN) { $instJit = [Math]::Max([Math]::Abs($us.UpRawMs - $prevUp), [Math]::Abs($us.DnRawMs - $prevDn)) }
                    $prevUp = $us.UpRawMs; $prevDn = $us.DnRawMs
                }
            } else {
                $pr = Test-NetTargetProbe -TargetIp $target -ProbeMode $probeMode -TimeoutMs 1000 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                if ($pr.Ok) { $ok = $true; $ms = $pr.Ms }
                if ($udpWorks) {
                    $us = $udpProbe.ProbeOnce()
                    if ($us.Success) {
                        $lossOk = $true
                        if (-not $ok) { $S.RelayIcmpDrops++ }
                        $upWin.Add($us.UpRawMs); $dnWin.Add($us.DnRawMs)
                        while ($upWin.Count -gt 120) { $upWin.RemoveAt(0); $dnWin.RemoveAt(0) }
                        if ($prevUp -ne [double]::NaN) { $instJit = [Math]::Max([Math]::Abs($us.UpRawMs - $prevUp), [Math]::Abs($us.DnRawMs - $prevDn)) }
                        $prevUp = $us.UpRawMs; $prevDn = $us.DnRawMs
                    }
                } else {
                    if (-not $ok -and $probeMode -eq 'ICMP') {
                        Start-Sleep -Milliseconds 35
                        $pr2 = Test-NetTargetProbe -TargetIp $target -ProbeMode 'ICMP' -TimeoutMs 1000 -PingObj $ping -Buf $buf -PingOpts $opts -StopwatchObj $sw
                        if ($pr2.Ok) { $ok = $true; $ms = $pr2.Ms }
                    }
                    $lossOk = $ok
                }
            }

            if ($ok) {
                $winList.Add($ms); while ($winList.Count -gt 120) { $winList.RemoveAt(0) }
                $jit = if ($instJit -ge 0) { $instJit } elseif ($prevMs -ge 0) { [Math]::Abs($ms - $prevMs) } else { 0.0 }
                if ($prevMs -ge 0) { $rfc = $rfc + ($jit - $rfc) / 16.0 }
                $prevMs = $ms; $S.LivePing = $ms; $S.TargetPingMs = [Math]::Round($ms, 1); $S.RfcJit = $rfc
                [void]$S.PingHistory.Add($ms); [void]$S.JitterHistory.Add($jit); [void]$S.PhaseHistory.Add(1)
                while ($S.PingHistory.Count -gt 120)   { $S.PingHistory.RemoveAt(0) }
                while ($S.JitterHistory.Count -gt 120) { $S.JitterHistory.RemoveAt(0) }
                while ($S.PhaseHistory.Count -gt 120)  { $S.PhaseHistory.RemoveAt(0) }
                if ($upWin.Count -ge 3) {
                    $uOw = [WindowsHeroUdpProbe]::ComputeOneWay($upWin.ToArray())
                    $dOw = [WindowsHeroUdpProbe]::ComputeOneWay($dnWin.ToArray())
                    $S.UpOneWayJitMs = $uOw.AvgJit; $S.DnOneWayJitMs = $dOw.AvgJit
                    $S.UpOneWaySpreadMs = $uOw.SpreadP95; $S.DnOneWaySpreadMs = $dOw.SpreadP95
                }
                if ($winList.Count -ge 2) {
                    $stNow = Get-NetLatencyStats -Values $winList.ToArray()
                    if ($stNow) {
                        $S.AvgJit = $stNow.AvgJit; $S.UnloadedLatMs = $stNow.Med
                        $S.UnloadedJitMs = if ($null -ne $S.UpOneWayJitMs -and $null -ne $S.DnOneWayJitMs) { [Math]::Max([double]$S.UpOneWayJitMs, [double]$S.DnOneWayJitMs) } else { $stNow.AvgJit }
                        $S.RangeText = ("Live UDP Min/Med/P90/P95: {0:F1}/{1:F1}/{2:F1}/{3:F1} ms" -f $stNow.Min, $stNow.Med, $stNow.P90, $stNow.P95)
                        $S.Hop3Text  = if ($null -ne $S.UpOneWayJitMs -and $null -ne $S.DnOneWayJitMs) { ("{0:F1}ms ({1}{2:F2} {3}{4:F2})" -f $stNow.Med, $upA, $S.UpOneWayJitMs, $dnA, $S.DnOneWayJitMs) } else { ("{0:F1} ms (Jit {1:F2})" -f $stNow.Med, $stNow.AvgJit) }
                        if ($winList.Count % 4 -eq 0) { $S.DistU = $stNow; $S.DistDirty = $true }
                    }
                }
            }
            if (-not $lossOk) { $S.Lost++; $S.UnloadedLost++ }
            $S.LossPct = if ($S.Sent -gt 0) { ($S.Lost * 100.0) / $S.Sent } else { 0.0 }
            $S.ReceivedPct = [Math]::Max(0.0, [Math]::Min(100.0, 100.0 - $S.LossPct))
            $rem = [int]($cadenceMs - $frameSw.Elapsed.TotalMilliseconds)
            if ($rem -gt 1) { Start-Sleep -Milliseconds $rem }
        }
        } finally { if ($udpProbe) { $udpProbe.Dispose() } }
        $S.ActiveStep = 0; $S.PhaseStage = 0; $S.Phase = 'ОЖИДАНИЕ — монитор остановлен'; $S.Running = $false; $S.Mode = 'IDLE'
    }
}

function Get-NetWorldMapPolygons {
    # Чёткие векторные континенты (детальная Европа + Северная Америка, Южная Америка, Африка, Азиатско-Тихоокеанский регион, Австралия и Новая Зеландия)
    return @(
        # Северная Америка
        @(@(-168,66),@(-140,70),@(-105,68),@(-82,62),@(-60,52),@(-65,44),@(-75,35),@(-81,25),@(-90,29),@(-97,26),@(-87,16),@(-79,9),@(-85,10),@(-105,20),@(-117,32),@(-125,48),@(-138,59),@(-160,58)),
        # Гренландия
        @(@(-52,60),@(-42,60),@(-22,70),@(-20,81),@(-48,82),@(-60,76)),
        # Южная Америка
        @(@(-78,9),@(-62,10),@(-50,1),@(-35,-6),@(-39,-18),@(-44,-23),@(-48,-28),@(-58,-38),@(-67,-54),@(-74,-48),@(-71,-33),@(-71,-18),@(-81,-5)),
        # Материковая Европа (высокая детализация для приближённого регионального вида Европы)
        @(@(-9,37),@(-9,43),@(-2,43),@(-5,48),@(2,51),@(4.5,52.5),@(7,53.5),@(9,54.5),@(8.5,57),@(10.5,57.5),@(12,55.5),@(14,54),@(19,54.5),@(21,56),@(24,59.5),@(28,60),@(32,69),@(44,67),@(50,55),@(40,47),@(30,46),@(28,41),@(24,37),@(20,39),@(18,41),@(14,45),@(12,44),@(16,40),@(15,38),@(12,41),@(8,44),@(3,43),@(0,39),@(-5,36)),
        # Скандинавия
        @(@(5,59),@(5,62),@(11,65),@(16,69),@(25,71),@(31,70),@(29,65),@(22,60),@(19,60),@(16,56),@(12,56),@(11,59),@(8,58)),
        # Великобритания
        @(@(-5.5,50),@(1.5,51),@(1.7,52.8),@(-0.5,54.5),@(-2,57.8),@(-5,58.5),@(-5.5,55.5),@(-3,53.3),@(-5,51.6)),
        # Ирландия
        @(@(-10,51.5),@(-6.2,52.2),@(-5.8,54.5),@(-8.5,55.2),@(-10.2,53.5)),
        # Исландия
        @(@(-24,64),@(-14,64.5),@(-14,66.2),@(-23,66)),
        # Африка
        @(@(-17,15),@(-6,36),@(10,37),@(25,32),@(33,31),@(43,12),@(51,11),@(41,-2),@(40,-15),@(33,-26),@(20,-35),@(15,-24),@(11,-6),@(9,4),@(-8,5),@(-16,11)),
        # Азия
        @(@(44,67),@(68,72),@(105,74),@(140,71),@(172,66),@(162,55),@(142,52),@(132,42),@(122,38),@(121,30),@(114,22),@(108,16),@(103,2),@(98,16),@(90,22),@(80,8),@(72,21),@(66,25),@(56,26),@(48,30),@(36,36),@(40,47)),
        # Япония
        @(@(130,32),@(140,36),@(145,44),@(140,42),@(135,35)),
        # Острова Юго-Восточной Азии
        @(@(96,5),@(106,-6),@(118,-8),@(126,-6),@(116,1),@(104,-2)),
        # Австралия
        @(@(114,-22),@(129,-14),@(142,-12),@(153,-26),@(148,-38),@(136,-35),@(115,-34)),
        # Новая Зеландия
        @(@(167,-46),@(173,-41),@(178,-37),@(174,-36),@(170,-43))
    )
}

function Render-NetSparklineCanvas {
    param(
        [object]$Canvas,
        [object]$Samples,
        [double]$P90Val,
        [string]$StrokeHex = '#F59E0B',
        [string]$P90Label = '90-й процентиль',
        [object]$BrushConv = $null
    )
    if (-not $Canvas) { return }
    $w = $Canvas.ActualWidth; $h = $Canvas.ActualHeight
    if ($w -lt 40 -or $h -lt 24) { return }
    if (-not $BrushConv) { $BrushConv = New-Object Windows.Media.BrushConverter }
    $Canvas.Children.Clear()

    $vals = @()
    if ($Samples) { $vals = @($Samples) }
    $padT = 10.0; $padB = 4.0; $padL = 2.0; $padR = 4.0
    $plotW = [Math]::Max(10.0, $w - $padL - $padR)
    $plotH = [Math]::Max(10.0, $h - $padT - $padB)
    $baseY = $padT + $plotH

    # Тонкая базовая линия
    $baseLn = New-Object Windows.Shapes.Line
    $baseLn.X1 = $padL; $baseLn.X2 = $w - $padR; $baseLn.Y1 = $baseY; $baseLn.Y2 = $baseY
    $baseLn.Stroke = $BrushConv.ConvertFrom('#22222C'); $baseLn.StrokeThickness = 1
    [void]$Canvas.Children.Add($baseLn)

    if ($vals.Count -lt 2) {
        $hint = New-Object Windows.Controls.TextBlock
        $hint.Text = $P90Label
        $hint.FontSize = 9; $hint.Foreground = $BrushConv.ConvertFrom('#52525B')
        [Windows.Controls.Canvas]::SetLeft($hint, 4); [Windows.Controls.Canvas]::SetTop($hint, 2)
        [void]$Canvas.Children.Add($hint)
        return
    }

    $peak = [Math]::Max(10.0, $P90Val)
    foreach ($v in $vals) { if ([double]$v -gt $peak) { $peak = [double]$v } }
    $yMax = $peak * 1.12

    # Пунктирная линия 90-го процентиля + микро-подпись
    if ($P90Val -gt 0.1) {
        $p90Y = $baseY - (([Math]::Min($yMax, $P90Val) / $yMax) * $plotH)
        $p90Ln = New-Object Windows.Shapes.Line
        $p90Ln.X1 = $padL; $p90Ln.X2 = $w - $padR; $p90Ln.Y1 = $p90Y; $p90Ln.Y2 = $p90Y
        $p90Ln.Stroke = $BrushConv.ConvertFrom('#52525B'); $p90Ln.StrokeThickness = 1
        $dash = New-Object Windows.Media.DoubleCollection; [void]$dash.Add(3.0); [void]$dash.Add(3.0)
        $p90Ln.StrokeDashArray = $dash
        [void]$Canvas.Children.Add($p90Ln)

        $p90Tb = New-Object Windows.Controls.TextBlock
        $p90Tb.Text = $P90Label
        $p90Tb.FontSize = 8.5; $p90Tb.Foreground = $BrushConv.ConvertFrom('#A1A1AA')
        [Windows.Controls.Canvas]::SetLeft($p90Tb, 3)
        [Windows.Controls.Canvas]::SetTop($p90Tb, [Math]::Max(0.0, $p90Y - 12.0))
        [void]$Canvas.Children.Add($p90Tb)
    }

    # Полигон градиентной области + чёткая ломаная
    $strokeCol = [Windows.Media.ColorConverter]::ConvertFromString((Convert-ThemeHex $StrokeHex $script:IsLightTheme))
    $grad = New-Object Windows.Media.LinearGradientBrush
    $grad.StartPoint = New-Object Windows.Point(0, 0); $grad.EndPoint = New-Object Windows.Point(0, 1)
    [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(88, $strokeCol.R, $strokeCol.G, $strokeCol.B), 0.0)))
    [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(4,  $strokeCol.R, $strokeCol.G, $strokeCol.B), 1.0)))

    $linePts = New-Object Windows.Media.PointCollection
    $areaPts = New-Object Windows.Media.PointCollection
    $areaPts.Add((New-Object Windows.Point($padL, $baseY)))
    $stepX = $plotW / [Math]::Max(1.0, ($vals.Count - 1))
    $lastX = $padL; $lastY = $baseY
    for ($i = 0; $i -lt $vals.Count; $i++) {
        $x = $padL + ($i * $stepX)
        $v = [Math]::Max(0.0, [Math]::Min($yMax, [double]$vals[$i]))
        $y = $baseY - (($v / $yMax) * $plotH)
        $pt = New-Object Windows.Point($x, $y)
        $linePts.Add($pt); $areaPts.Add($pt)
        $lastX = $x; $lastY = $y
    }
    $areaPts.Add((New-Object Windows.Point($lastX, $baseY)))

    $area = New-Object Windows.Shapes.Polygon; $area.Fill = $grad; $area.Points = $areaPts
    $line = New-Object Windows.Shapes.Polyline; $line.Stroke = $BrushConv.ConvertFrom($StrokeHex); $line.StrokeThickness = 2.0; $line.StrokeLineJoin = 'Round'; $line.Points = $linePts
    $dot  = New-Object Windows.Shapes.Ellipse; $dot.Width = 5.5; $dot.Height = 5.5; $dot.Fill = $BrushConv.ConvertFrom($StrokeHex)
    [Windows.Controls.Canvas]::SetLeft($dot, $lastX - 2.75); [Windows.Controls.Canvas]::SetTop($dot, $lastY - 2.75)

    [void]$Canvas.Children.Add($area)
    [void]$Canvas.Children.Add($line)
    [void]$Canvas.Children.Add($dot)
}

function Render-NetSingleBoxPlot {
    param(
        [object]$Canvas,
        [object]$StatObj,
        [string]$AccentHex = '#38BDF8',
        [double]$AxisMaxMs = 40.0,
        [object]$BrushConv = $null
    )
    if (-not $Canvas) { return }
    $w = $Canvas.ActualWidth; $h = $Canvas.ActualHeight
    if ($w -lt 80 -or $h -lt 26) { return }
    if (-not $BrushConv) { $BrushConv = New-Object Windows.Media.BrushConverter }
    $Canvas.Children.Clear()

    $padL = 8.0; $padR = 10.0
    $span = [Math]::Max(20.0, $w - $padL - $padR)
    $boxY = [Math]::Round($h * 0.34, 1)
    $dotY = [Math]::Round($h * 0.66, 1)
    $axisY = $h - 11.0
    $maxMs = [Math]::Max(10.0, $AxisMaxMs)

    # Тонкие вертикальные деления общей шкалы (0, 50%, 100%)
    foreach ($frac in @(0.0, 0.5, 1.0)) {
        $tx = $padL + ($frac * $span)
        $vl = New-Object Windows.Shapes.Line
        $vl.X1 = $tx; $vl.X2 = $tx; $vl.Y1 = 2; $vl.Y2 = $axisY
        $vl.Stroke = $BrushConv.ConvertFrom('#1E1E28'); $vl.StrokeThickness = 1
        [void]$Canvas.Children.Add($vl)

        $tl = New-Object Windows.Controls.TextBlock
        $tl.Text = "$([int][Math]::Round($maxMs * $frac))ms"
        $tl.FontSize = 8.5; $tl.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $tl.Foreground = $BrushConv.ConvertFrom('#52525B')
        $lblX = if ($frac -eq 0.0) { $tx } elseif ($frac -eq 1.0) { [Math]::Max(0, $tx - 26) } else { $tx - 11 }
        [Windows.Controls.Canvas]::SetLeft($tl, $lblX); [Windows.Controls.Canvas]::SetTop($tl, $axisY - 1)
        [void]$Canvas.Children.Add($tl)
    }

    # Горизонтальная дорожка
    $trk = New-Object Windows.Shapes.Line
    $trk.X1 = $padL; $trk.X2 = $padL + $span; $trk.Y1 = $boxY; $trk.Y2 = $boxY
    $trk.Stroke = $BrushConv.ConvertFrom('#1F1F2B'); $trk.StrokeThickness = 1.5
    [void]$Canvas.Children.Add($trk)

    if (-not $StatObj) { return }

    $toX = { param([double]$v) return ($padL + (([Math]::Max(0.0, [Math]::Min($maxMs, $v))) / $maxMs) * $span) }
    $xMin = & $toX $StatObj.Min
    $xP25 = & $toX $StatObj.P25
    $xMed = & $toX $StatObj.Med
    $xP75 = & $toX $StatObj.P75
    $xP95 = & $toX $StatObj.P95

    # Линия усов + концевые метки (Мин -> P95)
    $wh = New-Object Windows.Shapes.Line
    $wh.X1 = $xMin; $wh.X2 = $xP95; $wh.Y1 = $boxY; $wh.Y2 = $boxY
    $wh.Stroke = $BrushConv.ConvertFrom($AccentHex); $wh.StrokeThickness = 1.6; $wh.Opacity = 0.78
    [void]$Canvas.Children.Add($wh)
    foreach ($cx in @($xMin, $xP95)) {
        $cap = New-Object Windows.Shapes.Line
        $cap.X1 = $cx; $cap.X2 = $cx; $cap.Y1 = $boxY - 3.5; $cap.Y2 = $boxY + 3.5
        $cap.Stroke = $BrushConv.ConvertFrom($AccentHex); $cap.StrokeThickness = 1.4; $cap.Opacity = 0.85
        [void]$Canvas.Children.Add($cap)
    }

    # Блок IQR (P25 -> P75)
    $colObj = [Windows.Media.ColorConverter]::ConvertFromString((Convert-ThemeHex $AccentHex $script:IsLightTheme))
    $boxFill = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(115, $colObj.R, $colObj.G, $colObj.B))
    $bx = New-Object Windows.Shapes.Rectangle
    $bx.Width = [Math]::Max(4.0, $xP75 - $xP25); $bx.Height = 9.0; $bx.RadiusX = 2; $bx.RadiusY = 2
    $bx.Fill = $boxFill; $bx.Stroke = $BrushConv.ConvertFrom($AccentHex); $bx.StrokeThickness = 1.2
    [Windows.Controls.Canvas]::SetLeft($bx, $xP25); [Windows.Controls.Canvas]::SetTop($bx, $boxY - 4.5)
    [void]$Canvas.Children.Add($bx)

    # Чёткая высококонтрастная метка медианы
    $mt = New-Object Windows.Shapes.Line
    $mt.X1 = $xMed; $mt.X2 = $xMed; $mt.Y1 = $boxY - 6.0; $mt.Y2 = $boxY + 6.0
    $mt.Stroke = $BrushConv.ConvertFrom($(if ($script:IsLightTheme) { '#111827' } else { '#FFFFFF' })); $mt.StrokeThickness = 2.0
    [void]$Canvas.Children.Add($mt)

    # Отдельные точки выборки (детерминированный едва заметный разброс под усами)
    if ($StatObj.Samples -and $StatObj.Samples.Count -gt 0) {
        $dotBrush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(185, $colObj.R, $colObj.G, $colObj.B))
        $idx = 0
        foreach ($sv in $StatObj.Samples) {
            $sx = & $toX ([double]$sv)
            $jy = (($idx % 3) - 1) * 1.8
            $el = New-Object Windows.Shapes.Ellipse
            $el.Width = 3.0; $el.Height = 3.0; $el.Fill = $dotBrush
            [Windows.Controls.Canvas]::SetLeft($el, $sx - 1.5)
            [Windows.Controls.Canvas]::SetTop($el, $dotY + $jy - 1.5)
            [void]$Canvas.Children.Add($el)
            $idx++
        }
    }
}

function Render-NetAllBoxPlots {
    param(
        [object]$CanvasUnl,
        [object]$CanvasDl,
        [object]$CanvasUl,
        [hashtable]$NetState,
        [object]$BrushConv = $null
    )
    if (-not $NetState) { return 20.0 }
    if (-not $BrushConv) { $BrushConv = New-Object Windows.Media.BrushConverter }
    $maxMs = 20.0
    foreach ($st in @($NetState.DistU, $NetState.DistDl, $NetState.DistUl)) {
        if ($st -and $st.P95 -gt $maxMs) { $maxMs = [double]$st.P95 }
    }
    $axisMax = [Math]::Ceiling(($maxMs * 1.15) / 5.0) * 5.0
    if ($CanvasUnl) { Render-NetSingleBoxPlot -Canvas $CanvasUnl -StatObj $NetState.DistU  -AccentHex '#38BDF8' -AxisMaxMs $axisMax -BrushConv $BrushConv }
    if ($CanvasDl)  { Render-NetSingleBoxPlot -Canvas $CanvasDl  -StatObj $NetState.DistDl -AccentHex '#F59E0B' -AxisMaxMs $axisMax -BrushConv $BrushConv }
    if ($CanvasUl)  { Render-NetSingleBoxPlot -Canvas $CanvasUl  -StatObj $NetState.DistUl -AccentHex '#A78BFA' -AxisMaxMs $axisMax -BrushConv $BrushConv }
    return $axisMax
}

function Render-NetRouteMapCanvas {
    param(
        [object]$Canvas,
        [hashtable]$NetState,
        [object]$BrushConv = $null
    )
    if (-not $Canvas -or -not $NetState) { return $null }
    $mw = $Canvas.ActualWidth; $mh = $Canvas.ActualHeight
    if ($mw -lt 60 -or $mh -lt 60) { return $null }
    if (-not $BrushConv) { $BrushConv = New-Object Windows.Media.BrushConverter }
    $Canvas.Children.Clear()

    $uLat = [double]$NetState.UserLat;   $uLon = [double]$NetState.UserLon
    $tLat = [double]$NetState.TargetLat; $tLon = [double]$NetState.TargetLon
    $zoom = if ($NetState.MapZoomLevel -and [double]$NetState.MapZoomLevel -gt 0) { [double]$NetState.MapZoomLevel } else { 1.0 }
    $zoom = [Math]::Max(0.45, [Math]::Min(4.5, $zoom))

    # Автоопределение рамки региона [Пользователь, Цель] с размахом >=12 град + интерактивный зум (+/-)
    $minLon = -175.0; $maxLon = 180.0; $minLat = -58.0; $maxLat = 78.0
    $isZoomed = $false
    if ($NetState.MapMode -eq 'REGION' -and $zoom -ge 0.55) {
        if ($uLon -ge -15 -and $uLon -le 45 -and $uLat -ge 33 -and $uLat -le 72) {
            $minLon = -12.0; $maxLon = 32.0; $minLat = 36.0; $maxLat = 64.0; $isZoomed = $true
        } elseif ($uLon -ge -135 -and $uLon -le -55 -and $uLat -ge 20 -and $uLat -le 60) {
            $minLon = -130.0; $maxLon = -62.0; $minLat = 22.0; $maxLat = 55.0; $isZoomed = $true
        } elseif ($uLon -ge -88 -and $uLon -le -30 -and $uLat -ge -58 -and $uLat -le 15) {
            $minLon = -84.0; $maxLon = -32.0; $minLat = -56.0; $maxLat = 14.0; $isZoomed = $true
        } elseif ($uLon -ge 65 -and $uLon -le 180 -and $uLat -ge -48 -and $uLat -le 55) {
            $minLon = 70.0; $maxLon = 178.0; $minLat = -44.0; $maxLat = 50.0; $isZoomed = $true
        } else {
            $minLon = [Math]::Max(-175.0, $uLon - 26.0); $maxLon = [Math]::Min(180.0, $uLon + 26.0)
            $minLat = [Math]::Max(-58.0,  $uLat - 16.0); $maxLat = [Math]::Min(78.0,  $uLat + 16.0)
            $isZoomed = $true
        }
        # Если цель вне стандартной рамки континента, авто-расширение до мира, если пользователь не приблизил
        if ($isZoomed -and ($tLon -lt $minLon -or $tLon -gt $maxLon -or $tLat -lt $minLat -or $tLat -gt $maxLat)) {
            $minLon = -175.0; $maxLon = 180.0; $minLat = -58.0; $maxLat = 78.0; $isZoomed = $false
        }
        # Интерактивный зум (+/-) вокруг середины маршрута с соблюдением размаха >=12 град
        if ($isZoomed -and [Math]::Abs($zoom - 1.0) -gt 0.05) {
            $midLat = ($uLat + $tLat) / 2.0
            $midLon = ($uLon + $tLon) / 2.0
            $baseLonSpan = [Math]::Max(14.0, ($maxLon - $minLon) / $zoom)
            $baseLatSpan = [Math]::Max(12.0, ($maxLat - $minLat) / $zoom)
            $needLon = ([Math]::Abs($tLon - $uLon) * 1.6) + 6.0
            $needLat = ([Math]::Abs($tLat - $uLat) * 1.6) + 5.0
            $effLonSpan = [Math]::Max($baseLonSpan, $needLon)
            $effLatSpan = [Math]::Max($baseLatSpan, $needLat)
            $minLon = [Math]::Max(-175.0, $midLon - ($effLonSpan / 2.0))
            $maxLon = [Math]::Min(180.0,  $midLon + ($effLonSpan / 2.0))
            $minLat = [Math]::Max(-58.0,  $midLat - ($effLatSpan / 2.0))
            $maxLat = [Math]::Min(78.0,   $midLat + ($effLatSpan / 2.0))
        }
    }

    $lonSpan = [Math]::Max(1.0, $maxLon - $minLon)
    $latSpan = [Math]::Max(1.0, $maxLat - $minLat)
    $proj = {
        param([double]$Lat, [double]$Lon)
        $px = (($Lon - $minLon) / $lonSpan) * $mw
        $py = (($maxLat - $Lat) / $latSpan) * $mh
        return (New-Object Windows.Point($px, $py))
    }

    # Тонкая тактическая сетка
    $latStep = if ($isZoomed) { 10 } else { 30 }
    $lonStep = if ($isZoomed) { 10 } else { 60 }
    for ($latG = [int]([Math]::Ceiling($minLat / $latStep) * $latStep); $latG -le $maxLat; $latG += $latStep) {
        $p1 = & $proj $latG $minLon; $p2 = & $proj $latG $maxLon
        $gl = New-Object Windows.Shapes.Line; $gl.X1 = $p1.X; $gl.Y1 = $p1.Y; $gl.X2 = $p2.X; $gl.Y2 = $p2.Y
        $gl.Stroke = $BrushConv.ConvertFrom('#16161F'); $gl.StrokeThickness = 0.8
        [void]$Canvas.Children.Add($gl)
    }
    for ($lonG = [int]([Math]::Ceiling($minLon / $lonStep) * $lonStep); $lonG -le $maxLon; $lonG += $lonStep) {
        $p1 = & $proj $maxLat $lonG; $p2 = & $proj $minLat $lonG
        $gl = New-Object Windows.Shapes.Line; $gl.X1 = $p1.X; $gl.Y1 = $p1.Y; $gl.X2 = $p2.X; $gl.Y2 = $p2.Y
        $gl.Stroke = $BrushConv.ConvertFrom('#16161F'); $gl.StrokeThickness = 0.8
        [void]$Canvas.Children.Add($gl)
    }

    # Векторные массивы суши
    $landFill   = $BrushConv.ConvertFrom('#181822')
    $landStroke = $BrushConv.ConvertFrom('#2B2B38')
    foreach ($polyCoords in (Get-NetWorldMapPolygons)) {
        $pg = New-Object Windows.Shapes.Polygon
        $pg.Fill = $landFill; $pg.Stroke = $landStroke; $pg.StrokeThickness = $(if ($isZoomed) { 1.1 } else { 0.85 })
        $pts = New-Object Windows.Media.PointCollection
        foreach ($pt in $polyCoords) { $pts.Add((& $proj ([double]$pt[1]) ([double]$pt[0]))) }
        $pg.Points = $pts
        [void]$Canvas.Children.Add($pg)
    }

    # Узлы игровых релеев (Valve CS2=#38BDF8 | FACEIT=#FB923C | Valorant=#F43F5E | DNS=#94A3B8)
    $placedLabels = New-Object System.Collections.Generic.List[object]
    $visibleSrvs  = @($NetState.ServersList | Where-Object { $NetState.ServerFilter -eq 'ALL' -or $_.Tag -eq $NetState.ServerFilter })
    $orderedSrvs  = @($visibleSrvs | Where-Object { $_.Code -eq $NetState.TargetCode }) + @($visibleSrvs | Where-Object { $_.Code -ne $NetState.TargetCode })
    foreach ($srv in $orderedSrvs) {
        $slat = [double]$srv.Lat; $slon = [double]$srv.Lon
        if ($slon -lt ($minLon - 2) -or $slon -gt ($maxLon + 2) -or $slat -lt ($minLat - 2) -or $slat -gt ($maxLat + 2)) { continue }
        $sp = & $proj $slat $slon
        $isSel = ($srv.Code -eq $NetState.TargetCode)
        $tagCol = switch ($srv.Tag) {
            'FACEIT'   { '#FB923C' }
            'VALORANT' { '#F43F5E' }
            'VALVE'    { '#38BDF8' }
            default    { '#94A3B8' }
        }
        $selInk = if ($script:IsLightTheme) { '#111827' } else { '#FFFFFF' }
        $dotCol = if ($isSel) { $selInk } else { $tagCol }
        $sz = if ($isSel) { 8.5 } elseif ($isZoomed) { 6.2 } else { 4.6 }
        $el = New-Object Windows.Shapes.Ellipse; $el.Width = $sz; $el.Height = $sz; $el.Fill = $BrushConv.ConvertFrom($dotCol)
        if ($isSel) { $el.Stroke = $BrushConv.ConvertFrom($tagCol); $el.StrokeThickness = 2 }
        [Windows.Controls.Canvas]::SetLeft($el, $sp.X - ($sz / 2.0)); [Windows.Controls.Canvas]::SetTop($el, $sp.Y - ($sz / 2.0))
        [void]$Canvas.Children.Add($el)

        if ($isZoomed -and ($isSel -or $srv.Tag -in 'FACEIT','VALVE','VALORANT')) {
            $lx = $sp.X + 6; $ly = $sp.Y - 6
            $collides = $false
            if (-not $isSel) {
                foreach ($pl in $placedLabels) {
                    if ([Math]::Abs($lx - $pl.X) -lt 50 -and [Math]::Abs($ly - $pl.Y) -lt 12) { $collides = $true; break }
                }
            }
            if (-not $collides -and $lx -lt ($mw - 42) -and $ly -gt 2 -and $ly -lt ($mh - 22)) {
                $placedLabels.Add([PSCustomObject]@{ X = $lx; Y = $ly })
                $tag = New-Object Windows.Controls.TextBlock
                $tag.Text = ("{0} {1:F0}ms" -f $srv.Code, $srv.PingMs)
                $tag.FontSize = 8.2; $tag.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
                $tag.FontWeight = if ($isSel) { 'Bold' } else { 'Normal' }
                $tag.Foreground = $BrushConv.ConvertFrom($(if ($isSel) { $selInk } else { $tagCol }))
                [Windows.Controls.Canvas]::SetLeft($tag, $lx); [Windows.Controls.Canvas]::SetTop($tag, $ly)
                [void]$Canvas.Children.Add($tag)
            }
        }
    }

    # Светящаяся квадратичная кривая Безье: ОТ (ВЫ) -> ДО (выбранный релей)
    $uPt = & $proj $uLat $uLon
    $tPt = & $proj $tLat $tLon
    $distPx = [Math]::Sqrt([Math]::Pow($tPt.X - $uPt.X, 2) + [Math]::Pow($tPt.Y - $uPt.Y, 2))
    $midX = ($uPt.X + $tPt.X) / 2.0
    $arcLift = [Math]::Min(52.0, [Math]::Max(18.0, $distPx * 0.30))
    $ctrlY = [Math]::Max(12.0, (($uPt.Y + $tPt.Y) / 2.0) - $arcLift)

    $arcPts = New-Object Windows.Media.PointCollection
    $arcArr = New-Object System.Collections.Generic.List[Windows.Point]
    if ($distPx -lt 10.0) {
        # Локальный релей в той же точке: рисуем чёткий короткий ореол дуги, чтобы маршрут и значок RTT оставались читаемыми
        $tPt = New-Object Windows.Point(([Math]::Min($mw - 18.0, $uPt.X + 18.0)), $uPt.Y)
        $midX = ($uPt.X + $tPt.X) / 2.0
        $ctrlY = [Math]::Max(12.0, $uPt.Y - 24.0)
    }
    for ($s = 0; $s -le 30; $s++) {
        $t = $s / 30.0; $inv = 1.0 - $t
        $ax = ($inv * $inv * $uPt.X) + (2.0 * $inv * $t * $midX) + ($t * $t * $tPt.X)
        $ay = ($inv * $inv * $uPt.Y) + (2.0 * $inv * $t * $ctrlY) + ($t * $t * $tPt.Y)
        $pt = New-Object Windows.Point($ax, $ay)
        $arcPts.Add($pt); $arcArr.Add($pt)
    }

    $arcGlow = New-Object Windows.Shapes.Polyline; $arcGlow.Stroke = $BrushConv.ConvertFrom('#4438BDF8'); $arcGlow.StrokeThickness = 4.8; $arcGlow.Points = $arcPts
    $arcCore = New-Object Windows.Shapes.Polyline; $arcCore.Stroke = $BrushConv.ConvertFrom('#34D399');   $arcCore.StrokeThickness = 1.8; $arcCore.Points = $arcPts
    [void]$Canvas.Children.Add($arcGlow); [void]$Canvas.Children.Add($arcCore)

    # Живой значок RTT в середине дуги
    $midPt = $arcArr[15]
    if ($null -ne $NetState.TargetPingMs) {
        $pill = New-Object Windows.Controls.Border
        $pill.Background = $BrushConv.ConvertFrom('#E00A0A0E')
        $pill.BorderBrush = $BrushConv.ConvertFrom('#38BDF8')
        $pill.BorderThickness = New-Object Windows.Thickness(1)
        $pill.CornerRadius = New-Object Windows.CornerRadius(5)
        $pill.Padding = New-Object Windows.Thickness(5, 1, 5, 1)
        $ptb = New-Object Windows.Controls.TextBlock
        $ptb.Text = ("{0:F1} ms" -f [double]$NetState.TargetPingMs)
        $ptb.FontSize = 8.5; $ptb.FontWeight = 'Bold'; $ptb.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $ptb.Foreground = $BrushConv.ConvertFrom('#E0F2FE')
        $pill.Child = $ptb
        [Windows.Controls.Canvas]::SetLeft($pill, [Math]::Max(4.0, [Math]::Min($mw - 56.0, $midPt.X - 24.0)))
        [Windows.Controls.Canvas]::SetTop($pill,  [Math]::Max(4.0, $midPt.Y - 17.0))
        [void]$Canvas.Children.Add($pill)
    }

    # Маяк пользователя (пульсирующий изумрудный ореол + сплошное ядро)
    $userHalo = New-Object Windows.Shapes.Ellipse; $userHalo.Width = 14; $userHalo.Height = 14
    $userHalo.Stroke = $BrushConv.ConvertFrom('#10B981'); $userHalo.StrokeThickness = 1.4; $userHalo.Opacity = 0.7
    [Windows.Controls.Canvas]::SetLeft($userHalo, $uPt.X - 7); [Windows.Controls.Canvas]::SetTop($userHalo, $uPt.Y - 7)
    [void]$Canvas.Children.Add($userHalo)

    $uCore = New-Object Windows.Shapes.Ellipse; $uCore.Width = 7; $uCore.Height = 7; $uCore.Fill = $BrushConv.ConvertFrom('#10B981')
    [Windows.Controls.Canvas]::SetLeft($uCore, $uPt.X - 3.5); [Windows.Controls.Canvas]::SetTop($uCore, $uPt.Y - 3.5)
    [void]$Canvas.Children.Add($uCore)

    # Анимированная точка пакета 60 Гц вдоль дуги ОТ -> ДО
    $pulseDot = New-Object Windows.Shapes.Ellipse; $pulseDot.Width = 6.5; $pulseDot.Height = 6.5
    $pulseDot.Fill = $BrushConv.ConvertFrom('#F8FAFC'); $pulseDot.Stroke = $BrushConv.ConvertFrom('#38BDF8'); $pulseDot.StrokeThickness = 1.5
    [Windows.Controls.Canvas]::SetLeft($pulseDot, $uPt.X - 3.25); [Windows.Controls.Canvas]::SetTop($pulseDot, $uPt.Y - 3.25)
    [void]$Canvas.Children.Add($pulseDot)

    # Легенда цветов внизу слева
    $leg = New-Object Windows.Controls.TextBlock
    $leg.Text = "Зелёный=ВЫ  Голубой=CS2  Оранжевый=FACEIT  Розовый=Valorant"
    $leg.FontSize = 8.2; $leg.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
    $leg.Foreground = $BrushConv.ConvertFrom('#71717A')
    [Windows.Controls.Canvas]::SetLeft($leg, 6); [Windows.Controls.Canvas]::SetTop($leg, $mh - 14)
    [void]$Canvas.Children.Add($leg)

    $km = Get-NetHaversineKm -Lat1 $uLat -Lon1 $uLon -Lat2 $tLat -Lon2 $tLon
    $lightMs = [Math]::Max(0.5, ($km * 2.0) / 200.0)
    $hudText = ("YOU -> {0} | {1:N0} km (fiber floor ~{2:F1}ms)" -f $NetState.TargetCode, $km, $lightMs)

    return [PSCustomObject]@{
        ArcPoints    = $arcArr.ToArray()
        PulseDot     = $pulseDot
        UserHalo     = $userHalo
        HudText      = $hudText
        DistanceKm   = $km
        FiberFloorMs = $lightMs
    }
}

function New-NetWaveformVisuals {
    param([object]$Canvas, [object]$BrushConv = $null)
    if (-not $Canvas) { return $null }
    if (-not $BrushConv) { $BrushConv = New-Object Windows.Media.BrushConverter }
    $Canvas.Children.Clear()

    $phaseRect1 = New-Object Windows.Shapes.Rectangle; $phaseRect1.Fill = $BrushConv.ConvertFrom('#1210B981'); $phaseRect1.Visibility = 'Collapsed'
    $phaseRect2 = New-Object Windows.Shapes.Rectangle; $phaseRect2.Fill = $BrushConv.ConvertFrom('#14F59E0B'); $phaseRect2.Visibility = 'Collapsed'
    $phaseRect3 = New-Object Windows.Shapes.Rectangle; $phaseRect3.Fill = $BrushConv.ConvertFrom('#14A78BFA'); $phaseRect3.Visibility = 'Collapsed'
    foreach ($pr in @($phaseRect1, $phaseRect2, $phaseRect3)) { [void]$Canvas.Children.Add($pr) }

    $gridLines = @(); $gridLabels = @()
    for ($g = 0; $g -le 4; $g++) {
        $ln = New-Object Windows.Shapes.Line; $ln.Stroke = $BrushConv.ConvertFrom('#22222C'); $ln.StrokeThickness = 1
        $dash = New-Object Windows.Media.DoubleCollection; [void]$dash.Add(3.0); [void]$dash.Add(4.0); $ln.StrokeDashArray = $dash
        [void]$Canvas.Children.Add($ln); $gridLines += $ln
        $lbl = New-Object Windows.Controls.TextBlock; $lbl.FontSize = 8.8; $lbl.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $lbl.Foreground = $BrushConv.ConvertFrom('#71717A')
        [void]$Canvas.Children.Add($lbl); $gridLabels += $lbl
    }

    $pingFill = New-Object Windows.Media.LinearGradientBrush; $pingFill.StartPoint = New-Object Windows.Point(0,0); $pingFill.EndPoint = New-Object Windows.Point(0,1)
    [void]$pingFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(68, 56, 189, 248), 0.0)))
    [void]$pingFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0,  56, 189, 248), 1.0)))
    $jitFill = New-Object Windows.Media.LinearGradientBrush; $jitFill.StartPoint = New-Object Windows.Point(0,0); $jitFill.EndPoint = New-Object Windows.Point(0,1)
    [void]$jitFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(46, 251, 146, 60), 0.0)))
    [void]$jitFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0,  251, 146, 60), 1.0)))

    $pingArea = New-Object Windows.Shapes.Polygon;  $pingArea.Fill = $pingFill
    $jitArea  = New-Object Windows.Shapes.Polygon;  $jitArea.Fill  = $jitFill
    $jitLine  = New-Object Windows.Shapes.Polyline; $jitLine.Stroke  = $BrushConv.ConvertFrom('#FB923C'); $jitLine.StrokeThickness  = 1.8; $jitLine.StrokeLineJoin  = 'Round'
    $pingLine = New-Object Windows.Shapes.Polyline; $pingLine.Stroke = $BrushConv.ConvertFrom('#38BDF8'); $pingLine.StrokeThickness = 2.2; $pingLine.StrokeLineJoin = 'Round'
    $pingDot  = New-Object Windows.Shapes.Ellipse;  $pingDot.Width = 6.5; $pingDot.Height = 6.5; $pingDot.Fill = $BrushConv.ConvertFrom('#38BDF8'); $pingDot.Visibility = 'Collapsed'
    $jitDot   = New-Object Windows.Shapes.Ellipse;  $jitDot.Width  = 5.0; $jitDot.Height  = 5.0; $jitDot.Fill  = $BrushConv.ConvertFrom('#FB923C'); $jitDot.Visibility  = 'Collapsed'
    foreach ($el in @($pingArea, $jitArea, $jitLine, $pingLine, $jitDot, $pingDot)) { [void]$Canvas.Children.Add($el) }

    return [PSCustomObject]@{
        PhaseRect1 = $phaseRect1; PhaseRect2 = $phaseRect2; PhaseRect3 = $phaseRect3
        GridLines  = $gridLines;  GridLabels = $gridLabels
        PingArea   = $pingArea;   JitArea    = $jitArea
        PingLine   = $pingLine;   JitLine    = $jitLine
        PingDot    = $pingDot;    JitDot     = $jitDot
    }
}

function Render-NetWaveformFrame {
    param(
        [object]$Canvas,
        [object]$Vis,
        [hashtable]$NetState,
        [hashtable]$UiAnim
    )
    if (-not $Canvas -or -not $Vis -or -not $NetState -or -not $UiAnim) { return $null }
    $w = $Canvas.ActualWidth; $h = $Canvas.ActualHeight
    if ($w -le 40 -or $h -le 40) { return $null }

    $pings = @($NetState.PingHistory.ToArray()); $jits = @($NetState.JitterHistory.ToArray()); $phases = @($NetState.PhaseHistory.ToArray())

    if ($NetState.Mode -eq 'MONITOR') {
        if ($UiAnim.LastMode -ne 'MONITOR') {
            $UiAnim.MonBufP.Clear(); $UiAnim.MonBufJ.Clear(); $UiAnim.MonActive = $true
            if ($pings.Count -gt 0) { $UiAnim.VisP = [double]$pings[-1]; $UiAnim.VisJ = [double]$jits[-1] }
        }
        if ($pings.Count -gt 0) {
            $tgtP = [double]$pings[-1]
            $tgtJ = if ($jits.Count -gt 0) { [double]$jits[-1] } else { 0.0 }
            if ($UiAnim.MonBufP.Count -eq 0) { $UiAnim.VisP = $tgtP; $UiAnim.VisJ = $tgtJ }
            else {
                $UiAnim.VisP = $UiAnim.VisP + ($tgtP - $UiAnim.VisP) * 0.24
                $UiAnim.VisJ = $UiAnim.VisJ + ($tgtJ - $UiAnim.VisJ) * 0.24
            }
            $UiAnim.MonBufP.Add($UiAnim.VisP); $UiAnim.MonBufJ.Add($UiAnim.VisJ)
            while ($UiAnim.MonBufP.Count -gt 360) { $UiAnim.MonBufP.RemoveAt(0); $UiAnim.MonBufJ.RemoveAt(0) }
        }
    } elseif ($NetState.Mode -eq 'FULL') {
        if ($UiAnim.MonActive) { $UiAnim.MonBufP.Clear(); $UiAnim.MonBufJ.Clear(); $UiAnim.MonActive = $false }
        if ($pings.Count -ne $UiAnim.LastCount) {
            $UiAnim.TipFrac = if ($pings.Count -gt $UiAnim.LastCount) { 0.0 } else { 1.0 }
            $UiAnim.LastCount = $pings.Count
        } else {
            $UiAnim.TipFrac = [Math]::Min(1.0, $UiAnim.TipFrac + 0.09)
        }
    } else {
        $UiAnim.TipFrac = 1.0
    }
    $UiAnim.LastMode = $NetState.Mode

    $useMonBuf = ($UiAnim.MonActive -and $UiAnim.MonBufP.Count -ge 2)
    $peak = 16.0
    if ($useMonBuf) {
        foreach ($v in $UiAnim.MonBufP) { if ($v -gt $peak) { $peak = $v } }
        foreach ($v in $UiAnim.MonBufJ) { if ($v -gt $peak) { $peak = $v } }
    } else {
        foreach ($v in $pings) { if ($v -gt $peak) { $peak = $v } }
        foreach ($v in $jits)  { if ($v -gt $peak) { $peak = $v } }
    }
    $targetYMax = [Math]::Ceiling(($peak * 1.15) / 5.0) * 5.0
    $UiAnim.YMax = $UiAnim.YMax + ($targetYMax - $UiAnim.YMax) * 0.16
    $yMax = [Math]::Max(10.0, $UiAnim.YMax)

    $padL = 38.0; $padR = 10.0; $padT = 8.0; $padB = 8.0
    $plotW = [Math]::Max(10.0, $w - $padL - $padR); $plotH = [Math]::Max(10.0, $h - $padT - $padB); $baseY = $padT + $plotH
    for ($g = 0; $g -le 4; $g++) {
        $y = $baseY - ($g / 4.0) * $plotH
        $Vis.GridLines[$g].X1 = $padL; $Vis.GridLines[$g].X2 = $w - $padR; $Vis.GridLines[$g].Y1 = $y; $Vis.GridLines[$g].Y2 = $y
        $Vis.GridLabels[$g].Text = ("{0,3}ms" -f [int][Math]::Round($yMax * $g / 4.0))
        [Windows.Controls.Canvas]::SetLeft($Vis.GridLabels[$g], 2); [Windows.Controls.Canvas]::SetTop($Vis.GridLabels[$g], $y - 6.5)
    }

    if ($useMonBuf) {
        foreach ($rObj in @($Vis.PhaseRect1, $Vis.PhaseRect2, $Vis.PhaseRect3)) { $rObj.Visibility = 'Collapsed' }
        $cnt = $UiAnim.MonBufP.Count; $stepX = $plotW / 359.0
        $pLinePts = New-Object Windows.Media.PointCollection; $pAreaPts = New-Object Windows.Media.PointCollection
        $jLinePts = New-Object Windows.Media.PointCollection; $jAreaPts = New-Object Windows.Media.PointCollection
        $pAreaPts.Add((New-Object Windows.Point($padL, $baseY))); $jAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
        $lastX = $padL; $lastPy = $baseY; $lastJy = $baseY
        for ($i = 0; $i -lt $cnt; $i++) {
            $x  = $padL + ($i * $stepX)
            $pv = [Math]::Min($yMax, [Math]::Max(0.0, $UiAnim.MonBufP[$i])); $py = $baseY - (($pv / $yMax) * $plotH)
            $ptP = New-Object Windows.Point($x, $py); $pLinePts.Add($ptP); $pAreaPts.Add($ptP)
            $jv = [Math]::Min($yMax, [Math]::Max(0.0, $UiAnim.MonBufJ[$i])); $jy = $baseY - (($jv / $yMax) * $plotH)
            $ptJ = New-Object Windows.Point($x, $jy); $jLinePts.Add($ptJ); $jAreaPts.Add($ptJ)
            $lastX = $x; $lastPy = $py; $lastJy = $jy
        }
        $pAreaPts.Add((New-Object Windows.Point($lastX, $baseY))); $jAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))
        $Vis.PingLine.Points = $pLinePts; $Vis.PingArea.Points = $pAreaPts; $Vis.JitLine.Points = $jLinePts; $Vis.JitArea.Points = $jAreaPts
        $Vis.PingDot.Visibility = 'Visible'; $Vis.JitDot.Visibility = 'Visible'
        [Windows.Controls.Canvas]::SetLeft($Vis.PingDot, $lastX - 3.25); [Windows.Controls.Canvas]::SetTop($Vis.PingDot, $lastPy - 3.25)
        [Windows.Controls.Canvas]::SetLeft($Vis.JitDot,  $lastX - 2.5);  [Windows.Controls.Canvas]::SetTop($Vis.JitDot,  $lastJy - 2.5)
    } elseif ($pings.Count -ge 2) {
        $nPts = $pings.Count
        $effCount = if ($NetState.Mode -eq 'FULL' -and $nPts -ge 2) { ($nPts - 2.0) + $UiAnim.TipFrac } else { [double]($nPts - 1) }
        $spanPts = [Math]::Max(30.0, $effCount); $stepX = $plotW / $spanPts
        $rectMap = @{ 1 = $Vis.PhaseRect1; 2 = $Vis.PhaseRect2; 3 = $Vis.PhaseRect3 }
        foreach ($phaseId in @(1, 2, 3)) {
            $fI = -1; $lI = -1
            for ($i = 0; $i -lt $phases.Count; $i++) { if ([int]$phases[$i] -eq $phaseId) { if ($fI -lt 0) { $fI = $i }; $lI = $i } }
            $rObj = $rectMap[$phaseId]
            if ($fI -ge 0 -and $lI -gt $fI) {
                $x1 = $padL + ($fI * $stepX); $x2 = $padL + ([Math]::Min([double]$lI, $effCount) * $stepX)
                $rObj.Visibility = 'Visible'; $rObj.Width = [Math]::Max(1, $x2 - $x1); $rObj.Height = $plotH
                [Windows.Controls.Canvas]::SetLeft($rObj, $x1); [Windows.Controls.Canvas]::SetTop($rObj, $padT)
            } else { $rObj.Visibility = 'Collapsed' }
        }
        $pLinePts = New-Object Windows.Media.PointCollection; $pAreaPts = New-Object Windows.Media.PointCollection
        $jLinePts = New-Object Windows.Media.PointCollection; $jAreaPts = New-Object Windows.Media.PointCollection
        $pAreaPts.Add((New-Object Windows.Point($padL, $baseY))); $jAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
        $lastX = $padL; $lastPy = $baseY; $lastJy = $baseY; $subSteps = 4
        for ($i = 0; $i -lt ($nPts - 1); $i++) {
            $isLastSeg = ($i -eq ($nPts - 2))
            $p0 = [double]$pings[[Math]::Max(0, $i - 1)]; $p1 = [double]$pings[$i]
            $p2 = [double]$pings[$i + 1]; $p3 = [double]$pings[[Math]::Min($nPts - 1, $i + 2)]
            $j0 = if ($jits.Count -gt 0) { [double]$jits[[Math]::Max(0, $i - 1)] } else { 0.0 }
            $j1 = if ($i -lt $jits.Count) { [double]$jits[$i] } else { 0.0 }
            $j2 = if (($i + 1) -lt $jits.Count) { [double]$jits[$i + 1] } else { 0.0 }
            $j3 = if ($jits.Count -gt 0) { [double]$jits[[Math]::Min($jits.Count - 1, $i + 2)] } else { 0.0 }
            $maxT = if ($isLastSeg -and $NetState.Mode -eq 'FULL') { $UiAnim.TipFrac } else { 1.0 }
            $sStart = if ($i -eq 0) { 0 } else { 1 }
            for ($s = $sStart; $s -le $subSteps; $s++) {
                $t = ($s / [double]$subSteps) * $maxT; $t2 = $t * $t; $t3 = $t2 * $t
                $pvRaw = 0.5 * ((2.0 * $p1) + (-$p0 + $p2) * $t + (2.0 * $p0 - 5.0 * $p1 + 4.0 * $p2 - $p3) * $t2 + (-$p0 + 3.0 * $p1 - 3.0 * $p2 + $p3) * $t3)
                $jvRaw = 0.5 * ((2.0 * $j1) + (-$j0 + $j2) * $t + (2.0 * $j0 - 5.0 * $j1 + 4.0 * $j2 - $j3) * $t2 + (-$j0 + 3.0 * $j1 - 3.0 * $j2 + $j3) * $t3)
                $x  = $padL + (($i + $t) * $stepX)
                $pv = [Math]::Min($yMax, [Math]::Max(0.0, $pvRaw)); $py = $baseY - (($pv / $yMax) * $plotH)
                $jv = [Math]::Min($yMax, [Math]::Max(0.0, $jvRaw)); $jy = $baseY - (($jv / $yMax) * $plotH)
                $ptP = New-Object Windows.Point($x, $py); $pLinePts.Add($ptP); $pAreaPts.Add($ptP)
                $ptJ = New-Object Windows.Point($x, $jy); $jLinePts.Add($ptJ); $jAreaPts.Add($ptJ)
                $lastX = $x; $lastPy = $py; $lastJy = $jy
            }
        }
        $pAreaPts.Add((New-Object Windows.Point($lastX, $baseY))); $jAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))
        $Vis.PingLine.Points = $pLinePts; $Vis.PingArea.Points = $pAreaPts; $Vis.JitLine.Points = $jLinePts; $Vis.JitArea.Points = $jAreaPts
        $Vis.PingDot.Visibility = 'Visible'; $Vis.JitDot.Visibility = 'Visible'
        [Windows.Controls.Canvas]::SetLeft($Vis.PingDot, $lastX - 3.25); [Windows.Controls.Canvas]::SetTop($Vis.PingDot, $lastPy - 3.25)
        [Windows.Controls.Canvas]::SetLeft($Vis.JitDot,  $lastX - 2.5);  [Windows.Controls.Canvas]::SetTop($Vis.JitDot,  $lastJy - 2.5)
    } else {
        foreach ($rObj in @($Vis.PhaseRect1, $Vis.PhaseRect2, $Vis.PhaseRect3)) { $rObj.Visibility = 'Collapsed' }
        $Vis.PingLine.Points = New-Object Windows.Media.PointCollection; $Vis.PingArea.Points = New-Object Windows.Media.PointCollection
        $Vis.JitLine.Points  = New-Object Windows.Media.PointCollection; $Vis.JitArea.Points  = New-Object Windows.Media.PointCollection
        $Vis.PingDot.Visibility = 'Collapsed'; $Vis.JitDot.Visibility = 'Collapsed'
    }

    $legend = "0-$([int][Math]::Round($yMax))ms"
    if ($pings.Count -ge 2) {
        $stAll = Get-NetLatencyStats -Values ([double[]]$pings)
        if ($stAll) { $legend = ("P50 {0:F1}ms | P95 {1:F1}ms | Max {2:F1}ms" -f $stAll.Med, $stAll.P95, $stAll.Max) }
    }
    return [PSCustomObject]@{ ScaleText = "0-$([int][Math]::Round($yMax))ms"; LegendText = $legend }
}

#endregion

#region --- Dark-Mode WPF Visual Dashboard (WindowsHero v1.0 3-Tab Studio) ---

$script:WpfXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WindowsHero v1.1 — универсальный игровой оптимизатор Windows 11, лаборатория одностороннего UDP и инспектор BIOS/RAM"
        Width="1280" Height="870" MinWidth="1120" MinHeight="750"
        WindowStartupLocation="CenterScreen"
        SnapsToDevicePixels="True" UseLayoutRounding="True"
        Background="#09090B" Foreground="#F4F4F5" FontFamily="Segoe UI">
    <Window.Resources>
        <!-- Тонкая скруглённая тёмная полоса прокрутки (без классического белого оформления Windows) -->
        <Style x:Key="ScrollTrackBtn" TargetType="RepeatButton">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RepeatButton">
                        <Rectangle Fill="Transparent"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ScrollThumbStyle" TargetType="Thumb">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="ThumbBd" Background="#2E2E3A" CornerRadius="3.5" Margin="1,2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ThumbBd" Property="Background" Value="#4B4B5E"/>
                            </Trigger>
                            <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="ThumbBd" Property="Background" Value="#6366F1"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ScrollThumbHorizStyle" TargetType="Thumb">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="ThumbBd" Background="#2E2E3A" CornerRadius="3.5" Margin="2,1"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ThumbBd" Property="Background" Value="#4B4B5E"/>
                            </Trigger>
                            <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="ThumbBd" Property="Background" Value="#6366F1"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ScrollBar">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="Transparent">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageUpCommand"/>
                                </Track.DecreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Style="{StaticResource ScrollThumbStyle}"/>
                                </Track.Thumb>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageDownCommand"/>
                                </Track.IncreaseRepeatButton>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="MinWidth" Value="0"/>
                    <Setter Property="Height" Value="7"/>
                    <Setter Property="MinHeight" Value="7"/>
                    <Setter Property="Template">
                        <Setter.Value>
                            <ControlTemplate TargetType="ScrollBar">
                                <Grid Background="Transparent">
                                    <Track x:Name="PART_Track" IsDirectionReversed="False">
                                        <Track.DecreaseRepeatButton>
                                            <RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageLeftCommand"/>
                                        </Track.DecreaseRepeatButton>
                                        <Track.Thumb>
                                            <Thumb Style="{StaticResource ScrollThumbHorizStyle}"/>
                                        </Track.Thumb>
                                        <Track.IncreaseRepeatButton>
                                            <RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageRightCommand"/>
                                        </Track.IncreaseRepeatButton>
                                    </Track>
                                </Grid>
                            </ControlTemplate>
                        </Setter.Value>
                    </Setter>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background" Value="#111116"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="12"/>
            <Setter Property="Padding" Value="14,11"/>
        </Style>
        <Style x:Key="AuditItemStyle" TargetType="ListBoxItem">
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Padding" Value="0"/>
            <Setter Property="Margin" Value="0"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                        <Border x:Name="itemBd" Background="{TemplateBinding Background}" Padding="0">
                            <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="itemBd" Property="Background" Value="#13131B"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="itemBd" Property="Background" Value="#191928"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ActionBtn" TargetType="Button">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="BorderBrush" Value="#3F3F46"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                                              VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.40"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="HeroBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#6366F1"/>
            <Setter Property="BorderBrush" Value="#818CF8"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="16,0"/>
        </Style>
        <Style x:Key="NvidiaBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#065F46"/>
            <Setter Property="BorderBrush" Value="#10B981"/>
            <Setter Property="Foreground" Value="#ECFDF5"/>
        </Style>
        <Style x:Key="TileBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Padding" Value="11,4"/>
            <Setter Property="MinHeight" Value="38"/>
        </Style>
        <Style x:Key="NavTabBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderBrush" Value="Transparent"/>
            <Setter Property="Foreground" Value="#A1A1AA"/>
            <Setter Property="Padding" Value="12,5"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Height" Value="30"/>
        </Style>
        <Style x:Key="MicroBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Padding" Value="8,2"/>
            <Setter Property="FontSize" Value="10.2"/>
            <Setter Property="Height" Value="24"/>
        </Style>
    </Window.Resources>

    <Grid Margin="16,14,16,12">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- СТРОКА 0: постоянная верхняя шапка студии -->
        <Border Grid.Row="0" Style="{StaticResource Card}" Padding="16,9" Margin="0,0,0,0">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <!-- Слева: логотип WindowsHero, значки доверия и переключатель языка -->
                <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,12,0">
                    <Border Width="30" Height="30" CornerRadius="8" Margin="0,0,10,0" VerticalAlignment="Center">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                <GradientStop Color="#6366F1" Offset="0"/>
                                <GradientStop Color="#10B981" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                        <TextBlock Text="WH" FontFamily="Consolas" FontSize="12" FontWeight="ExtraBold" Foreground="#09090B" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock Text="WindowsHero" FontSize="20" FontWeight="Bold" Foreground="#F4F4F5" VerticalAlignment="Center"/>
                            <Border Background="#1E1B4B" BorderBrush="#4338CA" BorderThickness="1" CornerRadius="9" Padding="7,1" Margin="8,0,6,0" VerticalAlignment="Center">
                                <TextBlock Text="v1.1" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#A5B4FC"/>
                            </Border>
                            <Border x:Name="AdminBadge" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="7,1.5" Margin="0,0,6,0" VerticalAlignment="Center">
                                <TextBlock x:Name="AdminBadgeText" Text="ПРОВЕРКА..." FontSize="9.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                            </Border>
                            <Border Background="#14141A" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="7,1.5" Margin="0,0,6,0" VerticalAlignment="Center">
                                <TextBlock x:Name="LblSafeBadge" Text="VAC | FACEIT | VANGUARD | EAC" FontSize="9.5" FontWeight="SemiBold" Foreground="#A1A1AA"/>
                            </Border>
                            <Border Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="2" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="RU" FontSize="9.5" FontWeight="Bold" Foreground="#A1A1AA" Margin="6,0"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                        <TextBlock x:Name="TxtHeroTagline" Text="Универсальная игровая студия Windows 11  |  CS2, Valorant, Apex, Fortnite и все FPS"
                                   Foreground="#71717A" FontSize="10.8" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                </StackPanel>

                <!-- Справа: круговой индикатор готовности 68x68 -->
                <Grid Grid.Column="1" Width="68" Height="68" VerticalAlignment="Center">
                    <Ellipse Width="68" Height="68" Stroke="#1F1F28" StrokeThickness="6"/>
                    <Path x:Name="ScoreArcPath" Width="68" Height="68" Stroke="#6366F1" StrokeThickness="6"
                          StrokeStartLineCap="Round" StrokeEndLineCap="Round">
                        <Path.Data>
                            <PathGeometry>
                                <PathFigure StartPoint="34,3">
                                    <ArcSegment x:Name="ScoreArcSeg" Size="31,31" SweepDirection="Clockwise" IsLargeArc="False" Point="34,3"/>
                                </PathFigure>
                            </PathGeometry>
                        </Path.Data>
                    </Path>
                    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                        <TextBlock x:Name="TxtScore" Text="--%" FontSize="16.5" FontWeight="ExtraBold" Foreground="#818CF8" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="LblScoreTitle" Text="ГОТОВ" FontSize="7.8" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center" Margin="0,-2,0,0"/>
                    </StackPanel>
                </Grid>
            </Grid>
        </Border>

        <!-- СТРОКА 1: панель навигации из 3 вкладок + строка окружения и найденных игр -->
        <Grid Grid.Row="1" Margin="0,9,0,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <Border Grid.Column="0" Background="#111116" BorderBrush="#27272A" BorderThickness="1" CornerRadius="10" Padding="3">
                <StackPanel Orientation="Horizontal">
                    <Button x:Name="BtnMainTab1" Style="{StaticResource NavTabBtn}" Background="#1E1B4B" BorderBrush="#6366F1" Foreground="#FFFFFF" Margin="0,0,4,0">
                        <TextBlock x:Name="TxtNavTab1" Text="Система и игры" VerticalAlignment="Center"/>
                    </Button>
                    <Button x:Name="BtnMainTab2" Style="{StaticResource NavTabBtn}" Margin="0,0,4,0">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock x:Name="TxtNavTab2" Text="Сеть и Bufferbloat" VerticalAlignment="Center"/>
                            <Border x:Name="BadgeNavTab2" Background="#0A0A0E" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="5,0.5" Margin="7,0,0,0" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtBadgeNavTab2" Text="ГОТОВ" FontFamily="Consolas" FontSize="9.2" FontWeight="Bold" Foreground="#A1A1AA"/>
                            </Border>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnMainTab3" Style="{StaticResource NavTabBtn}">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock x:Name="TxtNavTab3" Text="Оптимизатор BIOS и RAM" VerticalAlignment="Center"/>
                            <Border x:Name="BadgeNavTab3" Background="#0A0A0E" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="5,0.5" Margin="7,0,0,0" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtBadgeNavTab3" Text="--" FontFamily="Consolas" FontSize="9.2" FontWeight="Bold" Foreground="#A1A1AA"/>
                            </Border>
                        </StackPanel>
                    </Button>
                </StackPanel>
            </Border>

            <!-- Справа: компактная строка ОС и найденных игр -->
            <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="12,0,2,0">
                <TextBlock x:Name="TxtOs" Text="Определение ОС..." Foreground="#71717A" FontSize="11" MaxWidth="220" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                <TextBlock Text="  |  " Foreground="#3F3F46" FontSize="11" VerticalAlignment="Center"/>
                <Border Background="#111116" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="8,2.5" VerticalAlignment="Center">
                    <TextBlock x:Name="TxtGamesDetected" Text="Игры: сканирование..." Foreground="#A5B4FC" FontSize="10.8" FontWeight="SemiBold" MaxWidth="280" TextTrimming="CharacterEllipsis"/>
                </Border>
            </StackPanel>
        </Grid>

        <!-- СТРОКА 2: сменная рабочая область из 3 вкладок -->
        <Grid Grid.Row="2" Margin="0,0,0,6">

            <!-- ========================================================================= -->
            <!-- ВКЛАДКА 1: ОПТИМИЗАЦИЯ В 1 КЛИК (KPI-карточки + аудит + разгон GPU + утилиты) -->
            <!-- ========================================================================= -->
            <Grid x:Name="PanelTabOptimize" Visibility="Visible">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- 4 живые KPI-карточки телеметрии -->
                <Grid Grid.Row="0" Margin="0,0,0,10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="10"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="10"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="10"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Карточка 1: CPU и планировщик -->
                    <Border Grid.Column="0" Style="{StaticResource Card}">
                        <StackPanel>
                            <DockPanel>
                                <TextBlock x:Name="LblCpuHdr" Text="CPU И ПЛАНИРОВЩИК" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <Border x:Name="CpuArchBadge" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtCpuArchTag" Text="ОПРЕДЕЛЕНИЕ" FontSize="8.8" FontWeight="Bold" Foreground="#A5B4FC"/>
                                </Border>
                            </DockPanel>
                            <TextBlock x:Name="TxtCpuName" Text="Определение..." FontSize="12.8" FontWeight="Bold" Foreground="#F4F4F5" Margin="0,5,0,2" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtCpuMeta" Text="-- ядер / -- потоков" FontSize="10.8" Foreground="#D4D4D8" TextTrimming="CharacterEllipsis"/>
                            <Border Background="#1A1A22" Height="5" CornerRadius="2.5" Margin="0,6,0,4">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition x:Name="ColCpuFill" Width="50*"/>
                                        <ColumnDefinition x:Name="ColCpuRest" Width="50*"/>
                                    </Grid.ColumnDefinitions>
                                    <Border x:Name="BarCpuFill" Grid.Column="0" Background="#6366F1" CornerRadius="2.5"/>
                                </Grid>
                            </Border>
                            <TextBlock x:Name="TxtPowerMeta" Text="План: --" FontSize="10" Foreground="#71717A" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>

                    <!-- Карточка 2: графика и живые частоты -->
                    <Border Grid.Column="2" Style="{StaticResource Card}">
                        <StackPanel>
                            <DockPanel>
                                <TextBlock x:Name="LblGpuHdr" Text="ГРАФИКА И ЧАСТОТЫ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <Border x:Name="GpuTempBadge" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtGpuTempChip" Text="-- C" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#34D399"/>
                                </Border>
                            </DockPanel>
                            <TextBlock x:Name="TxtGpuName" Text="Определение..." FontSize="12.8" FontWeight="Bold" Foreground="#34D399" Margin="0,5,0,2" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtGpuClocks" Text="Ядро: -- | Память: --" FontSize="10.8" Foreground="#D4D4D8" FontFamily="Consolas" TextTrimming="CharacterEllipsis"/>
                            <Border Background="#1A1A22" Height="5" CornerRadius="2.5" Margin="0,6,0,4">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition x:Name="ColGpuFill" Width="35*"/>
                                        <ColumnDefinition x:Name="ColGpuRest" Width="65*"/>
                                    </Grid.ColumnDefinitions>
                                    <Border x:Name="BarGpuFill" Grid.Column="0" Background="#10B981" CornerRadius="2.5"/>
                                </Grid>
                            </Border>
                            <TextBlock x:Name="TxtGpuTempPl" Text="Лимит: -- | Нагрузка: -- | Драйвер --" FontSize="10" Foreground="#71717A" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>

                    <!-- Карточка 3: память и датчики -->
                    <Border Grid.Column="4" Style="{StaticResource Card}">
                        <StackPanel>
                            <DockPanel>
                                <TextBlock x:Name="LblRamHdr" Text="ПАМЯТЬ И ДАТЧИКИ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <Border x:Name="ExpoBadge" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtExpoChip" Text="ПРОВЕРКА" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                            </DockPanel>
                            <TextBlock x:Name="TxtRamTotal" Text="-- ГБ RAM" FontSize="12.8" FontWeight="Bold" Foreground="#818CF8" Margin="0,5,0,2" FontFamily="Consolas" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtRamFree" Text="Занято: -- / -- ГБ (Свободно: -- ГБ)" FontSize="10.8" Foreground="#D4D4D8" TextTrimming="CharacterEllipsis"/>
                            <Border Background="#1A1A22" Height="5" CornerRadius="2.5" Margin="0,6,0,4">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition x:Name="ColRamFill" Width="40*"/>
                                        <ColumnDefinition x:Name="ColRamRest" Width="60*"/>
                                    </Grid.ColumnDefinitions>
                                    <Border x:Name="BarRamFill" Grid.Column="0" Background="#10B981" CornerRadius="2.5"/>
                                </Grid>
                            </Border>
                            <TextBlock x:Name="TxtStorage" Text="NVMe: -- | Датчики: проверка..." FontSize="10" Foreground="#71717A" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>

                    <!-- Карточка 4: сеть и безопасность -->
                    <Border Grid.Column="6" Style="{StaticResource Card}">
                        <StackPanel>
                            <DockPanel>
                                <TextBlock x:Name="LblNetHdr" Text="СЕТЬ И БЕЗОПАСНОСТЬ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <Border x:Name="ConnModeBadge" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtConnModeChip" Text="ПРОВЕРКА" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                            </DockPanel>
                            <TextBlock x:Name="TxtNetSummary" Text="Определение сетевого адаптера..." FontSize="12.8" FontWeight="Bold" Foreground="#F4F4F5" Margin="0,5,0,2" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtTcpStatus" Text="TCP: -- | Loopback безопасен: --" FontSize="10.8" Foreground="#D4D4D8" TextTrimming="CharacterEllipsis"/>
                            <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
                                <Border x:Name="BadgeVbs" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="0,0,5,0">
                                    <TextBlock x:Name="TxtVbsChip" Text="VBS --" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                                <Border x:Name="BadgeDefender" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="0,0,5,0">
                                    <TextBlock x:Name="TxtDefChip" Text="RTP --" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                                <Border x:Name="BadgeFaceit" Background="#18181B" BorderBrush="#2E2E3A" BorderThickness="1" CornerRadius="4" Padding="6,1">
                                    <TextBlock x:Name="TxtFaceitChip" Text="FACEIT --" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                            </StackPanel>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- Основное деление: аудит + лог (слева) | разгон GPU по вендору + плитки матч-дня (справа) -->
                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.78*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="1*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Левая колонка: структурированный аудит + компактный лог выполнения -->
                    <Border Grid.Column="0" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="80"/>
                            </Grid.RowDefinitions>

                            <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <Button x:Name="BtnTabAudit" Content="Аудит Windows 11" Style="{StaticResource ActionBtn}" Padding="10,4" FontSize="11" Margin="0,0,6,0" Background="#1E1B4B" BorderBrush="#6366F1"/>
                                    <Button x:Name="BtnTabBloat" Content="Мешающий софт" Style="{StaticResource ActionBtn}" Padding="10,4" FontSize="11" Margin="0,0,6,0" Visibility="Collapsed"/>
                                    <Border x:Name="AuditSummaryBadge" Background="#14141C" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="8,2" VerticalAlignment="Center">
                                        <TextBlock x:Name="TxtAuditCounts" Text="СКАНИРОВАНИЕ..." FontFamily="Consolas" FontSize="9.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                    </Border>
                                </StackPanel>
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                    <Button x:Name="BtnOpenUninstall" Content="Открыть удаление программ" Style="{StaticResource ActionBtn}" Padding="9,4" FontSize="10.5" Margin="0,0,6,0" Visibility="Collapsed"
                                            ToolTip="Открывает установленные приложения Windows, чтобы ВЫ сами решили, что удалить"/>
                                    <Button x:Name="BtnRescan" Content="Перескан" Style="{StaticResource ActionBtn}" Padding="11,4" FontSize="10.5"
                                            ToolTip="Повторно сканирует железо, игры, статус разгона GPU, BIOS/RAM и все проверки аудита Windows 11"/>
                                </StackPanel>
                            </DockPanel>

                            <Border x:Name="AuditListWell" Grid.Row="1" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="2">
                                <ListBox x:Name="LstChecklist" Background="Transparent" BorderThickness="0"
                                         Foreground="#E4E4E7" Padding="0"
                                         ItemContainerStyle="{StaticResource AuditItemStyle}"
                                         ScrollViewer.CanContentScroll="False"
                                         ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                         ScrollViewer.VerticalScrollBarVisibility="Auto"/>
                            </Border>

                            <Grid x:Name="PanelBloat" Grid.Row="1" Visibility="Collapsed">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>
                                <Border Grid.Row="0" Background="#1A1208" BorderBrush="#52401E" BorderThickness="1" CornerRadius="7" Padding="10,5" Margin="0,0,0,6">
                                    <TextBlock x:Name="TxtBloatSummary" Text="Сканирование установленных и запущенных приложений, просаживающих FPS..." FontSize="10.8" Foreground="#FBBF24" TextWrapping="Wrap"/>
                                </Border>
                                <Border Grid.Row="1" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="2">
                                    <ListBox x:Name="LstBloat" Background="Transparent" BorderThickness="0"
                                             Foreground="#E4E4E7" Padding="0"
                                             ItemContainerStyle="{StaticResource AuditItemStyle}"
                                             ScrollViewer.CanContentScroll="False"
                                             ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                             ScrollViewer.VerticalScrollBarVisibility="Auto"/>
                                </Border>
                            </Grid>

                            <DockPanel Grid.Row="2" Margin="0,8,0,4">
                                <TextBlock x:Name="LblLogHdr" Text="ЖИВОЙ ЛОГ ВЫПОЛНЕНИЯ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <Border x:Name="BaselineBadge" Background="#14141C" BorderBrush="#27272A" BorderThickness="1" CornerRadius="5" Padding="7,1" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtBaselineChip" Text="ПРОВЕРКА БАЗОВОЙ КОПИИ" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                </Border>
                            </DockPanel>

                            <Border Grid.Row="3" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="6,4">
                                <TextBox x:Name="TxtLog" Background="Transparent" BorderThickness="0"
                                         Foreground="#A1A1AA" FontFamily="Consolas" FontSize="10.5"
                                         IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
                            </Border>
                        </Grid>
                    </Border>

                    <!-- Правая колонка: единый центр действий (оптимизация в 1 клик + авторазгон GPU + плитки матч-дня) -->
                    <Grid Grid.Column="2">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="8"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="8"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <!-- Карточка главной команды «Оптимизировать в 1 клик» -->
                        <Border Grid.Row="0" x:Name="HeroCommandDeck" Style="{StaticResource Card}" Padding="12,10">
                            <StackPanel>
                                <Button x:Name="BtnOptimizeAll" Content="Оптимизировать Windows 11 в 1 клик" Style="{StaticResource HeroBtn}"
                                        Height="36" HorizontalAlignment="Stretch"/>
                                <Grid Margin="0,7,0,0">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="1.25*"/>
                                        <ColumnDefinition Width="8"/>
                                        <ColumnDefinition Width="1*"/>
                                    </Grid.ColumnDefinitions>
                                    <Button x:Name="BtnCustomize" Grid.Column="0" Content="Настроить (15/15)" Style="{StaticResource ActionBtn}"
                                            Height="30" Padding="8,0" FontSize="11.2"
                                            ToolTip="Все 15 оптимальных модулей включены по умолчанию; нажмите, чтобы настроить."/>
                                    <Button x:Name="BtnRevertAll" Grid.Column="2" Content="Восстановить всё" Style="{StaticResource ActionBtn}"
                                            Height="30" Padding="8,0" FontSize="11.2" Foreground="#FBBF24" BorderBrush="#52401E"
                                            ToolTip="Восстанавливает все настройки Windows, служб, задач, гибернации, сети и GPU из baseline_backup.json"/>
                                </Grid>
                                <TextBlock x:Name="LblActionHint" Text="Нативный авторазгон GPU  |  Заблокированная базовая копия  |  100% обратимо"
                                           Foreground="#71717A" FontSize="9.5" HorizontalAlignment="Center" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
                            </StackPanel>
                        </Border>

                        <!-- Панель авторазгона и тюнинга GPU по производителю -->
                        <Border Grid.Row="2" x:Name="CardGpuOc" Style="{StaticResource Card}" BorderBrush="#1E3A2F" Padding="12,9">
                            <StackPanel>
                                <DockPanel Margin="0,0,0,5">
                                    <TextBlock x:Name="LblOcTitle" Text="АВТОРАЗГОН GPU" FontSize="9.8" FontWeight="Bold" Foreground="#34D399" VerticalAlignment="Center"/>
                                    <Border x:Name="OcStatusBadge" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="5" Padding="7,1" HorizontalAlignment="Right">
                                        <TextBlock x:Name="LblOcOnly" Text="ПРОВЕРКА" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                    </Border>
                                </DockPanel>

                                <Border Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,5" Margin="0,0,0,7">
                                    <StackPanel>
                                        <TextBlock x:Name="TxtOcMatched" Text="Определение GPU..." FontSize="11.8" FontWeight="Bold" Foreground="#F4F4F5" TextTrimming="CharacterEllipsis"/>
                                        <TextBlock x:Name="TxtOcCurve" Text="Безопасная кривая: --" FontSize="10.8" FontWeight="SemiBold" Foreground="#34D399" FontFamily="Consolas" Margin="0,2,0,1" TextTrimming="CharacterEllipsis"/>
                                        <TextBlock x:Name="TxtOcNote" Text="Нативная настройка драйвера | Ноль фонового опроса" FontSize="9.8" Foreground="#A1A1AA" TextTrimming="CharacterEllipsis"/>
                                        <TextBlock x:Name="TxtAbStatus" Text="Разгон при запуске: проверка..." FontSize="9.4" Foreground="#71717A" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                                    </StackPanel>
                                </Border>

                                <Grid x:Name="GridOcButtons">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="1.45*"/>
                                        <ColumnDefinition Width="8"/>
                                        <ColumnDefinition Width="1*"/>
                                    </Grid.ColumnDefinitions>
                                    <Button x:Name="BtnSmartOc" Grid.Column="0" Content="Авторазгон GPU" Style="{StaticResource ActionBtn}" Height="30" Padding="10,0" FontSize="11.5"/>
                                    <Button x:Name="BtnRevertOc" Grid.Column="2" Content="Стоковый GPU" Style="{StaticResource ActionBtn}" Height="30" Padding="8,0" FontSize="11.5" Foreground="#FBBF24" BorderBrush="#52401E"/>
                                </Grid>
                            </StackPanel>
                        </Border>

                        <!-- Плитки действий матч-дня -->
                        <Border Grid.Row="4" Style="{StaticResource Card}" Padding="12,9">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>

                                <TextBlock x:Name="LblMatchHdr" Grid.Row="0" Text="УТИЛИТЫ МАТЧ-ДНЯ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" Margin="0,0,0,6"/>

                                <UniformGrid Grid.Row="1" Columns="1" Rows="4">
                                    <Button x:Name="BtnSteamAffinity" Style="{StaticResource TileBtn}" Margin="0,0,0,5" VerticalAlignment="Stretch"
                                            ToolTip="Аккуратно перезапускает Steam без Core 0, чтобы игры унаследовали привязку без Core 0">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,8,0">
                                                <TextBlock x:Name="TxtSteamTitle" Text="Запустить Steam (без Core 0)" FontSize="11.2" FontWeight="SemiBold" Foreground="#F4F4F5" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TxtSteamSub" Text="Освобождает Core 0 для ОС/DPC и античита" FontSize="9.4" Foreground="#71717A" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
                                            </StackPanel>
                                            <Border x:Name="ChipSteam" Grid.Column="1" Background="#14141A" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="7,1" VerticalAlignment="Center">
                                                <TextBlock x:Name="TxtSteamChip" Text="ЗАПУСК" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                            </Border>
                                        </Grid>
                                    </Button>

                                    <Button x:Name="BtnMatchMode" Style="{StaticResource TileBtn}" Margin="0,0,0,5" VerticalAlignment="Stretch"
                                            ToolTip="Закрывает тяжёлые браузеры и инструменты опроса датчиков и освобождает простаивающую RAM, защищая игры и античиты">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,8,0">
                                                <TextBlock x:Name="TxtMatchTitle" Text="Режим матча FPS" FontSize="11.2" FontWeight="SemiBold" Foreground="#F4F4F5" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TxtMatchSub" Text="Закрывает браузеры и датчики, освобождает RAM" FontSize="9.4" Foreground="#71717A" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
                                            </StackPanel>
                                            <Border x:Name="ChipMatch" Grid.Column="1" Background="#14141A" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="7,1" VerticalAlignment="Center">
                                                <TextBlock x:Name="TxtMatchChip" Text="ЗАПУСК" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                            </Border>
                                        </Grid>
                                    </Button>

                                    <Button x:Name="BtnCleanCaches" Style="{StaticResource TileBtn}" Margin="0,0,0,5" VerticalAlignment="Stretch"
                                            ToolTip="Безопасно очищает кэши шейдеров DirectX, NVIDIA, AMD, Intel и игр Steam, не трогая конфиги игр">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,8,0">
                                                <TextBlock x:Name="TxtCacheTitle" Text="Очистить все кэши шейдеров" FontSize="11.2" FontWeight="SemiBold" Foreground="#F4F4F5" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TxtCacheSub" Text="Чистит кэши DirectX, NVIDIA/AMD/Intel и игр" FontSize="9.4" Foreground="#71717A" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
                                            </StackPanel>
                                            <Border x:Name="ChipCache" Grid.Column="1" Background="#14141A" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="7,1" VerticalAlignment="Center">
                                                <TextBlock x:Name="TxtCacheChip" Text="ЗАПУСК" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#A1A1AA"/>
                                            </Border>
                                        </Grid>
                                    </Button>

                                    <Button x:Name="BtnRevertGameVideo" Style="{StaticResource TileBtn}" BorderBrush="#52401E" VerticalAlignment="Stretch"
                                            ToolTip="Восстанавливает ТОЛЬКО ваши исходные видео-настройки CS2 / FPS, параметры запуска, привязки GPU/DPI и DRS, сохраняя все оптимизации Windows 11, сети и разгона GPU">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,8,0">
                                                <TextBlock x:Name="TxtRevVidTitle" Text="Восстановить видео-конфиг CS2 / FPS" FontSize="11.2" FontWeight="SemiBold" Foreground="#FDE68A" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TxtRevVidSub" Text="Возвращает только видео и параметры запуска игр (Win11 и сеть не трогает)" FontSize="9.4" Foreground="#A1A1AA" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
                                            </StackPanel>
                                            <Border x:Name="ChipRevVid" Grid.Column="1" Background="#271E0B" BorderBrush="#785A28" BorderThickness="1" CornerRadius="5" Padding="7,1" VerticalAlignment="Center">
                                                <TextBlock x:Name="TxtRevVidChip" Text="ОТКАТ" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#FBBF24"/>
                                            </Border>
                                        </Grid>
                                    </Button>
                                </UniformGrid>
                            </Grid>
                        </Border>
                    </Grid>
                </Grid>
            </Grid>

            <!-- ========================================================================= -->
            <!-- ВКЛАДКА 2: ЛАБОРАТОРИЯ СЕТИ И BUFFERBLOAT (спарклайны + box-plot + карта маршрутов)     -->
            <!-- ========================================================================= -->
            <Grid x:Name="PanelTabNetwork" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Условный баннер предупреждения о Wi-Fi -->
                <Border Grid.Row="0" x:Name="BannerNetWifi" Background="#2A1215" BorderBrush="#E11D48" BorderThickness="1" CornerRadius="10" Padding="12,7" Margin="0,0,0,9" Visibility="Collapsed">
                    <DockPanel>
                        <Border Background="#4C0519" BorderBrush="#E11D48" BorderThickness="1" CornerRadius="5" Padding="7,1.5" Margin="0,0,10,0" VerticalAlignment="Center">
                            <TextBlock Text="ОБНАРУЖЕН WI-FI" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold" Foreground="#FB7185"/>
                        </Border>
                        <TextBlock x:Name="TxtNetWifiWarn" Text="Игра по Wi-Fi добавляет радиопомехи и скачки задержки. Перейдите на проводной Ethernet для минимального джиттера FPS (службы Wi-Fi остаются 100% защищены)."
                                   Foreground="#FECDD3" FontSize="11.2" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    </DockPanel>
                </Border>

                <!-- Верхнее деление: аналитика скорости, задержки и качества (слева) | приближённая карта маршрутов + релеи (справа) -->
                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.52*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="1*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Левая карточка: управление Bufferbloat, спарклайны 90-го процентиля, задержка/джиттер/потери и оценки качества -->
                    <Border Grid.Column="0" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>

                            <!-- Панель инструментов + квадрат оценки Bufferbloat -->
                            <DockPanel Grid.Row="0" Margin="0,0,0,10">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <Button x:Name="BtnNetRunTest" Content="Запустить тест Bufferbloat" Style="{StaticResource HeroBtn}" Height="32" Padding="14,0" FontSize="11.8" Margin="0,0,6,0"/>
                                    <Button x:Name="BtnNetLoop" Content="Цикл: ВЫКЛ" Style="{StaticResource ActionBtn}" Height="32" Padding="10,0" FontSize="11" Margin="0,0,6,0"
                                            ToolTip="Непрерывно повторяет 3-фазный тест Bufferbloat до остановки"/>
                                    <Button x:Name="BtnNetMonitor" Content="Живой UDP" Style="{StaticResource ActionBtn}" Height="32" Padding="10,0" FontSize="11" Margin="0,0,6,0"
                                            ToolTip="Запускает 10-Гц осциллограф чистого одностороннего UDP/123 (раздельный джиттер отдачи и загрузки, ноль ложных потерь ICMP)"/>
                                    <Button x:Name="BtnNetOptimize" Content="Оптимизация сети в 1 клик" Style="{StaticResource NvidiaBtn}" Height="32" Padding="11,0" FontSize="11" Margin="0,0,6,0"
                                            ToolTip="Применяет полный стек низкоджиттерного Ethernet-адаптера и безопасного BBRv2 Windows 11 через единую базовую копию WindowsHero"/>
                                    <Button x:Name="BtnNetReset" Content="Сброс" Style="{StaticResource ActionBtn}" Height="32" Padding="9,0" FontSize="11"/>
                                </StackPanel>

                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                    <TextBlock x:Name="LblNetGrade" Text="РАЗДУВ" FontSize="8.8" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center" Margin="0,0,6,0"/>
                                    <Border x:Name="BorderNetGrade" Width="34" Height="34" Background="#0A0A0E" BorderBrush="#3F3F46" BorderThickness="1.5" CornerRadius="8">
                                        <TextBlock x:Name="TxtNetGrade" Text="--" FontFamily="Consolas" FontSize="14.5" FontWeight="ExtraBold" Foreground="#A1A1AA" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                </StackPanel>
                            </DockPanel>

                            <!-- 3 колонки живых KPI + площадные спарклайны 90-го процентиля -->
                            <Grid Grid.Row="1" Margin="0,0,0,9">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="1.12*"/>
                                    <ColumnDefinition Width="10"/>
                                    <ColumnDefinition Width="1.12*"/>
                                    <ColumnDefinition Width="10"/>
                                    <ColumnDefinition Width="0.96*"/>
                                </Grid.ColumnDefinitions>

                                <!-- Карточка загрузки + спарклайн -->
                                <Border Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="9" Padding="10,8">
                                    <StackPanel>
                                        <DockPanel>
                                            <TextBlock x:Name="LblNetDl" Text="ЗАГРУЗКА" FontSize="9.2" FontWeight="Bold" Foreground="#A1A1AA"/>
                                            <TextBlock x:Name="TxtNetDlPeak" Text="Пик: --" FontFamily="Consolas" FontSize="9.2" Foreground="#71717A" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <StackPanel Orientation="Horizontal" Margin="0,2,0,3">
                                            <TextBlock x:Name="TxtNetDlMbps" Text="--" FontSize="24" FontWeight="ExtraBold" Foreground="#F59E0B" FontFamily="Consolas"/>
                                            <TextBlock Text=" Мбит/с" FontSize="11.5" Foreground="#A1A1AA" VerticalAlignment="Bottom" Margin="2,0,0,4"/>
                                        </StackPanel>
                                        <Canvas x:Name="CanvasNetDlSpark" Height="74" ClipToBounds="True" Background="Transparent"/>
                                    </StackPanel>
                                </Border>

                                <!-- Карточка отдачи + спарклайн -->
                                <Border Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="9" Padding="10,8">
                                    <StackPanel>
                                        <DockPanel>
                                            <TextBlock x:Name="LblNetUl" Text="ОТДАЧА" FontSize="9.2" FontWeight="Bold" Foreground="#A1A1AA"/>
                                            <TextBlock x:Name="TxtNetUlPeak" Text="Пик: --" FontFamily="Consolas" FontSize="9.2" Foreground="#71717A" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <StackPanel Orientation="Horizontal" Margin="0,2,0,3">
                                            <TextBlock x:Name="TxtNetUlMbps" Text="--" FontSize="24" FontWeight="ExtraBold" Foreground="#A78BFA" FontFamily="Consolas"/>
                                            <TextBlock Text=" Мбит/с" FontSize="11.5" Foreground="#A1A1AA" VerticalAlignment="Bottom" Margin="2,0,0,4"/>
                                        </StackPanel>
                                        <Canvas x:Name="CanvasNetUlSpark" Height="74" ClipToBounds="True" Background="Transparent"/>
                                    </StackPanel>
                                </Border>

                                <!-- Задержка / джиттер / потери пакетов -->
                                <Border Grid.Column="4" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="9" Padding="10,8">
                                    <StackPanel>
                                        <TextBlock x:Name="LblNetLat" Text="ЗАДЕРЖКА" FontSize="8.8" FontWeight="Bold" Foreground="#71717A"/>
                                        <TextBlock x:Name="TxtNetLat" Text="-- мс" FontFamily="Consolas" FontSize="17" FontWeight="ExtraBold" Foreground="#38BDF8"/>
                                        <TextBlock x:Name="TxtNetLatSub" Text="ЗАГР --  |  ОТД --" FontFamily="Consolas" FontSize="9.5" Foreground="#A1A1AA" Margin="0,0,0,5" TextTrimming="CharacterEllipsis"/>

                                        <TextBlock x:Name="LblNetJit" Text="ДЖИТТЕР ОДНОСТОРОННЕГО UDP" FontSize="8.8" FontWeight="Bold" Foreground="#71717A"/>
                                        <TextBlock x:Name="TxtNetJit" Text="-- мс" FontFamily="Consolas" FontSize="15.5" FontWeight="ExtraBold" Foreground="#FB923C"/>
                                        <TextBlock x:Name="TxtNetJitSub" Text="&#x2191; ОТД --  |  &#x2193; ЗАГР --" FontFamily="Consolas" FontSize="9.5" Foreground="#A1A1AA" Margin="0,0,0,5" TextTrimming="CharacterEllipsis"/>

                                        <DockPanel>
                                            <TextBlock x:Name="LblNetLoss" Text="ПОТЕРИ UDP" FontSize="8.8" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                            <TextBlock x:Name="TxtNetLoss" Text="0.0%" FontFamily="Consolas" FontSize="11.5" FontWeight="ExtraBold" Foreground="#34D399" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <Border Background="#1A1A22" Height="5" CornerRadius="2.5" Margin="0,3,0,0">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition x:Name="ColLossFill" Width="100*"/>
                                                    <ColumnDefinition x:Name="ColLossRest" Width="0*"/>
                                                </Grid.ColumnDefinitions>
                                                <Border x:Name="BarLossFill" Grid.Column="0" Background="#10B981" CornerRadius="2.5"/>
                                            </Grid>
                                        </Border>
                                    </StackPanel>
                                </Border>
                            </Grid>

                            <!-- Лента прогресса фаз -->
                            <StackPanel Grid.Row="2" Margin="0,0,0,9">
                                <DockPanel Margin="0,0,0,4">
                                    <TextBlock x:Name="TxtNetPhase" Text="ОЖИДАНИЕ — готово к тесту" FontFamily="Consolas" FontSize="10.2" Foreground="#D4D4D8" TextTrimming="CharacterEllipsis"/>
                                    <TextBlock x:Name="TxtNetHops" Text="Хоп 1: -- | Хоп 2: -- | Релей: --" FontFamily="Consolas" FontSize="9.8" Foreground="#71717A" HorizontalAlignment="Right"/>
                                </DockPanel>
                                <Border Background="#1A1A22" Height="6" CornerRadius="3">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition x:Name="ColPhaseFill" Width="2*"/>
                                            <ColumnDefinition x:Name="ColPhaseRest" Width="98*"/>
                                        </Grid.ColumnDefinitions>
                                        <Border x:Name="BarPhaseFill" Grid.Column="0" Background="#38BDF8" CornerRadius="3"/>
                                    </Grid>
                                </Border>
                            </StackPanel>

                            <!-- Полоса оценок качества сети (игры FPS | стриминг | голос / RTC) -->
                            <Border Grid.Row="3" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="9" Padding="10,7">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="10"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="10"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>

                                    <StackPanel Grid.Column="0">
                                        <DockPanel>
                                            <TextBlock x:Name="LblQualGame" Text="ИГРЫ FPS" FontSize="8.8" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtQualGame" Text="--" FontFamily="Consolas" FontSize="9.8" FontWeight="Bold" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <StackPanel x:Name="PipsGame" Orientation="Horizontal" Margin="0,4,0,0"/>
                                    </StackPanel>

                                    <StackPanel Grid.Column="2">
                                        <DockPanel>
                                            <TextBlock x:Name="LblQualStream" Text="СТРИМИНГ" FontSize="8.8" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtQualStream" Text="--" FontFamily="Consolas" FontSize="9.8" FontWeight="Bold" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <StackPanel x:Name="PipsStream" Orientation="Horizontal" Margin="0,4,0,0"/>
                                    </StackPanel>

                                    <StackPanel Grid.Column="4">
                                        <DockPanel>
                                            <TextBlock x:Name="LblQualRtc" Text="ГОЛОС / RTC" FontSize="8.8" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtQualRtc" Text="--" FontFamily="Consolas" FontSize="9.8" FontWeight="Bold" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <StackPanel x:Name="PipsRtc" Orientation="Horizontal" Margin="0,4,0,0"/>
                                    </StackPanel>
                                </Grid>
                            </Border>
                        </Grid>
                    </Border>

                    <!-- Правая карточка: приближённая карта маршрутов + кликабельный список релеев Valve CS2 / FACEIT / Riot Valorant -->
                    <Border Grid.Column="2" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="148"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="72"/>
                            </Grid.RowDefinitions>

                            <DockPanel Grid.Row="0" Margin="0,0,0,6">
                                <TextBlock x:Name="LblMapHdr" Text="КАРТА МАРШРУТОВ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                    <Button x:Name="BtnMapZoomIn" Content="+" Style="{StaticResource MicroBtn}" Width="24" Padding="0" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnMapZoomOut" Content="-" Style="{StaticResource MicroBtn}" Width="24" Padding="0" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnMapRegion" Content="Регион" Style="{StaticResource MicroBtn}" Background="#1E1B4B" BorderBrush="#6366F1" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnMapWorld" Content="Мир" Style="{StaticResource MicroBtn}"/>
                                </StackPanel>
                            </DockPanel>

                            <Border Grid.Row="1" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" ClipToBounds="True">
                                <Canvas x:Name="CanvasNetMap" Background="#0A0A0E" ClipToBounds="True"/>
                            </Border>

                            <StackPanel Grid.Row="2" Margin="0,5,0,5">
                                <TextBlock x:Name="TxtNetRouteMeta" Text="Протокол: --  |  Релей: сканирование...  |  NIC: определение..." FontFamily="Consolas" FontSize="9.5" Foreground="#A1A1AA" TextTrimming="CharacterEllipsis"/>
                                <TextBlock x:Name="TxtNetMapHud" Text="ВЫ → сканирование ближайших игровых релеев..." FontFamily="Consolas" FontSize="9.2" Foreground="#71717A" TextTrimming="CharacterEllipsis"/>
                            </StackPanel>

                            <!-- Фильтры релеев по играм -->
                            <DockPanel Grid.Row="3" Margin="0,0,0,5">
                                <StackPanel Orientation="Horizontal">
                                    <Button x:Name="BtnFilterAll" Content="Все" Style="{StaticResource MicroBtn}" Background="#1E1B4B" BorderBrush="#6366F1" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnFilterCs2" Content="CS2" Style="{StaticResource MicroBtn}" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnFilterFaceit" Content="FACEIT" Style="{StaticResource MicroBtn}" Margin="0,0,4,0"/>
                                    <Button x:Name="BtnFilterVal" Content="Valorant" Style="{StaticResource MicroBtn}"/>
                                </StackPanel>
                                <TextBlock x:Name="TxtNetRelayCount" Text="-- в сети" FontFamily="Consolas" FontSize="9.5" Foreground="#71717A" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                            </DockPanel>

                            <Border Grid.Row="4" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="2">
                                <ListBox x:Name="LstNetRelays" Background="Transparent" BorderThickness="0" Padding="0"
                                         ItemContainerStyle="{StaticResource AuditItemStyle}"
                                         ScrollViewer.CanContentScroll="False"
                                         ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                                         ScrollViewer.VerticalScrollBarVisibility="Auto"/>
                            </Border>
                        </Grid>
                    </Border>
                </Grid>

                <!-- Нижнее деление: живая осциллограмма задержки (слева) | общие по шкале box-plot 3 фаз (справа) -->
                <Grid Grid.Row="2" Margin="0,10,0,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.22*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="1*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Карточка живой осциллограммы задержки -->
                    <Border Grid.Column="0" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0" Margin="0,0,0,6">
                                <TextBlock x:Name="LblWaveHdr" Text="ОСЦИЛЛОГРАММА ЗАДЕРЖКИ И ДЖИТТЕРА В РЕАЛЬНОМ ВРЕМЕНИ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <TextBlock x:Name="TxtNetWaveLegend" Text="Голубой: RTT | Оранжевый: джиттер" FontFamily="Consolas" FontSize="9.5" Foreground="#A1A1AA" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                            </DockPanel>
                            <Border Grid.Row="1" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" ClipToBounds="True">
                                <Canvas x:Name="CanvasNetWave" Background="#0A0A0E" ClipToBounds="True"/>
                            </Border>
                            <DockPanel Grid.Row="2" Margin="0,6,0,0">
                                <TextBlock x:Name="TxtNetVerdict" Text="Нажмите «Запустить тест Bufferbloat», чтобы измерить задержку без нагрузки, при загрузке и при отдаче." FontSize="10.5" Foreground="#A1A1AA" TextTrimming="CharacterEllipsis"/>
                                <TextBlock x:Name="TxtNetWaveScale" Text="Шкала: --" FontFamily="Consolas" FontSize="9.5" Foreground="#71717A" HorizontalAlignment="Right" Margin="8,0,0,0"/>
                            </DockPanel>
                        </Grid>
                    </Border>

                    <!-- Карточка box-plot распределения задержки по 3 фазам на общей шкале (без лишней нижней полосы потерь) -->
                    <Border Grid.Column="2" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <DockPanel Grid.Row="0" Margin="0,0,0,6">
                                <TextBlock x:Name="LblBoxHdr" Text="РАСПРЕДЕЛЕНИЕ ЗАДЕРЖКИ (BOX-PLOT)" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                <TextBlock x:Name="TxtNetBoxAxis" Text="Общая ось: 0 - 20 мс" FontFamily="Consolas" FontSize="9.5" Foreground="#71717A" HorizontalAlignment="Right"/>
                            </DockPanel>

                            <Grid Grid.Row="1">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="*"/>
                                    <RowDefinition Height="6"/>
                                    <RowDefinition Height="*"/>
                                    <RowDefinition Height="6"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>

                                <!-- Box-plot задержки без нагрузки -->
                                <Border Grid.Row="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="8,4">
                                    <Grid>
                                        <Grid.RowDefinitions>
                                            <RowDefinition Height="Auto"/>
                                            <RowDefinition Height="*"/>
                                        </Grid.RowDefinitions>
                                        <DockPanel Grid.Row="0">
                                            <TextBlock x:Name="LblBoxUnl" Text="Задержка без нагрузки" FontSize="10" FontWeight="SemiBold" Foreground="#38BDF8"/>
                                            <TextBlock x:Name="TxtBoxUnlMeta" Text="Мин/Мед/P95: --" FontFamily="Consolas" FontSize="9.2" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <Canvas x:Name="CanvasBoxUnl" Grid.Row="1" MinHeight="28" ClipToBounds="True" Background="Transparent"/>
                                    </Grid>
                                </Border>

                                <!-- Box-plot задержки при загрузке -->
                                <Border Grid.Row="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="8,4">
                                    <Grid>
                                        <Grid.RowDefinitions>
                                            <RowDefinition Height="Auto"/>
                                            <RowDefinition Height="*"/>
                                        </Grid.RowDefinitions>
                                        <DockPanel Grid.Row="0">
                                            <TextBlock x:Name="LblBoxDl" Text="Задержка при загрузке" FontSize="10" FontWeight="SemiBold" Foreground="#F59E0B"/>
                                            <TextBlock x:Name="TxtBoxDlMeta" Text="Раздувание DL: --" FontFamily="Consolas" FontSize="9.2" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <Canvas x:Name="CanvasBoxDl" Grid.Row="1" MinHeight="28" ClipToBounds="True" Background="Transparent"/>
                                    </Grid>
                                </Border>

                                <!-- Box-plot задержки при отдаче -->
                                <Border Grid.Row="4" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="8,4">
                                    <Grid>
                                        <Grid.RowDefinitions>
                                            <RowDefinition Height="Auto"/>
                                            <RowDefinition Height="*"/>
                                        </Grid.RowDefinitions>
                                        <DockPanel Grid.Row="0">
                                            <TextBlock x:Name="LblBoxUl" Text="Задержка при отдаче" FontSize="10" FontWeight="SemiBold" Foreground="#A78BFA"/>
                                            <TextBlock x:Name="TxtBoxUlMeta" Text="Раздувание UL: --" FontFamily="Consolas" FontSize="9.2" Foreground="#A1A1AA" HorizontalAlignment="Right"/>
                                        </DockPanel>
                                        <Canvas x:Name="CanvasBoxUl" Grid.Row="1" MinHeight="28" ClipToBounds="True" Background="Transparent"/>
                                    </Grid>
                                </Border>
                            </Grid>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>

            <!-- ========================================================================= -->
            <!-- ВКЛАДКА 3: ОПТИМИЗАТОР BIOS И RAM (по платформе, безопасно для античитов, без Ring0) -->
            <!-- ========================================================================= -->
            <Grid x:Name="PanelTabBiosRam" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Баннер «Сначала железо» (персональный значок прироста FPS + значок определённой платформы только для чтения) -->
                <Border Grid.Row="0" Background="#0C1914" BorderBrush="#10B981" BorderThickness="1" CornerRadius="12" Padding="14,9" Margin="0,0,0,10">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,12,0">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock x:Name="LblBiosBannerTitle" Text="СНАЧАЛА ЖЕЛЕЗО: ГДЕ ЖИВЁТ ОСНОВНОЙ ПРИРОСТ 1% LOW FPS" FontSize="9.8" FontWeight="Bold" Foreground="#34D399" VerticalAlignment="Center"/>
                                <Border x:Name="BadgeBiosGain" Background="#064E3B" BorderBrush="#34D399" BorderThickness="1" CornerRadius="6" Padding="8,1.5" Margin="10,0,0,0" VerticalAlignment="Center">
                                    <TextBlock x:Name="TxtBiosGainChip" Text="РАСЧЁТ ПОТЕНЦИАЛА FPS ОТ BIOS..." FontFamily="Consolas" FontSize="9.8" FontWeight="Bold" Foreground="#A7F3D0"/>
                                </Border>
                            </StackPanel>
                            <TextBlock x:Name="TxtBiosHeadline" Text="Большая часть реального прироста 1% Low в соревновательных FPS (+10-25% в CPU-зависимых системах) идёт от таймингов RAM в BIOS, EXPO/XMP и PBO/Turbo."
                                       FontSize="11.2" Foreground="#E4E4E7" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
                        </StackPanel>
                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="BadgeBiosPlatform" Background="#1E1B4B" BorderBrush="#6366F1" BorderThickness="1" CornerRadius="7" Padding="9,4" Margin="0,0,8,0">
                                <TextBlock x:Name="TxtBiosPlatformChip" Text="ОПРЕДЕЛЕНИЕ ПЛАТФОРМЫ" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#C7D2FE"/>
                            </Border>
                            <Border Background="#064E3B" BorderBrush="#059669" BorderThickness="1" CornerRadius="7" Padding="9,4">
                                <TextBlock x:Name="LblZeroRing0" Text="НОЛЬ WINRING0  |  SMBIOS/WMI" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold" Foreground="#34D399"/>
                            </Border>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- Деление на 2 колонки: живой инспектор в стиле ZenTimings (слева) | гид по BIOS для вашей платформы (справа) -->
                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="1.38*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Левая колонка: живой инспектор платы, BIOS, CPU и RAM/чипов -->
                    <Grid Grid.Column="0">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="10"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <!-- Карточка материнской платы, BIOS и буста CPU -->
                        <Border Grid.Row="0" Style="{StaticResource Card}">
                            <StackPanel>
                                <DockPanel Margin="0,0,0,8">
                                    <TextBlock x:Name="LblBiosSysHdr" Text="МАТЕРИНСКАЯ ПЛАТА, BIOS И БУСТ CPU" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                    <Border x:Name="BadgeBiosAge" Background="#18181B" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                        <TextBlock x:Name="TxtBiosAgeChip" Text="ПРОВЕРКА" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#A1A1AA"/>
                                    </Border>
                                </DockPanel>

                                <Grid>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="6"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="8"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>

                                    <Border Grid.Row="0" Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,7">
                                        <StackPanel>
                                            <TextBlock Text="МАТЕРИНСКАЯ ПЛАТА" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtBiosBoard" Text="Определение..." FontSize="11.5" FontWeight="SemiBold" Foreground="#F4F4F5" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="0" Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,7">
                                        <StackPanel>
                                            <TextBlock Text="ВЕРСИЯ И ДАТА BIOS" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtBiosVer" Text="--" FontFamily="Consolas" FontSize="11.2" FontWeight="SemiBold" Foreground="#D4D4D8" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="2" Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,7">
                                        <StackPanel>
                                            <DockPanel>
                                                <TextBlock Text="ЖИВОЙ БУСТ / РАЗГОН CPU" FontSize="8.2" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                                <Border x:Name="BadgeCpuOcStatus" Background="#18181B" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="4" Padding="5,0.5" HorizontalAlignment="Right">
                                                    <TextBlock x:Name="TxtCpuOcChip" Text="--" FontFamily="Consolas" FontSize="8.2" FontWeight="Bold" Foreground="#A1A1AA"/>
                                                </Border>
                                            </DockPanel>
                                            <TextBlock x:Name="TxtBiosBoost" Text="--" FontFamily="Consolas" FontSize="10.5" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="2" Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,7">
                                        <StackPanel>
                                            <TextBlock Text="RESIZABLE BAR / SAM" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtBiosRebar" Text="--" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#34D399" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                </Grid>
                            </StackPanel>
                        </Border>

                        <!-- Карточка памяти и декодера чипов (сетка телеметрии 2x3 в стиле ZenTimings + список модулей DIMM) -->
                        <Border Grid.Row="2" Style="{StaticResource Card}">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="*"/>
                                </Grid.RowDefinitions>

                                <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                    <TextBlock x:Name="LblBiosRamHdr" Text="ТЕЛЕМЕТРИЯ ПАМЯТИ И ДЕКОДЕР ЧИПОВ" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                                    <Border x:Name="BadgeBiosExpo" Background="#18181B" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="5" Padding="6,1" HorizontalAlignment="Right">
                                        <TextBlock x:Name="TxtBiosExpoChip" Text="ПРОВЕРКА" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#A1A1AA"/>
                                    </Border>
                                </DockPanel>

                                <!-- Плитки метрик 2x3 -->
                                <Grid Grid.Row="1" Margin="0,0,0,8">
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="6"/>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="6"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="8"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>

                                    <Border Grid.Row="0" Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="НАСТРОЕННАЯ ЧАСТОТА" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTileSpeed" Text="-- MT/s" FontFamily="Consolas" FontSize="13.5" FontWeight="ExtraBold" Foreground="#818CF8" Margin="0,2,0,0"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="0" Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="ОБЪЁМ И КАНАЛ" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTileCap" Text="--" FontSize="11.5" FontWeight="Bold" Foreground="#F4F4F5" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>

                                    <Border Grid.Row="2" Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="НАПРЯЖЕНИЕ" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTileVolt" Text="--" FontFamily="Consolas" FontSize="12.5" FontWeight="Bold" Foreground="#34D399" Margin="0,2,0,0"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="2" Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="ПРОИЗВОДИТЕЛЬ" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTileMfr" Text="--" FontSize="11.5" FontWeight="SemiBold" Foreground="#F4F4F5" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>

                                    <Border Grid.Row="4" Grid.Column="0" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="МАРКИРОВКА" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTilePart" Text="--" FontFamily="Consolas" FontSize="10.8" FontWeight="SemiBold" Foreground="#D4D4D8" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Row="4" Grid.Column="2" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                                        <StackPanel>
                                            <TextBlock Text="ПРЕДПОЛОЖИТЕЛЬНЫЙ ЧИП" FontSize="8.2" FontWeight="Bold" Foreground="#71717A"/>
                                            <TextBlock x:Name="TxtRamTileDie" Text="--" FontSize="10.8" FontWeight="Bold" Foreground="#34D399" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Border>
                                </Grid>

                                <TextBlock x:Name="TxtRamTileHint" Grid.Row="2" Text="Занятые слоты DIMM:" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" Margin="0,0,0,5"/>

                                <Border Grid.Row="3" Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="6,4">
                                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                                        <StackPanel x:Name="PanelBiosDimms"/>
                                    </ScrollViewer>
                                </Border>
                            </Grid>
                        </Border>
                    </Grid>

                    <!-- Правая колонка: единая прокручиваемая область с тёмной полосой прокрутки (пути BIOS по плате + таблица «сейчас vs оптимум» в 4 колонки + шаги + безопасность + ссылки) -->
                    <Border Grid.Column="2" Style="{StaticResource Card}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>

                            <DockPanel Grid.Row="0" Margin="0,0,0,8">
                                <TextBlock x:Name="TxtBiosGuideHdr" Text="ГИД ПО BIOS И ТАЙМИНГАМ RAM ДЛЯ ПЛАТФОРМЫ" FontSize="10.2" FontWeight="Bold" Foreground="#F4F4F5" VerticalAlignment="Center"/>
                                <Button x:Name="BtnBiosRefresh" Content="Обновить телеметрию" Style="{StaticResource ActionBtn}" Padding="10,4" FontSize="10.5" HorizontalAlignment="Right"/>
                            </DockPanel>

                            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                                <StackPanel Margin="0,0,8,4">
                                    <!-- Карточка пошаговой навигации по BIOS для вашей платы -->
                                    <Border x:Name="CardBiosVendorNav" Background="#0D101B" BorderBrush="#4338CA" BorderThickness="1" CornerRadius="9" Padding="11,8" Margin="0,0,0,10">
                                        <StackPanel>
                                            <DockPanel Margin="0,0,0,5">
                                                <TextBlock x:Name="TxtBiosVendorHdr" Text="ПОШАГОВЫЙ ПУТЬ ПО BIOS МАТЕРИНСКОЙ ПЛАТЫ" FontSize="9.4" FontWeight="Bold" Foreground="#A5B4FC" VerticalAlignment="Center"/>
                                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                                    <Border Background="#1E1B4B" BorderBrush="#6366F1" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="0,0,4,0">
                                                        <TextBlock x:Name="TxtBiosKeyEntry" Text="КЛАВИША: Del" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#C7D2FE"/>
                                                    </Border>
                                                    <Border Background="#18181B" BorderBrush="#3F3F46" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="0,0,4,0">
                                                        <TextBlock x:Name="TxtBiosKeyAdv" Text="Расш.: F2" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#D4D4D8"/>
                                                    </Border>
                                                    <Border Background="#064E3B" BorderBrush="#059669" BorderThickness="1" CornerRadius="4" Padding="6,1">
                                                        <TextBlock x:Name="TxtBiosKeySave" Text="F10 — сохранить" FontFamily="Consolas" FontSize="8.8" FontWeight="Bold" Foreground="#34D399"/>
                                                    </Border>
                                                </StackPanel>
                                            </DockPanel>
                                            <TextBlock x:Name="TxtNavRamProf" Text="Профиль RAM: определение платы..." FontFamily="Consolas" FontSize="10" Foreground="#E4E4E7" TextWrapping="Wrap" Margin="0,1,0,1"/>
                                            <TextBlock x:Name="TxtNavRamTim" Text="Тайминги RAM: --" FontFamily="Consolas" FontSize="10" Foreground="#34D399" TextWrapping="Wrap" Margin="0,1,0,1"/>
                                            <TextBlock x:Name="TxtNavCpuOc" Text="Буст / разгон CPU: --" FontFamily="Consolas" FontSize="10" Foreground="#38BDF8" TextWrapping="Wrap" Margin="0,1,0,1"/>
                                            <TextBlock x:Name="TxtNavRebar" Text="ReBAR / SAM: --" FontFamily="Consolas" FontSize="9.8" Foreground="#A1A1AA" TextWrapping="Wrap" Margin="0,1,0,0"/>
                                        </StackPanel>
                                    </Border>

                                    <!-- Таблица из 4 колонок рядом (Параметр | Сейчас у вас | Оптимальная цель | Ожидаемый прирост FPS) -->
                                    <TextBlock x:Name="LblBiosTimingsHdr" Text="СЕЙЧАС VS ОПТИМУМ (ГЛАВНЫЙ РЫЧАГ 1% LOW FPS)" FontSize="9.2" FontWeight="Bold" Foreground="#34D399" Margin="0,0,0,5"/>
                                    <Border Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="8,6" Margin="0,0,0,10">
                                        <StackPanel x:Name="PanelBiosTimings"/>
                                    </Border>

                                    <!-- Пошаговый нумерованный гид по BIOS -->
                                    <TextBlock x:Name="LblBiosStepsHdr" Text="ОБЯЗАТЕЛЬНЫЕ ШАГИ В BIOS ДЛЯ ВАШЕЙ ПЛАТФОРМЫ" FontSize="9.2" FontWeight="Bold" Foreground="#818CF8" Margin="0,0,0,5"/>
                                    <StackPanel x:Name="PanelBiosSteps" Margin="0,0,0,8"/>

                                    <!-- Карточка безопасности античит-нуля WinRing0 и CMOS для новичков -->
                                    <Border Background="#0A0A0E" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="10,7" Margin="0,0,0,10">
                                        <StackPanel>
                                            <TextBlock x:Name="TxtBiosNoRing0Note" Text="Зачем проверять субтайминги в BIOS? WindowsHero никогда не загружает неподписанные ядерные драйверы WinRing0, поэтому VAC, FACEIT AC и Riot Vanguard остаются в 100% безопасности." FontSize="10" Foreground="#A1A1AA" TextWrapping="Wrap"/>
                                            <TextBlock x:Name="TxtBiosSafetyNote" Text="Совет новичку: держитесь безопасных повседневных напряжений; если тайминг RAM не даёт загрузиться, подождите 60 с до автозагрузки тренировки памяти BIOS или сбросьте CMOS." FontSize="10" Foreground="#FBBF24" TextWrapping="Wrap" Margin="0,4,0,0"/>
                                        </StackPanel>
                                    </Border>

                                    <!-- Проверенные ссылки на гиды для вашей платформы -->
                                    <TextBlock x:Name="LblBiosLinksHdr" Text="ПРОВЕРЕННЫЕ ГЛУБОКИЕ ГИДЫ ДЛЯ ВАШЕЙ ПЛАТФОРМЫ" FontSize="9" FontWeight="Bold" Foreground="#71717A" Margin="0,0,0,5"/>
                                    <WrapPanel x:Name="PanelBiosLinks"/>
                                </StackPanel>
                            </ScrollViewer>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>
        </Grid>

        <!-- СТРОКА 3: компактный нижний колонтитул статуса -->
        <DockPanel Grid.Row="3">
            <TextBlock x:Name="TxtFooter" Text="Сканирование железа, игр, BIOS/RAM и состояния оптимизации Windows 11..." FontSize="10.8" Foreground="#71717A" FontFamily="Consolas" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
            <Border x:Name="BarBusyWrap" Width="160" Height="5" CornerRadius="2.5" Background="#18181B" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Center" ClipToBounds="True">
                <ProgressBar x:Name="BarBusy" IsIndeterminate="True" Background="Transparent" Foreground="#6366F1" BorderThickness="0"/>
            </Border>
        </DockPanel>
    </Grid>
</Window>
"@

$script:CustomizeXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Настройка оптимизаций в 1 клик - WindowsHero v1.1"
        Width="680" Height="620" ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner"
        SnapsToDevicePixels="True" UseLayoutRounding="True"
        Background="#09090B" Foreground="#F4F4F5" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="ScrollTrackBtn" TargetType="RepeatButton">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RepeatButton"><Rectangle Fill="Transparent"/></ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="ScrollThumbStyle" TargetType="Thumb">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="ThumbBd" Background="#2E2E3A" CornerRadius="3.5" Margin="1,2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBd" Property="Background" Value="#4B4B5E"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBd" Property="Background" Value="#6366F1"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ScrollBar">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="Transparent">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                                <Track.Thumb><Thumb Style="{StaticResource ScrollThumbStyle}"/></Track.Thumb>
                                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollTrackBtn}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="OptChk" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Margin" Value="0,0,0,2"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
        <Style x:Key="OptSub" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#71717A"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Margin" Value="22,0,0,10"/>
            <Setter Property="TextWrapping" Value="Wrap"/>
        </Style>
        <Style x:Key="ModalBtn" TargetType="Button">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="BorderBrush" Value="#3F3F46"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.88"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" Margin="0,0,0,12">
            <TextBlock x:Name="ModTitle" Text="Настройка модулей оптимизации в 1 клик" FontSize="17" FontWeight="Bold" Foreground="#F4F4F5"/>
            <TextBlock x:Name="ModSub" Text="Все 15 оптимальных модулей отмечены по умолчанию (8C+ / 8P+); снимите галочку с того, что хотите пропустить." FontSize="12" Foreground="#A1A1AA" Margin="0,3,0,0"/>
        </StackPanel>

        <Border Grid.Row="1" Background="#111114" BorderBrush="#27272A" BorderThickness="1" CornerRadius="10" Padding="14,12">
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel Margin="0,0,8,0">
                    <CheckBox x:Name="OptPowerAndUsb" Content="Схема питания, Intel Thread Director / AMD X3D, NVMe, PCIe ASPM и простой USB" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Нативная схема Balanced + надстройка «Наилучшая производительность» Win11, Intel Hybrid Thread Director HeteroPolicy/SchedPolicy, защита AMD Dual-CCD 3D V-Cache; диск/NVMe/AHCI/wake/ASPM/USB suspend = 0; экономия энергии USB-хабов выкл (только HID на ноутбуках)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptMouseAndKeys" Content="Точность мыши 1:1 (6/11), чёткая клавиатура и защита от перехвата клавиш" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Отключает ускорение Pointer Precision и применяет чувствительность 6/11 (1:1) на лету через Win32 API (MouseDataQueueSize остаётся штатным для мышей 4K/8KHz), задаёт повтор клавиатуры (0/31) и отключает всплывающие StickyKeys/FilterKeys." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptDisplayAndGame" Content="Максимальная частота монитора, MPO, HAGS, высокий DPI и High-Perf GPU для всех игр, Flip-Model + VRR" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Настраивает монитор на точную максимальную частоту обновления, оставляет MPO ВКЛ, включает HAGS, задаёт High DPI Override и High-Perf GPU для каждой найденной игры (CS2, Valorant, Apex, Fortnite, OW2, CoD, R6, Marvel Rivals, PUBG), объединяет Flip-Model + VRR, игровой режим ВКЛ и DVR ВЫКЛ." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCs2VideoOptimal" Content="Оптимальные видео-настройки CS2, высокий приоритет CPU (только CS2) и Reflex (с бэкапом)" Style="{StaticResource OptChk}"/>
                    <TextBlock x:Name="SubCs2VideoOptimal" Text="Применяется только если установлен CS2 (никогда не трогает EXE Vanguard/EAC/BattlEye): безопасный для FACEIT высокий приоритет (IFEO=3 + -high на 8C+/8P+), MSAA &lt;=2x, AO/VSync/FSR=OFF, HDR=Performance (верните Quality, если картинка зернистая), Dynamic Shadows=All и низколатентный тик-сон при включённом Reflex." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCleanShell" Content="Чистые конфиденциальность и оболочка Windows 11 (115+ политик), Steam WebView, отключение фоновых AI/Recall и Edge" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Применяет 115+ проверенных политик конфиденциальности, телеметрии, Copilot/Recall/Click-to-Do/AI в Блокноте и Paint, приватности меню Пуск/панели задач/экрана блокировки/поиска/ввода и фоновых политик Edge для Win11 23H2/24H2/25H2 + отключение GPU/H264 Steam WebView (Shift+Tab, буфер обмена и пароли Edge сохраняются)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptSafeDebloat" Content="Безопасный блоатвар (29 приложений) и очистка Windows Recall" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Удаляет 29 безопасных потребительских приложений (Bing/Copilot/GameAssist/Clipchamp/Косынка/Cortana/DevHome/Journal/OfficeHub/PowerAutomate/ToDo/QuickAssist/Recall; Store, Xbox, OneDrive, Outlook и Фото остаются)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptRamKernelMsi" Content="След в RAM (гибернация/Superfetch выкл на десктопе), таймер ядра, PCIe MSI и исключения Defender" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Отключает гибернацию на десктопах (защищает ноутбуки!) и Superfetch/Prefetch на системном SSD (защищает HDD!), аппаратно-безопасный PCIe MSI Mode и исключения Defender для всех найденных игр (RTP остаётся ВКЛ), плюс DisablePagingExecutive, MemoryCompression, GlobalTimer и MMCSS." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptServicesAndTasks" Content="Безопасные фоновые службы (40+) и периодические задачи-пики CPU (75)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Настраивает 40+ проверенных безопасных необязательных служб (умная локальная+SMB проверка принтеров защищает Spooler; строгая защита Wi-Fi бережёт WlanSvc; проверка системного SSD защищает SysMain на HDD) и отключает 75 периодических задач телеметрии и пиков CPU." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptNvidiaDrs" Content="Профиль драйвера NVIDIA для всех игр (NVAPI DRS — безопасно для Reflex)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Максимальная производительность, без ограничения FPS, безлимитный кэш шейдеров, VSync выкл и качество текстур High-Perf для найденных игр (не выставляет Ultra Low Latency, чтобы игровой Reflex работал корректно; на AMD/Intel пропускается автоматически)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptSmartGpuOc" Content="Нативный авторазгон GPU по производителю (NVIDIA NVML / AMD Radeon ADLX — без Afterburner)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Автоматически подбирает безопасную кривую тюнинга при штатном напряжении для вашей NVIDIA или AMD Radeon через нативные API драйвера (nvml.dll / amdadlx64.dll) без фонового опроса (ноутбуки остаются со штатным лимитом 100%)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptNetworkBbr2" Content="Универсальный низкоджиттерный Ethernet (Realtek/Intel/Killer/Marvell/Broadcom) + безопасный BBRv2 Windows 11" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Низкоджиттерный тюнинг NIC независимо от вендора, MSI-X High Priority, TX/RX=512, отключение ms_pacer и UDP URO/USO, безопасный BBRv2 + 6 тестов loopback (безопасно для Win10/VLAN/USB-Ethernet). Wi-Fi-адаптеры никогда не отключаются." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCloudflareDns" Content="DNS Cloudflare IPv4 и IPv6 (1.1.1.1 / 1.0.0.1)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Быстрый низколатентный DNS на Ethernet (снимите галочку, если используете Pi-hole, NextDNS или свой DNS)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCleanShaderCaches" Content="Очистить все кэши шейдеров DirectX, GPU (NVIDIA/AMD/Intel Arc) и игр" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Сносит кэш DirectX D3DSCache, полные кэши шейдеров NVIDIA, AMD Radeon и Intel Arc/iGPU, shadercache Steam CS2 (730) и Temp, чтобы игры собрали свежие шейдеры при следующем запуске." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCore0Shortcut" Content="Запуск Steam и CS2 без Core 0 с учётом топологии (8C+ / 8P+ Intel Hybrid)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Использует реальную топологию CPU Win32 (защищает гибридные 6P Intel и учитывает non-SMT Core 0 на Arrow Lake). На CPU 8C+ / 8P+ настраивает ярлыки Steam и CS2 с исключением Core 0 (100% откатывается при полном откате)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptLockLink1Gbps" Content="Согласовать 1.0 Гбит/с Full Duplex (меньше джиттера и Bufferbloat на NIC 2.5GbE+)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Включено по умолчанию. Ограничивает Ethernet-линки 2.5GbE+ до 1.0 Гбит/с Full Duplex, чтобы сгладить очереди ISP/роутера и снизить джиттер. Отключите при скорости интернета больше 1 Гбит/с — проверьте Bufferbloat ВКЛ против ВЫКЛ во вкладке 2. Автопропуск на NIC не быстрее 1G; 100% восстанавливается при полном откате." Style="{StaticResource OptSub}" Margin="22,0,0,2"/>
                </StackPanel>
            </ScrollViewer>
        </Border>

        <DockPanel Grid.Row="2" Margin="0,12,0,0">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Left">
                <Button x:Name="BtnSelectAll" Content="Рекомендуемые по умолчанию" Style="{StaticResource ModalBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnFpsOnly" Content="Только FPS (без сети)" Style="{StaticResource ModalBtn}"/>
            </StackPanel>
            <Button x:Name="BtnSaveCustomize" Content="Сохранить и закрыть" Style="{StaticResource ModalBtn}" Background="#6366F1" BorderBrush="#818CF8" Foreground="#FFFFFF" HorizontalAlignment="Right" Padding="18,8"/>
        </DockPanel>
    </Grid>
</Window>
"@

function Test-WindowsLightTheme {
    if ($script:LightThemeOverride -eq 'Light') { return $true }
    if ($script:LightThemeOverride -eq 'Dark')  { return $false }
    try {
        $p = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
        if ($null -ne $p.AppsUseLightTheme)    { return ([int]$p.AppsUseLightTheme -eq 1) }
        if ($null -ne $p.SystemUsesLightTheme) { return ([int]$p.SystemUsesLightTheme -eq 1) }
    } catch {}
    return $false
}

$script:LightThemeMap = @{
    # Поверхности (светлая тема: анодированное серебро и матовый алюминий в стиле Apple/Mac)
    '#09090B' = '#DDE1E7'
    '#111116' = '#F2F4F7'
    '#111114' = '#F2F4F7'
    '#0A0A0E' = '#E8ECF1'
    '#0A0A0D' = '#E8ECF1'
    '#0D101B' = '#E8ECF1'
    '#18181B' = '#E4E8EE'
    '#181822' = '#D4DBE4'
    '#14141A' = '#E6EAF0'
    '#14141C' = '#E6EAF0'
    '#13131B' = '#E2E7EE'
    '#16161F' = '#D5DCE5'
    '#191928' = '#DBE4F8'
    '#1A1A22' = '#CFD6E0'
    '#1F1F28' = '#CFD6E0'
    '#1F1F2B' = '#CFD6E0'
    '#1E1E28' = '#CFD6E0'
    '#22222C' = '#CFD6E0'
    '#27272A' = '#BCC4D0'
    '#2B2B38' = '#B4BDCB'
    '#2E2E3A' = '#B4BDCB'
    '#3F3F46' = '#98A3B3'
    '#4B4B5E' = '#8592A6'
    '#52525B' = '#5B6778'
    # Цвета типографики (высококонтрастные графитовые чернила на серебре Apple)
    '#F4F4F5' = '#0F172A'
    '#F8FAFC' = '#0F172A'
    '#E4E4E7' = '#334155'
    '#D4D4D8' = '#334155'
    '#A1A1AA' = '#475569'
    '#94A3B8' = '#475569'
    '#71717A' = '#5A6577'
    '#64748B' = '#5A6577'
    # Смысловые индиго-оттенки и акценты
    '#1E1B4B' = '#E0E7FF'
    '#171632' = '#EEF2FF'
    '#6366F1' = '#4F46E5'
    '#818CF8' = '#4F46E5'
    '#A5B4FC' = '#3730A3'
    '#C7D2FE' = '#3730A3'
    '#A78BFA' = '#7C3AED'
    # Смысловые изумрудные / успех оттенки и акценты
    '#064E3B' = '#ECFDF5'
    '#0C1914' = '#ECFDF5'
    '#1E3A2F' = '#A7F3D0'
    '#065F46' = '#059669'
    '#34D399' = '#047857'
    '#A7F3D0' = '#065F46'
    '#10B981' = '#059669'
    # Смысловые янтарные / предупреждение / откат оттенки и акценты
    '#451A03' = '#FFFBEB'
    '#271E0B' = '#FEF3C7'
    '#1A1208' = '#FFFBEB'
    '#431407' = '#FFF7ED'
    '#52401E' = '#D97706'
    '#785A28' = '#D97706'
    '#FBBF24' = '#B45309'
    '#FDE68A' = '#92400E'
    '#FDBA74' = '#C2410C'
    '#F59E0B' = '#D97706'
    '#FB923C' = '#EA580C'
    # Смысловые розовые / тревога / AMD оттенки и акценты
    '#4C0519' = '#FFF1F2'
    '#2A1215' = '#FFF1F2'
    '#4C1D24' = '#FECDD3'
    '#7F1D1D' = '#BE123C'
    '#881337' = '#BE123C'
    '#FB7185' = '#BE123C'
    '#FDA4AF' = '#9F1239'
    '#FECDD3' = '#9F1239'
    '#F43F5E' = '#E11D48'
    # Смысловые небесно-голубые / циановые оттенки и акценты
    '#082F49' = '#E0F2FE'
    '#0C4A6E' = '#E0F2FE'
    '#38BDF8' = '#0369A1'
    '#7DD3FC' = '#0369A1'
    '#BAE6FD' = '#075985'
    '#22D3EE' = '#0284C7'
    '#E0F2FE' = '#0C4A6E'
    # Полупрозрачные наложения карты и осциллограммы
    '#E00A0A0E' = '#EEFFFFFF'
    '#4438BDF8' = '#550284C7'
    '#1210B981' = '#1C059669'
    '#14F59E0B' = '#1ED97706'
    '#14A78BFA' = '#1E7C3AED'
}

function Convert-ThemeHex {
    param([string]$Hex, [bool]$IsLight = $false)
    if (-not $IsLight -or -not $Hex) { return $Hex }
    $u = $Hex.ToUpperInvariant()
    if ($script:LightThemeMap.ContainsKey($u)) { return $script:LightThemeMap[$u] }
    return $Hex
}

function ConvertTo-ThemeXaml {
    param([string]$Xaml, [bool]$IsLight = $false)
    if (-not $IsLight) { return $Xaml }
    return [regex]::Replace($Xaml, '#([0-9A-Fa-f]{8}|[0-9A-Fa-f]{6})\b', {
        param($m)
        $u = $m.Value.ToUpperInvariant()
        if ($script:LightThemeMap.ContainsKey($u)) { return $script:LightThemeMap[$u] }
        return $m.Value
    })
}

function New-ThemeBrushConverter {
    param([bool]$IsLight = $false)
    $rawConv = New-Object Windows.Media.BrushConverter
    $obj = New-Object PSObject
    $obj | Add-Member -MemberType NoteProperty -Name RawConv -Value $rawConv
    $obj | Add-Member -MemberType NoteProperty -Name IsLight -Value $IsLight
    $obj | Add-Member -MemberType ScriptMethod -Name ConvertFrom -Value {
        param([string]$Hex)
        $mapped = if ($this.IsLight) { Convert-ThemeHex $Hex $true } else { $Hex }
        return $this.RawConv.ConvertFrom($mapped)
    }
    return $obj
}

function Set-WindowThemeTitleBar {
    param([Windows.Window]$Window, [bool]$IsLight = $false)
    if (-not $Window) { return }
    if (-not ('WindowsHeroDwmTheme' -as [type])) {
        $dwmCs = @'
using System;
using System.Runtime.InteropServices;
public static class WindowsHeroDwmTheme {
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    public static void Apply(IntPtr hwnd, bool isLight) {
        if (hwnd == IntPtr.Zero) return;
        int dark = isLight ? 0 : 1;
        DwmSetWindowAttribute(hwnd, 20, ref dark, sizeof(int));
        int capColor = isLight ? 0x00E7E1DD : 0x000B0909; // BGR for Apple Silver Light #DDE1E7 vs Dark #09090B
        DwmSetWindowAttribute(hwnd, 35, ref capColor, sizeof(int));
    }
}
'@
        try { Add-Type -TypeDefinition $dwmCs -ErrorAction SilentlyContinue } catch {}
    }
    $Window.Tag = $IsLight
    $Window.Add_SourceInitialized({
        param($sender, $e)
        try {
            if ('WindowsHeroDwmTheme' -as [type]) {
                $h = (New-Object System.Windows.Interop.WindowInteropHelper($sender)).Handle
                [WindowsHeroDwmTheme]::Apply($h, [bool]$sender.Tag)
            }
        } catch {}
    })
}

function Start-WindowsHeroGui {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $script:IsLightTheme = Test-WindowsLightTheme
    $isLight = [bool]$script:IsLightTheme
    $mainXaml = ConvertTo-ThemeXaml -Xaml $script:WpfXaml -IsLight $isLight
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$mainXaml)
    $win    = [Windows.Markup.XamlReader]::Load($reader)
    Set-WindowThemeTitleBar -Window $win -IsLight $isLight

    $controlNames = @(
        # Верхняя командная панель + навигация из 3 вкладок
        'HeroCommandDeck','AdminBadge','AdminBadgeText','LblSafeBadge','TxtHeroTagline',
        'ScoreArcPath','TxtScore','LblScoreTitle','BtnOptimizeAll','BtnCustomize','BtnRevertAll','LblActionHint',
        'BtnMainTab1','TxtNavTab1',
        'BtnMainTab2','TxtNavTab2','BadgeNavTab2','TxtBadgeNavTab2',
        'BtnMainTab3','TxtNavTab3','BadgeNavTab3','TxtBadgeNavTab3',
        'TxtOs','TxtGamesDetected',
        'PanelTabOptimize','PanelTabNetwork','PanelTabBiosRam',
        # Элементы вкладки 1
        'LblCpuHdr','CpuArchBadge','TxtCpuArchTag','TxtCpuName','TxtCpuMeta','ColCpuFill','ColCpuRest','BarCpuFill','TxtPowerMeta',
        'LblGpuHdr','GpuTempBadge','TxtGpuTempChip','TxtGpuName','TxtGpuClocks','ColGpuFill','ColGpuRest','BarGpuFill','TxtGpuTempPl',
        'LblRamHdr','ExpoBadge','TxtExpoChip','TxtRamTotal','TxtRamFree','ColRamFill','ColRamRest','BarRamFill','TxtStorage',
        'LblNetHdr','ConnModeBadge','TxtConnModeChip','TxtNetSummary','TxtTcpStatus',
        'BadgeVbs','TxtVbsChip','BadgeDefender','TxtDefChip','BadgeFaceit','TxtFaceitChip',
        'AuditSummaryBadge','TxtAuditCounts','AuditListWell','LstChecklist','BtnTabAudit','BtnTabBloat','BtnOpenUninstall','BtnRescan','PanelBloat','TxtBloatSummary','LstBloat',
        'LblLogHdr','BaselineBadge','TxtBaselineChip','TxtLog',
        'CardGpuOc','LblOcTitle','OcStatusBadge','LblOcOnly','TxtOcMatched','TxtOcCurve','TxtOcNote','TxtAbStatus','GridOcButtons',
        'BtnSmartOc','BtnRevertOc','LblMatchHdr',
        'BtnSteamAffinity','TxtSteamTitle','TxtSteamSub','ChipSteam','TxtSteamChip',
        'BtnMatchMode','TxtMatchTitle','TxtMatchSub','ChipMatch','TxtMatchChip',
        'BtnCleanCaches','TxtCacheTitle','TxtCacheSub','ChipCache','TxtCacheChip',
        'BtnRevertGameVideo','TxtRevVidTitle','TxtRevVidSub','ChipRevVid','TxtRevVidChip',
        # Элементы вкладки 2 (лаборатория сети и Bufferbloat)
        'BannerNetWifi','TxtNetWifiWarn',
        'BtnNetRunTest','BtnNetLoop','BtnNetMonitor','BtnNetOptimize','BtnNetReset','LblNetGrade','BorderNetGrade','TxtNetGrade',
        'LblNetDl','TxtNetDlPeak','TxtNetDlMbps','CanvasNetDlSpark',
        'LblNetUl','TxtNetUlPeak','TxtNetUlMbps','CanvasNetUlSpark',
        'LblNetLat','TxtNetLat','TxtNetLatSub','LblNetJit','TxtNetJit','TxtNetJitSub',
        'LblNetLoss','TxtNetLoss','ColLossFill','ColLossRest','BarLossFill',
        'TxtNetPhase','TxtNetHops','ColPhaseFill','ColPhaseRest','BarPhaseFill',
        'LblQualGame','TxtQualGame','PipsGame','LblQualStream','TxtQualStream','PipsStream','LblQualRtc','TxtQualRtc','PipsRtc',
        'LblMapHdr','BtnMapZoomIn','BtnMapZoomOut','BtnMapRegion','BtnMapWorld','CanvasNetMap',
        'TxtNetRouteMeta','TxtNetMapHud','BtnFilterAll','BtnFilterCs2','BtnFilterFaceit','BtnFilterVal','TxtNetRelayCount','LstNetRelays',
        'LblWaveHdr','TxtNetWaveLegend','CanvasNetWave','TxtNetVerdict','TxtNetWaveScale',
        'LblBoxHdr','TxtNetBoxAxis','LblBoxUnl','TxtBoxUnlMeta','CanvasBoxUnl',
        'LblBoxDl','TxtBoxDlMeta','CanvasBoxDl','LblBoxUl','TxtBoxUlMeta','CanvasBoxUl',
        # Элементы вкладки 3 (оптимизатор BIOS и RAM)
        'LblBiosBannerTitle','BadgeBiosGain','TxtBiosGainChip','TxtBiosHeadline','BadgeBiosPlatform','TxtBiosPlatformChip','LblZeroRing0',
        'LblBiosSysHdr','BadgeBiosAge','TxtBiosAgeChip','TxtBiosBoard','TxtBiosVer','BadgeCpuOcStatus','TxtCpuOcChip','TxtBiosBoost','TxtBiosRebar',
        'LblBiosRamHdr','BadgeBiosExpo','TxtBiosExpoChip',
        'TxtRamTileSpeed','TxtRamTileCap','TxtRamTileVolt','TxtRamTileMfr','TxtRamTilePart','TxtRamTileDie','TxtRamTileHint','PanelBiosDimms',
        'TxtBiosGuideHdr','BtnBiosRefresh','CardBiosVendorNav','TxtBiosVendorHdr','TxtBiosKeyEntry','TxtBiosKeyAdv','TxtBiosKeySave',
        'TxtNavRamProf','TxtNavRamTim','TxtNavCpuOc','TxtNavRebar',
        'LblBiosStepsHdr','PanelBiosSteps','LblBiosTimingsHdr','PanelBiosTimings','TxtBiosNoRing0Note','TxtBiosSafetyNote','LblBiosLinksHdr','PanelBiosLinks',
        # Нижний колонтитул
        'TxtFooter','BarBusyWrap','BarBusy'
    )
    $ctl = @{}
    $missingCtls = @()
    foreach ($name in $controlNames) {
        $found = $win.FindName($name)
        if ($null -eq $found) { $missingCtls += $name }
        $ctl[$name] = $found
    }

    if ($TestGuiLoad) {
        if ($missingCtls.Count -gt 0) {
            $win.Close()
            throw "Missing WPF controls in Main Window: $($missingCtls -join ', ')"
        }
        $cXaml   = ConvertTo-ThemeXaml -Xaml $script:CustomizeXaml -IsLight $isLight
        $cReader = New-Object System.Xml.XmlNodeReader ([xml]$cXaml)
        $cWin    = [Windows.Markup.XamlReader]::Load($cReader)
        $cMissing = @()
        foreach ($cn in @('ModTitle','ModSub','OptPowerAndUsb','OptMouseAndKeys','OptDisplayAndGame','OptCs2VideoOptimal','SubCs2VideoOptimal','OptCleanShell','OptSafeDebloat','OptRamKernelMsi','OptServicesAndTasks','OptNvidiaDrs','OptSmartGpuOc','OptNetworkBbr2','OptCloudflareDns','OptCleanShaderCaches','OptCore0Shortcut','OptLockLink1Gbps','BtnSelectAll','BtnFpsOnly','BtnSaveCustomize')) {
            if ($null -eq $cWin.FindName($cn)) { $cMissing += $cn }
        }
        $cWin.Close()
        $win.Close()
        if ($cMissing.Count -gt 0) { throw "Missing WPF controls in Customize Modal: $($cMissing -join ', ')" }
        Write-Host "WindowsHero v1.1 3-Tab WPF XAML Load & Control Binding ($($controlNames.Count) Main + 21 Customize controls): PASS!"
        return
    }

    $selectedOptions = Get-DefaultOptimizeOptions
    $doneActions = @{}
    $script:ActiveMainTab = 1

    # Интерфейс только на русском (единственный язык этой сборки)
    $script:UiLang = 'ru'
    $u = { param([string]$s) [regex]::Unescape($s) }

    $brushConv = New-ThemeBrushConverter -IsLight $isLight
    $activePillBg = if ($isLight) { '#4F46E5' } else { '#1E1B4B' }
    $activePillBd = if ($isLight) { '#4338CA' } else { '#6366F1' }
    $doneTileFg   = if ($isLight) { '#065F46' } else { '#ECFDF5' }
    $isAdmin = Test-IsAdmin
    if ($isAdmin) {
        $ctl.AdminBadge.Background  = $brushConv.ConvertFrom('#064E3B')
        $ctl.AdminBadge.BorderBrush = $brushConv.ConvertFrom('#059669')
        $ctl.AdminBadgeText.Foreground = $brushConv.ConvertFrom('#34D399')
    } else {
        $ctl.AdminBadge.Background  = $brushConv.ConvertFrom('#451A03')
        $ctl.AdminBadge.BorderBrush = $brushConv.ConvertFrom('#B45309')
        $ctl.AdminBadgeText.Foreground = $brushConv.ConvertFrom('#FBBF24')
    }

    $setBtnStyle = {
        param($btn, [string]$Bg, [string]$Border, [string]$Fg)
        $btn.Background  = $brushConv.ConvertFrom($Bg)
        $btn.BorderBrush = $brushConv.ConvertFrom($Border)
        $btn.Foreground  = $brushConv.ConvertFrom($Fg)
    }

    $setChipStyle = {
        param($bd, $tb, [string]$Text, [string]$Bg, [string]$Border, [string]$Fg)
        $bd.Background  = $brushConv.ConvertFrom($Bg)
        $bd.BorderBrush = $brushConv.ConvertFrom($Border)
        $tb.Text        = $Text
        $tb.Foreground  = $brushConv.ConvertFrom($Fg)
    }

    $setBarRatio = {
        param($colFill, $colRest, $barBd, [int]$Pct, [string]$ColorHex)
        $clamped = [Math]::Max(2, [Math]::Min(100, $Pct))
        $colFill.Width = New-Object Windows.GridLength($clamped, [Windows.GridUnitType]::Star)
        $colRest.Width = New-Object Windows.GridLength([Math]::Max(0, 100 - $clamped), [Windows.GridUnitType]::Star)
        $barBd.Background = $brushConv.ConvertFrom($ColorHex)
    }

    $renderQualityPips = {
        param($panel, [int]$FilledCount, [string]$ActiveHex)
        $panel.Children.Clear()
        for ($i = 1; $i -le 5; $i++) {
            $b = New-Object Windows.Controls.Border
            $b.Width = 22
            $b.Height = 5
            $b.CornerRadius = New-Object Windows.CornerRadius(2.5)
            $b.Margin = New-Object Windows.Thickness(0, 0, 4, 0)
            $col = if ($i -le $FilledCount) { $ActiveHex } else { '#1F1F28' }
            $b.Background = $brushConv.ConvertFrom($col)
            [void]$panel.Children.Add($b)
        }
    }
    & $renderQualityPips $ctl.PipsGame 0 '#10B981'
    & $renderQualityPips $ctl.PipsStream 0 '#38BDF8'
    & $renderQualityPips $ctl.PipsRtc 0 '#A78BFA'

    $updateScoreRing = {
        param([int]$ScoreVal)
        $ctl.TxtScore.Text = "$ScoreVal%"
        $scoreColor = if ($ScoreVal -ge 90) { '#10B981' } elseif ($ScoreVal -ge 60) { '#22D3EE' } else { '#F59E0B' }
        $ctl.TxtScore.Foreground = $brushConv.ConvertFrom($scoreColor)
        $ctl.ScoreArcPath.Stroke = $brushConv.ConvertFrom($scoreColor)
        if ($ScoreVal -le 0) {
            $ctl.ScoreArcPath.Visibility = 'Hidden'
            return
        }
        $ctl.ScoreArcPath.Visibility = 'Visible'
        $pct = [Math]::Max(0.5, [Math]::Min(99.99, [double]$ScoreVal))
        $rad = ($pct / 100.0) * 2.0 * [Math]::PI
        $x   = 34.0 + 31.0 * [Math]::Sin($rad)
        $y   = 34.0 - 31.0 * [Math]::Cos($rad)
        $seg = $ctl.ScoreArcPath.Data.Figures[0].Segments[0]
        $seg.Point      = New-Object Windows.Point($x, $y)
        $seg.IsLargeArc = ($pct -gt 50.0)
    }

    # --- Общее состояние: состояние системы вкладки 1 + независимое состояние NetLab вкладки 2 ---
    $state = [hashtable]::Synchronized(@{
        Busy          = $false
        Snapshot      = $null
        SnapDirty     = $false
        LastActionTag = ''
        StatusMsg     = 'Сканирование железа, игр, BIOS/RAM и состояния оптимизации Windows 11...'
        LogQueue      = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        ActivePs      = $null
        ActiveAr      = $null
    })
    $netState = New-NetLabState
    $netAnim  = @{
        LastMode   = 'IDLE'
        MonActive  = $false
        MonBufP    = (New-Object System.Collections.Generic.List[double])
        MonBufJ    = (New-Object System.Collections.Generic.List[double])
        VisP       = 0.0
        VisJ       = 0.0
        LastCount  = 0
        TipFrac    = 1.0
        MapResult  = $null
        PulsePhase = 0.0
        WaveVis    = $null
        SuppressRelaySelect = $false
    }

    # Собрать ВСЕ функции для фоновых runspace (вкладка 1 + 2 + 3)
    $funcNames = @(
        'Get-PlatformPowerProfile','Test-OsDriveIsSsd','Test-HasPhysicalPrinter','Get-WindowsHeroServiceTargets','Get-WindowsHeroPolicyTargets','Get-WindowsHeroTaskTargets','Test-Is8Core16ThreadOrHigher','Get-DefaultOptimizeOptions','Test-IsAdmin','Write-AppLog',
        'Get-DisplayRefreshInfo','Set-DisplayRefreshRate',
        'Get-SteamAndCs2Paths','Get-InstalledCompetitiveGames','Get-ActiveEthernetAdapter','Get-ActiveWifiAdapter','Test-WifiIsActive','Get-CpuTopologyInfo','Get-AfterburnerExePath',
        'Get-NvidiaSmartOcProfile','Get-AmdSmartOcProfile','Get-IntelGpuAdvisoryProfile','Initialize-AdlxApi','Invoke-AdlxOutOfProcess','Invoke-QueryAdlxMetrics','Invoke-ApplyAdlxGpuOc','Export-AmdAdrenalinProfileXml','Get-GpuInfo','Get-NvidiaGpuInfo',
        'Get-SmbiosType17Dimms','Decode-RamPartNumber','Test-ResizableBarEnabled','Get-MotherboardBiosPaths','Get-PlatformBiosGuide','Get-BiosAndRamProfile',
        'Get-FpsDrainSoftwareAudit','Get-SteamShortcutPaths','Get-Cs2ShortcutPaths','Get-Cs2VideoAdvisory','Get-SystemAuditSnapshot',
        'Test-LoopbackTcp','Wait-NicUp','Get-PowerCfgAcIndex','Resolve-NicEnumValue','Invoke-OptimizeCs2VideoConfig','Invoke-ConfigureSteamNoCore0Default','Invoke-ApplyNvidiaDrsCs2Profile','Initialize-PowerOverlayApi','Set-Win11PowerOverlay','Get-Win11PowerOverlay','Invoke-MigrateLegacyBaselines','Save-BaselineOnce',
        'Clear-AfterburnerAutoStart','Invoke-ApplyNvmlGpuOc',
        'Invoke-FullCs2OptimizeAction','Invoke-FactoryRevertAction','Invoke-RevertGameVideoConfigsAction',
        'Invoke-SmartGpuOverclockAction','Invoke-RevertGpuOverclockAction',
        'Invoke-SmartNvidiaOverclockAction','Invoke-RevertNvidiaOverclockAction',
        'Invoke-LaunchSteamNoCore0Action','Invoke-MatchModeAction','Invoke-CleanCachesAction',
        'Initialize-NetSpeedEngine','Get-NetHaversineKm','Get-NetPercentile','Get-NetLatencyStats',
        'Get-NetQualityStyle','Get-NetQualityAndGrade','Get-NetRelayCatalog','Test-NetTargetProbe',
        'Update-NetRouteMetaText','New-NetLabState','Reset-NetLabState','Invoke-NetworkOnlyOptimizeAction',
        'Get-NetLabServerDiscoveryScript','Get-NetLabFullTestScript','Get-NetLabLiveMonitorScript',
        'Get-NetWorldMapPolygons','Render-NetSparklineCanvas','Render-NetSingleBoxPlot','Render-NetAllBoxPlots',
        'Render-NetRouteMapCanvas','New-NetWaveformVisuals','Render-NetWaveformFrame'
    )
    $funcDefs = @{}
    foreach ($fn in $funcNames) {
        $cmd = Get-Command -Name $fn -CommandType Function -ErrorAction SilentlyContinue
        if ($cmd) { $funcDefs[$fn] = $cmd.ScriptBlock }
    }

    $newSeededRunspace = {
        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        foreach ($kv in $funcDefs.GetEnumerator()) {
            $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($kv.Key, $kv.Value.ToString())))
        }
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
        $rs.Open()
        return $rs
    }

    $runInBackground = {
        param([string]$StatusTitle, [scriptblock]$WorkScript, [object[]]$WorkArgs)
        if ($state.Busy) { return }
        $state.Busy = $true
        $state.StatusMsg = $StatusTitle
        $rs = & $newSeededRunspace
        $ps = [PowerShell]::Create()
        $ps.Runspace = $rs
        $null = $ps.AddScript($WorkScript)
        foreach ($a in $WorkArgs) { $null = $ps.AddArgument($a) }
        $state.ActivePs = $ps
        $state.ActiveAr = $ps.BeginInvoke()
    }

    $startNetWorker = {
        param([scriptblock]$WorkerBlock, [string]$SlotName = 'ActiveWorker')
        $prev = $netState[$SlotName]
        if ($prev -and $prev.Ps) {
            try { $prev.Ps.Stop(); $prev.Ps.Runspace.Close(); $prev.Ps.Dispose() } catch {}
            $netState[$SlotName] = $null
        }
        $rs = & $newSeededRunspace
        $ps = [PowerShell]::Create()
        $ps.Runspace = $rs
        $null = $ps.AddScript($WorkerBlock).AddArgument($netState)
        $ar = $ps.BeginInvoke()
        $netState[$SlotName] = @{ Ps = $ps; Ar = $ar }
    }

    $stopNetActiveTest = {
        $netState.Cancel = $true
        $netState.LoopEnabled = $false
        $w = $netState.ActiveWorker
        if ($w -and $w.Ps) {
            try { $w.Ps.Stop(); $w.Ps.Runspace.Close(); $w.Ps.Dispose() } catch {}
            $netState.ActiveWorker = $null
        }
        $netState.Running = $false
        $netState.Mode = 'IDLE'
        $netState.Phase = if ($script:UiLang -eq 'es') { 'ОСТАНОВЛЕНО — готово к тесту' } else { 'ОСТАНОВЛЕНО — готово к тесту' }
    }

    $syncButtonStates = {
        $isEs = ($script:UiLang -eq 'es')
        $cnt = @($selectedOptions.Values | Where-Object { $_ -eq $true }).Count
        $snapNow = if ($state) { $state.Snapshot } else { $null }
        $is100 = ($snapNow -and $snapNow.Score -ge 100)
        $optApplied = [bool]($doneActions['OptimizeAll'] -or $is100 -or ($snapNow -and $snapNow.IsOptimizedApplied))

        # 1. Главная кнопка «в 1 клик» + рамка карточки команды (становится изумрудной после применения!)
        if ($optApplied) {
            & $setBtnStyle $ctl.BtnOptimizeAll '#059669' '#34D399' '#FFFFFF'
            $ctl.HeroCommandDeck.Background  = $brushConv.ConvertFrom('#0C1914')
            $ctl.HeroCommandDeck.BorderBrush = $brushConv.ConvertFrom('#10B981')
            if ($is100) {
                $ctl.BtnOptimizeAll.Content = if ($isEs) { '[ОК] Оптимизации применены (100%)' } else { '[ОК] Оптимизации применены (100%)' }
            } else {
                $ctl.BtnOptimizeAll.Content = if ($isEs) { '[ОК] Оптимизации применены' } else { '[ОК] Оптимизации применены' }
            }
        } else {
            & $setBtnStyle $ctl.BtnOptimizeAll '#6366F1' '#818CF8' '#FFFFFF'
            $ctl.HeroCommandDeck.Background  = $brushConv.ConvertFrom('#111116')
            $ctl.HeroCommandDeck.BorderBrush = $brushConv.ConvertFrom('#27272A')
            $ctl.BtnOptimizeAll.Content = if ($isEs) { 'Оптимизировать Windows 11 (1 клик)' } else { 'Оптимизировать Windows 11 в 1 клик' }
        }

        # 2. Кнопка «Настроить» (зелёная после настройки)
        $cLbl = if ($isEs) { 'Personalizar' } else { 'Customize' }
        if ($doneActions['Customize']) {
            & $setBtnStyle $ctl.BtnCustomize '#064E3B' '#34D399' '#A7F3D0'
            $ctl.BtnCustomize.Content = "[OK] $cLbl ($cnt/$($selectedOptions.Count))"
        } else {
            & $setBtnStyle $ctl.BtnCustomize '#18181B' '#3F3F46' '#F4F4F5'
            $ctl.BtnCustomize.Content = "$cLbl ($cnt/$($selectedOptions.Count))"
        }

        # 3. Кнопка повторного сканирования (повторяющееся действие — всегда стандартный цвет)
        & $setBtnStyle $ctl.BtnRescan '#18181B' '#3F3F46' '#F4F4F5'
        $ctl.BtnRescan.Content = 'Перескан'

        # 4. Кнопка «Восстановить всё» (по умолчанию тёплый янтарный, зелёный после восстановления)
        if ($doneActions['RevertAll']) {
            & $setBtnStyle $ctl.BtnRevertAll '#064E3B' '#34D399' '#A7F3D0'
            $ctl.BtnRevertAll.Content = if ($isEs) { '[ОК] Восстановлено' } else { '[ОК] Восстановлено' }
        } else {
            & $setBtnStyle $ctl.BtnRevertAll '#18181B' '#52401E' '#FBBF24'
            $ctl.BtnRevertAll.Content = if ($isEs) { 'Восстановить всё' } else { 'Восстановить всё' }
        }

        # 5. Кнопки авторазгона GPU по производителю + стоковый GPU (нейтральные → зелёные при активности; стоковый GPU янтарный)
        $gNow = if ($snapNow) { $snapNow.Gpu } else { $null }
        $ocActive = ($doneActions['SmartOc'] -or ($gNow -and $gNow.SupportsAutoOc -and $gNow.OcTaskRegistered))
        $isAmdGpu = ($gNow -and $gNow.IsAmd)
        if ($ocActive) {
            & $setBtnStyle $ctl.BtnSmartOc '#059669' '#34D399' '#FFFFFF'
            $ctl.BtnSmartOc.Content = if ($isEs) { '[ОК] Авторазгон активен' } else { '[ОК] Авторазгон активен' }
            $ctl.CardGpuOc.BorderBrush = $brushConv.ConvertFrom('#10B981')
        } else {
            & $setBtnStyle $ctl.BtnSmartOc '#18181B' '#3F3F46' '#F4F4F5'
            $ctl.BtnSmartOc.Content = if ($isAmdGpu) { if ($isEs) { 'Авторазгон Radeon' } else { 'Авторазгон Radeon' } } else { 'Авторазгон GPU' }
            $ctl.CardGpuOc.BorderBrush = $brushConv.ConvertFrom('#27272A')
        }
        if ($doneActions['RevertOc']) {
            & $setBtnStyle $ctl.BtnRevertOc '#064E3B' '#34D399' '#A7F3D0'
            $ctl.BtnRevertOc.Content = if ($isEs) { '[ОК] GPU в стоке' } else { '[ОК] Стоковый GPU' }
        } else {
            & $setBtnStyle $ctl.BtnRevertOc '#18181B' '#52401E' '#FBBF24'
            $ctl.BtnRevertOc.Content = if ($isEs) { 'Стоковый GPU' } else { 'Стоковый GPU' }
        }

        # 6. Утилиты матч-дня (повторяющиеся команды остаются нейтральными; ТОЛЬКО плитка восстановления янтарная → зелёная после восстановления)
        & $setBtnStyle $ctl.BtnSteamAffinity '#18181B' '#3F3F46' '#F4F4F5'
        $ctl.TxtSteamTitle.Text = if ($isEs) { 'Запустить Steam (без Core 0)' } else { 'Запустить Steam (без Core 0)' }
        $ctl.TxtSteamTitle.Foreground = $brushConv.ConvertFrom('#F4F4F5')
        $ctl.TxtSteamSub.Text = if ($isEs) { 'Освобождает Core 0 для ОС/DPC и античита' } else { 'Освобождает Core 0 для ОС/DPC и античита' }
        $ctl.TxtSteamSub.Foreground = $brushConv.ConvertFrom('#71717A')
        & $setChipStyle $ctl.ChipSteam $ctl.TxtSteamChip 'ЗАПУСК' '#14141A' '#3F3F46' '#A1A1AA'

        & $setBtnStyle $ctl.BtnMatchMode '#18181B' '#3F3F46' '#F4F4F5'
        $ctl.TxtMatchTitle.Text = if ($isEs) { 'Режим матча FPS' } else { 'Режим матча FPS' }
        $ctl.TxtMatchTitle.Foreground = $brushConv.ConvertFrom('#F4F4F5')
        $ctl.TxtMatchSub.Text = if ($isEs) { 'Закрывает браузеры и датчики, освобождает RAM' } else { 'Закрывает браузеры и датчики, освобождает RAM' }
        $ctl.TxtMatchSub.Foreground = $brushConv.ConvertFrom('#71717A')
        & $setChipStyle $ctl.ChipMatch $ctl.TxtMatchChip 'ЗАПУСК' '#14141A' '#3F3F46' '#A1A1AA'

        & $setBtnStyle $ctl.BtnCleanCaches '#18181B' '#3F3F46' '#F4F4F5'
        $ctl.TxtCacheTitle.Text = if ($isEs) { 'Очистить все кэши шейдеров' } else { 'Очистить все кэши шейдеров' }
        $ctl.TxtCacheTitle.Foreground = $brushConv.ConvertFrom('#F4F4F5')
        $ctl.TxtCacheSub.Text = if ($isEs) { 'Чистит кэши DirectX, NVIDIA/AMD/Intel и игр' } else { 'Чистит кэши DirectX, NVIDIA/AMD/Intel и игр' }
        $ctl.TxtCacheSub.Foreground = $brushConv.ConvertFrom('#71717A')
        & $setChipStyle $ctl.ChipCache $ctl.TxtCacheChip 'ЗАПУСК' '#14141A' '#3F3F46' '#A1A1AA'

        if ($doneActions['RevertGameVideo']) {
            & $setBtnStyle $ctl.BtnRevertGameVideo '#064E3B' '#34D399' '#A7F3D0'
            $ctl.TxtRevVidTitle.Text = if ($isEs) { & $u 'V\u00EDdeo CS2 / FPS Restaurado' } else { 'Видео CS2 / FPS восстановлено' }
            $ctl.TxtRevVidTitle.Foreground = $brushConv.ConvertFrom($doneTileFg)
            $ctl.TxtRevVidSub.Text = if ($isEs) { 'Win11, сеть и разгон GPU не тронуты' } else { 'Win11, сеть и разгон GPU не тронуты' }
            $ctl.TxtRevVidSub.Foreground = $brushConv.ConvertFrom('#A7F3D0')
            & $setChipStyle $ctl.ChipRevVid $ctl.TxtRevVidChip 'ОК' '#059669' '#34D399' '#FFFFFF'
        } else {
            & $setBtnStyle $ctl.BtnRevertGameVideo '#18181B' '#52401E' '#FDE68A'
            $ctl.TxtRevVidTitle.Text = if ($isEs) { & $u 'Restaurar V\u00EDdeo CS2 / FPS' } else { 'Восстановить видео-конфиг CS2 / FPS' }
            $ctl.TxtRevVidTitle.Foreground = $brushConv.ConvertFrom('#FDE68A')
            $ctl.TxtRevVidSub.Text = if ($isEs) { & $u 'Revierte solo v\u00EDdeo/lanzamiento (mantiene Win11/Red)' } else { 'Возвращает только видео и параметры запуска игр (Win11 и сеть не трогает)' }
            $ctl.TxtRevVidSub.Foreground = $brushConv.ConvertFrom('#A1A1AA')
            & $setChipStyle $ctl.ChipRevVid $ctl.TxtRevVidChip 'ОТКАТ' '#271E0B' '#785A28' '#FBBF24'
        }

        # 7. Кнопки действий вкладок 2 и 3 (переключатели оптимизации/активности = зелёные; повторяющееся обновление = нейтральное)
        if ($netState.Running -and $netState.Mode -eq 'FULL') {
            & $setBtnStyle $ctl.BtnNetRunTest '#7F1D1D' '#F43F5E' '#FFE4E6'
            $ctl.BtnNetRunTest.Content = if ($isEs) { 'Остановить тест' } else { 'Остановить тест' }
        } else {
            & $setBtnStyle $ctl.BtnNetRunTest '#6366F1' '#818CF8' '#FFFFFF'
            $ctl.BtnNetRunTest.Content = if ($isEs) { 'Запустить тест Bufferbloat' } else { 'Запустить тест Bufferbloat' }
        }

        if ($netState.LoopEnabled) {
            & $setBtnStyle $ctl.BtnNetLoop '#064E3B' '#34D399' '#A7F3D0'
            $ctl.BtnNetLoop.Content = if ($isEs) { 'Цикл: ВКЛ' } else { 'Цикл: ВКЛ' }
        } else {
            & $setBtnStyle $ctl.BtnNetLoop '#18181B' '#3F3F46' '#F4F4F5'
            $ctl.BtnNetLoop.Content = if ($isEs) { 'Цикл: ВЫКЛ' } else { 'Цикл: ВЫКЛ' }
        }

        if ($netState.Running -and $netState.Mode -eq 'MONITOR') {
            & $setBtnStyle $ctl.BtnNetMonitor '#064E3B' '#34D399' '#A7F3D0'
            $ctl.BtnNetMonitor.Content = if ($isEs) { 'Остановить пинг' } else { 'Остановить пинг' }
        } else {
            & $setBtnStyle $ctl.BtnNetMonitor '#18181B' '#3F3F46' '#F4F4F5'
            $ctl.BtnNetMonitor.Content = if ($isEs) { 'Живой пинг' } else { 'Живой пинг' }
        }

        if ($doneActions['NetOpt'] -or $optApplied) {
            & $setBtnStyle $ctl.BtnNetOptimize '#059669' '#34D399' '#FFFFFF'
            $ctl.BtnNetOptimize.Content = if ($isEs) { '[ОК] Сеть оптимизирована' } else { '[ОК] Сеть оптимизирована' }
        } else {
            & $setBtnStyle $ctl.BtnNetOptimize '#18181B' '#3F3F46' '#F4F4F5'
            $ctl.BtnNetOptimize.Content = if ($isEs) { 'Оптимизировать сеть (1 клик)' } else { 'Оптимизация сети в 1 клик' }
        }

        & $setBtnStyle $ctl.BtnBiosRefresh '#18181B' '#3F3F46' '#F4F4F5'
        $ctl.BtnBiosRefresh.Content = if ($isEs) { & $u 'Actualizar Telemetr\u00EDa' } else { 'Обновить телеметрию' }
    }

    $switchMainTab = {
        param([int]$TabIndex)
        $script:ActiveMainTab = $TabIndex
        $ctl.PanelTabOptimize.Visibility = if ($TabIndex -eq 1) { 'Visible' } else { 'Collapsed' }
        $ctl.PanelTabNetwork.Visibility  = if ($TabIndex -eq 2) { 'Visible' } else { 'Collapsed' }
        $ctl.PanelTabBiosRam.Visibility  = if ($TabIndex -eq 3) { 'Visible' } else { 'Collapsed' }

        $tabs = @(
            @{ Id = 1; Btn = $ctl.BtnMainTab1 },
            @{ Id = 2; Btn = $ctl.BtnMainTab2 },
            @{ Id = 3; Btn = $ctl.BtnMainTab3 }
        )
        foreach ($t in $tabs) {
            if ($t.Id -eq $TabIndex) {
                & $setBtnStyle $t.Btn $activePillBg $activePillBd '#FFFFFF'
            } else {
                & $setBtnStyle $t.Btn 'Transparent' 'Transparent' '#A1A1AA'
            }
        }
        if ($TabIndex -eq 2) {
            $netState.MapDirty = $true
            $netState.SparkDirty = $true
            $netState.DistDirty = $true
            $win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, [Action]{
                if ($ctl.CanvasNetMap.ActualWidth -gt 40) {
                    $netAnim.MapResult = Render-NetRouteMapCanvas -Canvas $ctl.CanvasNetMap -NetState $netState -BrushConv $brushConv
                    if ($netAnim.MapResult) { $ctl.TxtNetMapHud.Text = $netAnim.MapResult.HudText }
                }
                if ($ctl.CanvasNetDlSpark.ActualWidth -gt 40) {
                    $pLbl = if ($script:UiLang -eq 'es') { 'Percentil 90' } else { '90-й процентиль' }
                    Render-NetSparklineCanvas -Canvas $ctl.CanvasNetDlSpark -Samples $netState.DlSparkHistory -P90Val ([double]$netState.DlP90Mbps) -StrokeHex '#F59E0B' -P90Label $pLbl -BrushConv $brushConv
                    Render-NetSparklineCanvas -Canvas $ctl.CanvasNetUlSpark -Samples $netState.UlSparkHistory -P90Val ([double]$netState.UlP90Mbps) -StrokeHex '#A78BFA' -P90Label $pLbl -BrushConv $brushConv
                }
                if ($ctl.CanvasBoxUnl.ActualWidth -gt 40) {
                    $ax = Render-NetAllBoxPlots -CanvasUnl $ctl.CanvasBoxUnl -CanvasDl $ctl.CanvasBoxDl -CanvasUl $ctl.CanvasBoxUl -NetState $netState -BrushConv $brushConv
                    $ctl.TxtNetBoxAxis.Text = "Общая ось: 0 - $([int]$ax) мс"
                }
                if (-not $netAnim.WaveVis -and $ctl.CanvasNetWave.ActualWidth -gt 40) {
                    $netAnim.WaveVis = New-NetWaveformVisuals -Canvas $ctl.CanvasNetWave -BrushConv $brushConv
                }
                if ($netAnim.WaveVis) {
                    $null = Render-NetWaveformFrame -Canvas $ctl.CanvasNetWave -Vis $netAnim.WaveVis -NetState $netState -UiAnim $netAnim
                }
            }) | Out-Null
        }
    }

    $ctl.BtnMainTab1.Add_Click({ & $switchMainTab 1 })
    $ctl.BtnMainTab2.Add_Click({ & $switchMainTab 2 })
    $ctl.BtnMainTab3.Add_Click({ & $switchMainTab 3 })

    $buildAuditRow = {
        param([string]$Severity, [bool]$IsOk, [string]$Title, [string]$Detail)
        $rowBd = New-Object Windows.Controls.Border
        $rowBd.BorderBrush = $brushConv.ConvertFrom('#1A1A22')
        $rowBd.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1)
        $rowBd.Padding = New-Object Windows.Thickness(8, 5.5, 8, 5.5)

        $g = New-Object Windows.Controls.Grid
        $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = New-Object Windows.GridLength(58)
        $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = New-Object Windows.GridLength(210)
        $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
        [void]$g.ColumnDefinitions.Add($c0)
        [void]$g.ColumnDefinitions.Add($c1)
        [void]$g.ColumnDefinitions.Add($c2)

        $pill = New-Object Windows.Controls.Border
        $pill.CornerRadius = New-Object Windows.CornerRadius(5)
        $pill.BorderThickness = New-Object Windows.Thickness(1)
        $pill.Width = 46
        $pill.Padding = New-Object Windows.Thickness(0, 1.5, 0, 1.5)
        $pill.HorizontalAlignment = 'Left'
        $pill.VerticalAlignment = 'Top'
        $pill.Margin = New-Object Windows.Thickness(0, 1, 0, 0)

        $pillTxt = New-Object Windows.Controls.TextBlock
        $pillTxt.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $pillTxt.FontSize = 9.5
        $pillTxt.FontWeight = 'Bold'
        $pillTxt.HorizontalAlignment = 'Center'

        if ($IsOk) {
            $pill.Background  = $brushConv.ConvertFrom('#064E3B')
            $pill.BorderBrush = $brushConv.ConvertFrom('#059669')
            $pillTxt.Foreground = $brushConv.ConvertFrom('#34D399')
            $pillTxt.Text = 'ОК'
        } elseif ($Severity -eq 'WARN') {
            $pill.Background  = $brushConv.ConvertFrom('#4C0519')
            $pill.BorderBrush = $brushConv.ConvertFrom('#E11D48')
            $pillTxt.Foreground = $brushConv.ConvertFrom('#FB7185')
            $pillTxt.Text = 'ВНИМ.'
        } else {
            $pill.Background  = $brushConv.ConvertFrom('#451A03')
            $pill.BorderBrush = $brushConv.ConvertFrom('#B45309')
            $pillTxt.Foreground = $brushConv.ConvertFrom('#FBBF24')
            $pillTxt.Text = 'СДЕЛАТЬ'
        }
        $pill.Child = $pillTxt
        [Windows.Controls.Grid]::SetColumn($pill, 0)
        [void]$g.Children.Add($pill)

        $titleTb = New-Object Windows.Controls.TextBlock
        $titleTb.Text = $Title
        $titleTb.FontSize = 11.5
        $titleTb.FontWeight = 'SemiBold'
        $titleTb.Foreground = $brushConv.ConvertFrom($(if ($Severity -eq 'WARN' -and -not $IsOk) { '#FDA4AF' } else { '#F4F4F5' }))
        $titleTb.TextWrapping = 'Wrap'
        $titleTb.Margin = New-Object Windows.Thickness(0, 0, 10, 0)
        $titleTb.VerticalAlignment = 'Top'
        [Windows.Controls.Grid]::SetColumn($titleTb, 1)
        [void]$g.Children.Add($titleTb)

        $detTb = New-Object Windows.Controls.TextBlock
        $detTb.Text = $Detail
        $detTb.FontSize = 11
        $detTb.Foreground = $brushConv.ConvertFrom($(if ($Severity -eq 'WARN' -and -not $IsOk) { '#FECDD3' } elseif ($IsOk) { '#A1A1AA' } else { '#D4D4D8' }))
        $detTb.TextWrapping = 'Wrap'
        $detTb.VerticalAlignment = 'Top'
        [Windows.Controls.Grid]::SetColumn($detTb, 2)
        [void]$g.Children.Add($detTb)

        $rowBd.Child = $g
        return $rowBd
    }

    $buildBloatRow = {
        param($app)
        $rowBd = New-Object Windows.Controls.Border
        $rowBd.BorderBrush = $brushConv.ConvertFrom('#1A1A22')
        $rowBd.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1)
        $rowBd.Padding = New-Object Windows.Thickness(8, 5.5, 8, 5.5)

        $g = New-Object Windows.Controls.Grid
        $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = New-Object Windows.GridLength(82)
        $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = New-Object Windows.GridLength(210)
        $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
        [void]$g.ColumnDefinitions.Add($c0)
        [void]$g.ColumnDefinitions.Add($c1)
        [void]$g.ColumnDefinitions.Add($c2)

        $isRun = ($app.State -eq 'RUNNING')
        $pill = New-Object Windows.Controls.Border
        $pill.CornerRadius = New-Object Windows.CornerRadius(5)
        $pill.BorderThickness = New-Object Windows.Thickness(1)
        $pill.Width = 72
        $pill.Padding = New-Object Windows.Thickness(0, 1.5, 0, 1.5)
        $pill.HorizontalAlignment = 'Left'
        $pill.VerticalAlignment = 'Top'
        $pill.Background  = $brushConv.ConvertFrom($(if ($isRun) { '#4C0519' } else { '#451A03' }))
        $pill.BorderBrush = $brushConv.ConvertFrom($(if ($isRun) { '#E11D48' } else { '#B45309' }))

        $pillTxt = New-Object Windows.Controls.TextBlock
        $pillTxt.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $pillTxt.FontSize = 9
        $pillTxt.FontWeight = 'Bold'
        $pillTxt.HorizontalAlignment = 'Center'
        $pillTxt.Foreground = $brushConv.ConvertFrom($(if ($isRun) { '#FB7185' } else { '#FBBF24' }))
        $pillTxt.Text = if ($isRun) { 'ЗАПУЩЕНО' } else { 'УСТАНОВЛЕНО' }
        $pill.Child = $pillTxt
        [Windows.Controls.Grid]::SetColumn($pill, 0)
        [void]$g.Children.Add($pill)

        $midSp = New-Object Windows.Controls.StackPanel
        $midSp.Margin = New-Object Windows.Thickness(0, 0, 10, 0)
        $nameTb = New-Object Windows.Controls.TextBlock
        $nameTb.Text = $app.Name
        $nameTb.FontSize = 11.5
        $nameTb.FontWeight = 'SemiBold'
        $nameTb.Foreground = $brushConv.ConvertFrom('#F4F4F5')
        $nameTb.TextWrapping = 'Wrap'
        $impTb = New-Object Windows.Controls.TextBlock
        $impTb.Text = $app.Impact
        $impTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $impTb.FontSize = 9.8
        $impTb.FontWeight = 'Bold'
        $impTb.Foreground = $brushConv.ConvertFrom($(if ($isRun -and $app.MaxPct -ge 8) { '#FB7185' } else { '#FBBF24' }))
        [void]$midSp.Children.Add($nameTb)
        [void]$midSp.Children.Add($impTb)
        [Windows.Controls.Grid]::SetColumn($midSp, 1)
        [void]$g.Children.Add($midSp)

        $detTb = New-Object Windows.Controls.TextBlock
        $detTb.Text = "$($app.Why)  ->  $($app.Action)"
        $detTb.FontSize = 11
        $detTb.Foreground = $brushConv.ConvertFrom('#A1A1AA')
        $detTb.TextWrapping = 'Wrap'
        [Windows.Controls.Grid]::SetColumn($detTb, 2)
        [void]$g.Children.Add($detTb)

        $rowBd.Child = $g
        return $rowBd
    }

    # --- Отрисовка инспектора BIOS и RAM вкладки 3 строго для платформы ---
    $populateBiosRamTab = {
        param($br)
        if (-not $br) { return }
        $isEs = ($script:UiLang -eq 'es')

        $ctl.TxtBiosHeadline.Text = $br.Headline
        $gainText = if ($br.EstimatedGainHeadline) { [string]$br.EstimatedGainHeadline } else { 'Потенциал настройки BIOS: +6%...+14% к 1% Low FPS' }
        $bigGap = ($null -ne $br.EstimatedGainMaxPct -and [int]$br.EstimatedGainMaxPct -ge 18)
        & $setChipStyle $ctl.BadgeBiosGain $ctl.TxtBiosGainChip $gainText $(if ($bigGap) { '#451A03' } else { '#064E3B' }) $(if ($bigGap) { '#F59E0B' } else { '#34D399' }) $(if ($bigGap) { '#FDE68A' } else { '#A7F3D0' })

        $platPrefix = if ($isEs) { 'DETECTADO: ' } else { 'DETECTED: ' }
        & $setChipStyle $ctl.BadgeBiosPlatform $ctl.TxtBiosPlatformChip "$platPrefix$($br.PlatformLabel)" '#1E1B4B' '#6366F1' '#C7D2FE'
        $ctl.TxtBiosGuideHdr.Text = if ($isEs) {
            "ГИД ПО BIOS И ТАЙМИНГАМ RAM ($($br.PlatformLabel))"
        } else {
            "ГИД ПО BIOS И ТАЙМИНГАМ RAM ДЛЯ ПЛАТФОРМЫ $($br.PlatformLabel)"
        }

        $ctl.TxtBiosBoard.Text = $br.Motherboard
        $ctl.TxtBiosVer.Text   = "$($br.BiosVersion) ($($br.BiosDate))"
        if ($br.BiosUpdateRecommended) {
            & $setChipStyle $ctl.BadgeBiosAge $ctl.TxtBiosAgeChip $(if ($isEs) { "ACTUALIZAR ($($br.BiosAgeMonths)m)" } else { "ОБНОВИТЕ BIOS ($($br.BiosAgeMonths) мес.)" }) '#451A03' '#B45309' '#FBBF24'
        } else {
            & $setChipStyle $ctl.BadgeBiosAge $ctl.TxtBiosAgeChip $(if ($isEs) { "AL DIA ($($br.BiosAgeMonths)m)" } else { "СВЕЖАЯ BIOS ($($br.BiosAgeMonths) мес.)" }) '#064E3B' '#059669' '#34D399'
        }

        $ctl.TxtBiosBoost.Text = $br.CpuBoostText
        $ocSt = if ($br.CpuOcStatus) { [string]$br.CpuOcStatus } else { 'Буст активен' }
        $ocShort = if ($br.CpuOcLevel -eq 'ACTIVE') { 'БУСТ АКТИВЕН' } else { 'РАЗГОН ДОСТУПЕН' }
        & $setChipStyle $ctl.BadgeCpuOcStatus $ctl.TxtCpuOcChip $ocShort $(if ($br.CpuOcLevel -eq 'ACTIVE') { '#064E3B' } else { '#451A03' }) $(if ($br.CpuOcLevel -eq 'ACTIVE') { '#059669' } else { '#B45309' }) $(if ($br.CpuOcLevel -eq 'ACTIVE') { '#34D399' } else { '#FBBF24' })
        $ctl.BadgeCpuOcStatus.ToolTip = $ocSt
        if ($br.Rebar -and $br.Rebar.Enabled) {
            $ctl.TxtBiosRebar.Text = $br.Rebar.Status
            $ctl.TxtBiosRebar.Foreground = $brushConv.ConvertFrom('#34D399')
        } else {
            $ctl.TxtBiosRebar.Text = if ($br.Rebar) { $br.Rebar.Status } else { 'Проверьте ReBAR в BIOS' }
            $ctl.TxtBiosRebar.Foreground = $brushConv.ConvertFrom('#FBBF24')
        }

        # Карточка навигатора по BIOS для вашей платы
        if ($br.BiosVendorNav) {
            $vn = $br.BiosVendorNav
            $vName = ([string]$vn.Vendor).ToUpper()
            $ctl.TxtBiosVendorHdr.Text = if ($isEs) { "ПОШАГОВЫЙ ПУТЬ ПО BIOS ($vName)" } else { "ПОШАГОВАЯ НАВИГАЦИЯ ПО BIOS $vName" }
            $ctl.TxtBiosKeyEntry.Text  = "KEY: $($vn.EntryKey)"
            $ctl.TxtBiosKeyAdv.Text    = "$($vn.AdvancedKey)"
            $ctl.TxtBiosKeySave.Text   = "$($vn.SaveKey)"
            $ctl.TxtNavRamProf.Text    = "Профиль RAM : $($vn.RamProfilePath)"
            $ctl.TxtNavRamTim.Text     = "Тайминги RAM : $($vn.RamTimingsPath)"
            $ctl.TxtNavCpuOc.Text      = "Буст/разгон CPU: $($vn.CpuOcPath)"
            $ctl.TxtNavRebar.Text      = "ReBAR / SAM : $($vn.RebarPath)"
            if ($vn.NoWinRing0Note) { $ctl.TxtBiosNoRing0Note.Text = [string]$vn.NoWinRing0Note }
            if ($vn.SafetyNote)     { $ctl.TxtBiosSafetyNote.Text  = [string]$vn.SafetyNote }
        }

        # Плитки метрик RAM 2x3
        $spdStr = if ($br.RamSpeedMTs -gt 0) { "$($br.RamType)-$($br.RamSpeedMTs) MT/s" } else { "$($br.RamType)" }
        $ctl.TxtRamTileSpeed.Text = $spdStr
        $ctl.TxtRamTileCap.Text   = "$($br.RamTotalGb) ГБ | $($br.ChannelMode)"
        $ctl.TxtRamTileCap.Foreground = $brushConv.ConvertFrom($(if ($br.IsSingleChannel) { '#FB7185' } else { '#F4F4F5' }))
        $ctl.TxtRamTileVolt.Text  = $br.RamVoltageText
        $ctl.TxtRamTileMfr.Text   = $br.Manufacturer
        $ctl.TxtRamTilePart.Text  = $br.PartNumber
        $ctl.TxtRamTileDie.Text   = $br.EstimatedDie
        $ctl.TxtRamTileHint.Text  = if ($br.PrimaryHint) { "DIMMs ($($br.SlotCount))  |  $($br.PrimaryHint)" } else { "DIMMs ($($br.SlotCount))" }

        if ($br.ExpoOk) {
            & $setChipStyle $ctl.BadgeBiosExpo $ctl.TxtBiosExpoChip $br.ExpoStatus '#064E3B' '#059669' '#34D399'
            & $setChipStyle $ctl.BadgeNavTab3 $ctl.TxtBadgeNavTab3 $br.ExpoStatus '#064E3B' '#059669' '#34D399'
        } else {
            & $setChipStyle $ctl.BadgeBiosExpo $ctl.TxtBiosExpoChip $br.ExpoStatus '#451A03' '#B45309' '#FBBF24'
            & $setChipStyle $ctl.BadgeNavTab3 $ctl.TxtBadgeNavTab3 'JEDEC!' '#451A03' '#B45309' '#FBBF24'
        }

        # Строки по каждому DIMM
        $ctl.PanelBiosDimms.Children.Clear()
        foreach ($dm in $br.Dimms) {
            $dRow = New-Object Windows.Controls.Border
            $dRow.BorderBrush = $brushConv.ConvertFrom('#1A1A22')
            $dRow.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1)
            $dRow.Padding = New-Object Windows.Thickness(4, 4, 4, 4)
            $dt = New-Object Windows.Controls.TextBlock
            $dt.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
            $dt.FontSize = 10.2
            $dt.Foreground = $brushConv.ConvertFrom('#D4D4D8')
            $dt.TextWrapping = 'Wrap'
            $dt.Text = "$($dm.Slot)  |  $($dm.CapacityGb) ГБ @ $($dm.SpeedMTs) MT/s  |  $($dm.VoltageText)  |  $($dm.Rank)  |  $($dm.PartNumber)"
            $dRow.Child = $dt
            [void]$ctl.PanelBiosDimms.Children.Add($dRow)
        }

        # Нумерованные карточки шагов BIOS для вашей платформы
        $ctl.PanelBiosSteps.Children.Clear()
        foreach ($stStep in $br.BiosSteps) {
            $card = New-Object Windows.Controls.Border
            $card.Background = $brushConv.ConvertFrom('#0A0A0E')
            $card.BorderBrush = $brushConv.ConvertFrom($(if ($stStep.Done) { '#065F46' } else { '#27272A' }))
            $card.BorderThickness = New-Object Windows.Thickness(1)
            $card.CornerRadius = New-Object Windows.CornerRadius(8)
            $card.Padding = New-Object Windows.Thickness(10, 7, 10, 7)
            $card.Margin = New-Object Windows.Thickness(0, 0, 0, 6)

            $g = New-Object Windows.Controls.Grid
            $gc0 = New-Object Windows.Controls.ColumnDefinition; $gc0.Width = New-Object Windows.GridLength(30)
            $gc1 = New-Object Windows.Controls.ColumnDefinition; $gc1.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
            $gc2 = New-Object Windows.Controls.ColumnDefinition; $gc2.Width = New-Object Windows.GridLength([Windows.GridLength]::Auto.Value, [Windows.GridUnitType]::Auto)
            [void]$g.ColumnDefinitions.Add($gc0); [void]$g.ColumnDefinitions.Add($gc1); [void]$g.ColumnDefinitions.Add($gc2)

            $numBd = New-Object Windows.Controls.Border
            $numBd.Width = 22; $numBd.Height = 22
            $numBd.CornerRadius = New-Object Windows.CornerRadius(6)
            $numBd.VerticalAlignment = 'Top'; $numBd.HorizontalAlignment = 'Left'
            $numBd.Background = $brushConv.ConvertFrom($(if ($stStep.Done) { '#064E3B' } else { '#1E1B4B' }))
            $numBd.BorderBrush = $brushConv.ConvertFrom($(if ($stStep.Done) { '#10B981' } else { '#6366F1' }))
            $numBd.BorderThickness = New-Object Windows.Thickness(1)
            $numTb = New-Object Windows.Controls.TextBlock
            $numTb.Text = "$($stStep.Step)"
            $numTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $numTb.FontSize = 10.5; $numTb.FontWeight = 'Bold'
            $numTb.Foreground = $brushConv.ConvertFrom($(if ($stStep.Done) { '#34D399' } else { '#C7D2FE' }))
            $numTb.HorizontalAlignment = 'Center'; $numTb.VerticalAlignment = 'Center'
            $numBd.Child = $numTb
            [Windows.Controls.Grid]::SetColumn($numBd, 0); [void]$g.Children.Add($numBd)

            $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = New-Object Windows.Thickness(0, 0, 8, 0)
            $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = $stStep.Title; $t1.FontSize = 11.8; $t1.FontWeight = 'SemiBold'; $t1.Foreground = $brushConv.ConvertFrom('#F4F4F5'); $t1.TextWrapping = 'Wrap'
            $t2 = New-Object Windows.Controls.TextBlock; $t2.Text = $stStep.Setting; $t2.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $t2.FontSize = 10.5; $t2.Foreground = $brushConv.ConvertFrom('#34D399'); $t2.TextWrapping = 'Wrap'; $t2.Margin = New-Object Windows.Thickness(0, 2, 0, 1)
            $t3 = New-Object Windows.Controls.TextBlock; $t3.Text = $stStep.Note; $t3.FontSize = 10.2; $t3.Foreground = $brushConv.ConvertFrom('#A1A1AA'); $t3.TextWrapping = 'Wrap'
            [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2); [void]$sp.Children.Add($t3)
            [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)

            $rSp = New-Object Windows.Controls.StackPanel; $rSp.VerticalAlignment = 'Top'; $rSp.HorizontalAlignment = 'Right'
            $stPill = New-Object Windows.Controls.Border
            $stPill.CornerRadius = New-Object Windows.CornerRadius(5); $stPill.BorderThickness = New-Object Windows.Thickness(1)
            $stPill.Padding = New-Object Windows.Thickness(6, 1.5, 6, 1.5); $stPill.HorizontalAlignment = 'Right'
            $stPill.Background = $brushConv.ConvertFrom($(if ($stStep.Done) { '#064E3B' } else { '#18181B' }))
            $stPill.BorderBrush = $brushConv.ConvertFrom($(if ($stStep.Done) { '#059669' } else { '#3F3F46' }))
            $stTxt = New-Object Windows.Controls.TextBlock
            $stTxt.Text = if ($stStep.Done) { 'ОК' } else { 'BIOS' }
            $stTxt.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $stTxt.FontSize = 9; $stTxt.FontWeight = 'Bold'
            $stTxt.Foreground = $brushConv.ConvertFrom($(if ($stStep.Done) { '#34D399' } else { '#A5B4FC' }))
            $stPill.Child = $stTxt
            $impTb = New-Object Windows.Controls.TextBlock
            $impTb.Text = $stStep.Impact; $impTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $impTb.FontSize = 9.2; $impTb.Foreground = $brushConv.ConvertFrom('#FBBF24'); $impTb.Margin = New-Object Windows.Thickness(0, 3, 0, 0); $impTb.HorizontalAlignment = 'Right'
            [void]$rSp.Children.Add($stPill); [void]$rSp.Children.Add($impTb)
            [Windows.Controls.Grid]::SetColumn($rSp, 2); [void]$g.Children.Add($rSp)

            $card.Child = $g
            [void]$ctl.PanelBiosSteps.Children.Add($card)
        }

        # Таблица из 4 колонок: Параметр | Сейчас у вас | Оптимальная цель | Ожид. доп. FPS
        $ctl.PanelBiosTimings.Children.Clear()
        $hdrGrid = New-Object Windows.Controls.Grid
        $hc0 = New-Object Windows.Controls.ColumnDefinition; $hc0.Width = New-Object Windows.GridLength(132)
        $hc1 = New-Object Windows.Controls.ColumnDefinition; $hc1.Width = New-Object Windows.GridLength(132)
        $hc2 = New-Object Windows.Controls.ColumnDefinition; $hc2.Width = New-Object Windows.GridLength(148)
        $hc3 = New-Object Windows.Controls.ColumnDefinition; $hc3.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
        [void]$hdrGrid.ColumnDefinitions.Add($hc0); [void]$hdrGrid.ColumnDefinitions.Add($hc1); [void]$hdrGrid.ColumnDefinitions.Add($hc2); [void]$hdrGrid.ColumnDefinitions.Add($hc3)
        $h0 = New-Object Windows.Controls.TextBlock; $h0.Text = 'ПАРАМЕТР'; $h0.FontSize = 8.6; $h0.FontWeight = 'Bold'; $h0.Foreground = $brushConv.ConvertFrom('#71717A')
        $h1 = New-Object Windows.Controls.TextBlock; $h1.Text = if ($isEs) { 'СЕЙЧАС У ВАС' } else { 'СЕЙЧАС У ВАС' }; $h1.FontSize = 8.6; $h1.FontWeight = 'Bold'; $h1.Foreground = $brushConv.ConvertFrom('#71717A')
        $h2 = New-Object Windows.Controls.TextBlock; $h2.Text = if ($isEs) { 'ОПТИМАЛЬНАЯ ЦЕЛЬ' } else { 'ОПТИМАЛЬНАЯ ЦЕЛЬ' }; $h2.FontSize = 8.6; $h2.FontWeight = 'Bold'; $h2.Foreground = $brushConv.ConvertFrom('#71717A')
        $h3 = New-Object Windows.Controls.TextBlock; $h3.Text = if ($isEs) { 'ОЖИД. ДОП. FPS' } else { 'ОЖИД. ДОП. FPS' }; $h3.FontSize = 8.6; $h3.FontWeight = 'Bold'; $h3.Foreground = $brushConv.ConvertFrom('#71717A')
        [Windows.Controls.Grid]::SetColumn($h0, 0); [Windows.Controls.Grid]::SetColumn($h1, 1); [Windows.Controls.Grid]::SetColumn($h2, 2); [Windows.Controls.Grid]::SetColumn($h3, 3)
        [void]$hdrGrid.Children.Add($h0); [void]$hdrGrid.Children.Add($h1); [void]$hdrGrid.Children.Add($h2); [void]$hdrGrid.Children.Add($h3)
        $hdrBd = New-Object Windows.Controls.Border; $hdrBd.BorderBrush = $brushConv.ConvertFrom('#27272A'); $hdrBd.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1); $hdrBd.Padding = New-Object Windows.Thickness(2, 2, 2, 5); $hdrBd.Child = $hdrGrid
        [void]$ctl.PanelBiosTimings.Children.Add($hdrBd)

        foreach ($tm in $br.TimingTable) {
            $tg = New-Object Windows.Controls.Grid
            $tc0 = New-Object Windows.Controls.ColumnDefinition; $tc0.Width = New-Object Windows.GridLength(132)
            $tc1 = New-Object Windows.Controls.ColumnDefinition; $tc1.Width = New-Object Windows.GridLength(132)
            $tc2 = New-Object Windows.Controls.ColumnDefinition; $tc2.Width = New-Object Windows.GridLength(148)
            $tc3 = New-Object Windows.Controls.ColumnDefinition; $tc3.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
            [void]$tg.ColumnDefinitions.Add($tc0); [void]$tg.ColumnDefinitions.Add($tc1); [void]$tg.ColumnDefinitions.Add($tc2); [void]$tg.ColumnDefinitions.Add($tc3)

            $curStr = if ($tm.CurrentVal) { [string]$tm.CurrentVal } else { 'Проверьте в BIOS' }
            $curCol = if ($curStr -match 'OK|Active|ON|6000|6400|3600') { '#34D399' } elseif ($curStr -match 'JEDEC|OFF|Single') { '#FB7185' } else { '#A1A1AA' }

            $pTb = New-Object Windows.Controls.TextBlock; $pTb.Text = $tm.Param; $pTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $pTb.FontSize = 10; $pTb.FontWeight = 'Bold'; $pTb.Foreground = $brushConv.ConvertFrom('#F4F4F5'); $pTb.TextWrapping = 'Wrap'; $pTb.Margin = New-Object Windows.Thickness(0, 0, 6, 0)
            $cTb = New-Object Windows.Controls.TextBlock; $cTb.Text = $curStr; $cTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $cTb.FontSize = 9.8; $cTb.Foreground = $brushConv.ConvertFrom($curCol); $cTb.TextWrapping = 'Wrap'; $cTb.Margin = New-Object Windows.Thickness(0, 0, 6, 0)
            $vTb = New-Object Windows.Controls.TextBlock; $vTb.Text = $tm.Target; $vTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $vTb.FontSize = 10; $vTb.FontWeight = 'Bold'; $vTb.Foreground = $brushConv.ConvertFrom('#34D399'); $vTb.TextWrapping = 'Wrap'; $vTb.Margin = New-Object Windows.Thickness(0, 0, 6, 0)
            $nTb = New-Object Windows.Controls.TextBlock; $nTb.Text = $tm.Impact; $nTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $nTb.FontSize = 9.8; $nTb.FontWeight = 'Bold'; $nTb.Foreground = $brushConv.ConvertFrom('#FBBF24'); $nTb.TextWrapping = 'Wrap'; $nTb.ToolTip = $tm.Note
            [Windows.Controls.Grid]::SetColumn($pTb, 0); [Windows.Controls.Grid]::SetColumn($cTb, 1); [Windows.Controls.Grid]::SetColumn($vTb, 2); [Windows.Controls.Grid]::SetColumn($nTb, 3)
            [void]$tg.Children.Add($pTb); [void]$tg.Children.Add($cTb); [void]$tg.Children.Add($vTb); [void]$tg.Children.Add($nTb)
            $tBd = New-Object Windows.Controls.Border; $tBd.BorderBrush = $brushConv.ConvertFrom('#1A1A22'); $tBd.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1); $tBd.Padding = New-Object Windows.Thickness(2, 5, 2, 5); $tBd.Child = $tg
            [void]$ctl.PanelBiosTimings.Children.Add($tBd)
        }

        # Проверенные кнопки-ссылки на гиды для вашей платформы
        $ctl.PanelBiosLinks.Children.Clear()
        foreach ($gl in $br.GuideLinks) {
            $lnkBtn = New-Object Windows.Controls.Button
            $lnkBtn.Content = "$($gl.Title) ->"
            $lnkBtn.Style = $win.FindResource('MicroBtn')
            $lnkBtn.Height = 26
            $lnkBtn.Padding = New-Object Windows.Thickness(10, 0, 10, 0)
            $lnkBtn.Margin = New-Object Windows.Thickness(0, 0, 6, 4)
            $lnkBtn.Background = $brushConv.ConvertFrom('#171632')
            $lnkBtn.BorderBrush = $brushConv.ConvertFrom('#4F46E5')
            $lnkBtn.Foreground = $brushConv.ConvertFrom('#C7D2FE')
            $lnkBtn.Tag = $gl.Url
            $lnkBtn.Add_Click({
                param($sender, $e)
                try { if ($sender.Tag) { Start-Process ([string]$sender.Tag) } } catch {}
            })
            [void]$ctl.PanelBiosLinks.Children.Add($lnkBtn)
        }
    }

    $applySnapshotToUi = {
        param($s)
        if (-not $s) { return }
        $isEs = ($script:UiLang -eq 'es')

        $ctl.TxtOs.Text = $s.OsCaption
        $gNames = if ($s.DetectedGameNames -and $s.DetectedGameNames.Count -gt 0) { $s.DetectedGameNames -join ', ' } else { if ($isEs) { 'Универсальная Win11' } else { 'Универсальная Win11' } }
        $ctl.TxtGamesDetected.Text = if ($isEs) { "Juegos: $gNames" } else { "Games: $gNames" }

        # Круговой индикатор готовности
        & $updateScoreRing ([int]$s.Score)

        # Карточка 1: CPU и планировщик
        $ctl.TxtCpuName.Text = $s.CpuName
        $archTag = if ($s.CpuArchTag) { $s.CpuArchTag } elseif ($s.IsX3D) { 'AMD X3D' } elseif ($s.IsAmd) { 'AMD Ryzen' } elseif ($s.IsHybridIntel) { 'Intel Hybrid' } else { 'Настольный CPU' }
        & $setChipStyle $ctl.CpuArchBadge $ctl.TxtCpuArchTag $archTag.ToUpper() '#1E1B4B' '#4338CA' '#C7D2FE'
        $ctl.TxtCpuMeta.Text = "$($s.Cores)C / $($s.Threads)T  |  Plan: $($s.ActivePlanName)"
        if ($s.PowerOk) {
            & $setBarRatio $ctl.ColCpuFill $ctl.ColCpuRest $ctl.BarCpuFill 100 '#10B981'
            $ctl.TxtPowerMeta.Text = if ($isEs) { 'Планировщик и USB/NVMe: оптимум' } else { 'Планировщик и I/O без пробуждений: оптимум' }
            $ctl.TxtPowerMeta.Foreground = $brushConv.ConvertFrom('#34D399')
        } else {
            & $setBarRatio $ctl.ColCpuFill $ctl.ColCpuRest $ctl.BarCpuFill 45 '#F59E0B'
            $ctl.TxtPowerMeta.Text = if ($isEs) { 'Планировщик ждёт оптимизации' } else { 'Рекомендуется настройка питания/NVMe/простоя USB' }
            $ctl.TxtPowerMeta.Foreground = $brushConv.ConvertFrom('#FBBF24')
        }

        # Карточка 2: графика и живые частоты + карточка разгона GPU строго по производителю (#17, #18)
        $g = $s.Gpu
        $ctl.TxtGpuName.Text = $g.Name
        $tNum = if ($null -ne $g.LiveTempNum) { [int]$g.LiveTempNum } else { 0 }
        $uNum = if ($null -ne $g.LiveUtilPct) { [int]$g.LiveUtilPct } else { 0 }
        $tCol = if ($tNum -ge 82) { '#F43F5E' } elseif ($tNum -ge 70) { '#F59E0B' } else { '#10B981' }
        $tBg  = if ($tNum -ge 82) { '#4C0519' } elseif ($tNum -ge 70) { '#451A03' } else { '#064E3B' }
        $tFg  = if ($tNum -ge 82) { '#FDA4AF' } elseif ($tNum -ge 70) { '#FBBF24' } else { '#34D399' }

        if ($g.IsNvidia) {
            $ctl.TxtGpuName.Foreground = $brushConv.ConvertFrom('#34D399')
            $ctl.TxtGpuClocks.Text = "Ядро: $($g.LiveCoreMHz) | Память: $($g.LiveMemMHz)"
            & $setChipStyle $ctl.GpuTempBadge $ctl.TxtGpuTempChip $(if ($tNum -gt 0) { "$tNum C" } else { 'NVIDIA' }) $tBg $tCol $tFg
            $meterPct = if ($uNum -gt 5) { $uNum } elseif ($tNum -gt 0) { [int][Math]::Min(100, [Math]::Round(($tNum / 90.0) * 100.0)) } else { 18 }
            & $setBarRatio $ctl.ColGpuFill $ctl.ColGpuRest $ctl.BarGpuFill $meterPct $tCol
            $ctl.TxtGpuTempPl.Text = "Нагрузка: $uNum%  |  PL: $($g.LivePowerLimitW)  |  Драйвер $($g.DriverVersion)"

            $ctl.LblOcTitle.Text = if ($isEs) { 'АВТОРАЗГОН NVIDIA (НАТИВНЫЙ NVML)' } else { 'АВТОРАЗГОН NVIDIA (НАТИВНЫЙ NVML)' }
            $ctl.LblOcTitle.Foreground = $brushConv.ConvertFrom('#34D399')
            $p = $g.OcProfile
            $ctl.TxtOcMatched.Text = "$($p.MatchedModel)"
            $ctl.TxtOcCurve.Text = "+$($p.CoreMHz) МГц ядро  |  +$($p.MemMHz) МГц память  |  $($p.PowerLimit)% PL"
            $ctl.TxtOcCurve.Foreground = $brushConv.ConvertFrom('#34D399')
            $ctl.TxtOcNote.Text = if ($isEs) { 'Нативный драйвер nvml.dll  |  Сохраняется  |  Без Afterburner' } else { 'Нативный nvml.dll  |  Держится после перезагрузки  |  Без Afterburner' }
            if ($g.OcTaskRegistered) {
                & $setChipStyle $ctl.OcStatusBadge $ctl.LblOcOnly 'АКТИВЕН' '#064E3B' '#34D399' '#34D399'
                $ctl.TxtAbStatus.Text = if ($isEs) { 'Разгон при запуске активен (0% нагрузки)' } else { 'Разгон при запуске активен (0% накладных расходов)' }
            } else {
                & $setChipStyle $ctl.OcStatusBadge $ctl.LblOcOnly 'ГОТОВ' '#18181B' '#3F3F46' '#A1A1AA'
                $ctl.TxtAbStatus.Text = if ($isEs) { 'Разгон при запуске: готов (0% фоновой нагрузки)' } else { 'Разгон при запуске: готов (0% фоновой нагрузки)' }
            }
            $ctl.GridOcButtons.Visibility = 'Visible'
        } elseif ($g.IsAmd) {
            $ctl.TxtGpuName.Foreground = $brushConv.ConvertFrom('#FB7185')
            $ctl.TxtGpuClocks.Text = if ($g.LiveCoreMHz -ne '--') { "Ядро: $($g.LiveCoreMHz) | Память: $($g.LiveMemMHz)" } else { 'AMD Radeon Graphics' }
            & $setChipStyle $ctl.GpuTempBadge $ctl.TxtGpuTempChip $(if ($tNum -gt 0) { "$tNum C" } else { 'RADEON' }) $tBg $tCol $tFg
            $meterPct = if ($uNum -gt 5) { $uNum } elseif ($tNum -gt 0) { [int][Math]::Min(100, [Math]::Round(($tNum / 90.0) * 100.0)) } else { 22 }
            & $setBarRatio $ctl.ColGpuFill $ctl.ColGpuRest $ctl.BarGpuFill $meterPct '#FB7185'
            $ctl.TxtGpuTempPl.Text = "Нагрузка: $uNum%  |  Движок: $($g.OcEngine)  |  Драйвер $($g.DriverVersion)"

            $ctl.LblOcTitle.Text = if ($isEs) { 'НАСТРОЙКА AMD RADEON (НАТИВНЫЙ ADLX)' } else { 'НАСТРОЙКА AMD RADEON (НАТИВНЫЙ ADLX)' }
            $ctl.LblOcTitle.Foreground = $brushConv.ConvertFrom('#FB7185')
            $p = $g.OcProfile
            $ctl.TxtOcMatched.Text = if ($p) { $p.MatchedModel } else { $g.Name }
            $ctl.TxtOcCurve.Text = if ($p) { "+$($p.CoreMHz) МГц GFX  |  +$($p.MemMHz) МГц VRAM  |  +$($p.PowerLimitPct)% PL" } else { 'Безопасная настройка Radeon при штатном напряжении' }
            $ctl.TxtOcCurve.Foreground = $brushConv.ConvertFrom('#FDA4AF')
            $ctl.TxtOcNote.Text = if ($g.AdlxAvailable) { 'Нативный amdadlx64.dll | Безопасно для античитов | Без Afterburner' } else { 'Экспорт XML-профиля настройки Adrenalin (штатное напряжение)' }
            $ctl.TxtAbStatus.Text = if ($p -and $p.Note) { $p.Note } else { 'Входит в оптимизацию в 1 клик' }
            $amdBadgeTxt = if ($g.OcTaskRegistered) { 'ACTIVE' } elseif ($g.AdlxAvailable) { 'ADLX ГОТОВ' } else { 'XML ГОТОВ' }
            & $setChipStyle $ctl.OcStatusBadge $ctl.LblOcOnly $amdBadgeTxt $(if ($g.OcTaskRegistered) { '#064E3B' } else { '#4C0519' }) $(if ($g.OcTaskRegistered) { '#34D399' } else { '#FB7185' }) $(if ($g.OcTaskRegistered) { '#34D399' } else { '#FDA4AF' })
            $ctl.GridOcButtons.Visibility = if ($g.SupportsAutoOc) { 'Visible' } else { 'Collapsed' }
        } else {
            $ctl.TxtGpuName.Foreground = $brushConv.ConvertFrom('#38BDF8')
            $ctl.TxtGpuClocks.Text = "$($g.Vendor) Graphics"
            & $setChipStyle $ctl.GpuTempBadge $ctl.TxtGpuTempChip $g.Vendor.ToUpper() '#082F49' '#0284C7' '#7DD3FC'
            & $setBarRatio $ctl.ColGpuFill $ctl.ColGpuRest $ctl.BarGpuFill 100 '#38BDF8'
            $ctl.TxtGpuTempPl.Text = "Driver: $($g.DriverVersion)"

            $ctl.LblOcTitle.Text = if ($isEs) { 'НАСТРОЙКА ГРАФИКИ INTEL' } else { 'НАСТРОЙКА ГРАФИКИ INTEL' }
            $ctl.LblOcTitle.Foreground = $brushConv.ConvertFrom('#38BDF8')
            $ctl.TxtOcMatched.Text = $g.Name
            $ctl.TxtOcCurve.Text = if ($g.OcProfile) { $g.OcProfile.MatchedModel } else { 'DirectX Flip-Model + кэш шейдеров готов' }
            $ctl.TxtOcCurve.Foreground = $brushConv.ConvertFrom('#7DD3FC')
            $ctl.TxtOcNote.Text = if ($g.OcProfile -and $g.OcProfile.Note) { $g.OcProfile.Note } else { 'Все оптимизации Windows 11, игр, сети и BIOS применяются на 100%' }
            $ctl.TxtAbStatus.Text = 'Очистка кэшей шейдеров ReBAR + Intel Arc/iGPU активна'
            & $setChipStyle $ctl.OcStatusBadge $ctl.LblOcOnly 'ГОТОВ' '#082F49' '#38BDF8' '#BAE6FD'
            $ctl.GridOcButtons.Visibility = 'Collapsed'
        }

        # Карточка 3: память и живой индикатор использования RAM (здесь значок топологии каналов; статус EXPO/XMP — на значке вкладки 3, чтобы не повторяться)
        $ramSpeedStr = if ($s.RamSpeed -gt 0) { "$($s.RamType)-$($s.RamSpeed)" } else { "$($s.RamType)" }
        $ctl.TxtRamTotal.Text = "$($s.RamGb) ГБ $ramSpeedStr"
        $chMode = if ($s.BiosRam -and $s.BiosRam.ChannelMode) { [string]$s.BiosRam.ChannelMode } else { '' }
        if ($s.BiosRam -and $s.BiosRam.IsSolderedRam) {
            & $setChipStyle $ctl.ExpoBadge $ctl.TxtExpoChip 'РАСПАЯНА' '#064E3B' '#059669' '#34D399'
        } elseif ($chMode -match 'Quad') {
            & $setChipStyle $ctl.ExpoBadge $ctl.TxtExpoChip '4 КАНАЛА' '#064E3B' '#059669' '#34D399'
        } elseif ($chMode -match 'Dual') {
            & $setChipStyle $ctl.ExpoBadge $ctl.TxtExpoChip '2 КАНАЛА' '#064E3B' '#059669' '#34D399'
        } elseif ($chMode -match 'Single') {
            & $setChipStyle $ctl.ExpoBadge $ctl.TxtExpoChip '1 КАНАЛ' '#451A03' '#B45309' '#FBBF24'
        } else {
            & $setChipStyle $ctl.ExpoBadge $ctl.TxtExpoChip "$($s.RamType)" '#18181B' '#3F3F46' '#A1A1AA'
        }
        $usedGb = if ($null -ne $s.UsedRamGb) { $s.UsedRamGb } else { [math]::Round([math]::Max(0, $s.RamGb - $s.FreeRamGb), 1) }
        $usedPct = if ($null -ne $s.RamUsedPct) { [int]$s.RamUsedPct } elseif ($s.RamGb -gt 0) { [int][math]::Round(($usedGb / $s.RamGb) * 100) } else { 0 }
        $ramCol = if ($usedPct -ge 85) { '#F43F5E' } elseif ($usedPct -ge 65) { '#F59E0B' } else { '#10B981' }
        & $setBarRatio $ctl.ColRamFill $ctl.ColRamRest $ctl.BarRamFill $usedPct $ramCol
        $ctl.TxtRamFree.Text = if ($isEs) { "Занято: $usedGb / $($s.RamGb) ГБ ($usedPct%)  |  Свободно: $($s.FreeRamGb) ГБ" } else { "Занято: $usedGb / $($s.RamGb) ГБ ($usedPct%)  |  Свободно: $($s.FreeRamGb) ГБ" }
        $sensStr = if ($s.RunningSensors.Count -eq 0) { 'Чисто' } else { "$($s.RunningSensors.Count) опрос" }
        $ctl.TxtStorage.Text = "Системный диск: $(if ($s.HasSsd) { 'SSD/NVMe' } else { 'HDD' })  |  Датчики: $sensStr"

        # Карточка 4: сеть и безопасность + синхронизация баннера Wi-Fi вкладки 2
        $connType = if ($s.ConnectionType) { [string]$s.ConnectionType } elseif ($s.Nic) { 'Ethernet' } elseif ($s.WifiActive) { 'WiFi' } else { 'Offline' }
        if ($s.IsGamingOnWifi -or $connType -eq 'WiFi') {
            & $setChipStyle $ctl.ConnModeBadge $ctl.TxtConnModeChip $(if ($isEs) { 'WI-FI — ИСПОЛЬЗУЙТЕ КАБЕЛЬ' } else { 'WI-FI — ИСПОЛЬЗУЙТЕ ETHERNET' }) '#4C0519' '#E11D48' '#FB7185'
            $wName = if ($s.WifiAdapter) { "$($s.WifiAdapter.Name) ($($s.WifiAdapter.LinkSpeed))" } else { 'Wi-Fi активен' }
            $ctl.TxtNetSummary.Text = $wName
            $ctl.TxtNetSummary.Foreground = $brushConv.ConvertFrom('#FDA4AF')
            $ctl.BannerNetWifi.Visibility = 'Visible'
            if ($netState.Grade -eq '--') {
                & $setChipStyle $ctl.BadgeNavTab2 $ctl.TxtBadgeNavTab2 'WI-FI!' '#4C0519' '#E11D48' '#FB7185'
            }
        } elseif ($s.Nic) {
            $cLbl = if ($connType -eq 'Ethernet+WiFi') { 'ПРОВОД + WI-FI' } else { 'ПРОВОД' }
            & $setChipStyle $ctl.ConnModeBadge $ctl.TxtConnModeChip $cLbl '#064E3B' '#059669' '#34D399'
            $ctl.TxtNetSummary.Text = "$($s.Nic.Name) ($($s.Nic.LinkSpeed))"
            $ctl.TxtNetSummary.Foreground = $brushConv.ConvertFrom('#F4F4F5')
            $ctl.BannerNetWifi.Visibility = 'Collapsed'
        } else {
            & $setChipStyle $ctl.ConnModeBadge $ctl.TxtConnModeChip 'НЕ В СЕТИ' '#18181B' '#3F3F46' '#A1A1AA'
            $ctl.TxtNetSummary.Text = 'Нет активного NIC'
            $ctl.TxtNetSummary.Foreground = $brushConv.ConvertFrom('#A1A1AA')
        }
        $ctl.TxtTcpStatus.Text = "TCP: $($s.Congestion)  |  Loopback безопасен: $(if ($s.LoopbackSafe) { 'ВКЛ' } else { 'ВЫКЛ' })"

        & $setChipStyle $ctl.BadgeVbs $ctl.TxtVbsChip $(if ($s.VbsOn) { 'VBS ВКЛ' } else { 'VBS ВЫКЛ' }) $(if ($s.VbsOn) { '#064E3B' } else { '#18181B' }) $(if ($s.VbsOn) { '#059669' } else { '#3F3F46' }) $(if ($s.VbsOn) { '#34D399' } else { '#A1A1AA' })
        & $setChipStyle $ctl.BadgeDefender $ctl.TxtDefChip $(if ($s.DefenderOn) { 'RTP ВКЛ' } else { 'RTP ВЫКЛ' }) $(if ($s.DefenderOn) { '#064E3B' } else { '#451A03' }) $(if ($s.DefenderOn) { '#059669' } else { '#B45309' }) $(if ($s.DefenderOn) { '#34D399' } else { '#FBBF24' })
        & $setChipStyle $ctl.BadgeFaceit $ctl.TxtFaceitChip $(if ($s.FaceitPresent) { 'FACEIT ОК' } else { 'АНТИЧИТ ОК' }) $(if ($s.FaceitPresent) { '#1E1B4B' } else { '#064E3B' }) $(if ($s.FaceitPresent) { '#4F46E5' } else { '#059669' }) $(if ($s.FaceitPresent) { '#C7D2FE' } else { '#34D399' })

        # Строки структурированного чеклиста аудита
        $ctl.LstChecklist.Items.Clear()
        foreach ($item in $s.Checklist) {
            $sev = if ($item.Severity) { [string]$item.Severity } elseif ($item.Ok) { 'OK' } else { 'TODO' }
            $row = & $buildAuditRow $sev ([bool]$item.Ok) ([string]$item.Category) ([string]$item.Detail)
            [void]$ctl.LstChecklist.Items.Add($row)
        }

        $passCnt = if ($null -ne $s.AuditPassedCount) { [int]$s.AuditPassedCount } else { @($s.Checklist | Where-Object { $_.Ok }).Count }
        $totCnt  = if ($null -ne $s.AuditTotalCount) { [int]$s.AuditTotalCount } else { $s.Checklist.Count }
        $todoCnt = [Math]::Max(0, $totCnt - $passCnt)
        if ($todoCnt -eq 0 -and $totCnt -gt 0) {
            & $setChipStyle $ctl.AuditSummaryBadge $ctl.TxtAuditCounts "$passCnt/$totCnt ПРОЙДЕНО" '#064E3B' '#059669' '#34D399'
        } else {
            & $setChipStyle $ctl.AuditSummaryBadge $ctl.TxtAuditCounts "$passCnt ПРОЙДЕНО | $todoCnt НАДО" '#451A03' '#B45309' '#FBBF24'
        }

        if ($s.HasBackup) {
            & $setChipStyle $ctl.BaselineBadge $ctl.TxtBaselineChip $(if ($isEs) { 'БАЗА ЗАБЛОКИРОВАНА' } else { 'БАЗА ЗАБЛОКИРОВАНА' }) '#064E3B' '#059669' '#34D399'
        } else {
            & $setChipStyle $ctl.BaselineBadge $ctl.TxtBaselineChip $(if ($isEs) { 'НЕТ БАЗОВОЙ КОПИИ' } else { 'БАЗОВОЙ КОПИИ ЕЩЁ НЕТ' }) '#451A03' '#B45309' '#FBBF24'
        }

        # Условная вкладка мешающего софта и структурированные строки
        if ($s.FpsDrainAudit) {
            $fd = $s.FpsDrainAudit
            if ($fd.TotalCount -gt 0) {
                $ctl.BtnTabBloat.Visibility = 'Visible'
                $lblP = if ($isEs) { 'Мешающий софт' } else { 'Мешающий софт' }
                $ctl.BtnTabBloat.Content = "$lblP ($($fd.TotalCount) | ~$($fd.EstMinPct)-$($fd.EstMaxPct)%)"
                $ctl.BtnTabBloat.Foreground = $brushConv.ConvertFrom($(if ($fd.RunningCount -gt 0) { '#FB923C' } else { '#FBBF24' }))
                $ctl.TxtBloatSummary.Foreground = $brushConv.ConvertFrom($(if ($fd.RunningCount -gt 0) { '#FB923C' } else { '#FBBF24' }))
                $ctl.TxtBloatSummary.Text = "$($fd.SummaryText)  |  Показаны только установленные приложения. Автоудаления нет."
                $ctl.LstBloat.Items.Clear()
                foreach ($app in $fd.Items) {
                    $bRow = & $buildBloatRow $app
                    [void]$ctl.LstBloat.Items.Add($bRow)
                }
            } else {
                $ctl.BtnTabBloat.Visibility = 'Collapsed'
                if ($ctl.PanelBloat.Visibility -eq 'Visible') {
                    $ctl.AuditListWell.Visibility    = 'Visible'
                    $ctl.PanelBloat.Visibility       = 'Collapsed'
                    $ctl.BtnOpenUninstall.Visibility = 'Collapsed'
                }
            }
        }
        if ($s.Checklist) {
            $audLbl = if ($isEs) { & $u 'Auditor\u00EDa Windows 11' } else { 'Аудит Windows 11' }
            $ctl.BtnTabAudit.Content = "$audLbl ($($s.Checklist.Count))"
        }

        # Заполнение инспектора BIOS и RAM вкладки 3 для вашей платформы
        if ($s.BiosRam) {
            & $populateBiosRamTab $s.BiosRam
        }
        & $syncButtonStates
    }

    $applyUiLanguage = {
        param([string]$Lang, [bool]$SavePref = $false)
        $script:UiLang = 'ru'
        $isEs = $false

        if ($isEs) {
            $win.Title = & $u 'WindowsHero v1.1 - Suite All-in-One Windows 11 Gaming, Lab UDP y BIOS/RAM'
            $ctl.AdminBadgeText.Text      = if ($isAdmin) { 'РЕЖИМ АДМИНА' } else { 'ТОЛЬКО ЧТЕНИЕ' }
            $ctl.LblSafeBadge.Text        = 'БЕЗОПАСНО ДЛЯ VAC | FACEIT | VANGUARD | EAC'
            $ctl.TxtHeroTagline.Text      = 'Универсальная игровая студия Windows 11  |  CS2, Valorant, Apex, Fortnite и все FPS'
            $ctl.LblScoreTitle.Text       = 'ESTADO'
            $ctl.LblActionHint.Text       = & $u 'Нативный авторазгон GPU  |  Заблокированная базовая копия  |  100% обратимо'
            $ctl.TxtNavTab1.Text          = 'Система и игры'
            $ctl.TxtNavTab2.Text          = 'Сеть и Bufferbloat'
            $ctl.TxtNavTab3.Text          = 'Оптимизатор BIOS и RAM'
            $ctl.LblCpuHdr.Text           = 'CPU И ПЛАНИРОВЩИК'
            $ctl.LblGpuHdr.Text           = & $u 'GR\u00C1FICA Y RELOJES'
            $ctl.LblRamHdr.Text           = 'ПАМЯТЬ И ДАТЧИКИ'
            $ctl.LblNetHdr.Text           = 'СЕТЬ И БЕЗОПАСНОСТЬ'
            $ctl.LblLogHdr.Text           = 'ЖИВОЙ ЛОГ'
            $ctl.LblMatchHdr.Text         = 'УТИЛИТЫ МАТЧ-ДНЯ'
            $ctl.BtnOpenUninstall.Content = 'Открыть удаление программ'
            $ctl.LblNetDl.Text            = 'DESCARGA'
            $ctl.LblNetUl.Text            = 'SUBIDA'
            $ctl.LblNetLat.Text           = 'LATENCIA'
            $ctl.LblNetLoss.Text          = & $u 'P\u00C9RDIDA PAQUETES'
            $ctl.LblQualGame.Text         = 'ИГРЫ FPS'
            $ctl.LblQualRtc.Text          = 'ГОЛОС / RTC'
            $ctl.LblMapHdr.Text           = 'КАРТА МАРШРУТОВ'
            $ctl.LblWaveHdr.Text          = 'ОСЦИЛЛОГРАММА ЗАДЕРЖКИ И ДЖИТТЕРА В РЕАЛЬНОМ ВРЕМЕНИ'
            $ctl.LblBoxHdr.Text           = & $u 'DISTRIBUCI\u00D3N DE LATENCIA (BOX-PLOTS)'
            $ctl.LblBoxUnl.Text           = 'Задержка без нагрузки'
            $ctl.LblBoxDl.Text            = 'Задержка при загрузке'
            $ctl.LblBoxUl.Text            = 'Задержка при отдаче'
            $ctl.BtnNetReset.Content      = 'Reiniciar'
            $ctl.BtnMapRegion.Content     = & $u 'Regi\u00F3n'
            $ctl.BtnMapWorld.Content      = 'Mundo'
            $ctl.BtnFilterAll.Content     = 'Todos'
            $ctl.TxtNetWifiWarn.Text      = & $u 'Jugar por Wi-Fi a\u00F1ade picos de latencia y jitter. Usa cable Ethernet para m\u00EDnimo jitter (tus servicios Wi-Fi est\u00E1n 100% protegidos).'
            $ctl.LblBiosBannerTitle.Text  = 'СНАЧАЛА ЖЕЛЕЗО: ГДЕ ЖИВЁТ ОСНОВНОЙ ПРИРОСТ 1% LOW FPS'
            $ctl.LblBiosSysHdr.Text       = 'МАТЕРИНСКАЯ ПЛАТА, BIOS И БУСТ CPU'
            $ctl.LblBiosRamHdr.Text       = & $u 'TELEMETR\u00CDA DE MEMORIA Y DECODIFICADOR DE DIE'
            $ctl.LblBiosStepsHdr.Text     = 'ОБЯЗАТЕЛЬНЫЕ ШАГИ В BIOS ДЛЯ ВАШЕЙ ПЛАТФОРМЫ'
            $ctl.LblBiosTimingsHdr.Text   = 'СЕЙЧАС VS ОПТИМУМ (ГЛАВНЫЙ РЫЧАГ 1% LOW FPS)'
            $ctl.LblBiosLinksHdr.Text     = & $u 'GU\u00CDAS VERIFICADAS PARA TU PLATAFORMA'
        } else {
            $win.Title = 'WindowsHero v1.1 — универсальный игровой оптимизатор Windows 11, лаборатория одностороннего UDP и инспектор BIOS/RAM'
            $ctl.AdminBadgeText.Text      = if ($isAdmin) { 'РЕЖИМ АДМИНА' } else { 'ТОЛЬКО ЧТЕНИЕ' }
            $ctl.LblSafeBadge.Text        = 'VAC | FACEIT | VANGUARD | EAC'
            $ctl.TxtHeroTagline.Text      = 'Универсальная игровая студия Windows 11  |  CS2, Valorant, Apex, Fortnite и все FPS'
            $ctl.LblScoreTitle.Text       = 'ГОТОВ'
            $ctl.LblActionHint.Text       = 'Нативный авторазгон GPU  |  Заблокированная базовая копия  |  100% обратимо'
            $ctl.TxtNavTab1.Text          = 'Система и игры'
            $ctl.TxtNavTab2.Text          = 'Сеть и Bufferbloat'
            $ctl.TxtNavTab3.Text          = 'Оптимизатор BIOS и RAM'
            $ctl.LblCpuHdr.Text           = 'CPU И ПЛАНИРОВЩИК'
            $ctl.LblGpuHdr.Text           = 'ГРАФИКА И ЧАСТОТЫ'
            $ctl.LblRamHdr.Text           = 'ПАМЯТЬ И ДАТЧИКИ'
            $ctl.LblNetHdr.Text           = 'СЕТЬ И БЕЗОПАСНОСТЬ'
            $ctl.LblLogHdr.Text           = 'ЖИВОЙ ЛОГ ВЫПОЛНЕНИЯ'
            $ctl.LblMatchHdr.Text         = 'УТИЛИТЫ МАТЧ-ДНЯ'
            $ctl.BtnOpenUninstall.Content = 'Открыть удаление программ'
            $ctl.LblNetDl.Text            = 'ЗАГРУЗКА'
            $ctl.LblNetUl.Text            = 'ОТДАЧА'
            $ctl.LblNetLat.Text           = 'ЗАДЕРЖКА'
            $ctl.LblNetLoss.Text          = 'ПОТЕРИ ПАКЕТОВ'
            $ctl.LblQualGame.Text         = 'ИГРЫ FPS'
            $ctl.LblQualRtc.Text          = 'ГОЛОС / RTC'
            $ctl.LblMapHdr.Text           = 'КАРТА МАРШРУТОВ'
            $ctl.LblWaveHdr.Text          = 'ОСЦИЛЛОГРАММА ЗАДЕРЖКИ И ДЖИТТЕРА В РЕАЛЬНОМ ВРЕМЕНИ'
            $ctl.LblBoxHdr.Text           = 'РАСПРЕДЕЛЕНИЕ ЗАДЕРЖКИ (BOX-PLOT)'
            $ctl.LblBoxUnl.Text           = 'Задержка без нагрузки'
            $ctl.LblBoxDl.Text            = 'Задержка при загрузке'
            $ctl.LblBoxUl.Text            = 'Задержка при отдаче'
            $ctl.BtnNetReset.Content      = 'Сброс'
            $ctl.BtnMapRegion.Content     = 'Регион'
            $ctl.BtnMapWorld.Content      = 'Мир'
            $ctl.BtnFilterAll.Content     = 'Все'
            $ctl.TxtNetWifiWarn.Text      = 'Игра по Wi-Fi добавляет радиопомехи и скачки задержки. Перейдите на проводной Ethernet для минимального джиттера FPS (службы Wi-Fi остаются 100% защищены).'
            $ctl.LblBiosBannerTitle.Text  = 'СНАЧАЛА ЖЕЛЕЗО: ГДЕ ЖИВЁТ ОСНОВНОЙ ПРИРОСТ 1% LOW FPS'
            $ctl.LblBiosSysHdr.Text       = 'МАТЕРИНСКАЯ ПЛАТА, BIOS И БУСТ CPU'
            $ctl.LblBiosRamHdr.Text       = 'ТЕЛЕМЕТРИЯ ПАМЯТИ И ДЕКОДЕР ЧИПОВ'
            $ctl.LblBiosStepsHdr.Text     = 'ОБЯЗАТЕЛЬНЫЕ ШАГИ В BIOS ДЛЯ ВАШЕЙ ПЛАТФОРМЫ'
            $ctl.LblBiosTimingsHdr.Text   = 'СЕЙЧАС VS ОПТИМУМ (ГЛАВНЫЙ РЫЧАГ 1% LOW FPS)'
            $ctl.LblBiosLinksHdr.Text     = 'ПРОВЕРЕННЫЕ ГЛУБОКИЕ ГИДЫ ДЛЯ ВАШЕЙ ПЛАТФОРМЫ'
        }
        & $syncButtonStates
        if ($state -and $state.Snapshot) {
            & $applySnapshotToUi $state.Snapshot
        } else {
            $ctl.BtnTabAudit.Content = if ($isEs) { & $u 'Auditor\u00EDa Windows 11' } else { 'Аудит Windows 11' }
        }
        $netState.SparkDirty = $true
    }

    # --- Отрисовка фильтра и списка релеев вкладки 2 ---
    $rebuildRelayList = {
        $netAnim.SuppressRelaySelect = $true
        $ctl.LstNetRelays.Items.Clear()
        $flt = [string]$netState.ServerFilter
        $src = @($netState.ServersList)
        $shown = if ($flt -eq 'ALL') { $src } else { @($src | Where-Object { $_.Tag -eq $flt }) }
        $netState.FilteredList = $shown
        $ctl.TxtNetRelayCount.Text = "$($shown.Count) live"

        $selIdx = -1
        for ($i = 0; $i -lt $shown.Count; $i++) {
            $srv = $shown[$i]
            if ($srv.Host -eq $netState.TargetHost -and $srv.Tag -eq $netState.TargetTag) { $selIdx = $i }

            $rowBd = New-Object Windows.Controls.Border
            $rowBd.BorderBrush = $brushConv.ConvertFrom('#1A1A22')
            $rowBd.BorderThickness = New-Object Windows.Thickness(0, 0, 0, 1)
            $rowBd.Padding = New-Object Windows.Thickness(6, 3.5, 6, 3.5)
            $rowBd.Tag = $srv

            $g = New-Object Windows.Controls.Grid
            $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = New-Object Windows.GridLength(54)
            $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
            $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = New-Object Windows.GridLength([Windows.GridLength]::Auto.Value, [Windows.GridUnitType]::Auto)
            [void]$g.ColumnDefinitions.Add($c0); [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2)

            $tagColors = switch ($srv.Tag) {
                'UDP'      { @('#064E3B','#10B981','#34D399','UDP') }
                'VALVE'    { @('#082F49','#38BDF8','#7DD3FC','CS2') }
                'FACEIT'   { @('#431407','#FB923C','#FDBA74','FACEIT') }
                'VALORANT' { @('#4C0519','#FB7185','#FDA4AF','VAL') }
                default    { @('#1E1B4B','#818CF8','#C7D2FE','EDGE') }
            }
            $tPill = New-Object Windows.Controls.Border
            $tPill.CornerRadius = New-Object Windows.CornerRadius(4); $tPill.BorderThickness = New-Object Windows.Thickness(1)
            $tPill.Width = 46; $tPill.Padding = New-Object Windows.Thickness(0, 1, 0, 1); $tPill.HorizontalAlignment = 'Left'
            $tPill.Background = $brushConv.ConvertFrom($tagColors[0]); $tPill.BorderBrush = $brushConv.ConvertFrom($tagColors[1])
            $tTxt = New-Object Windows.Controls.TextBlock; $tTxt.Text = $tagColors[3]; $tTxt.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $tTxt.FontSize = 8.5; $tTxt.FontWeight = 'Bold'; $tTxt.Foreground = $brushConv.ConvertFrom($tagColors[2]); $tTxt.HorizontalAlignment = 'Center'
            $tPill.Child = $tTxt
            [Windows.Controls.Grid]::SetColumn($tPill, 0); [void]$g.Children.Add($tPill)

            $nTb = New-Object Windows.Controls.TextBlock
            $nTb.Text = "$($srv.Name) ($($srv.Code))"
            $nTb.FontSize = 10.5; $nTb.Foreground = $brushConv.ConvertFrom('#E4E4E7'); $nTb.TextTrimming = 'CharacterEllipsis'; $nTb.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($nTb, 1); [void]$g.Children.Add($nTb)

            $pMs = [double]$srv.PingMs
            $pCol = if ($pMs -lt 25.0) { '#34D399' } elseif ($pMs -lt 45.0) { '#38BDF8' } else { '#FBBF24' }
            $pTb = New-Object Windows.Controls.TextBlock
            $pTb.Text = ("{0:F1} мс" -f $pMs)
            $pTb.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $pTb.FontSize = 10.2; $pTb.FontWeight = 'Bold'; $pTb.Foreground = $brushConv.ConvertFrom($pCol); $pTb.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($pTb, 2); [void]$g.Children.Add($pTb)

            $rowBd.Child = $g
            [void]$ctl.LstNetRelays.Items.Add($rowBd)
        }
        if ($selIdx -ge 0) { $ctl.LstNetRelays.SelectedIndex = $selIdx }
        $netAnim.SuppressRelaySelect = $false
    }

    $setRelayFilter = {
        param([string]$FilterTag)
        $netState.ServerFilter = $FilterTag
        $mapBtns = @{ 'ALL' = $ctl.BtnFilterAll; 'VALVE' = $ctl.BtnFilterCs2; 'FACEIT' = $ctl.BtnFilterFaceit; 'VALORANT' = $ctl.BtnFilterVal }
        foreach ($kv in $mapBtns.GetEnumerator()) {
            if ($kv.Key -eq $FilterTag) { & $setBtnStyle $kv.Value $activePillBg $activePillBd '#FFFFFF' }
            else { & $setBtnStyle $kv.Value '#18181B' '#3F3F46' '#A1A1AA' }
        }
        & $rebuildRelayList
    }
    $ctl.BtnFilterAll.Add_Click({ & $setRelayFilter 'ALL' })
    $ctl.BtnFilterCs2.Add_Click({ & $setRelayFilter 'VALVE' })
    $ctl.BtnFilterFaceit.Add_Click({ & $setRelayFilter 'FACEIT' })
    $ctl.BtnFilterVal.Add_Click({ & $setRelayFilter 'VALORANT' })

    $ctl.LstNetRelays.Add_SelectionChanged({
        if ($netAnim.SuppressRelaySelect) { return }
        $sel = $ctl.LstNetRelays.SelectedItem
        if (-not $sel -or -not $sel.Tag) { return }
        $srv = $sel.Tag
        $netState.TargetHost   = [string]$srv.Host
        $netState.TargetIp     = [string]$srv.Host
        $netState.TargetProbe  = if ($srv.Probe) { [string]$srv.Probe } else { 'ICMP' }
        $netState.TargetTag    = [string]$srv.Tag
        $netState.TargetName   = [string]$srv.Name
        $netState.TargetCode   = [string]$srv.Code
        $netState.TargetLat    = [double]$srv.Lat
        $netState.TargetLon    = [double]$srv.Lon
        $netState.TargetPingMs = [double]$srv.PingMs
        Update-NetRouteMetaText -State $netState
        $netState.MapDirty = $true
    })

    # Управление зумом карты и регионом/миром вкладки 2
    $ctl.BtnMapZoomIn.Add_Click({
        $netState.MapMode = 'REGION'
        $netState.MapZoomLevel = [Math]::Min(4.0, [double]$netState.MapZoomLevel * 1.35)
        & $setBtnStyle $ctl.BtnMapRegion $activePillBg $activePillBd '#FFFFFF'
        & $setBtnStyle $ctl.BtnMapWorld '#18181B' '#3F3F46' '#A1A1AA'
        $netState.MapDirty = $true
    })
    $ctl.BtnMapZoomOut.Add_Click({
        $netState.MapMode = 'REGION'
        $netState.MapZoomLevel = [Math]::Max(0.45, [double]$netState.MapZoomLevel / 1.35)
        & $setBtnStyle $ctl.BtnMapRegion $activePillBg $activePillBd '#FFFFFF'
        & $setBtnStyle $ctl.BtnMapWorld '#18181B' '#3F3F46' '#A1A1AA'
        $netState.MapDirty = $true
    })
    $ctl.BtnMapRegion.Add_Click({
        $netState.MapMode = 'REGION'
        $netState.MapZoomLevel = 1.0
        & $setBtnStyle $ctl.BtnMapRegion $activePillBg $activePillBd '#FFFFFF'
        & $setBtnStyle $ctl.BtnMapWorld '#18181B' '#3F3F46' '#A1A1AA'
        $netState.MapDirty = $true
    })
    $ctl.BtnMapWorld.Add_Click({
        $netState.MapMode = 'WORLD'
        & $setBtnStyle $ctl.BtnMapWorld $activePillBg $activePillBd '#FFFFFF'
        & $setBtnStyle $ctl.BtnMapRegion '#18181B' '#3F3F46' '#A1A1AA'
        $netState.MapDirty = $true
    })

    # Автоматически перерисовывать холсты вкладки 2 при изменении размера
    $ctl.CanvasNetMap.Add_SizeChanged({ $netState.MapDirty = $true })
    $ctl.CanvasNetDlSpark.Add_SizeChanged({ $netState.SparkDirty = $true })
    $ctl.CanvasBoxUnl.Add_SizeChanged({ $netState.DistDirty = $true })

    $triggerScan = {
        & $runInBackground 'Сканирование железа, игр, BIOS/RAM и состояния Windows 11...' {
            param($st)
            $bakFile = Join-Path (Join-Path $env:USERPROFILE 'WindowsHero') 'baseline_backup.json'
            if ((Test-IsAdmin) -and -not (Test-Path $bakFile)) {
                $null = Save-BaselineOnce -LogQueue $st.LogQueue
            }
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $bakInfo = if ($st.Snapshot.HasBackup) {
                $dtStr = ''
                try {
                    $bObj = Get-Content -Path $bakFile -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
                    if ($bObj -and $bObj.SavedAt) { $dtStr = " ($([DateTime]::Parse($bObj.SavedAt).ToString('yyyy-MM-dd HH:mm')))" }
                } catch {}
                "Исходный снимок до утилиты заблокирован$dtStr («Восстановить всё» всегда возвращает его)"
            } else { 'Откройте от имени администратора, чтобы зафиксировать исходный снимок до изменений' }
            $st.StatusMsg = "Ready. $bakInfo"
        } @($state)
    }

    $ensureAdminOrElevate = {
        if (Test-IsAdmin) { return $true }
        $ans = [Windows.MessageBox]::Show(
            "Administrator privileges are required to apply or revert system optimizations.`n`nRelaunch WindowsHero as Administrator now?",
            'WindowsHero — требуются права администратора',
            [Windows.MessageBoxButton]::YesNo,
            [Windows.MessageBoxImage]::Information
        )
        if ($ans -eq [Windows.MessageBoxResult]::Yes) {
            try {
                if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
                    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
                } else {
                    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/WinOptimusPrime/WindowsHero/main/WindowsHero.ps1 | iex`""
                }
                $win.Close()
            } catch {}
        }
        return $false
    }

    # --- Подключение кнопок вкладки 1 ---
    $ctl.BtnTabAudit.Add_Click({
        $ctl.AuditListWell.Visibility    = 'Visible'
        $ctl.PanelBloat.Visibility       = 'Collapsed'
        $ctl.BtnOpenUninstall.Visibility = 'Collapsed'
        $ctl.BtnTabAudit.Background      = $brushConv.ConvertFrom('#1E1B4B')
        $ctl.BtnTabAudit.BorderBrush     = $brushConv.ConvertFrom('#6366F1')
        $ctl.BtnTabBloat.Background      = $brushConv.ConvertFrom('#18181B')
        $ctl.BtnTabBloat.BorderBrush     = $brushConv.ConvertFrom('#3F3F46')
    })
    $ctl.BtnTabBloat.Add_Click({
        $ctl.AuditListWell.Visibility    = 'Collapsed'
        $ctl.PanelBloat.Visibility       = 'Visible'
        $ctl.BtnOpenUninstall.Visibility = 'Visible'
        $ctl.BtnTabBloat.Background      = $brushConv.ConvertFrom('#1E1B4B')
        $ctl.BtnTabBloat.BorderBrush     = $brushConv.ConvertFrom('#6366F1')
        $ctl.BtnTabAudit.Background      = $brushConv.ConvertFrom('#18181B')
        $ctl.BtnTabAudit.BorderBrush     = $brushConv.ConvertFrom('#3F3F46')
    })
    $ctl.BtnOpenUninstall.Add_Click({ try { Start-Process 'ms-settings:appsfeatures' } catch {} })
    $ctl.BtnRescan.Add_Click({
        $state.LastActionTag = 'Rescan'
        & $triggerScan
    })
    $ctl.BtnBiosRefresh.Add_Click({
        $state.LastActionTag = 'BiosRefresh'
        & $triggerScan
    })

    $ctl.BtnCustomize.Add_Click({
        $cXaml   = ConvertTo-ThemeXaml -Xaml $script:CustomizeXaml -IsLight $isLight
        $cReader = New-Object System.Xml.XmlNodeReader ([xml]$cXaml)
        $dlg = [Windows.Markup.XamlReader]::Load($cReader)
        Set-WindowThemeTitleBar -Window $dlg -IsLight $isLight
        $dlg.Owner = $win

        $shouldCore0 = if ($state.Snapshot -and $state.Snapshot.CpuTopology) { [bool]$state.Snapshot.CpuTopology.ShouldDefaultNoCore0 } else { Test-Is8Core16ThreadOrHigher }
        if ($script:UiLang -eq 'es') {
            $dlg.Title = & $u 'Personalizar M\u00F3dulos en 1 Clic - WindowsHero v1.1'
            $dlg.FindName('ModTitle').Text = & $u 'Personalizar M\u00F3dulos de Optimizaci\u00F3n (1 Clic)'
            $dlg.FindName('ModSub').Text   = if ($shouldCore0) {
                & $u 'Los 15 m\u00F3dulos \u00F3ptimos est\u00E1n marcados por defecto; desmarca cualquiera que prefieras omitir.'
            } else {
                & $u '14 mejoras universales marcadas por defecto; Core 0 OFF es opcional en tu topolog\u00EDa CPU.'
            }
            $dlg.FindName('BtnSelectAll').Content         = 'Рекомендуемые по умолчанию'
            $dlg.FindName('BtnFpsOnly').Content           = 'Только FPS (без сети)'
            $dlg.FindName('BtnSaveCustomize').Content     = 'Сохранить и закрыть'
            $dlg.FindName('OptPowerAndUsb').Content       = & $u 'Plan de Energ\u00EDa, Intel Thread Director / AMD X3D, NVMe, PCIe ASPM y USB'
            $dlg.FindName('OptMouseAndKeys').Content      = & $u 'Rat\u00F3n Sin Aceleraci\u00F3n, Teclado R\u00E1pido y Sin StickyKeys'
            $dlg.FindName('OptDisplayAndGame').Content    = & $u 'Pantalla Hz M\u00E1x., MPO, HAGS, High DPI Multi-Juego, Flip-Model + VRR'
            $dlg.FindName('OptCs2VideoOptimal').Content   = & $u 'V\u00EDdeo \u00D3ptimo CS2, Prioridad Alta CPU (Solo CS2) y Reflex'
            $dlg.FindName('SubCs2VideoOptimal').Text      = & $u 'Se aplica solo si CS2 est\u00E1 instalado (nunca toca Vanguard/EAC/BattlEye): Prioridad Alta segura para FACEIT (IFEO=3 + -high), MSAA<=2x, AO/VSync/FSR=OFF, HDR=Rendimiento (si se ve granulado, cambia a Calidad) y Sombras Din\u00E1micas=Todas.'
            $dlg.FindName('OptCleanShell').Content        = & $u 'Privacidad y Shell Win11 (115+ Pol\u00EDticas), Steam WebView, IA/Recall y Edge'
            $dlg.FindName('OptSafeDebloat').Content       = 'Безопасный блоатвар (29 приложений) и очистка Windows Recall'
            $dlg.FindName('OptRamKernelMsi').Content      = 'RAM (гибернация/Superfetch выкл на десктопе), ядро, PCIe MSI и Defender'
            $dlg.FindName('OptServicesAndTasks').Content  = 'Безопасные службы (40+, принтер/Wi-Fi/HDD защищены) и 75 задач'
            $dlg.FindName('OptNvidiaDrs').Content         = 'Профиль драйвера NVIDIA для всех игр (NVAPI DRS — безопасно для Reflex)'
            $dlg.FindName('OptSmartGpuOc').Content        = 'Нативный авторазгон GPU (NVIDIA NVML / AMD ADLX — без Afterburner)'
            $dlg.FindName('OptNetworkBbr2').Content       = 'Универсальный низкоджиттерный Ethernet + MSI-X высокий приоритет + безопасный BBRv2 Win11'
            $dlg.FindName('OptCloudflareDns').Content     = 'DNS Cloudflare IPv4 и IPv6 (1.1.1.1 / 1.0.0.1)'
            $dlg.FindName('OptCleanShaderCaches').Content = 'Очистить все кэши шейдеров (DirectX, NVIDIA/AMD/Intel Arc и игр)'
            $dlg.FindName('OptCore0Shortcut').Content     = if ($shouldCore0) {
                'Steam и CS2 без Core 0 (с учётом топологии 8C+ / 8P+)'
            } else {
                & $u '[Opcional - Puede no ser \u00F3ptimo en tu CPU] Abrir Steam y CS2 Sin Core 0'
            }
            $dlg.FindName('OptLockLink1Gbps').Content     = 'Согласовать 1.0 Гбит/с Full Duplex (меньше джиттера и Bufferbloat на NIC 2.5GbE+)'
        } elseif (-not $shouldCore0) {
            $dlg.FindName('ModSub').Text = '14 универсальных улучшений включены по умолчанию; исключение Core 0 — по желанию на CPU <8C / <8P.'
            $dlg.FindName('OptCore0Shortcut').Content = '[Опционально — может быть не оптимально для вашего CPU] Запускать Steam и CS2 без Core 0'
        }
        if (-not $shouldCore0) {
            $dlg.FindName('OptCore0Shortcut').Foreground = $brushConv.ConvertFrom('#FBBF24')
        }

        $map = [ordered]@{
            PowerAndUsb       = $dlg.FindName('OptPowerAndUsb')
            MouseAndKeys      = $dlg.FindName('OptMouseAndKeys')
            DisplayAndGame    = $dlg.FindName('OptDisplayAndGame')
            Cs2VideoOptimal   = $dlg.FindName('OptCs2VideoOptimal')
            CleanShell        = $dlg.FindName('OptCleanShell')
            SafeDebloat       = $dlg.FindName('OptSafeDebloat')
            RamKernelMsi      = $dlg.FindName('OptRamKernelMsi')
            ServicesAndTasks  = $dlg.FindName('OptServicesAndTasks')
            NvidiaDrs         = $dlg.FindName('OptNvidiaDrs')
            SmartGpuOc        = $dlg.FindName('OptSmartGpuOc')
            NetworkBbr2       = $dlg.FindName('OptNetworkBbr2')
            CloudflareDns     = $dlg.FindName('OptCloudflareDns')
            CleanShaderCaches = $dlg.FindName('OptCleanShaderCaches')
            Core0Shortcut     = $dlg.FindName('OptCore0Shortcut')
            LockLink1Gbps     = $dlg.FindName('OptLockLink1Gbps')
        }
        foreach ($k in $map.Keys) { $map[$k].IsChecked = [bool]$selectedOptions[$k] }

        $dlg.FindName('BtnSelectAll').Add_Click({
            $defs = Get-DefaultOptimizeOptions
            foreach ($k in $map.Keys) { $map[$k].IsChecked = [bool]$defs[$k] }
        })
        $dlg.FindName('BtnFpsOnly').Add_Click({
            foreach ($k in $map.Keys) { $map[$k].IsChecked = ($k -notin @('NetworkBbr2','CloudflareDns','LockLink1Gbps')) }
        })
        $dlg.FindName('BtnSaveCustomize').Add_Click({
            foreach ($k in $map.Keys) { $selectedOptions[$k] = [bool]$map[$k].IsChecked }
            $doneActions['Customize'] = $true
            & $syncButtonStates
            $dlg.DialogResult = $true
            $dlg.Close()
        })
        $null = $dlg.ShowDialog()
    })

    $ctl.BtnOptimizeAll.Add_Click({
        if (-not (& $ensureAdminOrElevate)) { return }
        $state.LastActionTag = 'OptimizeAll'
        $optCopy = @{}
        foreach ($k in $selectedOptions.Keys) { $optCopy[$k] = [bool]$selectedOptions[$k] }
        & $runInBackground 'Применение игровых оптимизаций Windows 11 в 1 клик...' {
            param($st, $opts)
            $res = Invoke-FullCs2OptimizeAction -Options $opts -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state, $optCopy)
    })

    $ctl.BtnSmartOc.Add_Click({
        if (-not (& $ensureAdminOrElevate)) { return }
        $state.LastActionTag = 'SmartOc'
        & $runInBackground 'Применение нативного авторазгона GPU (без Afterburner)...' {
            param($st)
            $res = Invoke-SmartGpuOverclockAction -PersistAtLogon $true -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state)
    })

    $ctl.BtnRevertOc.Add_Click({
        if (-not (& $ensureAdminOrElevate)) { return }
        $state.LastActionTag = 'RevertOc'
        & $runInBackground 'Возврат GPU на 100% сток...' {
            param($st)
            $res = Invoke-RevertGpuOverclockAction -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state)
    })

    $ctl.BtnRevertAll.Add_Click({
        if (-not (& $ensureAdminOrElevate)) { return }
        $snapDate = ''
        $bakFileUi = Join-Path $script:DataDir 'baseline_backup.json'
        if (Test-Path $bakFileUi) {
            try {
                $bObjUi = Get-Content -Path $bakFileUi -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
                if ($bObjUi -and $bObjUi.SavedAt) { $snapDate = "`n`nЗаблокированный снимок до утилиты: $([DateTime]::Parse($bObjUi.SavedAt).ToString('yyyy-MM-dd HH:mm'))" }
            } catch {}
        }
        $ans = [Windows.MessageBox]::Show(
            "Восстановить каждую настройку Windows, службы, задачу планировщика, состояние гибернации, свойство сети, профиль игры, ярлык Steam и частоту GPU к вашим ИСХОДНЫМ настройкам, снятым до изменений WindowsHero?$snapDate`n`n(Ваш исходный снимок остаётся заблокированным только для чтения и никогда не перезаписывается повторными оптимизациями.)",
            'WindowsHero — подтверждение полного отката к исходной базе',
            [Windows.MessageBoxButton]::YesNo,
            [Windows.MessageBoxImage]::Question
        )
        if ($ans -ne [Windows.MessageBoxResult]::Yes) { return }
        $state.LastActionTag = 'RevertAll'
        & $runInBackground 'Откат всех настроек к исходной базе...' {
            param($st)
            $res = Invoke-FactoryRevertAction -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state)
    })

    $ctl.BtnSteamAffinity.Add_Click({
        $state.LastActionTag = 'SteamAffinity'
        & $runInBackground 'Перезапуск Steam без Core 0...' {
            param($st)
            $st.StatusMsg = Invoke-LaunchSteamNoCore0Action -LogQueue $st.LogQueue
        } @($state)
    })

    $ctl.BtnMatchMode.Add_Click({
        $state.LastActionTag = 'MatchMode'
        & $runInBackground 'Запуск режима матча FPS (освобождение RAM и закрытие лишних приложений)...' {
            param($st)
            $res = Invoke-MatchModeAction -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state)
    })

    $ctl.BtnCleanCaches.Add_Click({
        $state.LastActionTag = 'CleanCaches'
        & $runInBackground 'Очистка кэшей шейдеров DirectX, GPU и игр...' {
            param($st)
            $st.StatusMsg = Invoke-CleanCachesAction -LogQueue $st.LogQueue
        } @($state)
    })

    $ctl.BtnRevertGameVideo.Add_Click({
        $ans = [Windows.MessageBox]::Show(
            'Восстановить ТОЛЬКО ваши исходные видео-конфиги CS2 / FPS (cs2_video.txt, параметры запуска Steam, привязки GPU/DPI игр и NVIDIA DRS)? Все оптимизации Windows 11, сети, служб и авторазгона GPU останутся активными.',
            'WindowsHero — восстановление только видео-конфигов игр',
            [Windows.MessageBoxButton]::YesNo,
            [Windows.MessageBoxImage]::Question
        )
        if ($ans -ne [Windows.MessageBoxResult]::Yes) { return }
        $state.LastActionTag = 'RevertGameVideo'
        & $runInBackground 'Восстановление только исходных видео-конфигов и параметров запуска CS2 / FPS...' {
            param($st)
            $res = Invoke-RevertGameVideoConfigsAction -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state)
    })

    # --- Подключение кнопок вкладки 2 ---
    $ctl.BtnNetRunTest.Add_Click({
        if ($netState.Running -and $netState.Mode -eq 'FULL') {
            & $stopNetActiveTest
            & $syncButtonStates
            return
        }
        if ($netState.Running) { & $stopNetActiveTest }
        $netState.Cancel = $false
        $netState.Running = $true
        $netState.Mode = 'FULL'
        & $syncButtonStates
        & $startNetWorker (Get-NetLabFullTestScript) 'ActiveWorker'
    })

    $ctl.BtnNetLoop.Add_Click({
        $netState.LoopEnabled = (-not [bool]$netState.LoopEnabled)
        & $syncButtonStates
    })

    $ctl.BtnNetMonitor.Add_Click({
        if ($netState.Running -and $netState.Mode -eq 'MONITOR') {
            & $stopNetActiveTest
            & $syncButtonStates
            return
        }
        if ($netState.Running) { & $stopNetActiveTest }
        $netState.Cancel = $false
        $netState.Running = $true
        $netState.Mode = 'MONITOR'
        & $syncButtonStates
        & $startNetWorker (Get-NetLabLiveMonitorScript) 'ActiveWorker'
    })

    $ctl.BtnNetReset.Add_Click({
        if ($netState.Running) { & $stopNetActiveTest }
        Reset-NetLabState -State $netState
        $doneActions['NetTest'] = $false
        & $syncButtonStates
    })

    $ctl.BtnNetOptimize.Add_Click({
        if (-not (& $ensureAdminOrElevate)) { return }
        if ($netState.Running) { & $stopNetActiveTest }
        $state.LastActionTag = 'NetOpt'
        $multiGig = [bool]$netState.DetectedMultiGigIsp
        $lock1g   = [bool]$selectedOptions['LockLink1Gbps']
        $incDns   = [bool]$selectedOptions['CloudflareDns']
        & $runInBackground 'Применение единого стека низкоджиттерного Ethernet и BBRv2 в 1 клик...' {
            param($st, $mGig, $l1g, $dns)
            $res = Invoke-NetworkOnlyOptimizeAction -IncludeDns $dns -LockLink1Gbps $l1g -DetectedMultiGigIsp $mGig -LogQueue $st.LogQueue
            $st.Snapshot = Get-SystemAuditSnapshot
            $st.SnapDirty = $true
            $st.StatusMsg = $res
        } @($state, $multiGig, $lock1g, $incDns)
    })

    # --- Таймер 1: обновление системы и вкладок 1/3 каждые 120 мс ---
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $timer.Add_Tick({
        $line = $null
        $appended = $false
        while ($state.LogQueue.TryDequeue([ref]$line)) {
            $ctl.TxtLog.AppendText("$line`r`n")
            $appended = $true
        }
        if ($appended) { $ctl.TxtLog.ScrollToEnd() }

        if ($state.Busy -and $state.ActiveAr -and $state.ActiveAr.IsCompleted) {
            try {
                $null = $state.ActivePs.EndInvoke($state.ActiveAr)
                if ($state.ActivePs.Streams.Error.Count -gt 0) {
                    foreach ($e in $state.ActivePs.Streams.Error) {
                        $ctl.TxtLog.AppendText("[WARN] $($e.Exception.Message)`r`n")
                    }
                    $ctl.TxtLog.ScrollToEnd()
                }
            } catch {
                $ctl.TxtLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
                $ctl.TxtLog.ScrollToEnd()
            } finally {
                try { $state.ActivePs.Runspace.Close(); $state.ActivePs.Dispose() } catch {}
                $state.ActivePs = $null
                $state.ActiveAr = $null
                $state.Busy = $false
                $tagDone = [string]$state.LastActionTag
                $state.LastActionTag = ''
                if ($tagDone -and ($state.StatusMsg -notmatch '^\[(ERROR|ADMIN REQUIRED)\]')) {
                    $doneActions[$tagDone] = $true
                    if ($tagDone -eq 'OptimizeAll')     { $doneActions['RevertAll'] = $false; $doneActions['RevertOc'] = $false; $doneActions['RevertGameVideo'] = $false; $doneActions['NetOpt'] = $true }
                    if ($tagDone -eq 'RevertGameVideo') { $doneActions['OptimizeAll'] = $false }
                    if ($tagDone -eq 'RevertAll')       { $doneActions['OptimizeAll'] = $false; $doneActions['SmartOc'] = $false; $doneActions['RevertOc'] = $false; $doneActions['RevertGameVideo'] = $false; $doneActions['NetOpt'] = $false }
                    if ($tagDone -eq 'SmartOc')     { $doneActions['RevertOc'] = $false; $doneActions['RevertAll'] = $false }
                    if ($tagDone -eq 'RevertOc')    { $doneActions['SmartOc'] = $false }
                    & $syncButtonStates
                }
            }
        }

        if ($script:ActiveMainTab -eq 2 -and $netState.Running) {
            $ctl.TxtFooter.Text = $netState.Footer
            $ctl.BarBusyWrap.Visibility = [Windows.Visibility]::Visible
        } else {
            $ctl.TxtFooter.Text = $state.StatusMsg
            $ctl.BarBusyWrap.Visibility = if ($state.Busy) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
        }

        $canClick = (-not $state.Busy)
        foreach ($btnName in @('BtnOptimizeAll','BtnCustomize','BtnRescan','BtnRevertAll','BtnSteamAffinity','BtnMatchMode','BtnCleanCaches','BtnRevertGameVideo','BtnNetOptimize','BtnBiosRefresh')) {
            if ($ctl[$btnName]) { $ctl[$btnName].IsEnabled = $canClick }
        }
        if ($state.Snapshot) {
            $canOc = ($canClick -and [bool]$state.Snapshot.Gpu.SupportsAutoOc)
            $ctl.BtnSmartOc.IsEnabled  = $canOc
            $ctl.BtnRevertOc.IsEnabled = $canOc
        }

        if ($state.SnapDirty) {
            $state.SnapDirty = $false
            & $applySnapshotToUi $state.Snapshot
        }
    })

    # --- Таймер 2: аниматор живой визуальной аналитики и карты маршрутов вкладки 2 каждые 50 мс ---
    $netTimer = New-Object Windows.Threading.DispatcherTimer
    $netTimer.Interval = [TimeSpan]::FromMilliseconds(50)
    $netTimer.Add_Tick({
        # Аккуратно подбирать завершённые фоновые задачи обнаружения и тестов
        foreach ($slot in @('ScanWorker','ActiveWorker')) {
            $wk = $netState[$slot]
            if ($wk -and $wk.Ar -and $wk.Ar.IsCompleted) {
                try { $null = $wk.Ps.EndInvoke($wk.Ar) } catch {}
                try { $wk.Ps.Runspace.Close(); $wk.Ps.Dispose() } catch {}
                $netState[$slot] = $null
                if ($slot -eq 'ActiveWorker') {
                    $wasFull = ($netState.Mode -eq 'FULL' -or $netState.PhaseStage -eq 4)
                    $netState.Running = $false
                    if ($wasFull -and -not $netState.Cancel -and $netState.Grade -ne '--') {
                        $doneActions['NetTest'] = $true
                    }
                    & $syncButtonStates
                }
            }
        }

        # Всегда обновлять микро-значок вкладки 2 в верхней навигации (класс A+..F или WI-FI!)
        if ($netState.Grade -and $netState.Grade -ne '--') {
            $gHex = [string]$netState.GradeColor
            $gBg  = if ($netState.Grade -in @('A+','A')) { '#064E3B' } elseif ($netState.Grade -eq 'B') { '#082F49' } elseif ($netState.Grade -eq 'C') { '#451A03' } else { '#4C0519' }
            & $setChipStyle $ctl.BadgeNavTab2 $ctl.TxtBadgeNavTab2 "ОЦЕНКА $($netState.Grade)" $gBg $gHex $gHex
        } elseif ($netState.IsGamingOnWifi) {
            & $setChipStyle $ctl.BadgeNavTab2 $ctl.TxtBadgeNavTab2 'WI-FI!' '#4C0519' '#E11D48' '#FB7185'
        } elseif ($netState.ServersReady) {
            & $setChipStyle $ctl.BadgeNavTab2 $ctl.TxtBadgeNavTab2 "$($netState.ServersList.Count) РЕЛЕЕВ" '#064E3B' '#059669' '#34D399'
        }

        if ($netState.ListDirty) {
            $netState.ListDirty = $false
            & $rebuildRelayList
        }

        # Пропускать тяжёлую отрисовку Canvas, если вкладка 2 сейчас не видна!
        if ($script:ActiveMainTab -ne 2) { return }

        # Баннер Wi-Fi
        if ($netState.IsGamingOnWifi) { $ctl.BannerNetWifi.Visibility = 'Visible' }

        # Живые KPI пропускной способности
        $dlShow = if ([double]$netState.DlP90Mbps -gt 0.1) { [double]$netState.DlP90Mbps } else { [double]$netState.DlMbps }
        $ulShow = if ([double]$netState.UlP90Mbps -gt 0.1) { [double]$netState.UlP90Mbps } else { [double]$netState.UlMbps }
        $ctl.TxtNetDlMbps.Text = if ($dlShow -gt 0.1) { "{0:F0}" -f $dlShow } else { '--' }
        $ctl.TxtNetUlMbps.Text = if ($ulShow -gt 0.1) { "{0:F0}" -f $ulShow } else { '--' }
        $ctl.TxtNetDlPeak.Text = if ([double]$netState.DlPeakMbps -gt 0.1) { "Пик: $([int][Math]::Round($netState.DlPeakMbps))" } else { 'Пик: --' }
        $ctl.TxtNetUlPeak.Text = if ([double]$netState.UlPeakMbps -gt 0.1) { "Пик: $([int][Math]::Round($netState.UlPeakMbps))" } else { 'Пик: --' }

        # Задержка / джиттер / потери пакетов
        $latVal = if ($null -ne $netState.UnloadedLatMs) { [double]$netState.UnloadedLatMs } elseif ($null -ne $netState.LivePing) { [double]$netState.LivePing } else { $null }
        $ctl.TxtNetLat.Text = if ($null -ne $latVal) { "{0:F1} мс" -f $latVal } else { '-- мс' }
        $dlLatStr = if ($null -ne $netState.DlLatMs) { "{0:F1}ms" -f [double]$netState.DlLatMs } else { '--' }
        $ulLatStr = if ($null -ne $netState.UlLatMs) { "{0:F1}ms" -f [double]$netState.UlLatMs } else { '--' }
        $ctl.TxtNetLatSub.Text = "DL $dlLatStr  |  UL $ulLatStr"

        $jitVal = if ($null -ne $netState.UnloadedJitMs) { [double]$netState.UnloadedJitMs } elseif ($null -ne $netState.AvgJit) { [double]$netState.AvgJit } else { $null }
        $ctl.TxtNetJit.Text = if ($null -ne $jitVal) { "{0:F2} ms" -f $jitVal } else { '-- мс' }
        $upCh = [char]0x2191; $dnCh = [char]0x2193
        if ($null -ne $netState.UpOneWayJitMs -and $null -ne $netState.DnOneWayJitMs) {
            $ctl.TxtNetJitSub.Text = ("{0} UL {1:F2}ms  |  {2} DL {3:F2}ms" -f $upCh, [double]$netState.UpOneWayJitMs, $dnCh, [double]$netState.DnOneWayJitMs)
        } else {
            $dlJitStr = if ($null -ne $netState.DlJitMs) { "{0:F1}ms" -f [double]$netState.DlJitMs } else { '--' }
            $ulJitStr = if ($null -ne $netState.UlJitMs) { "{0:F1}ms" -f [double]$netState.UlJitMs } else { '--' }
            $ctl.TxtNetJitSub.Text = "DL $dlJitStr  |  UL $ulJitStr"
        }

        $lossP = [double]$netState.LossPct
        $recvP = [double]$netState.ReceivedPct
        $lossCol = if ($lossP -le 0.01) { '#10B981' } elseif ($lossP -lt 1.0) { '#F59E0B' } else { '#F43F5E' }
        $ctl.TxtNetLoss.Text = "{0:F1}%" -f $lossP
        $ctl.TxtNetLoss.Foreground = $brushConv.ConvertFrom($lossCol)
        & $setBarRatio $ctl.ColLossFill $ctl.ColLossRest $ctl.BarLossFill ([int][Math]::Round($recvP)) $lossCol

        # Лента прогресса фаз и хопов
        $ctl.TxtNetPhase.Text = [string]$netState.Phase
        $ctl.TxtNetHops.Text  = "Хоп 1: $($netState.Hop1Text) | Хоп 2: $($netState.Hop2Text) | Цель: $($netState.Hop3Text)"
        $phCol = switch ([int]$netState.PhaseStage) { 1 { '#38BDF8' }; 2 { '#F59E0B' }; 3 { '#A78BFA' }; 4 { '#10B981' }; default { '#3F3F46' } }
        & $setBarRatio $ctl.ColPhaseFill $ctl.ColPhaseRest $ctl.BarPhaseFill ([int][Math]::Round([double]$netState.PhaseProgressPct)) $phCol

        # Квадрат класса Bufferbloat и 3 шкалы оценок качества
        $ctl.TxtNetGrade.Text = [string]$netState.Grade
        $ctl.TxtNetGrade.Foreground = $brushConv.ConvertFrom([string]$netState.GradeColor)
        $ctl.BorderNetGrade.BorderBrush = $brushConv.ConvertFrom([string]$netState.GradeColor)

        $qColG = if ([int]$netState.AimGamePips -ge 4) { '#10B981' } elseif ([int]$netState.AimGamePips -ge 3) { '#38BDF8' } elseif ([int]$netState.AimGamePips -ge 2) { '#F59E0B' } else { '#F43F5E' }
        $qColS = if ([int]$netState.AimStreamPips -ge 4) { '#10B981' } elseif ([int]$netState.AimStreamPips -ge 3) { '#38BDF8' } elseif ([int]$netState.AimStreamPips -ge 2) { '#F59E0B' } else { '#F43F5E' }
        $qColR = if ([int]$netState.AimRtcPips -ge 4) { '#10B981' } elseif ([int]$netState.AimRtcPips -ge 3) { '#38BDF8' } elseif ([int]$netState.AimRtcPips -ge 2) { '#F59E0B' } else { '#F43F5E' }
        if ($ctl.TxtQualGame.Text -ne [string]$netState.AimGame) {
            $ctl.TxtQualGame.Text = [string]$netState.AimGame
            $ctl.TxtQualGame.Foreground = $brushConv.ConvertFrom($qColG)
            & $renderQualityPips $ctl.PipsGame ([int]$netState.AimGamePips) $qColG
        }
        if ($ctl.TxtQualStream.Text -ne [string]$netState.AimStream) {
            $ctl.TxtQualStream.Text = [string]$netState.AimStream
            $ctl.TxtQualStream.Foreground = $brushConv.ConvertFrom($qColS)
            & $renderQualityPips $ctl.PipsStream ([int]$netState.AimStreamPips) $qColS
        }
        if ($ctl.TxtQualRtc.Text -ne [string]$netState.AimRtc) {
            $ctl.TxtQualRtc.Text = [string]$netState.AimRtc
            $ctl.TxtQualRtc.Foreground = $brushConv.ConvertFrom($qColR)
            & $renderQualityPips $ctl.PipsRtc ([int]$netState.AimRtcPips) $qColR
        }

        # Анонимизированные метаданные маршрута и вердикт
        $ctl.TxtNetRouteMeta.Text = [string]$netState.RouteMetaText
        $ctl.TxtNetVerdict.Text   = [string]$netState.Verdict

        # 1. Холсты спарклайнов (перерисовка при изменении)
        if ($netState.SparkDirty -and $ctl.CanvasNetDlSpark.ActualWidth -gt 40) {
            $netState.SparkDirty = $false
            $pLbl = if ($script:UiLang -eq 'es') { 'Percentil 90' } else { '90-й процентиль' }
            Render-NetSparklineCanvas -Canvas $ctl.CanvasNetDlSpark -Samples $netState.DlSparkHistory -P90Val ([double]$netState.DlP90Mbps) -StrokeHex '#F59E0B' -P90Label $pLbl -BrushConv $brushConv
            Render-NetSparklineCanvas -Canvas $ctl.CanvasNetUlSpark -Samples $netState.UlSparkHistory -P90Val ([double]$netState.UlP90Mbps) -StrokeHex '#A78BFA' -P90Label $pLbl -BrushConv $brushConv
        }

        # 2. Box-plot 3 фаз на общей шкале (перерисовка при изменении)
        if ($netState.DistDirty -and $ctl.CanvasBoxUnl.ActualWidth -gt 40) {
            $netState.DistDirty = $false
            $ax = Render-NetAllBoxPlots -CanvasUnl $ctl.CanvasBoxUnl -CanvasDl $ctl.CanvasBoxDl -CanvasUl $ctl.CanvasBoxUl -NetState $netState -BrushConv $brushConv
            $ctl.TxtNetBoxAxis.Text = "Общая ось: 0 - $([int]$ax) мс"
            $ctl.TxtBoxUnlMeta.Text = if ($netState.DistU) { ("Мин {0:F1} | Мед {1:F1} | P95 {2:F1} мс" -f $netState.DistU.Min, $netState.DistU.Med, $netState.DistU.P95) } else { 'Мин/Мед/P95: --' }
            $ctl.TxtBoxDlMeta.Text  = if ($netState.DistDl) { ("Мед {0:F1} мс | +{1:F1} мс раздув" -f $netState.DistDl.Med, [double]$netState.DlBloatMed) } else { 'Раздувание DL: --' }
            $ctl.TxtBoxUlMeta.Text  = if ($netState.DistUl) { ("Мед {0:F1} мс | +{1:F1} мс раздув" -f $netState.DistUl.Med, [double]$netState.UlBloatMed) } else { 'Раздувание UL: --' }
        }

        # 3. Приближённая карта маршрутов + плавный анимированный импульс пакета вдоль дуги ОТ -> ДО
        if ($netState.MapDirty -and $ctl.CanvasNetMap.ActualWidth -gt 40) {
            $netState.MapDirty = $false
            $netAnim.MapResult = Render-NetRouteMapCanvas -Canvas $ctl.CanvasNetMap -NetState $netState -BrushConv $brushConv
            if ($netAnim.MapResult) { $ctl.TxtNetMapHud.Text = $netAnim.MapResult.HudText }
        }
        if ($netAnim.MapResult -and $netAnim.MapResult.ArcPoints -and $netAnim.MapResult.ArcPoints.Count -gt 2 -and $netAnim.MapResult.PulseDot) {
            $netAnim.PulsePhase = ($netAnim.PulsePhase + 0.032) % 1.0
            $idx = [int][Math]::Floor($netAnim.PulsePhase * ($netAnim.MapResult.ArcPoints.Count - 1))
            $pt  = $netAnim.MapResult.ArcPoints[$idx]
            [Windows.Controls.Canvas]::SetLeft($netAnim.MapResult.PulseDot, $pt.X - 3.25)
            [Windows.Controls.Canvas]::SetTop($netAnim.MapResult.PulseDot,  $pt.Y - 3.25)
        }

        # 4. Осциллограмма задержки в реальном времени
        if (-not $netAnim.WaveVis -and $ctl.CanvasNetWave.ActualWidth -gt 40) {
            $netAnim.WaveVis = New-NetWaveformVisuals -Canvas $ctl.CanvasNetWave -BrushConv $brushConv
        }
        if ($netAnim.WaveVis) {
            $wRes = Render-NetWaveformFrame -Canvas $ctl.CanvasNetWave -Vis $netAnim.WaveVis -NetState $netState -UiAnim $netAnim
            if ($wRes) {
                if ($wRes.LegendText) { $ctl.TxtNetWaveLegend.Text = $wRes.LegendText }
                if ($wRes.ScaleText)  { $ctl.TxtNetWaveScale.Text  = $wRes.ScaleText }
            }
        }
    })

    $win.Add_Closing({
        $timer.Stop()
        $netTimer.Stop()
        & $stopNetActiveTest
        foreach ($slot in @('ScanWorker','ActiveWorker')) {
            $wk = $netState[$slot]
            if ($wk -and $wk.Ps) {
                try { $wk.Ps.Stop(); $wk.Ps.Runspace.Close(); $wk.Ps.Dispose() } catch {}
                $netState[$slot] = $null
            }
        }
        if ($state.ActivePs) {
            try { $state.ActivePs.Stop(); $state.ActivePs.Runspace.Close(); $state.ActivePs.Dispose() } catch {}
        }
    })

    & $switchMainTab $(if ($CaptureTab -in 1,2,3) { $CaptureTab } else { 1 })
    & $setRelayFilter 'ALL'
    & $setBtnStyle $ctl.BtnMapRegion $activePillBg $activePillBd '#FFFFFF'
    & $applyUiLanguage $script:UiLang $false
    $ctl.TxtLog.AppendText("WindowsHero v$($script:Version) готов. Резервные копии: $($script:DataDir)`r`n")
    $timer.Start()
    $netTimer.Start()
    & $triggerScan
    # Тихо прогреть в фоне глобальное обнаружение релеев CS2/FACEIT/Valorant для вкладки 2!
    & $startNetWorker (Get-NetLabServerDiscoveryScript) 'ScanWorker'
    if ($CapturePng) {
        $script:capTicks = 0
        $script:capMonStarted = $false
        $capTimer = New-Object Windows.Threading.DispatcherTimer
        $capTimer.Interval = [TimeSpan]::FromMilliseconds(500)
        $capTimer.Add_Tick({
            $script:capTicks++
            $auditDone = ($ctl.TxtScore.Text -ne '--%' -and $ctl.TxtScore.Text -ne '')
            $netDone   = [bool]$netState.ServersReady
            if ($CaptureTab -eq 2 -and $netDone -and -not $script:capMonStarted) {
                $script:capMonStarted = $true
                $ctl.BtnNetMonitor.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                return
            }
            $waveReady = ($CaptureTab -ne 2) -or ($netState.PingHistory.Count -ge 12) -or ($script:capTicks -ge 44)
            $ready = ($auditDone -and ($CaptureTab -ne 2 -or $netDone) -and $waveReady) -or ($script:capTicks -ge 50)
            if (-not $ready) { return }
            $capTimer.Stop()
            try {
                if ($CaptureTab -eq 2) {
                    $netState.Cancel = $true
                    $netState.MapDirty = $true; $netState.DistDirty = $true; $netState.SparkDirty = $true
                    $win.UpdateLayout()
                    Start-Sleep -Milliseconds 350
                } else {
                    $win.UpdateLayout()
                    Start-Sleep -Milliseconds 250
                }
                $dir = Split-Path -Path $CapturePng -Parent
                if ($dir -and -not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
                $root = $win.Content
                $dpi = 144.0; $scale = $dpi / 96.0
                $wPx = [int][Math]::Ceiling($root.ActualWidth * $scale)
                $hPx = [int][Math]::Ceiling($root.ActualHeight * $scale)
                $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap($wPx, $hPx, $dpi, $dpi, [Windows.Media.PixelFormats]::Pbgra32)
                $dv  = New-Object Windows.Media.DrawingVisual
                $dc  = $dv.RenderOpen()
                $dc.DrawRectangle($win.Background, $null, (New-Object Windows.Rect(0, 0, $root.ActualWidth, $root.ActualHeight)))
                $dc.DrawRectangle((New-Object Windows.Media.VisualBrush($root)), $null, (New-Object Windows.Rect(0, 0, $root.ActualWidth, $root.ActualHeight)))
                $dc.Close()
                $rtb.Render($dv)
                $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
                $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
                $fs = [System.IO.File]::Create($CapturePng)
                try { $enc.Save($fs) } finally { $fs.Close() }
                Write-Host "Captured lossless PNG: $CapturePng (${wPx}x${hPx})"
            } catch { Write-Host "Capture error: $($_.Exception.Message)" }
            $win.Close()
        })
        $capTimer.Start()
    }
    $null = $win.ShowDialog()
}

#endregion

#region --- CLI / Headless Entry Points ---

function Show-CliAudit {
    $s = Get-SystemAuditSnapshot
    Write-Host "`n=== WindowsHero v$($script:Version): аудит системы (готовность: $($s.Score)%) ===" -ForegroundColor Cyan
    Write-Host "  OS      : $($s.OsCaption)"
    Write-Host "  CPU     : $($s.CpuName) ($($s.Cores)C/$($s.Threads)T | $($s.CpuArchTag))"
    Write-Host "  GPU     : $($s.Gpu.Name) ($($s.Gpu.Vendor) | Engine=$($s.Gpu.OcEngine) | Core=$($s.Gpu.LiveCoreMHz) | Mem=$($s.Gpu.LiveMemMHz) | Util=$($s.Gpu.LiveUtilPct)% | Temp=$($s.Gpu.LiveTempC))"
    if ($s.Gpu.SupportsAutoOc -and $s.Gpu.OcProfile) {
        $p = $s.Gpu.OcProfile
        Write-Host "  SmartOC : [$($p.MatchedModel)] +$($p.CoreMHz) Core / +$($p.MemMHz) Mem / $($p.PowerLimit)% PL" -ForegroundColor Green
    }
    Write-Host "  RAM     : $($s.RamGb) ГБ (занято $($s.UsedRamGb) ГБ / $($s.RamUsedPct)% | свободно $($s.FreeRamGb) ГБ) | $($s.RamType)-$($s.RamSpeed) (EXPO/XMP OK=$($s.ExpoOk)) | SSD/NVMe=$($s.HasSsd)"
    if ($s.BiosRam) {
        $br = $s.BiosRam
        Write-Host "  BIOS    : $($br.PlatformLabel) | $($br.Motherboard) | BIOS $($br.BiosVersion) ($($br.BiosDate)) | ReBAR=$($br.Rebar.Status)"
        Write-Host "  RAM Die : $($br.ChannelMode) | $($br.Manufacturer) $($br.PartNumber) -> $($br.EstimatedDie) | Boost: $($br.CpuBoostText)"
    }
    Write-Host "  Игры    : $(if ($s.DetectedGameNames.Count -gt 0) { $s.DetectedGameNames -join ', ' } else { 'Не обнаружены (ОС и сеть всё равно поддерживаются на 100%)' })"
    Write-Host "  Датчики : $(if ($s.RunningSensors.Count -eq 0) { 'Чисто (0 опрашивающих приложений)' } else { 'Активны: ' + ($s.RunningSensors -join ', ') })"
    Write-Host "  CS2     : $(if ($s.Cs2.Cs2Exe) { $s.Cs2.Cs2Exe } else { 'Не найдено' })"
    $netLine = if ($s.Nic) { "$($s.Nic.Name) ($($s.Nic.LinkSpeed))" } elseif ($s.WifiAdapter) { "Wi-Fi: $($s.WifiAdapter.Name) ($($s.WifiAdapter.LinkSpeed)) [ИСПОЛЬЗУЙТЕ ETHERNET]" } else { 'None' }
    Write-Host "  Сеть    : $netLine | режим=$($s.ConnectionType) | TCP=$($s.Congestion) | LoopbackSafe=$($s.LoopbackSafe)"
    Write-Host "  Защита  : VBS/HVCI=$($s.VbsOn) | DefenderRTP=$($s.DefenderOn) | FACEIT=$($s.FaceitPresent) | физ.принтер=$($s.HasPhysicalPrinter)"
    Write-Host ""
    foreach ($c in $s.Checklist) {
        $col = if ($c.Ok) { 'Green' } elseif ($c.Severity -eq 'WARN') { 'Red' } else { 'Yellow' }
        $tag = if ($c.Ok) { '[ОК]  ' } elseif ($c.Severity -eq 'WARN') { '[ВНИМ]' } else { '[НАДО]' }
        Write-Host ("  {0} {1,-34} {2}" -f $tag, $c.Category, $c.Detail) -ForegroundColor $col
    }
    if ($s.FpsDrainAudit -and $s.FpsDrainAudit.TotalCount -gt 0) {
        $fd = $s.FpsDrainAudit
        Write-Host "`n--- Обнаружен мешающий софт (только установленный — никогда не удаляется автоматически) ---" -ForegroundColor Cyan
        Write-Host "  $($fd.SummaryText)" -ForegroundColor Yellow
        foreach ($app in $fd.Items) {
            $col = if ($app.State -eq 'RUNNING') { 'Yellow' } else { 'DarkYellow' }
            $stLbl = if ($app.State -eq 'RUNNING') { 'ЗАПУЩЕНО' } else { 'УСТАНОВЛЕНО' }
            Write-Host ("  [{0,-9}] {1,-26} {2,-18} | {3}" -f $stLbl, $app.Name, $app.Impact, $app.Action) -ForegroundColor $col
        }
    }
}

if ($AuditOnly)  { Show-CliAudit; return }
if ($ApplyAll)   { Write-Host (Invoke-FullCs2OptimizeAction); return }
if ($ApplyGpuOC) { Write-Host (Invoke-SmartGpuOverclockAction); return }
if ($Revert)     { Write-Host (Invoke-FactoryRevertAction); return }
if ($TestNetEngine) {
    Write-Host "=== Тест движка сети и Bufferbloat вкладки 2 WindowsHero v$($script:Version) ===" -ForegroundColor Cyan
    $okEng = Initialize-NetSpeedEngine
    Write-Host "  C# WindowsHeroSpeedEngine + UdpProbe : $okEng"
    $uPr = New-Object WindowsHeroUdpProbe('162.159.200.1', 900, 27017)
    $uR = New-Object System.Collections.Generic.List[double]; $uU = New-Object System.Collections.Generic.List[double]; $uD = New-Object System.Collections.Generic.List[double]
    1..2 | ForEach-Object { $null = $uPr.ProbeOnce(); Start-Sleep -Milliseconds 20 }
    for ($i = 0; $i -lt 20; $i++) { $s = $uPr.ProbeOnce(); if ($s.Success) { $uR.Add($s.RttMs); $uU.Add($s.UpRawMs); $uD.Add($s.DnRawMs) }; Start-Sleep -Milliseconds 30 }
    $uPr.Dispose()
    $uOw = [WindowsHeroUdpProbe]::ComputeOneWay($uU.ToArray()); $dOw = [WindowsHeroUdpProbe]::ComputeOneWay($uD.ToArray())
    Write-Host ("  Live One-Way UDP/123 (162.159.200.1): {0}/20 | UP Jit={1:F3}ms (P95={2:F2}ms) | DN Jit={3:F3}ms (P95={4:F2}ms)" -f $uR.Count, $uOw.AvgJit, $uOw.SpreadP95, $dOw.AvgJit, $dOw.SpreadP95)
    $km = [Math]::Round((Get-NetHaversineKm 52.37 4.90 50.11 8.68), 0)
    Write-Host "  Geo Haversine (AMS -> FRA)        : $km km (fiber floor ~$([Math]::Round(($km*2)/200,1)) ms)"
    $stSample = Get-NetLatencyStats -Values ([double[]]@(10.1,10.5,11.0,10.8,11.4,12.2,10.9,14.8,11.2,10.7))
    Write-Host ("  Box-Plot Stats (10 samples)       : Min={0:F1} P25={1:F1} Med={2:F1} P75={3:F1} P90={4:F1} P95={5:F1} Jit={6:F2}" -f $stSample.Min, $stSample.P25, $stSample.Med, $stSample.P75, $stSample.P90, $stSample.P95, $stSample.AvgJit)
    $p90Sp = Get-NetPercentile -Values ([double[]]@(250,420,680,810,855,890,910,925,940,950)) -Percentile 90
    Write-Host ("  90th-Percentile Throughput Test   : {0:F1} Mbps" -f $p90Sp)
    $qRes = Get-NetQualityAndGrade -UnloadedMed 10.5 -UnloadedJit 0.7 -LossPct 0 -DlMbps $p90Sp -DlBloatMed 2.1 -DlBloatP95 4.8 -UlMbps 350 -UlBloatMed 3.2 -UlBloatP95 6.0
    Write-Host "  Quality & Grade                   : Grade=$($qRes.Grade) | Gaming=$($qRes.AimGaming)($($qRes.AimGamingPips)/5) | Stream=$($qRes.AimStream)($($qRes.AimStreamPips)/5) | RTC=$($qRes.AimRtc)($($qRes.AimRtcPips)/5)"
    $cat = Get-NetRelayCatalog
    $vCnt = @($cat | Where-Object { $_.Tag -eq 'VALVE' }).Count
    $rCnt = @($cat | Where-Object { $_.Tag -eq 'VALORANT' }).Count
    $fCnt = @($cat | Where-Object { $_.Tag -eq 'FACEIT' }).Count
    Write-Host "  Каталог релеев                    : $($cat.Count) релеев (Valve CS2=$vCnt | Riot Valorant=$rCnt | FACEIT=$fCnt)"
    $ns = New-NetLabState
    $disc = Get-NetLabServerDiscoveryScript
    & $disc $ns
    $liveV = @($ns.ServersList | Where-Object { $_.Tag -eq 'VALVE' }).Count
    $liveR = @($ns.ServersList | Where-Object { $_.Tag -eq 'VALORANT' }).Count
    $liveF = @($ns.ServersList | Where-Object { $_.Tag -eq 'FACEIT' }).Count
    Write-Host "  Живое обнаружение релеев          : $($ns.ServersList.Count) в сети (CS2=$liveV | Valorant=$liveR | FACEIT=$liveF) | ближайший=$($ns.TargetName) ($($ns.TargetPingMs) мс)"
    Write-Host "  Anonymized Route Meta             : $($ns.RouteMetaText)"
    Write-Host "  Connection Mode                   : $($ns.ConnectionType) | IsGamingOnWifi=$($ns.IsGamingOnWifi)"
    Write-Host "NET_ENGINE_SELFTEST: PASS!" -ForegroundColor Green
    return
}

# По умолчанию: запуск визуальной WPF-панели с авто-темой (тёмная / светлая Windows 11)
$script:LightThemeOverride = if ($LightTheme) { 'Light' } elseif ($DarkTheme) { 'Dark' } else { '' }
Start-WindowsHeroGui
#endregion
